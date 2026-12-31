import CoreGraphics
import XCTest
@testable import hark

final class HUDPositionerTests: XCTestCase {
    private let primaryScreen = ScreenBounds(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835)
    )

    func testQuartzToAppKitConversion() {
        let quartz = CGRect(x: 100, y: 200, width: 2, height: 20)
        let appKit = HUDPositioner.quartzToAppKit(rect: quartz, primaryScreenHeight: 900)
        XCTAssertEqual(appKit, CGRect(x: 100, y: 680, width: 2, height: 20))
    }

    func testAnchorsAboveCaretWhenRoomAvailable() {
        let panelSize = CGSize(width: 320, height: 80)
        // Caret in middle of screen (Quartz y = 450 -> AppKit y = 430..450)
        let caretQuartz = CGRect(x: 700, y: 450, width: 2, height: 20)

        let origin = HUDPositioner.panelOrigin(
            panelSize: panelSize,
            caretQuartz: caretQuartz,
            windowQuartz: nil,
            screens: [primaryScreen],
            primaryScreenHeight: 900
        )

        XCTAssertEqual(origin.x, 701 - 160, accuracy: 0.5)
        XCTAssertEqual(origin.y, 450 + HUDPositioner.caretVerticalGap, accuracy: 0.5)
    }

    func testFlipsBelowCaretNearTopEdge() {
        let panelSize = CGSize(width: 320, height: 80)
        // Caret very close to menu bar (Quartz y = 40 -> AppKit y = 840..860; visible maxY = 875)
        let caretQuartz = CGRect(x: 700, y: 40, width: 2, height: 20)

        let origin = HUDPositioner.panelOrigin(
            panelSize: panelSize,
            caretQuartz: caretQuartz,
            windowQuartz: nil,
            screens: [primaryScreen],
            primaryScreenHeight: 900
        )

        // Placed below caret: 840 - 80 - 10 = 750
        XCTAssertEqual(origin.y, 750, accuracy: 0.5)
    }

    func testFallsBackToActiveWindowBottomCenterAndClamps() {
        let panelSize = CGSize(width: 320, height: 80)
        // Window near right edge (Quartz x=1200..1500, y=100..700 -> AppKit y=200..800)
        let windowQuartz = CGRect(x: 1200, y: 100, width: 300, height: 600)

        let origin = HUDPositioner.panelOrigin(
            panelSize: panelSize,
            caretQuartz: nil,
            windowQuartz: windowQuartz,
            screens: [primaryScreen],
            primaryScreenHeight: 900
        )

        // Clamped within right margin: 1440 - 320 - 12 = 1108
        XCTAssertEqual(origin.x, 1108, accuracy: 0.5)
        XCTAssertEqual(origin.y, 200 + HUDPositioner.windowBottomInset, accuracy: 0.5)
    }
}
