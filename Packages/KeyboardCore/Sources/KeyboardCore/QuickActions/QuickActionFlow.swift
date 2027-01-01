import Foundation

/// The steps between tapping the bolt and seeing the result.
///
/// Every step that finishes later carries the `token` it started with, so an answer that arrives after the user
/// cancelled, dismissed the keyboard or moved on is ignored.
public struct QuickActionFlow: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case hidden
        /// Listening, or offering to. Shows the action tiles.
        case capture
        /// Typing a command, or fixing one detail.
        case compose(QuickActionField?)
        case interpreting
        case confirm
        /// Picking a person, time or length for the draft.
        case choose(QuickActionField)
        case running
        case result(Outcome)
    }

    public struct Outcome: Equatable, Sendable {
        public var message: String
        public var isError: Bool
        public var undo: QuickActionUndo?

        public init(message: String, isError: Bool = false, undo: QuickActionUndo? = nil) {
            self.message = message
            self.isError = isError
            self.undo = undo
        }
    }

    public private(set) var phase: Phase = .hidden
    public private(set) var token = 0
    public private(set) var draft: QuickActionDraft?
    public private(set) var heard = ""
    public private(set) var selectedActionID: String?
    /// Shown on the panel when a command could not be placed.
    public private(set) var notice: String?

    public init() {}

    public var isActive: Bool { phase != .hidden }

    /// Covers the keys, as opposed to sharing the screen with them.
    public var showsPanel: Bool {
        switch phase {
        case .capture, .interpreting, .confirm, .choose, .running: true
        case .hidden, .compose, .result: false
        }
    }

    public mutating func open() {
        reset()
        phase = .capture
    }

    public mutating func close() {
        reset()
    }

    private mutating func reset() {
        token += 1
        phase = .hidden
        draft = nil
        heard = ""
        selectedActionID = nil
        notice = nil
    }

    public mutating func toggleSelection(_ actionID: String) {
        guard phase == .capture else { return }
        selectedActionID = selectedActionID == actionID ? nil : actionID
    }

    public mutating func typeInstead() {
        guard phase == .capture else { return }
        token += 1
        notice = nil
        phase = .compose(nil)
    }

    /// Starts working out a command. Returns the token its answer must carry.
    public mutating func beginInterpreting(_ command: String) -> Int? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, phase == .capture || phase == .compose(nil) else { return nil }
        token += 1
        heard = trimmed
        notice = nil
        phase = .interpreting
        return token
    }

    public mutating func finishInterpreting(_ result: QuickActionInterpretation, token: Int) {
        guard phase == .interpreting, token == self.token else { return }
        switch result {
        case .draft(let draft):
            present(draft)
        case .noAction:
            phase = .capture
            notice = "Not sure what to do with that. Pick an action."
        }
    }

    /// Opens the confirm card. Also used for an action picked by hand.
    public mutating func present(_ draft: QuickActionDraft) {
        guard phase == .interpreting || phase == .capture else { return }
        token += 1
        self.draft = draft
        notice = nil
        phase = .confirm
    }

    public mutating func edit(_ field: QuickActionField) {
        guard phase == .confirm, let draft, draft.action.kind.fields.contains(field) else { return }
        switch field {
        case .due, .duration: phase = .choose(field)
        case .person, .message, .title, .label, .input: phase = .compose(field)
        }
    }

    public mutating func choosePerson() {
        guard phase == .confirm, draft?.action.kind == .message else { return }
        phase = .choose(.person)
    }

    /// Moves from the list of people to typing a different name.
    public mutating func typePerson() {
        guard phase == .choose(.person) else { return }
        phase = .compose(.person)
    }

    public mutating func update(_ change: (inout QuickActionDraft) -> Void) {
        guard phase != .running, var draft else { return }
        change(&draft)
        self.draft = draft
    }

    public mutating func returnToCard() {
        switch phase {
        case .choose, .compose(.some): phase = .confirm
        default: break
        }
    }

    /// The only way to get a draft to run. A second tap gets `nil`.
    public mutating func confirm() -> (draft: QuickActionDraft, token: Int)? {
        guard phase == .confirm, let draft, draft.isComplete else { return nil }
        token += 1
        phase = .running
        return (draft, token)
    }

    public mutating func finishRunning(_ outcome: Outcome, token: Int) {
        guard phase == .running, token == self.token else { return }
        if outcome.isError {
            // Keep the details so the user can try again.
            notice = outcome.message
            phase = .confirm
        } else {
            show(outcome)
        }
    }

    public mutating func show(_ outcome: Outcome) {
        reset()
        phase = .result(outcome)
    }
}

public enum QuickActionUndo: Codable, Equatable, Sendable {
    case reminder(id: String)
    case timer(id: UUID)
}

/// Whether the top bar has room for the bolt.
public enum QuickActionButtonVisibility {
    /// Suggestions get the whole bar while typing. Next-word predictions also appear on an empty field or a new
    /// line, before any typing, so those keep the bolt.
    public static func isVisible(
        isAvailable: Bool,
        isComposing: Bool,
        showsSuggestions: Bool,
        contextBefore: String
    ) -> Bool {
        guard isAvailable, !isComposing else { return false }
        guard showsSuggestions else { return true }
        let currentLine = contextBefore.reversed().prefix { !$0.isNewline }
        return currentLine.allSatisfy(\.isWhitespace)
    }
}
