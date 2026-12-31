import XCTest
@testable import hark

final class HotkeyStateMachineTests: XCTestCase {
    func testPushToTalkHoldAndRelease() {
        var sm = HotkeyStateMachine(holdThreshold: 0.25, doubleTapWindow: 0.30)

        XCTAssertEqual(sm.handle(.hotkeyDown(at: 10.0)), [.scheduleHoldTimer(after: 0.25)])
        XCTAssertEqual(sm.handle(.holdTimerFired(at: 10.25)), [.startPushToTalk])
        XCTAssertTrue(sm.isDictationActive)

        XCTAssertEqual(sm.handle(.hotkeyUp(at: 12.0)), [.stopDictation])
        XCTAssertFalse(sm.isDictationActive)
        XCTAssertEqual(sm.state, .idle)
    }

    func testDoubleTapHandsFreeAndStop() {
        var sm = HotkeyStateMachine(holdThreshold: 0.25, doubleTapWindow: 0.30)

        XCTAssertEqual(sm.handle(.hotkeyDown(at: 1.0)), [.scheduleHoldTimer(after: 0.25)])
        XCTAssertEqual(sm.handle(.hotkeyUp(at: 1.08)), [.cancelHoldTimer, .scheduleDoubleTapExpiry(after: 0.30)])
        XCTAssertFalse(sm.isDictationActive)

        XCTAssertEqual(sm.handle(.hotkeyDown(at: 1.25)), [.cancelDoubleTapExpiry, .startHandsFree])
        XCTAssertTrue(sm.isDictationActive)

        // Release of second tap does NOT stop hands-free mode.
        XCTAssertEqual(sm.handle(.hotkeyUp(at: 1.32)), [])
        XCTAssertTrue(sm.isDictationActive)

        // Next hotkey press stops hands-free mode.
        XCTAssertEqual(sm.handle(.hotkeyDown(at: 5.0)), [.stopDictation])
        XCTAssertFalse(sm.isDictationActive)
    }

    func testSingleQuickTapExpiresWithoutStarting() {
        var sm = HotkeyStateMachine(holdThreshold: 0.25, doubleTapWindow: 0.30)

        _ = sm.handle(.hotkeyDown(at: 2.0))
        _ = sm.handle(.hotkeyUp(at: 2.05))
        XCTAssertEqual(sm.handle(.doubleTapWindowExpired(at: 2.36)), [])
        XCTAssertEqual(sm.state, .idle)
        XCTAssertFalse(sm.isDictationActive)
    }

    func testChordSuppressionCancelsPendingModifier() {
        var sm = HotkeyStateMachine(holdThreshold: 0.25, doubleTapWindow: 0.30)

        _ = sm.handle(.hotkeyDown(at: 3.0))
        XCTAssertEqual(sm.handle(.otherKeyPressed), [.cancelHoldTimer])
        XCTAssertEqual(sm.state, .idle)
        XCTAssertEqual(sm.handle(.holdTimerFired(at: 3.30)), [])
    }

    func testEscapeCancelsBothModes() {
        var sm = HotkeyStateMachine()

        // PTT cancel
        _ = sm.handle(.hotkeyDown(at: 0))
        _ = sm.handle(.holdTimerFired(at: 0.26))
        XCTAssertEqual(sm.handle(.escapePressed), [.cancelDictation])
        XCTAssertEqual(sm.state, .idle)

        // Hands-free cancel
        _ = sm.handle(.hotkeyDown(at: 1.0))
        _ = sm.handle(.hotkeyUp(at: 1.05))
        _ = sm.handle(.hotkeyDown(at: 1.15))
        XCTAssertTrue(sm.isDictationActive)
        XCTAssertEqual(sm.handle(.escapePressed), [.cancelDictation])
        XCTAssertEqual(sm.state, .idle)
    }
}
