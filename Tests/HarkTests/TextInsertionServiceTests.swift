import XCTest
@testable import hark

@MainActor
private final class MockPasteboardClient: PasteboardClient {
    var changeCount: Int = 10
    var currentSnapshot = PasteboardSnapshot(items: [
        PasteboardItemSnapshot(representations: ["public.utf8-plain-text": Data("original".utf8)])
    ])
    var writtenText: String?
    var writtenTransient: Bool?
    var restoreCount: Int = 0

    func captureSnapshot() -> PasteboardSnapshot {
        currentSnapshot
    }

    func writeText(_ text: String, transient: Bool) -> Int {
        changeCount += 1
        writtenText = text
        writtenTransient = transient
        currentSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(representations: ["public.utf8-plain-text": Data(text.utf8)])
        ])
        return changeCount
    }

    func restoreSnapshot(_ snapshot: PasteboardSnapshot) {
        changeCount += 1
        restoreCount += 1
        currentSnapshot = snapshot
    }
}

@MainActor
final class TextInsertionServiceTests: XCTestCase {
    func testPasteRestoresOriginalClipboardWhenUnchanged() async {
        let pb = MockPasteboardClient()
        let original = pb.currentSnapshot
        var pasted = false

        let service = TextInsertionService(
            pasteboard: pb,
            contextProvider: {
                FocusedElementContext(isAccessibilityTrusted: true, isSecureInput: false, isLikelyEditable: true)
            },
            pasteTrigger: {
                pasted = true
                return true
            },
            restoreDelay: .milliseconds(10)
        )

        let outcome = await service.insert("hello hark")
        XCTAssertEqual(outcome, .pasted)
        XCTAssertTrue(pasted)
        XCTAssertEqual(pb.writtenText, "hello hark")
        XCTAssertEqual(pb.writtenTransient, true)
        XCTAssertEqual(pb.restoreCount, 1)
        XCTAssertEqual(pb.currentSnapshot, original)
    }

    func testPasteSkipsRestoreIfUserCopiedMeanwhile() async {
        let pb = MockPasteboardClient()

        let service = TextInsertionService(
            pasteboard: pb,
            contextProvider: {
                FocusedElementContext(isAccessibilityTrusted: true, isSecureInput: false, isLikelyEditable: true)
            },
            pasteTrigger: {
                // Simulate another copy bumping changeCount during paste.
                pb.changeCount += 1
                return true
            },
            restoreDelay: .milliseconds(10)
        )

        let outcome = await service.insert("hello")
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(pb.restoreCount, 0)
    }

    func testSecureFieldSkipsPasteAndFallsBackToClipboard() async {
        let pb = MockPasteboardClient()
        var pasted = false

        let service = TextInsertionService(
            pasteboard: pb,
            contextProvider: {
                FocusedElementContext(isAccessibilityTrusted: true, isSecureInput: true, isLikelyEditable: true)
            },
            pasteTrigger: {
                pasted = true
                return true
            },
            restoreDelay: .milliseconds(5)
        )

        let outcome = await service.insert("secret text")
        XCTAssertEqual(outcome, .copiedFallback(reason: .secureFieldFocused))
        XCTAssertFalse(pasted)
        XCTAssertEqual(pb.writtenText, "secret text")
        XCTAssertEqual(pb.writtenTransient, false)
        XCTAssertEqual(pb.restoreCount, 0)
    }

    func testNoAccessibilityFallsBackToClipboard() async {
        let pb = MockPasteboardClient()

        let service = TextInsertionService(
            pasteboard: pb,
            contextProvider: {
                FocusedElementContext(isAccessibilityTrusted: false, isSecureInput: false, isLikelyEditable: false)
            },
            pasteTrigger: { true },
            restoreDelay: .milliseconds(5)
        )

        let outcome = await service.insert("dictated")
        XCTAssertEqual(outcome, .copiedFallback(reason: .accessibilityNotGranted))
        XCTAssertEqual(pb.writtenText, "dictated")
        XCTAssertEqual(pb.writtenTransient, false)
    }
}
