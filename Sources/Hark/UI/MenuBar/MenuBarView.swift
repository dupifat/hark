import AppKit
import SwiftUI

public struct MenuBarView: View {
    @Bindable var coordinator: DictationCoordinator
    private let onOpenOnboarding: () -> Void

    public init(coordinator: DictationCoordinator, onOpenOnboarding: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenOnboarding = onOpenOnboarding
    }

    public var body: some View {
        let installedLanguages = coordinator.modelManager.installedLanguages(
            chineseScript: coordinator.settings.chineseScript
        )

        Group {
            Button(coordinator.state.isRecording ? "Stop Dictation" : "Start Dictation") {
                coordinator.toggleManualDictation()
            }
            .disabled(coordinator.state == .finalizing)

            Button("Copy Last Transcript") {
                coordinator.copyLastTranscript()
            }
            .disabled(coordinator.lastTranscript == nil)

            Divider()

            Menu("Language: \(coordinator.settings.languageSelection.displayLabel)") {
                Button {
                    coordinator.settings.languageSelection = .auto
                } label: {
                    if coordinator.settings.languageSelection == .auto {
                        Label("Auto (tinylid)", systemImage: "checkmark")
                    } else {
                        Text("Auto (tinylid)")
                    }
                }

                Divider()

                ForEach(installedLanguages, id: \.self) { code in
                    Button {
                        coordinator.settings.languageSelection = .fixed(code)
                    } label: {
                        if coordinator.settings.languageSelection == .fixed(code) {
                            Label(LanguageNames.displayName(for: code), systemImage: "checkmark")
                        } else {
                            Text(LanguageNames.displayName(for: code))
                        }
                    }
                }
            }

            if !coordinator.microphoneAuthorized || !coordinator.accessibilityGranted {
                Button("Permissions Setup…") {
                    onOpenOnboarding()
                }
            }

            SettingsLink {
                Text("Settings…")
            }
            .keyboardShortcut(",", modifiers: .command)

            Divider()

            Button("Quit hark") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}
