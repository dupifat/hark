import Foundation

public enum TinyASRError: Error, LocalizedError, Sendable {
    case modelLoadFailed(String)
    case paragraphModelLoadFailed(String)
    case lidLoadFailed(String)
    case vadAttachmentFailed
    case sessionCreationFailed(String)
    case fileTranscriberCreationFailed(String)
    case packNotInstalled(language: String)
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let msg):
            return "Failed to load TinyASR model: \(msg)"
        case .paragraphModelLoadFailed(let msg):
            return "Failed to load tinypar model: \(msg)"
        case .lidLoadFailed(let msg):
            return "Failed to load tinylid model: \(msg)"
        case .vadAttachmentFailed:
            return "Failed to attach Silero VAD to tinylid."
        case .sessionCreationFailed(let msg):
            return "Failed to start TinyASR session: \(msg)"
        case .fileTranscriberCreationFailed(let msg):
            return "Failed to start TinyASR second-pass transcriber: \(msg)"
        case .packNotInstalled(let language):
            return "No installed TinyASR pack supports language '\(language)'."
        case .invalidJSON(let msg):
            return "TinyASR returned invalid JSON: \(msg)"
        }
    }
}

public struct TinyASRWord: Codable, Equatable, Sendable {
    public let text: String
    public let start: Float
    public let end: Float
    public let join: Bool

    enum CodingKeys: String, CodingKey {
        case text, start, end, join
    }

    public init(text: String, start: Float = 0, end: Float = 0, join: Bool = false) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decode(String.self, forKey: .text)
        self.start = try container.decodeIfPresent(Float.self, forKey: .start) ?? 0
        self.end = try container.decodeIfPresent(Float.self, forKey: .end) ?? 0
        self.join = try container.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }
}

public enum TinyASREvent: Equatable, Sendable {
    case commit([TinyASRWord])
    case replace([TinyASRWord])
    case partial(open: [TinyASRWord], tail: [TinyASRWord])
    case eou(at: Float, probability: Float)

    private struct RawEvent: Decodable {
        let type: String
        let words: [TinyASRWord]?
        let open: [TinyASRWord]?
        let tail: [TinyASRWord]?
        let at: Float?
        let p: Float?
    }

    public static func decodeArray(from json: String) throws -> [TinyASREvent] {
        guard let data = json.data(using: .utf8) else {
            throw TinyASRError.invalidJSON("Non-UTF8 event string")
        }
        let rawEvents: [RawEvent]
        do {
            rawEvents = try JSONDecoder().decode([RawEvent].self, from: data)
        } catch {
            throw TinyASRError.invalidJSON(error.localizedDescription)
        }

        return rawEvents.compactMap { raw in
            switch raw.type {
            case "commit":
                return .commit(raw.words ?? [])
            case "replace":
                return .replace(raw.words ?? [])
            case "partial":
                return .partial(open: raw.open ?? [], tail: raw.tail ?? [])
            case "eou":
                return .eou(at: raw.at ?? 0, probability: raw.p ?? 0)
            default:
                return nil
            }
        }
    }
}

public struct TinyLIDResult: Equatable, Sendable {
    public let language: String
    public let probability: Float

    public init(language: String, probability: Float) {
        self.language = language
        self.probability = probability
    }
}

/// Reduces streaming `TinyASREvent` updates into displayable text matching upstream TinyASR's
/// `join` and paragraph (`\n`, `\n\n`) rules.
public struct TinyASRTranscriptAssembler: Equatable, Sendable {
    public private(set) var committed: [TinyASRWord] = []
    public private(set) var openWords: [TinyASRWord] = []
    public private(set) var tailWords: [TinyASRWord] = []

    public init() {}

    public mutating func reset() {
        committed.removeAll(keepingCapacity: true)
        openWords.removeAll(keepingCapacity: true)
        tailWords.removeAll(keepingCapacity: true)
    }

    public mutating func apply(_ events: [TinyASREvent]) {
        for event in events {
            switch event {
            case .commit(let words):
                committed.append(contentsOf: words)
                openWords.removeAll(keepingCapacity: true)
                tailWords.removeAll(keepingCapacity: true)
            case .replace(let words):
                committed = words
                openWords.removeAll(keepingCapacity: true)
                tailWords.removeAll(keepingCapacity: true)
            case .partial(let open, let tail):
                openWords = open
                tailWords = tail
            case .eou:
                break
            }
        }
    }

    public var renderedText: String {
        Self.joinWords(committed + openWords + tailWords)
    }

    public var committedText: String {
        Self.joinWords(committed)
    }

    public static func joinWords(_ words: [TinyASRWord]) -> String {
        var result = ""
        result.reserveCapacity(words.count * 6)
        var hasContent = false
        for word in words {
            if word.text == "\n" || word.text == "\n\n" {
                result.append(word.text)
                continue
            }
            if hasContent && !word.join && !result.hasSuffix("\n") {
                result.append(" ")
            }
            result.append(word.text)
            hasContent = true
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
