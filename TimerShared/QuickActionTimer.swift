import AlarmKit
import AppIntents

// Built into both the app, which starts timers and handles these buttons, and the extension that draws the countdown.
// The system pairs the two by type name.

struct QuickActionTimerMetadata: AlarmMetadata {
    var name: String
}

struct PauseTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var timerID: String

    init() {}
    init(id: UUID) { timerID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: timerID) { try AlarmManager.shared.pause(id: id) }
        return .result()
    }
}

struct ResumeTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var timerID: String

    init() {}
    init(id: UUID) { timerID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: timerID) { try AlarmManager.shared.resume(id: id) }
        return .result()
    }
}

struct CancelTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cancel Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var timerID: String

    init() {}
    init(id: UUID) { timerID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: timerID) { try AlarmManager.shared.cancel(id: id) }
        return .result()
    }
}
