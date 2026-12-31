import SwiftUI

public struct OnboardingView: View {
    @Bindable var coordinator: DictationCoordinator
    private let onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var scratchpadText: String = ""

    public init(coordinator: DictationCoordinator, onDone: (() -> Void)? = nil) {
        self.coordinator = coordinator
        self.onDone = onDone
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to hark")
                    .font(.title2.weight(.semibold))
                Text("100% on-device Chinese & English dictation. Grant permissions below to get started.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                permissionCard(
                    title: "1. Microphone Access",
                    subtitle: "Required to capture your voice locally. Audio never leaves your Mac.",
                    granted: coordinator.microphoneAuthorized,
                    buttonTitle: "Grant Microphone"
                ) {
                    Task { _ = await coordinator.requestMicrophonePermission() }
                }

                permissionCard(
                    title: "2. Accessibility Access",
                    subtitle: "Enables the global \(coordinator.settings.hotkeyBinding.displayName) hotkey, caret-anchored HUD, and direct pasting. If skipped, hark still works via the menu bar with clipboard copy.",
                    granted: coordinator.accessibilityGranted,
                    buttonTitle: "Open Accessibility Settings"
                ) {
                    _ = AccessibilityHelper.isAccessibilityTrusted(prompt: true)
                    coordinator.refreshPermissions()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("3. Try it out")
                    .font(.headline)
                Text("Click inside the box below, then hold \(coordinator.settings.hotkeyBinding.displayName) to speak (or double-tap for hands-free).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $scratchpadText)
                    .font(.body)
                    .frame(height: 84)
                    .padding(6)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }

            Spacer(minLength: 0)

            HStack {
                if !coordinator.accessibilityGranted {
                    Text("You can continue in menu-bar clipboard mode anytime.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") {
                    coordinator.settings.hasCompletedOnboarding = true
                    if let onDone {
                        onDone()
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 480, height: 470)
        .task {
            // Poll trust status every second while Onboarding is open so the UI updates automatically.
            while !Task.isCancelled {
                coordinator.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func permissionCard(
        title: String,
        subtitle: String,
        granted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title3)
                .foregroundStyle(granted ? .green : .secondary)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !granted {
                Button(buttonTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }
}
