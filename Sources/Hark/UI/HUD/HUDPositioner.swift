import CoreGraphics
import Foundation

public struct ScreenBounds: Equatable, Sendable {
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Pure AppKit/Quartz geometry calculator for anchoring the floating HUD pill near the caret
/// or falling back to the active window's bottom-center, clamped safely within screen bounds.
public enum HUDPositioner {
    public static let screenMargin: CGFloat = 12
    public static let caretVerticalGap: CGFloat = 10
    public static let windowBottomInset: CGFloat = 24

    /// Converts a Quartz top-left rect (origin at primary screen's top-left, +Y downward)
    /// into AppKit screen coordinates (origin at primary screen's bottom-left, +Y upward).
    public static func quartzToAppKit(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        let appKitY = primaryScreenHeight - rect.origin.y - rect.size.height
        return CGRect(x: rect.origin.x, y: appKitY, width: rect.size.width, height: rect.size.height)
    }

    public static func panelOrigin(
        panelSize: CGSize,
        caretQuartz: CGRect?,
        windowQuartz: CGRect?,
        screens: [ScreenBounds],
        primaryScreenHeight: CGFloat
    ) -> CGPoint {
        let defaultScreen = screens.first ?? ScreenBounds(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
        )

        if let caretQuartz {
            let caret = quartzToAppKit(rect: caretQuartz, primaryScreenHeight: primaryScreenHeight)
            let screen = screenContaining(point: CGPoint(x: caret.midX, y: caret.midY), in: screens) ?? defaultScreen

            let preferredX = caret.midX - panelSize.width / 2
            let aboveY = caret.maxY + caretVerticalGap
            let belowY = caret.minY - panelSize.height - caretVerticalGap

            // Prefer above the caret; flip below if placing above clips the visible top edge.
            let chosenY: CGFloat
            if aboveY + panelSize.height + screenMargin <= screen.visibleFrame.maxY {
                chosenY = aboveY
            } else if belowY >= screen.visibleFrame.minY + screenMargin {
                chosenY = belowY
            } else {
                chosenY = aboveY
            }

            return clamp(origin: CGPoint(x: preferredX, y: chosenY), size: panelSize, to: screen.visibleFrame)
        }

        if let windowQuartz {
            let window = quartzToAppKit(rect: windowQuartz, primaryScreenHeight: primaryScreenHeight)
            let screen = screenContaining(point: CGPoint(x: window.midX, y: window.midY), in: screens) ?? defaultScreen

            let x = window.midX - panelSize.width / 2
            let y = window.minY + windowBottomInset
            return clamp(origin: CGPoint(x: x, y: y), size: panelSize, to: screen.visibleFrame)
        }

        // Ultimate fallback: bottom-center of primary screen.
        let x = defaultScreen.visibleFrame.midX - panelSize.width / 2
        let y = defaultScreen.visibleFrame.minY + 48
        return clamp(origin: CGPoint(x: x, y: y), size: panelSize, to: defaultScreen.visibleFrame)
    }

    public static func clamp(origin: CGPoint, size: CGSize, to visibleFrame: CGRect) -> CGPoint {
        let minX = visibleFrame.minX + screenMargin
        let maxX = max(minX, visibleFrame.maxX - size.width - screenMargin)
        let minY = visibleFrame.minY + screenMargin
        let maxY = max(minY, visibleFrame.maxY - size.height - screenMargin)

        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    private static func screenContaining(point: CGPoint, in screens: [ScreenBounds]) -> ScreenBounds? {
        screens.first { $0.frame.contains(point) }
    }
}
