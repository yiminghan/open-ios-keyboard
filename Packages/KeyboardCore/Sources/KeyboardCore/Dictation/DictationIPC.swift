import Foundation

public enum DictationPhase: String, Codable, Equatable, Sendable {
    case idle
    case listening
    case transcribing
    case cleaningUp
    case ready
    case error
}

/// What the spoken words are for. The two must never be confused: an action's words are not text for the host app.
public enum DictationPurpose: String, Codable, Equatable, Sendable {
    case dictation
    case action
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
    /// Optional so state saved by an earlier version still decodes.
    private var storedPurpose: DictationPurpose?

    public var purpose: DictationPurpose {
        get { storedPurpose ?? .dictation }
        set { storedPurpose = newValue }
    }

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
        isHostAppActive: Bool = false,
        purpose: DictationPurpose = .dictation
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
        storedPurpose = purpose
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
    private var storedPurpose: DictationPurpose?

    public var purpose: DictationPurpose { storedPurpose ?? .dictation }

    public init(
        id: String = UUID().uuidString,
        action: DictationCommandAction,
        keyboardLanguageID: String? = nil,
        purpose: DictationPurpose = .dictation,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        storedPurpose = purpose
        self.id = id
        self.action = action
        self.keyboardLanguageID = keyboardLanguageID
        self.timestamp = timestamp
    }
}

public enum DictationDeepLink {
    public static let scheme = "openkeyboard"
    public static let host = "dictate"

    public static func url(languageID: String?, purpose: DictationPurpose = .dictation) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        var items: [URLQueryItem] = []
        if let languageID, !languageID.isEmpty {
            items.append(URLQueryItem(name: "lang", value: languageID))
        }
        if purpose != .dictation {
            items.append(URLQueryItem(name: "for", value: purpose.rawValue))
        }
        if !items.isEmpty { components.queryItems = items }
        return components.url
    }

    public static func parse(_ url: URL) -> (isDictation: Bool, languageID: String?, purpose: DictationPurpose) {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == host else {
            return (false, nil, .dictation)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let lang = components?.queryItems?.first(where: { $0.name == "lang" })?.value
        let purpose = components?.queryItems?.first(where: { $0.name == "for" })?.value
            .flatMap(DictationPurpose.init(rawValue:)) ?? .dictation
        return (true, lang, purpose)
    }
}

public enum DictationIPC {
    public static let stateDidChangeNotificationName = "org.openkeyboard.OpenKeyboard.dictationStateDidChange"
    public static let commandNotificationName = "org.openkeyboard.OpenKeyboard.dictationCommand"

    private static let stateKey = "dictation.ipc.state"
    private static let commandKey = "dictation.ipc.command"
    private static let lastConsumedTranscriptIDKey = "dictation.ipc.lastConsumedTranscriptID"
    private static let abandonedSessionIDKey = "dictation.ipc.abandonedSessionID"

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
        purpose: DictationPurpose = .dictation,
        to defaults: UserDefaults?
    ) {
        guard let defaults else { return }
        let command = DictationIPCCommand(action: action, keyboardLanguageID: keyboardLanguageID, purpose: purpose)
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

    /// A cancelled recording whose words must not come back. Saved, because iOS rebuilds the keyboard each time
    /// it is shown and the words can arrive in between.
    public static func abandonedSessionID(from defaults: UserDefaults?) -> String? {
        defaults?.string(forKey: abandonedSessionIDKey)
    }

    public static func setAbandonedSessionID(_ sessionID: String?, in defaults: UserDefaults?) {
        defaults?.set(sessionID, forKey: abandonedSessionIDKey)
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
