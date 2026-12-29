import Foundation

public enum DictationPhase: String, Codable, Equatable, Sendable {
    case idle
    case listening
    case transcribing
    case cleaningUp
    case ready
    case error
}

public struct DictationIPCState: Codable, Equatable, Sendable {
    public var phase: DictationPhase
    public var sessionID: String
    public var partialTranscript: String
    public var rawTranscript: String
    public var finalTranscript: String
    public var transcriptID: String
    public var audioLevel: Float
    public var engineLabel: String
    public var cleanupLabel: String
    public var errorMessage: String?
    public var asrDurationMs: Int?
    public var cleanupDurationMs: Int?
    public var updatedAt: TimeInterval
    /// Epoch timestamp until which the host app keeps its background audio session warm
    /// so the keyboard can start dictation in-place without an app switch.
    public var sessionWarmUntil: TimeInterval
    /// True while the containing app is currently in the foreground (e.g. testing inside OpenKeyboard).
    public var isHostAppActive: Bool

    public init(
        phase: DictationPhase = .idle,
        sessionID: String = "",
        partialTranscript: String = "",
        rawTranscript: String = "",
        finalTranscript: String = "",
        transcriptID: String = "",
        audioLevel: Float = 0,
        engineLabel: String = "",
        cleanupLabel: String = "",
        errorMessage: String? = nil,
        asrDurationMs: Int? = nil,
        cleanupDurationMs: Int? = nil,
        updatedAt: TimeInterval = 0,
        sessionWarmUntil: TimeInterval = 0,
        isHostAppActive: Bool = false
    ) {
        self.phase = phase
        self.sessionID = sessionID
        self.partialTranscript = partialTranscript
        self.rawTranscript = rawTranscript
        self.finalTranscript = finalTranscript
        self.transcriptID = transcriptID
        self.audioLevel = audioLevel
        self.engineLabel = engineLabel
        self.cleanupLabel = cleanupLabel
        self.errorMessage = errorMessage
        self.asrDurationMs = asrDurationMs
        self.cleanupDurationMs = cleanupDurationMs
        self.updatedAt = updatedAt
        self.sessionWarmUntil = sessionWarmUntil
        self.isHostAppActive = isHostAppActive
    }

    public func isBackgroundSessionWarm(at now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        sessionWarmUntil > now + 2
    }

    public func isReadyForInPlaceDictation(at now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        isHostAppActive || isBackgroundSessionWarm(at: now)
    }

    public var isBusy: Bool {
        phase == .listening || phase == .transcribing || phase == .cleaningUp
    }

    /// While listening the host app republishes several times a second with the audio level.
    private static let listeningTimeout: TimeInterval = 10
    /// Transcription and cleanup publish only on phase changes, so allow for slow network calls.
    private static let processingTimeout: TimeInterval = 120

    /// The host app can be killed or suspended mid-dictation, leaving its last busy state persisted
    /// forever. Once updates stop, treat the session as over so the next mic tap relaunches the app.
    public func expiringAbandonedSession(at now: TimeInterval = Date().timeIntervalSince1970) -> DictationIPCState {
        guard isBusy else { return self }
        let timeout = phase == .listening ? Self.listeningTimeout : Self.processingTimeout
        guard now - updatedAt >= timeout else { return self }
        var expired = self
        expired.phase = .idle
        expired.partialTranscript = ""
        expired.audioLevel = 0
        expired.sessionWarmUntil = 0
        expired.isHostAppActive = false
        return expired
    }
}

public enum DictationCommandAction: String, Codable, Equatable, Sendable {
    case start
    case stop
    case cancel
}

public struct DictationIPCCommand: Codable, Equatable, Sendable {
    public var id: String
    public var action: DictationCommandAction
    public var keyboardLanguageID: String?
    public var timestamp: TimeInterval

    public init(
        id: String = UUID().uuidString,
        action: DictationCommandAction,
        keyboardLanguageID: String? = nil,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.action = action
        self.keyboardLanguageID = keyboardLanguageID
        self.timestamp = timestamp
    }
}

public enum DictationDeepLink {
    public static let scheme = "openkeyboard"
    public static let host = "dictate"

    public static func url(languageID: String?) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        if let languageID, !languageID.isEmpty {
            components.queryItems = [URLQueryItem(name: "lang", value: languageID)]
        }
        return components.url
    }

    public static func parse(_ url: URL) -> (isDictation: Bool, languageID: String?) {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == host else {
            return (false, nil)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let lang = components?.queryItems?.first(where: { $0.name == "lang" })?.value
        return (true, lang)
    }
}

public enum DictationIPC {
    public static let stateDidChangeNotificationName = "org.openkeyboard.OpenKeyboard.dictationStateDidChange"
    public static let commandNotificationName = "org.openkeyboard.OpenKeyboard.dictationCommand"

    private static let stateKey = "dictation.ipc.state"
    private static let commandKey = "dictation.ipc.command"
    private static let lastConsumedTranscriptIDKey = "dictation.ipc.lastConsumedTranscriptID"

    public static func loadState(from defaults: UserDefaults?) -> DictationIPCState {
        guard let data = defaults?.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(DictationIPCState.self, from: data) else {
            return DictationIPCState()
        }
        return state
    }

    public static func saveState(_ state: DictationIPCState, to defaults: UserDefaults?, notify: Bool = true) {
        guard let defaults, let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: stateKey)
        if notify {
            postDarwinNotification(stateDidChangeNotificationName)
        }
    }

    public static func loadCommand(from defaults: UserDefaults?) -> DictationIPCCommand? {
        guard let data = defaults?.data(forKey: commandKey) else { return nil }
        return try? JSONDecoder().decode(DictationIPCCommand.self, from: data)
    }

    public static func sendCommand(
        _ action: DictationCommandAction,
        keyboardLanguageID: String? = nil,
        to defaults: UserDefaults?
    ) {
        guard let defaults else { return }
        let command = DictationIPCCommand(action: action, keyboardLanguageID: keyboardLanguageID)
        guard let data = try? JSONEncoder().encode(command) else { return }
        defaults.set(data, forKey: commandKey)
        postDarwinNotification(commandNotificationName)
    }

    public static func lastConsumedTranscriptID(from defaults: UserDefaults?) -> String? {
        defaults?.string(forKey: lastConsumedTranscriptIDKey)
    }

    public static func markTranscriptConsumed(_ transcriptID: String, in defaults: UserDefaults?) {
        defaults?.set(transcriptID, forKey: lastConsumedTranscriptIDKey)
    }

    public static func postDarwinNotification(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }
}
