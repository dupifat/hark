import Foundation

/// Minimal incremental edit to transform previously inserted text into a revised target string.
public struct TextDelta: Equatable, Sendable {
    /// Number of trailing grapheme clusters (`Character`s) to delete via Backspace.
    public let deleteCount: Int
    /// Suffix string to insert immediately after deleting.
    public let insertText: String

    public init(deleteCount: Int, insertText: String) {
        self.deleteCount = deleteCount
        self.insertText = insertText
    }

    public var isEmpty: Bool {
        deleteCount == 0 && insertText.isEmpty
    }
}

/// Tracks text inserted live during a single dictation session and computes minimal
/// backspace + append deltas when TinyASR revises hypotheses or switches languages.
/// Respects a `lockedPrefixCount` watermark so manual user edits are never overwritten.
public struct LiveTextRevisionTracker: Equatable, Sendable {
    public private(set) var emittedText: String = ""
    public private(set) var lockedPrefixCount: Int = 0

    public init() {}

    public mutating func reset() {
        emittedText = ""
        lockedPrefixCount = 0
    }

    /// Freezes all text emitted so far so subsequent ASR revisions will never backspace
    /// across characters the user may have manually edited.
    public mutating func lockCurrentText() {
        lockedPrefixCount = emittedText.count
    }

    /// Strips synthetic trailing ellipsis ("...") that TinyASR appends to an unfinished pause
    /// during live streaming so we avoid typing and deleting dots on every brief breath.
    public static func sanitizeLiveStreamingText(_ text: String) -> String {
        if text.hasSuffix("...") {
            return String(text.dropLast(3))
        }
        return text
    }

    /// Computes the minimal `TextDelta` needed to update the document from `emittedText`
    /// to `targetText`, without ever deleting before `lockedPrefixCount`.
    public mutating func computeDelta(for targetText: String) -> TextDelta {
        let emittedChars = Array(emittedText)
        let targetChars = Array(targetText)

        let minLen = min(emittedChars.count, targetChars.count)
        var lcp = 0
        while lcp < minLen && emittedChars[lcp] == targetChars[lcp] {
            lcp += 1
        }

        if lcp >= lockedPrefixCount {
            let deleteCount = emittedChars.count - lcp
            let insertText = lcp < targetChars.count ? String(targetChars[lcp...]) : ""
            emittedText = targetText
            return TextDelta(deleteCount: deleteCount, insertText: insertText)
        } else {
            // Never backspace into user-locked prefix; diff only the unlocked suffix.
            guard targetChars.count >= lockedPrefixCount else {
                return TextDelta(deleteCount: 0, insertText: "")
            }
            var suffixLcp = lockedPrefixCount
            while suffixLcp < minLen && emittedChars[suffixLcp] == targetChars[suffixLcp] {
                suffixLcp += 1
            }
            let deleteCount = emittedChars.count - suffixLcp
            let insertText = suffixLcp < targetChars.count
                ? String(targetChars[suffixLcp...])
                : ""
            emittedText = String(emittedChars[0..<suffixLcp]) + insertText
            return TextDelta(deleteCount: deleteCount, insertText: insertText)
        }
    }
}
