import Foundation

public enum DictationEngineKind: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case cloud
    case onDevice

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cloud: "Cloud"
        case .onDevice: "On-Device"
        }
    }

    public var isLocal: Bool {
        self == .onDevice
    }
}

public enum DictationLanguageMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case autoCodeSwitch
    case followKeyboard
    case english
    case chinese

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoCodeSwitch: "Auto (EN + 中文)"
        case .followKeyboard: "Follow Keyboard"
        case .english: "English"
        case .chinese: "中文"
        }
    }

    /// Resolves a language hint ("en", "zh", or nil for auto-detect) given the active keyboard language ID.
    public func resolvedLanguageHint(keyboardLanguageID: String?) -> String? {
        switch self {
        case .autoCodeSwitch:
            return nil
        case .english:
            return "en"
        case .chinese:
            return "zh"
        case .followKeyboard:
            guard let id = keyboardLanguageID?.lowercased() else { return nil }
            if id.hasPrefix("zh") { return "zh" }
            if id.hasPrefix("en") { return "en" }
            return nil
        }
    }

    /// Resolves a concrete BCP-47 locale identifier for engines that require an explicit locale.
    public func resolvedLocaleIdentifier(keyboardLanguageID: String?) -> String {
        switch resolvedLanguageHint(keyboardLanguageID: keyboardLanguageID) {
        case "zh":
            return "zh-CN"
        case "en":
            return "en-US"
        default:
            if let id = keyboardLanguageID?.lowercased(), id.hasPrefix("zh") {
                return "zh-CN"
            }
            return "en-US"
        }
    }
}

public enum DictationCleanupStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case natural
    case concise
    case casual
    case professional

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .natural: "Natural"
        case .concise: "Concise"
        case .casual: "Casual"
        case .professional: "Professional"
        }
    }
}

public struct DictationSettings: Equatable, Sendable {
    public enum Key {
        public static let isEnabled = "dictation.isEnabled"
        public static let engine = "dictation.engine"
        public static let languageMode = "dictation.languageMode"
        public static let smartCleanup = "dictation.smartCleanup"
        public static let cleanupStyle = "dictation.cleanupStyle"
    }

    // Internal defaults (not exposed as user-facing model pickers).
    // TODO: Re-add DashScope (Qwen3-ASR Flash) / alternative cloud providers when needed.
    public static let openAIBaseURL = "https://api.openai.com/v1"
    public static let openAITranscriptionModel = "gpt-4o-mini-transcribe"
    public static let openAICleanupModel = "gpt-4o-mini"

    public var isEnabled: Bool
    public var engine: DictationEngineKind
    public var languageMode: DictationLanguageMode
    public var smartCleanup: Bool
    public var cleanupStyle: DictationCleanupStyle

    public init(
        isEnabled: Bool = true,
        engine: DictationEngineKind = .cloud,
        languageMode: DictationLanguageMode = .autoCodeSwitch,
        smartCleanup: Bool = true,
        cleanupStyle: DictationCleanupStyle = .natural
    ) {
        self.isEnabled = isEnabled
        self.engine = engine
        self.languageMode = languageMode
        self.smartCleanup = smartCleanup
        self.cleanupStyle = cleanupStyle
    }

    public static func load(from defaults: UserDefaults?) -> DictationSettings {
        guard let defaults else { return DictationSettings() }
        let isEnabled = (defaults.object(forKey: Key.isEnabled) as? Bool) ?? true

        let rawEngine = defaults.string(forKey: Key.engine)
        let engine: DictationEngineKind = switch rawEngine {
        case "onDevice", "appleSpeech": .onDevice
        case "cloud", "cloudOpenAI", "localQwen3ASR", "cloudQwen3ASR": .cloud
        default: .cloud
        }

        let languageMode = defaults.string(forKey: Key.languageMode)
            .flatMap(DictationLanguageMode.init(rawValue:)) ?? .autoCodeSwitch

        let smartCleanup: Bool
        if let stored = defaults.object(forKey: Key.smartCleanup) as? Bool {
            smartCleanup = stored
        } else if let legacyMode = defaults.string(forKey: "dictation.cleanupMode") {
            smartCleanup = legacyMode != "off"
        } else {
            smartCleanup = true
        }

        let cleanupStyle = defaults.string(forKey: Key.cleanupStyle)
            .flatMap(DictationCleanupStyle.init(rawValue:)) ?? .natural

        return DictationSettings(
            isEnabled: isEnabled,
            engine: engine,
            languageMode: languageMode,
            smartCleanup: smartCleanup,
            cleanupStyle: cleanupStyle
        )
    }

    public func save(to defaults: UserDefaults?) {
        defaults?.set(isEnabled, forKey: Key.isEnabled)
        defaults?.set(engine.rawValue, forKey: Key.engine)
        defaults?.set(languageMode.rawValue, forKey: Key.languageMode)
        defaults?.set(smartCleanup, forKey: Key.smartCleanup)
        defaults?.set(cleanupStyle.rawValue, forKey: Key.cleanupStyle)
    }
}
