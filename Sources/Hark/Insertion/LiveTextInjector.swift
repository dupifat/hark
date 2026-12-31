import Carbon.HIToolbox
import CoreGraphics
import Foundation

@MainActor
public protocol LiveTextInjecting: AnyObject {
    func apply(deleteCount: Int, insertText: String) async
}

/// Injects incremental Backspaces and Unicode text directly into the focused macOS application
/// using isolated `CGEventSource(.privateState)` events (so physically held push-to-talk modifiers
/// like Right Option never corrupt keystrokes or turn Backspace into Option-Backspace).
@MainActor
public final class LiveTextInjector: LiveTextInjecting {
    /// Magic user-data tag ("HARK") attached to all synthetic CGEvents so HotkeyMonitor
    /// ignores our own injected keystrokes and distinguishes them from real user typing.
    public nonisolated static let syntheticEventTag: Int64 = 0x4841524B

    private let pasteFallback: (@MainActor (String) async -> Void)?

    public init(pasteFallback: (@MainActor (String) async -> Void)? = nil) {
        self.pasteFallback = pasteFallback
    }

    public func apply(deleteCount: Int, insertText: String) async {
        guard deleteCount > 0 || !insertText.isEmpty else { return }

        if deleteCount > 0 {
            await sendBackspaces(count: deleteCount)
            if !insertText.isEmpty {
                // Brief settle so browsers/Electron flush deletions before receiving replacement chars.
                try? await Task.sleep(for: .milliseconds(8))
            }
        }

        guard !insertText.isEmpty else { return }

        // If the text contains newlines (e.g. tinypar paragraphs on finalize), paste via clipboard
        // instead of posting Return keystrokes (which would submit messages in chat apps).
        if insertText.contains("\n"), let pasteFallback {
            await pasteFallback(insertText)
            return
        }

        await sendUnicodeString(insertText)
    }

    private func sendBackspaces(count: Int) async {
        guard let source = CGEventSource(stateID: .privateState) else { return }
        for i in 0..<count {
            if let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true),
               let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: false)
            {
                down.flags = []
                up.flags = []
                down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
                up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            // Pace bursts gently every few backspaces so target text views don't drop events.
            if (i + 1) % 4 == 0 && i + 1 < count {
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
    }

    private func sendUnicodeString(_ text: String) async {
        guard let source = CGEventSource(stateID: .privateState) else { return }
        let chunks = Self.utf16Chunks(of: text, maxUnitsPerChunk: 16)

        for (idx, chunk) in chunks.enumerated() {
            guard !chunk.isEmpty else { continue }
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            {
                down.flags = []
                up.flags = []
                down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
                up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

                chunk.withUnsafeBufferPointer { buf in
                    if let base = buf.baseAddress {
                        down.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base)
                        up.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base)
                    }
                }
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            if idx + 1 < chunks.count {
                try? await Task.sleep(for: .milliseconds(3))
            }
        }
    }

    /// Splits a Swift `String` into UTF-16 code unit slices of at most `maxUnitsPerChunk`,
    /// never splitting a surrogate pair across two CGEvents.
    public nonisolated static func utf16Chunks(of text: String, maxUnitsPerChunk: Int = 16) -> [[UniChar]] {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return [] }
        let limit = max(2, maxUnitsPerChunk)

        var chunks: [[UniChar]] = []
        var start = 0
        while start < units.count {
            var end = min(start + limit, units.count)
            // Don't split a UTF-16 surrogate pair at the chunk boundary.
            if end < units.count && UTF16.isLeadSurrogate(units[end - 1]) {
                end -= 1
            }
            if end <= start {
                end = min(start + 2, units.count)
            }
            chunks.append(Array(units[start..<end]))
            start = end
        }
        return chunks
    }
}
