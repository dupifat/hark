import Carbon.HIToolbox
import CoreGraphics
import Foundation

public enum ClipboardFallbackReason: Equatable, Sendable {
    case accessibilityNotGranted
    case secureFieldFocused
    case noEditableTarget
    case pasteEventFailed
}

public enum InsertionOutcome: Equatable, Sendable {
    case pasted
    case copiedFallback(reason: ClipboardFallbackReason)
}

@MainActor
public final class TextInsertionService {
    private let pasteboard: PasteboardClient
    private let contextProvider: @MainActor () -> FocusedElementContext
    private let pasteTrigger: @MainActor () -> Bool
    private let restoreDelay: Duration

    public init(
        pasteboard: PasteboardClient = SystemPasteboardClient(),
        contextProvider: @escaping @MainActor () -> FocusedElementContext = { AccessibilityHelper.focusedElementContext() },
        pasteTrigger: @escaping @MainActor () -> Bool = { TextInsertionService.sendSyntheticCmdV() },
        restoreDelay: Duration = .milliseconds(200)
    ) {
        self.pasteboard = pasteboard
        self.contextProvider = contextProvider
        self.pasteTrigger = pasteTrigger
        self.restoreDelay = restoreDelay
    }

    public func insert(_ text: String) async -> InsertionOutcome {
        let context = contextProvider()

        if !context.isAccessibilityTrusted {
            _ = pasteboard.writeText(text, transient: false)
            return .copiedFallback(reason: .accessibilityNotGranted)
        }

        if context.isSecureInput {
            _ = pasteboard.writeText(text, transient: false)
            return .copiedFallback(reason: .secureFieldFocused)
        }

        if !context.isLikelyEditable {
            _ = pasteboard.writeText(text, transient: false)
            return .copiedFallback(reason: .noEditableTarget)
        }

        let previousSnapshot = pasteboard.captureSnapshot()
        let writtenChangeCount = pasteboard.writeText(text, transient: true)

        guard pasteTrigger() else {
            // Re-write without transient marker so the user can manually Cmd+V.
            _ = pasteboard.writeText(text, transient: false)
            return .copiedFallback(reason: .pasteEventFailed)
        }

        try? await Task.sleep(for: restoreDelay)

        // Restore previous clipboard only if nothing else modified the clipboard meanwhile.
        if pasteboard.changeCount == writtenChangeCount {
            pasteboard.restoreSnapshot(previousSnapshot)
        }

        return .pasted
    }

    public func pasteTextWithClipboardRestore(_ text: String) async {
        let previousSnapshot = pasteboard.captureSnapshot()
        let writtenChangeCount = pasteboard.writeText(text, transient: true)
        guard pasteTrigger() else {
            _ = pasteboard.writeText(text, transient: false)
            return
        }
        try? await Task.sleep(for: restoreDelay)
        if pasteboard.changeCount == writtenChangeCount {
            pasteboard.restoreSnapshot(previousSnapshot)
        }
    }

    public func copyDirectlyToClipboard(_ text: String) {
        _ = pasteboard.writeText(text, transient: false)
    }

    public static func sendSyntheticCmdV() -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: LiveTextInjector.syntheticEventTag)
        keyUp.setIntegerValueField(.eventSourceUserData, value: LiveTextInjector.syntheticEventTag)
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
