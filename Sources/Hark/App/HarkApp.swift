import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?

    func show(coordinator: DictationCoordinator) {
        if let existing = window {
            NSApplication.shared.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = OnboardingView(coordinator: coordinator) { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.title = "Welcome to hark"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.center()
        self.window = win

        NSApplication.shared.activate()
        win.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator: DictationCoordinator
    let hudController: FloatingHUDController
    let onboardingController: OnboardingWindowController

    override init() {
        let coordinator = DictationCoordinator()
        let hudController = FloatingHUDController(coordinator: coordinator)
        coordinator.onShowHUD = { [weak hudController] in
            hudController?.show()
        }
        coordinator.onHideHUD = { [weak hudController] in
            hudController?.hide()
        }
        self.coordinator = coordinator
        self.hudController = hudController
        self.onboardingController = OnboardingWindowController()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Avoid launching UI, CGEventTap, or model warm-ups when hosted by XCTest on headless CI.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.coordinator.bootstrap()
            let needsPermissions = !self.coordinator.microphoneAuthorized || !self.coordinator.accessibilityGranted
            if !self.coordinator.settings.hasCompletedOnboarding || needsPermissions {
                self.onboardingController.show(coordinator: self.coordinator)
            }
        }
    }

    func showOnboarding() {
        onboardingController.show(coordinator: coordinator)
    }
}

@main
struct HarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("hark", systemImage: "waveform") {
            MenuBarView(
                coordinator: appDelegate.coordinator,
                onOpenOnboarding: { appDelegate.showOnboarding() }
            )
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(coordinator: appDelegate.coordinator)
        }
    }
}
