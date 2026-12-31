import AppKit
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class FloatingHUDController {
    private let panel: NonActivatingHUDPanel
    private let hostingView: NSHostingView<FloatingHUDView>

    public init(coordinator: DictationCoordinator) {
        let rootView = FloatingHUDView(coordinator: coordinator)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = [.intrinsicContentSize]

        let panel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 96),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = hostingView

        self.panel = panel
        self.hostingView = hostingView
    }

    public func show() {
        let fitting = hostingView.fittingSize
        let size = CGSize(
            width: max(240, min(436, fitting.width)),
            height: max(56, min(140, fitting.height))
        )

        let screens = NSScreen.screens.map {
            ScreenBounds(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900

        let origin = HUDPositioner.panelOrigin(
            panelSize: size,
            caretQuartz: AccessibilityHelper.focusedCaretRectQuartz(),
            windowQuartz: AccessibilityHelper.focusedWindowRectQuartz(),
            screens: screens,
            primaryScreenHeight: primaryHeight
        )

        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel.orderOut(nil)
    }
}
