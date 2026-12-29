import Foundation

public enum QuickActionKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case message
    case reminder
    case timer
    case t3Thread
    /// Any shortcut from the Shortcuts app, added by the user.
    case shortcut

    /// Always there, and only ever on or off.
    public static let builtIn: [QuickActionKind] = [.message, .reminder, .timer, .t3Thread]

    public var id: String { rawValue }

    public var defaultName: String {
        switch self {
        case .message: "Text Someone"
        case .reminder: "Reminder"
        case .timer: "Timer"
        case .t3Thread: "Start T3 Thread"
        case .shortcut: "Shortcut"
        }
    }

    public var symbolName: String {
        switch self {
        case .message: "message.fill"
        case .reminder: "checklist"
        case .timer: "timer"
        case .t3Thread: "chevron.left.forwardslash.chevron.right"
        case .shortcut: "square.2.layers.3d.fill"
        }
    }

    /// Tells the model when to pick the action.
    var whenToUse: String {
        switch self {
        case .message: "When I ask to text, message or tell a person something."
        case .reminder: "When I ask to be reminded, or name something I need to do."
        case .timer: "When I ask for a timer or a countdown."
        case .t3Thread: "When I have an idea or a task for one of my coding projects."
        case .shortcut: "When I ask for it by name."
        }
    }

    public var confirmTitle: String {
        switch self {
        case .message: "Open to Send"
        case .reminder: "Add Reminder"
        case .timer: "Start Timer"
        case .t3Thread: "Start Thread"
        case .shortcut: "Run Shortcut"
        }
    }

    /// In the order the confirm card shows them.
    public var fields: [QuickActionField] {
        switch self {
        case .message: [.person, .message]
        case .reminder: [.title, .due]
        case .timer: [.duration, .label]
        case .t3Thread: [.project, .idea]
        case .shortcut: [.input]
        }
    }

    public var requiredFields: Set<QuickActionField> {
        switch self {
        case .message: [.person]
        case .reminder: [.title]
        case .timer: [.duration]
        case .t3Thread: [.project, .idea]
        case .shortcut: []
        }
    }

    /// Receives the spoken words when nothing could sort them into details.
    public var primaryTextField: QuickActionField {
        switch self {
        case .message: .message
        case .reminder: .title
        case .timer: .label
        case .t3Thread: .idea
        case .shortcut: .input
        }
    }

    var functionName: String {
        switch self {
        case .message: "text_someone"
        case .reminder: "add_reminder"
        case .timer: "start_timer"
        case .t3Thread: "start_coding_thread"
        case .shortcut: "run_shortcut"
        }
    }
}

public enum QuickActionField: String, Codable, CaseIterable, Hashable, Sendable {
    case person
    case message
    case title
    case due
    case duration
    case label
    case project
    case idea
    case input

    public var displayName: String {
        switch self {
        case .person: "To"
        case .message: "Message"
        case .title: "Remind me"
        case .due: "When"
        case .duration: "Length"
        case .label: "Name"
        case .project: "Project"
        case .idea: "Idea"
        case .input: "Input"
        }
    }

    /// Tells the model what to copy from the command.
    var hint: String {
        switch self {
        case .person: "The person’s name, as I said it"
        case .message: "What to send, in my words"
        case .title: "What to remember, without the time"
        case .due: "The day and time, as I said it"
        case .duration: "How long it runs, as I said it"
        case .label: "What the timer is for"
        case .project: "The project I named"
        case .idea: "What the agent should do, in my words"
        case .input: "Text to hand to the shortcut, in my words. Leave it out when I only ask for the shortcut."
        }
    }
}

public struct QuickAction: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: QuickActionKind
    /// For a shortcut, its exact name in the Shortcuts app.
    public var name: String
    /// When to pick it, in the user’s words. Only shortcuts have one, and it may be empty.
    public var whenToUse: String
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        kind: QuickActionKind,
        name: String? = nil,
        whenToUse: String = "",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.name = name ?? kind.defaultName
        self.whenToUse = whenToUse
        self.isEnabled = isEnabled
    }

    static func builtIn(_ kind: QuickActionKind) -> QuickAction {
        QuickAction(id: "default.\(kind.rawValue)", kind: kind)
    }

    var modelDescription: String {
        let custom = whenToUse.trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = kind == .shortcut ? "Runs my shortcut “\(name)”" : name
        return "\(subject). Use it: \(custom.isEmpty ? kind.whenToUse : custom)"
    }
}

/// A project a T3 thread can start in. Its webhook address is a secret and lives in the Keychain.
public struct T3Project: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String = UUID().uuidString, name: String) {
        self.id = id
        self.name = name
    }
}

public struct QuickActionSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var actions: [QuickAction]
    public var projects: [T3Project]

    public init(isEnabled: Bool = true, actions: [QuickAction] = Self.defaultActions, projects: [T3Project] = []) {
        self.isEnabled = isEnabled
        self.actions = actions
        self.projects = projects
    }

    public static let defaultActions: [QuickAction] = QuickActionKind.builtIn.map(QuickAction.builtIn)

    /// The built-in actions in their fixed order, then the user’s shortcuts.
    func normalized() -> QuickActionSettings {
        var result = self
        result.actions = QuickActionKind.builtIn.map { kind in
            var action = QuickAction.builtIn(kind)
            action.isEnabled = actions.first { $0.kind == kind }?.isEnabled ?? true
            return action
        } + shortcuts
        return result
    }

    public var shortcuts: [QuickAction] {
        get { actions.filter { $0.kind == .shortcut } }
        set { actions = actions.filter { $0.kind != .shortcut } + newValue }
    }

    public func isEnabled(_ kind: QuickActionKind) -> Bool {
        actions.contains { $0.kind == kind && $0.isEnabled }
    }

    public mutating func setEnabled(_ isEnabled: Bool, for kind: QuickActionKind) {
        for index in actions.indices where actions[index].kind == kind { actions[index].isEnabled = isEnabled }
    }

    /// T3 waits for a linked project, since it could not run without one.
    public var runnableActions: [QuickAction] {
        guard isEnabled else { return [] }
        return actions.filter { $0.isEnabled && ($0.kind != .t3Thread || !projects.isEmpty) }
    }

    public mutating func upsert(_ action: QuickAction) {
        if let index = actions.firstIndex(where: { $0.id == action.id }) {
            actions[index] = action
        } else {
            actions.append(action)
        }
    }

    /// Adds the project, reusing the entry of the same name so relinking replaces its address.
    @discardableResult
    public mutating func linkProject(named name: String) -> T3Project {
        let project: T3Project
        if let existing = projects.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            project = existing
        } else {
            project = T3Project(name: name)
            projects.append(project)
        }
        setEnabled(true, for: .t3Thread)
        return project
    }

    public mutating func removeProject(id: String) {
        projects.removeAll { $0.id == id }
    }
}

public enum QuickActionStore {
    public enum Key {
        public static let settings = "quickActions.settings"
        static let lastProjectID = "quickActions.lastProjectID"
        static let pendingRun = "quickActions.pendingRun"
        static let outbox = "quickActions.outbox"
    }

    public static func load(from defaults: UserDefaults?) -> QuickActionSettings {
        guard let data = defaults?.data(forKey: Key.settings),
              let settings = try? JSONDecoder().decode(QuickActionSettings.self, from: data) else {
            return QuickActionSettings()
        }
        return settings.normalized()
    }

    public static func save(_ settings: QuickActionSettings, to defaults: UserDefaults?) {
        guard let defaults, let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Key.settings)
    }

    public static func lastProjectID(from defaults: UserDefaults?) -> String? {
        defaults?.string(forKey: Key.lastProjectID)
    }

    public static func setLastProjectID(_ id: String, in defaults: UserDefaults?) {
        defaults?.set(id, forKey: Key.lastProjectID)
    }
}
