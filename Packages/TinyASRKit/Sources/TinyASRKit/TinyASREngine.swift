import Foundation

public struct InstalledPackDescriptor: Equatable, Sendable {
    public let id: String
    public let path: URL
    public let languages: [String]

    public init(id: String, path: URL, languages: [String]) {
        self.id = id
        self.path = path
        self.languages = languages
    }
}

public struct StreamingUpdate: Equatable, Sendable {
    public let previewText: String
    public let activeLanguage: String
    public let didSwitchLanguage: Bool

    public init(previewText: String, activeLanguage: String, didSwitchLanguage: Bool) {
        self.previewText = previewText
        self.activeLanguage = activeLanguage
        self.didSwitchLanguage = didSwitchLanguage
    }
}

public struct FinalTranscriptionResult: Equatable, Sendable {
    public let text: String
    public let language: String

    public init(text: String, language: String) {
        self.text = text
        self.language = language
    }
}

/// Serialized actor owning all TinyASR C handles, 2-pack LRU cache, `tinylid`, and active session state.
public actor TinyASREngine {
    public struct Configuration: Sendable {
        public let vadPath: URL
        public let lidPath: URL
        public let paraPath: URL
        public let lruCapacity: Int
        public let lidSpeechTriggerSeconds: Double
        public let lidSwitchConfidenceThreshold: Float

        public init(
            vadPath: URL,
            lidPath: URL,
            paraPath: URL,
            lruCapacity: Int = 2,
            lidSpeechTriggerSeconds: Double = 1.5,
            lidSwitchConfidenceThreshold: Float = 0.65
        ) {
            self.vadPath = vadPath
            self.lidPath = lidPath
            self.paraPath = paraPath
            self.lruCapacity = lruCapacity
            self.lidSpeechTriggerSeconds = lidSpeechTriggerSeconds
            self.lidSwitchConfidenceThreshold = lidSwitchConfidenceThreshold
        }
    }

    private let config: Configuration
    private var installedPacks: [InstalledPackDescriptor] = []
    private var packCache: PackLRUCache<String, TinyASRModelPack>
    private var lidDetector: TinyLIDDetector?

    // Active utterance state
    private var activeSession: TinyASRStreamingSession?
    private var activeLanguage: String = "en"
    private var activePackID: String?
    private var autoDetectEnabled: Bool = true
    private var autoDetectCandidates: [String] = []
    private var lidResolvedForUtterance: Bool = false
    private var utteranceSamples: [Float] = []
    private var assembler = TinyASRTranscriptAssembler()
    private var samplesSinceLastLIDCheck: Int = 0

    public init(config: Configuration) {
        self.config = config
        self.packCache = PackLRUCache(capacity: config.lruCapacity)
    }

    public func updateInstalledPacks(_ packs: [InstalledPackDescriptor]) {
        self.installedPacks = packs
        let validIDs = Set(packs.map(\.id))
        for key in packCache.keysInRecencyOrder where !validIDs.contains(key) {
            _ = packCache.removeValue(forKey: key)
        }
    }

    /// Pre-loads `tinylid` and warms up the initial pack(s) in the 2-pack LRU cache.
    public func warmUp(preferredLanguages: [String]) throws {
        if lidDetector == nil {
            lidDetector = try TinyLIDDetector(modelPath: config.lidPath, vadPath: config.vadPath)
        }
        for lang in preferredLanguages.prefix(config.lruCapacity) {
            if let packDesc = findPack(for: lang) {
                _ = try loadOrFetchPack(packDesc)
            }
        }
    }

    /// Starts a new live dictation session.
    /// - Parameters:
    ///   - initialLanguage: Exact TinyASR code (e.g. `"en"`, `"zh-Hans"`, `"zh-Hant"`).
    ///   - autoDetect: When `true`, runs `tinylid` restricted to `candidateLanguages` after ~1.5 s of VAD speech.
    ///   - candidateLanguages: Candidate TinyASR codes mapped to currently installed packs.
    public func startSession(
        initialLanguage: String,
        autoDetect: Bool,
        candidateLanguages: [String]
    ) throws -> String {
        cancelSession()

        if lidDetector == nil {
            lidDetector = try TinyLIDDetector(modelPath: config.lidPath, vadPath: config.vadPath)
        }

        let resolvedInitial: String
        let packDesc: InstalledPackDescriptor
        if let found = findPack(for: initialLanguage) {
            resolvedInitial = initialLanguage
            packDesc = found
        } else if let fallbackPack = installedPacks.first, let fallbackLang = fallbackPack.languages.first {
            resolvedInitial = fallbackLang
            packDesc = fallbackPack
        } else {
            throw TinyASRError.packNotInstalled(language: initialLanguage)
        }

        let model = try loadOrFetchPack(packDesc)
        let session = try model.makeSession(language: resolvedInitial, beam: 4, lowCPU: false)

        self.activeSession = session
        self.activeLanguage = session.resolvedLanguage
        self.activePackID = packDesc.id
        self.autoDetectEnabled = autoDetect && candidateLanguages.count > 1
        self.autoDetectCandidates = candidateLanguages
        self.lidResolvedForUtterance = !self.autoDetectEnabled
        self.utteranceSamples.removeAll(keepingCapacity: true)
        self.utteranceSamples.reserveCapacity(16_000 * 30)
        self.assembler.reset()
        self.samplesSinceLastLIDCheck = 0

        return session.resolvedLanguage
    }

    /// Pushes 16 kHz mono Float32 PCM frames into the active streaming session.
    public func pushAudio(_ samples: [Float]) throws -> StreamingUpdate? {
        guard !samples.isEmpty, let session = activeSession else { return nil }

        utteranceSamples.append(contentsOf: samples)
        samplesSinceLastLIDCheck += samples.count

        var didSwitch = false
        // Check tinylid once we have enough new audio (~0.5 s cadence) and haven't locked language yet.
        if autoDetectEnabled && !lidResolvedForUtterance,
           samplesSinceLastLIDCheck >= 8_000,
           utteranceSamples.count >= Int(16_000 * config.lidSpeechTriggerSeconds),
           let lid = lidDetector
        {
            samplesSinceLastLIDCheck = 0
            let speechSamples = lid.speechSampleCount(in: utteranceSamples)
            if Double(speechSamples) / 16_000.0 >= config.lidSpeechTriggerSeconds {
                if let detected = lid.detect(samples: utteranceSamples, candidates: autoDetectCandidates),
                   detected.probability >= config.lidSwitchConfidenceThreshold
                {
                    lidResolvedForUtterance = true
                    if !detected.language.caseInsensitiveEqual(to: activeLanguage),
                       let targetPack = findPack(for: detected.language)
                    {
                        try switchActiveSession(to: detected.language, packDescriptor: targetPack)
                        didSwitch = true
                    }
                }
            }
        }

        if !didSwitch {
            let events = try session.push(samples: samples)
            assembler.apply(events)
        }

        return StreamingUpdate(
            previewText: assembler.renderedText,
            activeLanguage: activeLanguage,
            didSwitchLanguage: didSwitch
        )
    }

    /// Finishes recording and runs a full-context second pass (`beam = 4`) + `tinypar`.
    public func finishSession() throws -> FinalTranscriptionResult {
        defer { cancelSession() }

        guard let session = activeSession else {
            return FinalTranscriptionResult(text: "", language: activeLanguage)
        }

        // If Auto-detect never reached 1.5 s of speech during live streaming (short utterance),
        // run a final tinylid check over the full captured audio before second pass.
        var finalLang = activeLanguage
        if autoDetectEnabled && !lidResolvedForUtterance,
           let lid = lidDetector,
           !utteranceSamples.isEmpty
        {
            let speechSamples = lid.speechSampleCount(in: utteranceSamples)
            if Double(speechSamples) / 16_000.0 >= 0.4,
               let detected = lid.detect(samples: utteranceSamples, candidates: autoDetectCandidates),
               detected.probability >= 0.55,
               findPack(for: detected.language) != nil
            {
                finalLang = detected.language
            }
        }

        // Flush live session (also serves as fallback if buffer is tiny).
        if finalLang.caseInsensitiveEqual(to: activeLanguage) {
            let tailEvents = try session.finish()
            assembler.apply(tailEvents)
        }
        // Release streaming session handle before running full-context second pass.
        activeSession = nil

        guard !utteranceSamples.isEmpty, let packDesc = findPack(for: finalLang) else {
            return FinalTranscriptionResult(text: assembler.renderedText, language: finalLang)
        }

        // Run full-context beam-search second pass (with tinypar attached on the pack).
        let model = try loadOrFetchPack(packDesc)
        let secondPassWords = try model.transcribeFullContext(
            samples: utteranceSamples,
            language: finalLang,
            beam: 4
        )
        let finalText = TinyASRTranscriptAssembler.joinWords(secondPassWords)
        if finalText.isEmpty {
            return FinalTranscriptionResult(text: assembler.renderedText, language: finalLang)
        }
        return FinalTranscriptionResult(text: finalText, language: finalLang)
    }

    public func cancelSession() {
        activeSession = nil
        activePackID = nil
        utteranceSamples.removeAll(keepingCapacity: false)
        assembler.reset()
        lidResolvedForUtterance = false
        samplesSinceLastLIDCheck = 0
    }

    // MARK: - Private Helpers

    private func switchActiveSession(
        to language: String,
        packDescriptor: InstalledPackDescriptor
    ) throws {
        // Release old session before potentially evicting its pack from LRU.
        activeSession = nil
        let model = try loadOrFetchPack(packDescriptor)
        let newSession = try model.makeSession(language: language, beam: 4, lowCPU: false)

        assembler.reset()
        // Replay buffered audio in 1-second slices to rebuild streaming preview.
        let chunkSize = 16_000
        var offset = 0
        while offset < utteranceSamples.count {
            let end = min(offset + chunkSize, utteranceSamples.count)
            let slice = Array(utteranceSamples[offset..<end])
            let events = try newSession.push(samples: slice)
            assembler.apply(events)
            offset = end
        }

        self.activeSession = newSession
        self.activeLanguage = newSession.resolvedLanguage
        self.activePackID = packDescriptor.id
    }

    private func loadOrFetchPack(_ descriptor: InstalledPackDescriptor) throws -> TinyASRModelPack {
        if let cached = packCache.get(descriptor.id) {
            return cached
        }
        let loaded = try TinyASRModelPack(
            asrPath: descriptor.path,
            vadPath: config.vadPath,
            paraPath: config.paraPath
        )
        _ = packCache.insert(loaded, forKey: descriptor.id)
        return loaded
    }

    private func findPack(for language: String) -> InstalledPackDescriptor? {
        // Exact match first
        if let exact = installedPacks.first(where: { pack in
            pack.languages.contains { $0.caseInsensitiveEqual(to: language) }
        }) {
            return exact
        }
        // Base subtag fallback (e.g. "zh" -> pack containing "zh-Hans")
        let base = language.split(separator: "-").first.map(String.init) ?? language
        return installedPacks.first(where: { pack in
            pack.languages.contains { lang in
                let langBase = lang.split(separator: "-").first.map(String.init) ?? lang
                return langBase.caseInsensitiveEqual(to: base)
            }
        })
    }
}

private extension String {
    func caseInsensitiveEqual(to other: String) -> Bool {
        self.compare(other, options: .caseInsensitive) == .orderedSame
    }
}
