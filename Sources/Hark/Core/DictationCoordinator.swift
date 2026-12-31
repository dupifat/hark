import AppKit
import AVFoundation
import Foundation
import Observation
import OSLog
import TinyASRKit

public enum DictationMode: Equatable, Sendable {
    case pushToTalk
    case handsFree
}

public enum DictationFeedback: Equatable, Sendable {
    case inserted
    case copied(reason: ClipboardFallbackReason)
}

public enum DictationState: Equatable, Sendable {
    case idle
    case recording(mode: DictationMode)
    case finalizing
    case feedback(DictationFeedback)
    case error(String)

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    public var isActiveOrBusy: Bool {
        switch self {
        case .recording, .finalizing: return true
        case .idle, .feedback, .error: return false
        }
    }
}

@MainActor
@Observable
public final class DictationCoordinator {
    private static let logger = Logger(subsystem: "dev.hark.app", category: "DictationCoordinator")

    /// Soft 5-minute recording cap (cleanly finalizes & inserts).
    public static let softRecordingCapSeconds: TimeInterval = 300

    /// Minimum interval between incremental live-typing flushes into the active app.
    private static let liveFlushMinInterval: TimeInterval = 0.08

    public private(set) var state: DictationState = .idle
    public private(set) var livePreviewText: String = ""
    public private(set) var activeLanguageCode: String = "zh-Hans"
    public private(set) var audioLevel: Float = 0
    public private(set) var recordingElapsed: TimeInterval = 0
    public private(set) var accessibilityGranted: Bool = false
    public private(set) var microphoneAuthorized: Bool = false

    /// Strictly ephemeral single-item memory for quick menu-bar "Copy Last" fallback. Zero disk persistence.
    public private(set) var lastTranscript: String?

    public let settings: AppSettings
    public let modelManager: ModelManager
    public let hotkeyMonitor: HotkeyMonitor

    private let audioCapture: AudioCaptureService
    private let insertionService: TextInsertionService
    private let liveInjector: LiveTextInjecting
    private var engine: TinyASREngine?

    // Live incremental insertion & revision state for the active utterance
    private var liveRevisionTracker = LiveTextRevisionTracker()
    private var canLiveInsert: Bool = false
    private var liveTargetPID: pid_t?
    private var lastLiveFlushUptime: TimeInterval = 0

    private var audioStreamContinuation: AsyncStream<[Float]>.Continuation?
    private var audioConsumerTask: Task<Void, Never>?
    private var recordingTimerTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var finalizingTask: Task<Void, Never>?

    public var onShowHUD: (@MainActor () -> Void)?
    public var onHideHUD: (@MainActor () -> Void)?

    public init(
        settings: AppSettings = AppSettings(),
        modelManager: ModelManager = ModelManager(),
        audioCapture: AudioCaptureService = AudioCaptureService(),
        insertionService: TextInsertionService = TextInsertionService(),
        liveInjector: LiveTextInjecting? = nil
    ) {
        self.settings = settings
        self.modelManager = modelManager
        self.audioCapture = audioCapture
        self.insertionService = insertionService
        self.liveInjector = liveInjector ?? LiveTextInjector(pasteFallback: { [weak insertionService] text in
            await insertionService?.pasteTextWithClipboardRestore(text)
        })
        self.hotkeyMonitor = HotkeyMonitor(binding: settings.hotkeyBinding)
        self.activeLanguageCode = settings.resolvedStartLanguage()

        wireHotkeyCallbacks()
        refreshPermissions()
    }

    public func bootstrap() async {
        refreshPermissions()
        if accessibilityGranted {
            _ = hotkeyMonitor.start()
        }

        guard let vadURL = modelManager.vadModelURL,
              let lidURL = modelManager.lidModelURL,
              let paraURL = modelManager.paraModelURL
        else {
            Self.logger.error("Bundled auxiliary models (silero_vad/tinylid/tinypar) not found.")
            return
        }

        let engine = TinyASREngine(
            config: .init(vadPath: vadURL, lidPath: lidURL, paraPath: paraURL)
        )
        self.engine = engine

        let descriptors = modelManager.installedPackDescriptors()
        await engine.updateInstalledPacks(descriptors)

        // Warm up the 2-pack LRU cache (preferred language + English/Chinese counterpart).
        let startLang = settings.resolvedStartLanguage()
        let secondLang = startLang.lowercased().hasPrefix("zh") ? "en" : settings.chineseScript.rawValue
        do {
            try await engine.warmUp(preferredLanguages: [startLang, secondLang])
        } catch {
            Self.logger.error("Engine warm-up failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func syncInstalledModelsToEngine() {
        guard let engine else { return }
        let descriptors = modelManager.installedPackDescriptors()
        Task {
            await engine.updateInstalledPacks(descriptors)
        }
    }

    public func refreshPermissions() {
        accessibilityGranted = AccessibilityHelper.isAccessibilityTrusted(prompt: false)
        microphoneAuthorized = (AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        if accessibilityGranted {
            _ = hotkeyMonitor.start()
        } else {
            hotkeyMonitor.stop()
        }
    }

    public func requestMicrophonePermission() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        microphoneAuthorized = granted
        return granted
    }

    public func updateHotkeyBinding(_ binding: HotkeyBinding) {
        settings.hotkeyBinding = binding
        hotkeyMonitor.updateBinding(binding)
    }

    public func copyLastTranscript() {
        guard let lastTranscript, !lastTranscript.isEmpty else { return }
        insertionService.copyDirectlyToClipboard(lastTranscript)
    }

    /// Manual toggle exposed from the menu bar (also acts as degraded trigger if Accessibility is denied).
    public func toggleManualDictation() {
        if state.isRecording {
            stopAndFinalize()
        } else if !state.isActiveOrBusy {
            startDictation(mode: .handsFree)
        }
    }

    public func startDictation(mode: DictationMode) {
        guard !state.isActiveOrBusy else { return }

        dismissTask?.cancel()
        dismissTask = nil

        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            showError("Microphone access required. Grant permission in Onboarding or System Settings.")
            hotkeyMonitor.resetExternalState()
            return
        }

        guard let engine else {
            showError("Speech models are not available.")
            hotkeyMonitor.resetExternalState()
            return
        }

        livePreviewText = ""
        audioLevel = 0
        recordingElapsed = 0

        // Determine if we can safely stream & revise live text directly in the focused app.
        let focus = AccessibilityHelper.focusedElementContext()
        canLiveInsert = focus.isAccessibilityTrusted && !focus.isSecureInput && focus.isLikelyEditable
        liveTargetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        liveRevisionTracker.reset()
        lastLiveFlushUptime = 0

        let startLang = settings.resolvedStartLanguage()
        let autoDetect = (settings.languageSelection == .auto)
        let candidates = modelManager.installedLanguages(chineseScript: settings.chineseScript)
        activeLanguageCode = startLang

        state = .recording(mode: mode)
        onShowHUD?()

        let (stream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .unbounded)
        self.audioStreamContinuation = continuation

        let selectedMicUID = settings.selectedMicUID
        do {
            try audioCapture.start(
                deviceUID: selectedMicUID,
                onSamples: { samples in
                    continuation.yield(samples)
                },
                onLevel: { [weak self] level in
                    Task { @MainActor [weak self] in
                        self?.audioLevel = level
                    }
                },
                onConfigurationChanged: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.state.isRecording else { return }
                        Self.logger.notice("Audio device configuration changed mid-recording; finalizing captured audio.")
                        self.stopAndFinalize()
                    }
                }
            )
        } catch {
            continuation.finish()
            self.audioStreamContinuation = nil
            hotkeyMonitor.resetExternalState()
            showError(error.localizedDescription)
            return
        }

        startRecordingClock()

        // Single ordered consumer task ensures strict FIFO audio delivery and serialized live edits.
        audioConsumerTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = try await engine.startSession(
                    initialLanguage: startLang,
                    autoDetect: autoDetect,
                    candidateLanguages: candidates
                )
                self.activeLanguageCode = resolved

                for await samples in stream {
                    if Task.isCancelled { break }
                    if let update = try await engine.pushAudio(samples) {
                        guard self.state.isRecording else { break }
                        self.livePreviewText = update.previewText
                        self.activeLanguageCode = update.activeLanguage
                        await self.applyLiveStreamingUpdate(update)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                Self.logger.error("Streaming recognition failed: \(error.localizedDescription, privacy: .public)")
                self.tearDownAudioOnly()
                self.hotkeyMonitor.resetExternalState()
                self.showError(error.localizedDescription)
            }
        }
    }

    public func stopAndFinalize() {
        guard state.isRecording else { return }

        state = .finalizing
        audioLevel = 0
        tearDownAudioOnly()

        let consumer = audioConsumerTask
        audioConsumerTask = nil

        finalizingTask = Task { [weak self] in
            guard let self else { return }
            // Drain any remaining queued audio chunks and live edits before running second pass.
            await consumer?.value
            guard !Task.isCancelled, self.state == .finalizing else { return }
            guard let engine = self.engine else {
                self.transitionToIdle()
                return
            }

            do {
                let result = try await engine.finishSession()
                guard !Task.isCancelled, self.state == .finalizing else { return }

                if self.settings.languageSelection == .auto && !result.language.isEmpty {
                    self.settings.lastDetectedLanguage = result.language
                }
                self.activeLanguageCode = result.language

                let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let stillSameTargetApp = self.canLiveInsert
                    && NSWorkspace.shared.frontmostApplication?.processIdentifier == self.liveTargetPID

                guard !trimmed.isEmpty else {
                    // Clean up any provisional noise characters if second pass determined silence.
                    if stillSameTargetApp && !self.liveRevisionTracker.emittedText.isEmpty {
                        let cleanup = self.liveRevisionTracker.computeDelta(for: "")
                        if !cleanup.isEmpty {
                            await self.liveInjector.apply(deleteCount: cleanup.deleteCount, insertText: "")
                        }
                    }
                    self.transitionToIdle()
                    return
                }

                self.lastTranscript = trimmed
                self.livePreviewText = trimmed

                if stillSameTargetApp {
                    // Polish any final punctuation/homophone/paragraph revisions incrementally in place.
                    let finalDelta = self.liveRevisionTracker.computeDelta(for: trimmed)
                    if !finalDelta.isEmpty {
                        await self.liveInjector.apply(
                            deleteCount: finalDelta.deleteCount,
                            insertText: finalDelta.insertText
                        )
                    }
                    self.state = .feedback(.inserted)
                    self.scheduleDismiss(after: .milliseconds(160))
                } else {
                    let outcome = await self.insertionService.insert(trimmed)
                    guard !Task.isCancelled else { return }

                    switch outcome {
                    case .pasted:
                        self.state = .feedback(.inserted)
                        self.scheduleDismiss(after: .milliseconds(160))
                    case .copiedFallback(let reason):
                        self.state = .feedback(.copied(reason: reason))
                        self.scheduleDismiss(after: .milliseconds(1300))
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                Self.logger.error("Finalizing failed: \(error.localizedDescription, privacy: .public)")
                self.showError(error.localizedDescription)
            }
        }
    }

    public func cancelDictation() {
        guard state.isActiveOrBusy else { return }

        dismissTask?.cancel()
        dismissTask = nil
        finalizingTask?.cancel()
        finalizingTask = nil
        audioConsumerTask?.cancel()
        audioConsumerTask = nil
        tearDownAudioOnly()
        hotkeyMonitor.resetExternalState()

        if let engine {
            Task { await engine.cancelSession() }
        }
        transitionToIdle()
    }

    // MARK: - Private Helpers

    private func applyLiveStreamingUpdate(_ update: StreamingUpdate) async {
        guard canLiveInsert else { return }

        // If the user switched focus to another application mid-recording, stop revising
        // the previous app so we never send Backspaces into the wrong window.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != liveTargetPID {
            canLiveInsert = false
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if !update.didSwitchLanguage && (now - lastLiveFlushUptime) < Self.liveFlushMinInterval {
            return
        }

        let target = LiveTextRevisionTracker.sanitizeLiveStreamingText(update.previewText)
        let delta = liveRevisionTracker.computeDelta(for: target)
        guard !delta.isEmpty else { return }

        lastLiveFlushUptime = now
        await liveInjector.apply(deleteCount: delta.deleteCount, insertText: delta.insertText)
    }

    private func wireHotkeyCallbacks() {
        hotkeyMonitor.onStartPushToTalk = { [weak self] in
            self?.startDictation(mode: .pushToTalk)
        }
        hotkeyMonitor.onStartHandsFree = { [weak self] in
            self?.startDictation(mode: .handsFree)
        }
        hotkeyMonitor.onStopDictation = { [weak self] in
            self?.stopAndFinalize()
        }
        hotkeyMonitor.onCancelDictation = { [weak self] in
            self?.cancelDictation()
        }
        hotkeyMonitor.onUserManualKeyPress = { [weak self] in
            // Protect any manual user edits during dictation from subsequent ASR backspaces.
            self?.liveRevisionTracker.lockCurrentText()
        }
    }

    private func tearDownAudioOnly() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        audioCapture.stop()
        audioStreamContinuation?.finish()
        audioStreamContinuation = nil
    }

    private func startRecordingClock() {
        recordingTimerTask?.cancel()
        let startUptime = ProcessInfo.processInfo.systemUptime
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.state.isRecording else { break }
                let elapsed = ProcessInfo.processInfo.systemUptime - startUptime
                self.recordingElapsed = elapsed
                if elapsed >= Self.softRecordingCapSeconds {
                    Self.logger.info("Soft 5-minute recording cap reached; cleanly finalizing.")
                    self.hotkeyMonitor.resetExternalState()
                    self.stopAndFinalize()
                    break
                }
            }
        }
    }

    private func showError(_ message: String) {
        state = .error(message)
        onShowHUD?()
        scheduleDismiss(after: .milliseconds(2500))
    }

    private func scheduleDismiss(after duration: Duration) {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            self.transitionToIdle()
        }
    }

    private func transitionToIdle() {
        state = .idle
        livePreviewText = ""
        audioLevel = 0
        recordingElapsed = 0
        canLiveInsert = false
        liveTargetPID = nil
        liveRevisionTracker.reset()
        onHideHUD?()
    }
}
