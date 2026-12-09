import Foundation

/// The keys of a Latin-script keyboard, page by page and row by row. The
/// bottom row (page switch, globe, space, return) is the same shape on every
/// page, so `LatinInputMethod` adds it rather than each layout repeating it.
public struct LatinLayout: Sendable {
    public var pages: [KeyboardPage: [[KeySlot]]]

    public init(pages: [KeyboardPage: [[KeySlot]]]) {
        self.pages = pages
    }

    /// A row of keys that each type one character of `string`.
    public static func characters(_ string: String, width: KeySlot.Width = .units(1)) -> [KeySlot] {
        string.map { KeySlot(.character(String($0)), width: width) }
    }
}

/// Typing for languages written in a Latin alphabet: each key inserts its
/// character straight away, with shift, page switching, auto-capitalization
/// and the double-space period. A language supplies only its `LatinLayout`.
public struct LatinInputMethod: InputMethod, Sendable {
    public enum ShiftState: Sendable {
        case off
        /// Capitalizes the next letter only.
        case on
        /// Caps lock.
        case locked
    }

    public let layout: LatinLayout
    public private(set) var page: KeyboardPage = .letters
    public private(set) var shift: ShiftState = .off

    public var traits = HostTraits() {
        didSet {
            // Makes the next `contextDidChange` recompute shift under the new
            // mode even if the text is the same.
            if traits.autocapitalization != oldValue.autocapitalization { knownContext = nil }
        }
    }
    public var doubleSpaceInsertsPeriod = true
    /// How close two presses must be to count as a double tap.
    public var doubleTapInterval: TimeInterval = 0.3

    private var lastPress: (key: KeyAction, time: TimeInterval)?
    private var knownContext: String?

    public init(layout: LatinLayout) {
        self.layout = layout
    }

    // MARK: - InputMethod

    public var state: InputMethodState {
        let pageSwitch: KeyboardPage = page == .letters ? .numbers : .letters
        let rows = (layout.pages[page] ?? []) + [KeySlot.bottomRow(pageSwitch: pageSwitch, traits: traits)]
        return InputMethodState(layout: KeyboardLayout(rows: rows.map { row in
            row.map { KeySlot(styled($0.key), width: $0.width) }
        }))
    }

    public mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] {
        switch event {
        case .key(let key):
            return press(key, contextBefore: context.textBefore, at: context.time)
        case .contextChanged:
            contextDidChange(context.textBefore)
            return []
        case .candidate, .alternative, .endComposition:
            return []
        }
    }

    /// Gives a key the look the current shift state and host call for.
    private func styled(_ key: Key) -> Key {
        var key = key
        switch key.action {
        case .character(let character) where shift != .off:
            key.label = .text(character.uppercased())
            key.labelSize = .medium
        case .shift where shift != .off:
            key.label = .symbol(shift == .locked ? "capslock.fill" : "shift.fill")
            key.style = .character
        case .return:
            key.label = .text(traits.returnKeyType.englishTitle)
            key.style = traits.returnKeyType == .default ? .modifier : .prominent
        default:
            break
        }
        return key
    }

    // MARK: - Typing rules

    /// Handles a key press and returns the edits to apply, in order.
    ///
    /// - Parameters:
    ///   - contextBefore: The text before the cursor, as far back as the host
    ///     app provides it.
    ///   - time: When the press happened, on any monotonic clock.
    public mutating func press(_ key: KeyAction, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        let isDoubleTap = lastPress.map { $0.key == key && time - $0.time <= doubleTapInterval } ?? false
        lastPress = (key, time)

        var edits: [TextEdit] = []
        switch key {
        case .character(let character):
            let isUppercase = page == .letters && shift != .off
            edits = [.insert(isUppercase ? character.uppercased() : character)]
            if page != .letters, character == "'" {
                page = .letters
            }

        case .space:
            if doubleSpaceInsertsPeriod, isDoubleTap, Self.canEndSentence(contextBefore) {
                edits = [.deleteBackward, .insert(". ")]
                // A third space is a plain space, not another period.
                lastPress = nil
            } else {
                edits = [.insert(" ")]
            }
            page = .letters

        case .return:
            edits = [.insert("\n")]
            page = .letters

        case .backspace:
            edits = [.deleteBackward]

        case .shift:
            if isDoubleTap, shift != .locked {
                shift = .locked
            } else {
                shift = shift == .off ? .on : .off
            }

        case .page(let newPage):
            page = newPage

        case .globe, .nextInputMode, .custom:
            break
        }

        if !edits.isEmpty {
            let context = edits.applied(to: contextBefore)
            knownContext = context
            updateAutomaticShift(for: context)
        }
        return edits
    }

    /// Call when the text or cursor may have changed for a reason other than a
    /// key press, such as the user moving the cursor or the keyboard appearing.
    ///
    /// The system also reports the keyboard's own edits back. Those are ignored
    /// here, so a shift the user set by hand since then is kept.
    public mutating func contextDidChange(_ contextBefore: String) {
        guard contextBefore != knownContext else { return }
        knownContext = contextBefore
        lastPress = nil
        updateAutomaticShift(for: contextBefore)
    }

    private mutating func updateAutomaticShift(for context: String) {
        guard shift != .locked else { return }
        shift = Self.shouldCapitalize(after: context, mode: traits.autocapitalization) ? .on : .off
    }

    static func shouldCapitalize(after context: String, mode: Autocapitalization) -> Bool {
        switch mode {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return context.last?.isWhitespace ?? true
        case .sentences:
            guard let last = context.last else { return true }
            guard last.isWhitespace else { return false }
            let trailingWhitespace = context.reversed().prefix(while: \.isWhitespace)
            if trailingWhitespace.contains(where: \.isNewline) { return true }
            let sentence = context.dropLast(trailingWhitespace.count)
                .reversed()
                .drop(while: { closingPunctuation.contains($0) })
            guard let end = sentence.first else { return true }
            return sentenceTerminators.contains(end)
        }
    }

    /// Whether a second space after `context` should turn into a period: the
    /// text must end in a single space that follows a word.
    private static func canEndSentence(_ context: String) -> Bool {
        guard context.last == " " else { return false }
        guard let previous = context.dropLast().last else { return false }
        return previous.isLetter || previous.isNumber || closingPunctuation.contains(previous)
    }

    private static let sentenceTerminators: Set<Character> = [".", "!", "?"]
    private static let closingPunctuation: Set<Character> = ["\"", "'", ")", "]", "}", "”", "’"]
}

extension ReturnKeyType {
    /// The return key's label on an English keyboard.
    public var englishTitle: String {
        switch self {
        case .default: "return"
        case .go: "go"
        case .search: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .continue: "continue"
        case .emergencyCall: "emergency"
        }
    }
}
