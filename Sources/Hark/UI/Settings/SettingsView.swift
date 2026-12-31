import AppKit
import SwiftUI

public struct SettingsView: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var inputDevices: [AudioInputDevice] = []
    @State private var modelSearchText: String = ""

    public init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            languageTab
                .tabItem {
                    Label("Language", systemImage: "globe")
                }

            modelsTab
                .tabItem {
                    Label("Models", systemImage: "arrow.down.circle")
                }
        }
        .frame(width: 520, height: 400)
        .onAppear {
            NSApplication.shared.activate()
            inputDevices = AudioDeviceManager.availableInputDevices()
            coordinator.modelManager.refreshInstalledStates()
        }
    }

    // MARK: - General

    private var generalTab: some View {
        Form {
            Section("Dictation Hotkey") {
                HotkeyRecorderView(coordinator: coordinator)
                Text("Hold (> 0.25 s) for push-to-talk; double-tap for hands-free toggle; press Esc to cancel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Microphone") {
                HStack {
                    Picker("Input Device", selection: Binding(
                        get: { coordinator.settings.selectedMicUID ?? "" },
                        set: { coordinator.settings.selectedMicUID = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("System Default").tag("")
                        ForEach(inputDevices) { device in
                            Text(device.name).tag(device.uid)
                        }
                    }

                    Button {
                        inputDevices = AudioDeviceManager.availableInputDevices()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh audio input devices")
                }
            }

            Section("Permissions") {
                HStack {
                    Label(
                        coordinator.microphoneAuthorized ? "Microphone Granted" : "Microphone Required",
                        systemImage: coordinator.microphoneAuthorized ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                    )
                    .foregroundStyle(coordinator.microphoneAuthorized ? .green : .orange)
                    Spacer()
                    if !coordinator.microphoneAuthorized {
                        Button("Request") {
                            Task { _ = await coordinator.requestMicrophonePermission() }
                        }
                    }
                }

                HStack {
                    Label(
                        coordinator.accessibilityGranted ? "Accessibility Granted" : "Accessibility Required for Global Hotkey & Paste",
                        systemImage: coordinator.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                    )
                    .foregroundStyle(coordinator.accessibilityGranted ? .green : .orange)
                    Spacer()
                    if !coordinator.accessibilityGranted {
                        Button("Grant…") {
                            _ = AccessibilityHelper.isAccessibilityTrusted(prompt: true)
                            coordinator.refreshPermissions()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - Language

    private var languageTab: some View {
        let installedLanguages = coordinator.modelManager.installedLanguages(
            chineseScript: coordinator.settings.chineseScript
        )

        return Form {
            Section("Recognition Language") {
                Picker("Language Mode", selection: Binding(
                    get: { coordinator.settings.languageSelection },
                    set: { coordinator.settings.languageSelection = $0 }
                )) {
                    Text("Auto (tinylid)").tag(LanguageSelection.auto)
                    Divider()
                    ForEach(installedLanguages, id: \.self) { code in
                        Text(LanguageNames.displayName(for: code)).tag(LanguageSelection.fixed(code))
                    }
                }

                Text("In Auto mode, hark starts streaming immediately on your last-used language while tinylid classifies the first ~1.5 s of speech across installed packs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Chinese Script") {
                Picker("Output Script", selection: Binding(
                    get: { coordinator.settings.chineseScript },
                    set: { coordinator.settings.chineseScript = $0 }
                )) {
                    ForEach(ChineseScriptPreference.allCases) { script in
                        Text(script.displayName).tag(script)
                    }
                }
                .pickerStyle(.radioGroup)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - Models

    private var filteredPacks: [ModelPackEntry] {
        let packs = coordinator.modelManager.manifest.packs
        let query = modelSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return packs }
        return packs.filter { pack in
            pack.displayName.localizedCaseInsensitiveContains(query)
                || pack.id.localizedCaseInsensitiveContains(query)
                || pack.languages.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var modelsTab: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter language packs…", text: $modelSearchText)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding([.horizontal, .top], 12)

            List(filteredPacks) { pack in
                modelRow(for: pack)
            }
        }
    }

    @ViewBuilder
    private func modelRow(for pack: ModelPackEntry) -> some View {
        let state = coordinator.modelManager.packStates[pack.id] ?? .notInstalled

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(pack.displayName)
                        .font(.system(size: 13, weight: .medium))
                    if pack.bundled {
                        Text("Bundled")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.secondary.opacity(0.18), in: Capsule())
                    }
                }
                Text("\(pack.languages.joined(separator: ", ")) · \(pack.formattedSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            switch state {
            case .installed(let bundled):
                if bundled {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button(role: .destructive) {
                        coordinator.modelManager.deleteDownloadedPack(pack) {
                            coordinator.syncInstalledModelsToEngine()
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove downloaded pack")
                }

            case .notInstalled:
                Button("Download") {
                    coordinator.modelManager.downloadPack(pack) {
                        coordinator.syncInstalledModelsToEngine()
                    }
                }
                .controlSize(.small)

            case .downloading(let progress):
                HStack(spacing: 6) {
                    ProgressView(value: progress)
                        .frame(width: 72)
                    Button {
                        coordinator.modelManager.cancelDownload(packID: pack.id)
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                }

            case .verifying:
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Verifying…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .failed(let message):
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(message)
                    Button("Retry") {
                        coordinator.modelManager.downloadPack(pack) {
                            coordinator.syncInstalledModelsToEngine()
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
