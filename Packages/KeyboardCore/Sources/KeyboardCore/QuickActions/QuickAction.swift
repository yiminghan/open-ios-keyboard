import Foundation

public enum QuickActionKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case message
    case reminder
    case timer
    /// Any shortcut from the Shortcuts app, added by the user.
    case shortcut

    /// Always there, and only ever on or off.
    public static let builtIn: [QuickActionKind] = [.message, .reminder, .timer]

    public var id: String { rawValue }

    public var defaultName: String {
        switch self {
        case .message: "Text Someone"
        case .reminder: "Reminder"
        case .timer: "Timer"
        case .shortcut: "Shortcut"
        }
    }

    public var symbolName: String {
        switch self {
        case .message: "message.fill"
        case .reminder: "checklist"
        case .timer: "timer"
        case .shortcut: "square.2.layers.3d.fill"
        }
    }

    /// Tells the model when to pick the action.
    var whenToUse: String {
        switch self {
        case .message: "When I ask to text, message or tell a person something."
        case .reminder: "When I ask to be reminded, or name something I need to do."
        case .timer: "When I ask for a timer or a countdown."
        case .shortcut: "When I ask for it by name."
        }
    }

    public var confirmTitle: String {
        switch self {
        case .message: "Open to Send"
        case .reminder: "Add Reminder"
        case .timer: "Start Timer"
        case .shortcut: "Run Shortcut"
        }
    }

    /// In the order the confirm card shows them.
    public var fields: [QuickActionField] {
        switch self {
        case .message: [.person, .message]
        case .reminder: [.title, .due]
        case .timer: [.duration, .label]
        case .shortcut: [.input]
        }
    }

    public var requiredFields: Set<QuickActionField> {
        switch self {
        case .message: [.person]
        case .reminder: [.title]
        case .timer: [.duration]
        case .shortcut: []
        }
    }

    /// Receives the spoken words when nothing could sort them into details.
    public var primaryTextField: QuickActionField {
        switch self {
        case .message: .message
        case .reminder: .title
        case .timer: .label
        case .shortcut: .input
        }
    }

    var functionName: String {
        switch self {
        case .message: "text_someone"
        case .reminder: "add_reminder"
        case .timer: "start_timer"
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
    case input

    public var displayName: String {
        switch self {
        case .person: "To"
        case .message: "Message"
        case .title: "Remind me"
        case .due: "When"
        case .duration: "Length"
        case .label: "Name"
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

public struct QuickActionSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var actions: [QuickAction]

    public init(isEnabled: Bool = true, actions: [QuickAction] = Self.defaultActions) {
        self.isEnabled = isEnabled
        self.actions = actions
    }

    private enum CodingKeys: CodingKey {
        case isEnabled, actions
    }

    /// Skips actions this version does not know, so one of them cannot take the user’s shortcuts down with it.
    public init(from decoder: any Decoder) throws {
        struct Entry: Decodable {
            let action: QuickAction?
            init(from decoder: any Decoder) throws { action = try? QuickAction(from: decoder) }
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        actions = try container.decode([Entry].self, forKey: .actions).compactMap(\.action)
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

    public var runnableActions: [QuickAction] {
        isEnabled ? actions.filter(\.isEnabled) : []
    }

    public mutating func upsert(_ action: QuickAction) {
        if let index = actions.firstIndex(where: { $0.id == action.id }) {
            actions[index] = action
        } else {
            actions.append(action)
        }
    }
}

public enum QuickActionStore {
    public enum Key {
        public static let settings = "quickActions.settings"
        static let pendingRun = "quickActions.pendingRun"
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
}
