import XCTest
@testable import hark

final class LiveTextDiffTests: XCTestCase {
    func testIncrementalAppendProducesZeroBackspaces() {
        var tracker = LiveTextRevisionTracker()

        XCTAssertEqual(tracker.computeDelta(for: "今天"), TextDelta(deleteCount: 0, insertText: "今天"))
        XCTAssertEqual(tracker.computeDelta(for: "今天天气"), TextDelta(deleteCount: 0, insertText: "天气"))
        XCTAssertEqual(tracker.computeDelta(for: "今天天气"), TextDelta(deleteCount: 0, insertText: ""))
    }

    func testMidUtteranceRevisionBackspacesOnlyChangedSuffix() {
        var tracker = LiveTextRevisionTracker()

        _ = tracker.computeDelta(for: "今天天启")
        // TinyASR revises "启" -> "气真好"
        let delta = tracker.computeDelta(for: "今天天气真好")
        XCTAssertEqual(delta, TextDelta(deleteCount: 1, insertText: "气真好"))
        XCTAssertEqual(tracker.emittedText, "今天天气真好")
    }

    func testLanguageSwitchReplacesEntireProvisionalText() {
        var tracker = LiveTextRevisionTracker()

        _ = tracker.computeDelta(for: "hello")
        // tinylid switches pack from en -> zh-Hans
        let delta = tracker.computeDelta(for: "你好世界")
        XCTAssertEqual(delta, TextDelta(deleteCount: 5, insertText: "你好世界"))
        XCTAssertEqual(tracker.emittedText, "你好世界")
    }

    func testManualEditLockProtectsEarlierTextFromBackspaces() {
        var tracker = LiveTextRevisionTracker()

        _ = tracker.computeDelta(for: "我用GitHub提了个PR")
        // User manually edits something -> lock watermark at 12 chars
        tracker.lockCurrentText()

        // Even if ASR later revises an earlier character ("用" -> "在"), tracker MUST NOT backspace past lock.
        let delta = tracker.computeDelta(for: "我在GitHub提了个PR，已经合并了")
        XCTAssertEqual(delta, TextDelta(deleteCount: 0, insertText: "，已经合并了"))
        XCTAssertEqual(tracker.emittedText, "我用GitHub提了个PR，已经合并了")

        // Subsequent revisions AFTER the lock point still work normally.
        let laterDelta = tracker.computeDelta(for: "我在GitHub提了个PR，已经合并啦。")
        XCTAssertEqual(laterDelta, TextDelta(deleteCount: 1, insertText: "啦。"))
    }

    func testSanitizeStreamingEllipsis() {
        XCTAssertEqual(LiveTextRevisionTracker.sanitizeLiveStreamingText("你好..."), "你好")
        XCTAssertEqual(LiveTextRevisionTracker.sanitizeLiveStreamingText("Hello."), "Hello.")
    }

    func testUTF16ChunkingNeverSplitsSurrogatePairs() {
        // Each emoji uses 2 UTF-16 code units (surrogate pair).
        let text = "😀😀😀😀😀😀😀😀😀" // 9 emojis = 18 UTF-16 units
        let chunks = LiveTextInjector.utf16Chunks(of: text, maxUnitsPerChunk: 5)

        // With max 5 units, each chunk should hold 2 emojis (4 units) so no surrogate pair is ever split.
        for chunk in chunks {
            XCTAssertFalse(UTF16.isLeadSurrogate(chunk.last!))
            XCTAssertFalse(UTF16.isTrailSurrogate(chunk.first!))
        }
        let reconstructed = chunks.map { String(utf16CodeUnits: $0, count: $0.count) }.joined()
        XCTAssertEqual(reconstructed, text)
    }
}
