import Foundation
import Observation

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let hotkeyBinding = "hark.hotkeyBinding"
        static let selectedMicUID = "hark.selectedMicUID"
        static let languageSelection = "hark.languageSelection"
        static let chineseScript = "hark.chineseScript"
        static let lastDetectedLanguage = "hark.lastDetectedLanguage"
        static let hasCompletedOnboarding = "hark.hasCompletedOnboarding"
    }

    private let defaults: UserDefaults

    public var hotkeyBinding: HotkeyBinding {
        didSet { saveCodable(hotkeyBinding, forKey: Keys.hotkeyBinding) }
    }

    /// `nil` means follow macOS System Default input device.
    public var selectedMicUID: String? {
        didSet { defaults.set(selectedMicUID, forKey: Keys.selectedMicUID) }
    }

    public var languageSelection: LanguageSelection {
        didSet { saveCodable(languageSelection, forKey: Keys.languageSelection) }
    }

    public var chineseScript: ChineseScriptPreference {
        didSet { defaults.set(chineseScript.rawValue, forKey: Keys.chineseScript) }
    }

    public var lastDetectedLanguage: String {
        didSet { defaults.set(lastDetectedLanguage, forKey: Keys.lastDetectedLanguage) }
    }

    public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.hotkeyBinding = Self.loadCodable(HotkeyBinding.self, from: defaults, key: Keys.hotkeyBinding)
            ?? .defaultRightOption
        self.selectedMicUID = defaults.string(forKey: Keys.selectedMicUID)
        self.languageSelection = Self.loadCodable(LanguageSelection.self, from: defaults, key: Keys.languageSelection)
            ?? .auto
        if let rawScript = defaults.string(forKey: Keys.chineseScript),
           let parsed = ChineseScriptPreference(rawValue: rawScript)
        {
            self.chineseScript = parsed
        } else {
            self.chineseScript = .simplified
        }
        self.lastDetectedLanguage = defaults.string(forKey: Keys.lastDetectedLanguage) ?? "zh-Hans"
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
    }

    public func resolvedStartLanguage() -> String {
        switch languageSelection {
        case .auto:
            return ModelManifest.normalizeLanguageCode(lastDetectedLanguage, chineseScript: chineseScript)
        case .fixed(let code):
            return ModelManifest.normalizeLanguageCode(code, chineseScript: chineseScript)
        }
    }

    private func saveCodable<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(_ type: T.Type, from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
