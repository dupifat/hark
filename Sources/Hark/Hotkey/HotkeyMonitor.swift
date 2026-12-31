import Carbon.HIToolbox
import CoreGraphics
import Foundation
import OSLog

/// Global CGEventTap listener feeding `HotkeyStateMachine`.
@MainActor
public final class HotkeyMonitor {
    private static let logger = Logger(subsystem: "dev.hark.app", category: "HotkeyMonitor")

    public var onStartPushToTalk: (@MainActor () -> Void)?
    public var onStartHandsFree: (@MainActor () -> Void)?
    public var onStopDictation: (@MainActor () -> Void)?
    public var onCancelDictation: (@MainActor () -> Void)?
    public var onUserManualKeyPress: (@MainActor () -> Void)?

    /// When true, the monitor pauses firing dictation actions (e.g. while recording a new hotkey in Settings).
    public var isSuspendedForRecording: Bool = false

    public private(set) var binding: HotkeyBinding
    private var stateMachine = HotkeyStateMachine()
    private var holdTimerTask: Task<Void, Never>?
    private var doubleTapTimerTask: Task<Void, Never>?

    nonisolated(unsafe) private var eventTap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    private var isHotkeyCurrentlyDown: Bool = false

    public init(binding: HotkeyBinding = .defaultRightOption) {
        self.binding = binding
    }

    deinit {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
    }

    public func updateBinding(_ newBinding: HotkeyBinding) {
        self.binding = newBinding
        resetExternalState()
    }

    public func resetExternalState() {
        isHotkeyCurrentlyDown = false
        let actions = stateMachine.handle(.externalStop)
        execute(actions)
    }

    @discardableResult
    public func start() -> Bool {
        stop()

        let mask: CGEventMask =
            (CGEventMask(1) << CGEventType.flagsChanged.rawValue) |
            (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (CGEventMask(1) << CGEventType.keyUp.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handleTapEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            Self.logger.warning("CGEvent.tapCreate returned nil (Accessibility likely not granted).")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    public func stop() {
        holdTimerTask?.cancel()
        holdTimerTask = nil
        doubleTapTimerTask?.cancel()
        doubleTapTimerTask = nil

        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
        isHotkeyCurrentlyDown = false
    }

    // MARK: - Event Tap Callback (runs on main run loop)

    private nonisolated func handleTapEvent(
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        // Ignore our own synthetic live-typing / backspace / Cmd+V events.
        if event.getIntegerValueField(.eventSourceUserData) == LiveTextInjector.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.intersection(HotkeyBinding.relevantModifierMask)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        // Because the tap is attached to CFRunLoopGetMain(), this executes on the main thread.
        let shouldSwallow: Bool = MainActor.assumeIsolated {
            self.processTapEvent(
                type: type,
                keyCode: keyCode,
                flags: flags,
                isRepeat: isRepeat
            )
        }
        return shouldSwallow ? nil : Unmanaged.passUnretained(event)
    }

    private func processTapEvent(
        type: CGEventType,
        keyCode: UInt16,
        flags: CGEventFlags,
        isRepeat: Bool
    ) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = self.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }

        guard !self.isSuspendedForRecording else {
            return false
        }

        let now = ProcessInfo.processInfo.systemUptime

        // Escape cancels active dictation and is swallowed so it doesn't close target dialogs.
        if type == .keyDown && Int(keyCode) == kVK_Escape && self.stateMachine.isDictationActive {
            let actions = self.stateMachine.handle(.escapePressed)
            self.execute(actions)
            return true
        }

        switch self.binding.kind {
        case .modifierOnly:
            if type == .flagsChanged {
                if keyCode == self.binding.keyCode {
                    let isPressed = flags.contains(self.binding.modifierFlags)
                    // Ensure no other modifiers are held simultaneously.
                    let onlyThisModifier = flags.subtracting(self.binding.modifierFlags).isEmpty
                    if isPressed && onlyThisModifier && !self.isHotkeyCurrentlyDown {
                        self.isHotkeyCurrentlyDown = true
                        self.execute(self.stateMachine.handle(.hotkeyDown(at: now)))
                    } else if !isPressed && self.isHotkeyCurrentlyDown {
                        self.isHotkeyCurrentlyDown = false
                        self.execute(self.stateMachine.handle(.hotkeyUp(at: now)))
                    }
                } else if self.isHotkeyCurrentlyDown {
                    // Another modifier key was pressed -> treat as chord, suppress dictation.
                    self.execute(self.stateMachine.handle(.otherKeyPressed))
                }
            } else if type == .keyDown {
                // Any regular key while modifier is pending suppresses dictation (e.g. Option+Backspace).
                if self.stateMachine.state != .idle && !self.stateMachine.isDictationActive {
                    self.execute(self.stateMachine.handle(.otherKeyPressed))
                } else if self.stateMachine.isDictationActive {
                    self.onUserManualKeyPress?()
                }
            }
            return false

        case .keyCombo:
            if type == .keyDown && !isRepeat {
                if keyCode == self.binding.keyCode && flags == self.binding.modifierFlags {
                    if !self.isHotkeyCurrentlyDown {
                        self.isHotkeyCurrentlyDown = true
                        self.execute(self.stateMachine.handle(.hotkeyDown(at: now)))
                    }
                    return true // Swallow bound key combo
                } else if self.stateMachine.state != .idle && !self.stateMachine.isDictationActive {
                    self.execute(self.stateMachine.handle(.otherKeyPressed))
                } else if self.stateMachine.isDictationActive {
                    self.onUserManualKeyPress?()
                }
            } else if type == .keyUp && keyCode == self.binding.keyCode && self.isHotkeyCurrentlyDown {
                self.isHotkeyCurrentlyDown = false
                self.execute(self.stateMachine.handle(.hotkeyUp(at: now)))
                return true
            }
            return false
        }
    }

    private func execute(_ actions: [HotkeyStateMachine.Action]) {
        for action in actions {
            switch action {
            case .scheduleHoldTimer(let delay):
                holdTimerTask?.cancel()
                holdTimerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled, let self else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    self.execute(self.stateMachine.handle(.holdTimerFired(at: now)))
                }
            case .cancelHoldTimer:
                holdTimerTask?.cancel()
                holdTimerTask = nil
            case .scheduleDoubleTapExpiry(let delay):
                doubleTapTimerTask?.cancel()
                doubleTapTimerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled, let self else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    self.execute(self.stateMachine.handle(.doubleTapWindowExpired(at: now)))
                }
            case .cancelDoubleTapExpiry:
                doubleTapTimerTask?.cancel()
                doubleTapTimerTask = nil
            case .startPushToTalk:
                onStartPushToTalk?()
            case .startHandsFree:
                onStartHandsFree?()
            case .stopDictation:
                onStopDictation?()
            case .cancelDictation:
                onCancelDictation?()
            }
        }
    }
}
