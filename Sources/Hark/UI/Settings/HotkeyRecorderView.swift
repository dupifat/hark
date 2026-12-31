import AppKit
import Carbon.HIToolbox
import SwiftUI

public struct HotkeyRecorderView: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var isRecording: Bool = false
    @State private var localMonitor: Any?
    @State private var pendingModifierKeyCode: UInt16?

    public init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        HStack(spacing: 10) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "Press a modifier or key combo…" : coordinator.settings.hotkeyBinding.displayName)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(minWidth: 160)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)

            Button("Reset to Right ⌥") {
                stopRecording()
                coordinator.updateHotkeyBinding(.defaultRightOption)
            }
            .disabled(coordinator.settings.hotkeyBinding == .defaultRightOption)
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        pendingModifierKeyCode = nil
        coordinator.hotkeyMonitor.isSuspendedForRecording = true

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            MainActor.assumeIsolated {
                handleEvent(event)
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        isRecording = false
        pendingModifierKeyCode = nil
        coordinator.hotkeyMonitor.isSuspendedForRecording = false
    }

    private func handleEvent(_ event: NSEvent) {
        let keyCode = event.keyCode
        let cgFlags = Self.cgFlags(from: event.modifierFlags)

        if event.type == .keyDown {
            if Int(keyCode) == kVK_Escape {
                stopRecording()
                return
            }
            // Standard key combo requires at least one modifier key.
            guard !cgFlags.isEmpty else { return }
            let binding = HotkeyBinding(
                kind: .keyCombo,
                keyCode: keyCode,
                modifierFlagsRaw: cgFlags.rawValue,
                displayName: HotkeyBinding.keyComboDisplayName(keyCode: keyCode, flags: cgFlags)
            )
            coordinator.updateHotkeyBinding(binding)
            stopRecording()
            return
        }

        if event.type == .flagsChanged {
            guard let modFlag = HotkeyBinding.modifierFlag(forKeyCode: keyCode) else { return }
            if cgFlags.contains(modFlag) && cgFlags.subtracting(modFlag).isEmpty {
                pendingModifierKeyCode = keyCode
            } else if !cgFlags.contains(modFlag), pendingModifierKeyCode == keyCode {
                let binding = HotkeyBinding(
                    kind: .modifierOnly,
                    keyCode: keyCode,
                    modifierFlagsRaw: modFlag.rawValue,
                    displayName: HotkeyBinding.modifierDisplayName(forKeyCode: keyCode)
                )
                coordinator.updateHotkeyBinding(binding)
                stopRecording()
            } else {
                pendingModifierKeyCode = nil
            }
        }
    }

    private static func cgFlags(from modifierFlags: NSEvent.ModifierFlags) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifierFlags.contains(.command) { flags.insert(.maskCommand) }
        if modifierFlags.contains(.option) { flags.insert(.maskAlternate) }
        if modifierFlags.contains(.control) { flags.insert(.maskControl) }
        if modifierFlags.contains(.shift) { flags.insert(.maskShift) }
        if modifierFlags.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }
}
