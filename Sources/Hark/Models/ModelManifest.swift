import Foundation
import TinyASRKit

public enum ChineseScriptPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .simplified: return "Simplified Chinese (简体中文)"
        case .traditional: return "Traditional Chinese (繁體中文)"
        }
    }
}

public enum LanguageSelection: Equatable, Hashable, Codable, Sendable {
    case auto
    case fixed(String)

    public var displayLabel: String {
        switch self {
        case .auto: return "Auto (tinylid)"
        case .fixed(let code): return LanguageNames.displayName(for: code)
        }
    }
}

public struct AuxModelEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let filename: String
    public let uncompressedFilename: String
    public let sha256: String
    public let compressedBytes: Int64
    public let bundled: Bool
}

public struct ModelPackEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let filename: String
    public let uncompressedFilename: String
    public let displayName: String
    public let languages: [String]
    public let sha256: String
    public let compressedBytes: Int64
    public let bundled: Bool

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: compressedBytes, countStyle: .file)
    }
}

public struct ModelManifest: Codable, Equatable, Sendable {
    public let version: Int
    public let baseURL: String
    public let auxModels: [AuxModelEntry]
    public let packs: [ModelPackEntry]

    public func auxModel(id: String) -> AuxModelEntry? {
        auxModels.first { $0.id == id }
    }

    public func pack(id: String) -> ModelPackEntry? {
        packs.first { $0.id == id }
    }

    /// Computes candidate TinyASR language codes for `tinylid_detect`, restricted to `installedPackIDs`
    /// and respecting the user's Simplified/Traditional Chinese preference (so `zh-Hans` and `zh-Hant`
    /// are never both passed simultaneously).
    public func autoDetectCandidates(
        installedPackIDs: Set<String>,
        chineseScript: ChineseScriptPreference
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for pack in packs where installedPackIDs.contains(pack.id) {
            if pack.id == "zh" {
                let code = chineseScript.rawValue
                if seen.insert(code).inserted {
                    result.append(code)
                }
                continue
            }
            for lang in pack.languages {
                if seen.insert(lang).inserted {
                    result.append(lang)
                }
            }
        }
        return result
    }

    /// Resolves a logical language code (e.g. `"zh"` or `"zh-Hans"`) using the user's Chinese script preference.
    public static func normalizeLanguageCode(
        _ code: String,
        chineseScript: ChineseScriptPreference
    ) -> String {
        let lower = code.lowercased()
        if lower == "zh" || lower == "zh-hans" || lower == "zh-hant" {
            return chineseScript.rawValue
        }
        return code
    }
}

public enum LanguageNames {
    private static let map: [String: String] = [
        "en": "English",
        "zh-Hans": "Chinese (简体中文)",
        "zh-Hant": "Chinese (繁體中文)",
        "zh": "Chinese (中文)",
        "ru": "Russian",
        "uk": "Ukrainian",
        "es": "Spanish",
        "it": "Italian",
        "pt": "Portuguese",
        "fr": "French",
        "de": "German",
        "ja": "Japanese",
        "ja-Hira": "Japanese (Hiragana)",
        "ja-Kana": "Japanese (Katakana)",
        "ko": "Korean",
        "yue": "Cantonese",
        "ar": "Arabic",
        "hi": "Hindi",
        "vi": "Vietnamese",
        "th": "Thai",
        "id": "Indonesian",
        "ms": "Malay",
        "tr": "Turkish",
        "pl": "Polish",
        "nl": "Dutch",
        "sv": "Swedish"
    ]

    public static func displayName(for code: String) -> String {
        if let exact = map[code] { return exact }
        if let localized = Locale.current.localizedString(forIdentifier: code) {
            return localized
        }
        return code
    }

    public static func shortBadge(for code: String) -> String {
        let lower = code.lowercased()
        if lower.hasPrefix("zh-hant") { return "繁" }
        if lower.hasPrefix("zh") { return "中" }
        if lower == "yue" { return "粵" }
        if lower.hasPrefix("ja") { return "日" }
        if lower == "ko" { return "한" }
        return String(code.prefix(2)).uppercased()
    }
}
