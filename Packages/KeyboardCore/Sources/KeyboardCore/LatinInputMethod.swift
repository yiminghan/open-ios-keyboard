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
/// and the double-space period. Given an `Autocomplete`, it also suggests
/// words, makes and undoes automatic corrections, and says which letters are
/// likely next. A language supplies only its `LatinLayout`.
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
            if traits.allowsAutocorrection != oldValue.allowsAutocorrection { refreshSuggestions() }
        }
    }
    /// The words to suggest and correct to. Without them, or in a field that
    /// does not allow autocorrection, keys only type.
    public var autocomplete: Autocomplete? {
        didSet { refreshSuggestions() }
    }
    public var doubleSpaceInsertsPeriod = true
    /// How close two presses must be to count as a double tap.
    public var doubleTapInterval: TimeInterval = 0.3

    private var lastPress: (key: KeyAction, time: TimeInterval)?
    private var knownContext: String?
    /// Whether the text ends in the space that came with a suggestion.
    private var spaceFollowsSuggestion = false
    /// The correction the text ends in, while backspace can still undo it.
    private var lastCorrection: Correction?
    /// A word the user took back a correction of. It is not corrected again
    /// while the cursor stays at the end of it.
    private var keptWord: String?
    /// The text before the cursor that `suggestions` and `characterWeights`
    /// are for.
    private var suggestionContext = ""
    private var suggestions: WordSuggestions?
    private var characterWeights: [Character: Double] = [:]

    /// A word that was replaced as it was finished.
    private struct Correction: Sendable {
        /// The word as typed.
        var original: String
        /// What replaced it, with the text that finished the word, such as a
        /// space.
        var replacement: String
    }

    public init(layout: LatinLayout) {
        self.layout = layout
    }

    // MARK: - InputMethod

    public var state: InputMethodState {
        let pageSwitch: KeyboardPage = page == .letters ? .numbers : .letters
        let rows = (layout.pages[page] ?? []) + [KeySlot.bottomRow(pageSwitch: pageSwitch, traits: traits)]
        return InputMethodState(
            layout: KeyboardLayout(rows: rows.map { row in
                row.map { KeySlot(styled($0.key), width: $0.width) }
            }),
            wordSuggestions: suggestions,
            // Only letters are weighed, so other pages keep even touch frames.
            characterWeights: page == .letters ? characterWeights : [:],
            // The bar stays up for as long as there are words to suggest,
            // so the keyboard does not change height as suggestions come and go.
            reservesCandidateBar: autocomplete != nil
        )
    }

    public mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] {
        let edits: [TextEdit]
        switch event {
        case .key(let key):
            // The correction the bar is showing. A host app can change its
            // text without saying so, and then the correction is for a word
            // that is no longer there.
            let typed = Autocomplete.partialWord(in: context.textBefore)
            let autocorrection = suggestions?.autocorrection.flatMap { $0.typed == typed ? $0.replacement : nil }
            edits = press(key, contextBefore: context.textBefore, at: context.time, autocorrection: autocorrection)
        case .suggestion(let word):
            edits = accept(suggestion: word, contextBefore: context.textBefore)
        case .keepTypedWord:
            edits = keepTypedWord(contextBefore: context.textBefore)
        case .contextChanged:
            contextDidChange(context.textBefore)
            // The system reports every change, the keyboard's own included,
            // so most of these are for text the suggestions are already for.
            guard context.textBefore != suggestionContext else { return [] }
            edits = []
        case .candidate, .alternative, .endComposition:
            return []
        }
        suggestionContext = edits.applied(to: context.textBefore)
        refreshSuggestions()
        return edits
    }

    /// Looks up the words to offer for `suggestionContext`.
    private mutating func refreshSuggestions() {
        guard let autocomplete, traits.allowsAutocorrection else {
            suggestions = nil
            characterWeights = [:]
            return
        }
        let context = suggestionContext
        let lookup = autocomplete.lookup(for: context)
        let autocorrection = isAutocorrectionSuppressed(for: context) ? nil : lookup.autocorrection.map {
            WordSuggestions.Autocorrection(typed: String(Autocomplete.partialWord(in: context)), replacement: $0)
        }
        suggestions = WordSuggestions(
            words: lookup.suggestions,
            autocorrection: autocorrection,
            userWordAction: autocomplete.userWordAction(for: context)
        )
        characterWeights = autocomplete.nextCharacterWeights(for: context)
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
    ///   - autocorrection: What to replace the word before the cursor with if
    ///     this press finishes it, as a space, a return or punctuation does.
    ///     Backspace straight afterwards puts the word back as it was typed.
    public mutating func press(
        _ key: KeyAction,
        contextBefore: String,
        at time: TimeInterval,
        autocorrection: String? = nil
    ) -> [TextEdit] {
        let isDoubleTap = lastPress.map { $0.key == key && time - $0.time <= doubleTapInterval } ?? false
        lastPress = (key, time)

        var edits: [TextEdit] = []
        var correction: Correction?
        // Finishes the word before the cursor, correcting it if it should be.
        // Return sends its newline in a separate edit, because UIKit only
        // treats a lone "\n" insert as the submit action in single-line fields.
        func finishWord(with text: String, separateTerminator: Bool = false) {
            let typed = Autocomplete.partialWord(in: contextBefore)
            if let autocorrection, !typed.isEmpty, autocorrection != typed,
               !isAutocorrectionSuppressed(for: contextBefore) {
                let replacement = Correction(original: String(typed), replacement: autocorrection + text)
                if separateTerminator {
                    edits = Self.replacing(typed, with: autocorrection) + [.insert(text)]
                } else {
                    edits = Self.replacing(typed, with: replacement.replacement)
                }
                correction = replacement
            } else {
                edits = [.insert(text)]
            }
        }

        switch key {
        case .character(let character):
            let isUppercase = page == .letters && shift != .off
            let text = isUppercase ? character.uppercased() : character
            if spaceFollowsSuggestion, contextBefore.last == " ", Self.punctuationJoiningWord.contains(character) {
                // The user did not type that space, so "word " becomes
                // "word." rather than "word .".
                edits = [.deleteBackward, .insert(text)]
            } else if Self.punctuationFinishingWord.contains(character) {
                finishWord(with: text)
            } else {
                edits = [.insert(text)]
            }
            if page != .letters, character == "'" {
                page = .letters
            }

        case .space:
            if doubleSpaceInsertsPeriod, isDoubleTap, Self.canEndSentence(contextBefore) {
                edits = [.deleteBackward, .insert(". ")]
                // A third space is a plain space, not another period.
                lastPress = nil
            } else {
                finishWord(with: " ")
            }
            page = .letters

        case .return:
            finishWord(with: "\n", separateTerminator: true)
            page = .letters

        case .backspace:
            if let lastCorrection, contextBefore.hasSuffix(lastCorrection.replacement) {
                // Takes the correction back rather than deleting one
                // character, and leaves the word alone from here on.
                edits = Self.replacing(lastCorrection.replacement, with: lastCorrection.original)
                keptWord = lastCorrection.original
            } else {
                edits = [.deleteBackward]
            }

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
            didEdit(edits, after: contextBefore)
            lastCorrection = correction
        }
        return edits
    }

    /// Replaces the word being typed with `suggestion` followed by a space,
    /// and returns the edits to apply, in order.
    public mutating func accept(suggestion: String, contextBefore: String) -> [TextEdit] {
        let edits = Self.replacing(Autocomplete.partialWord(in: contextBefore), with: suggestion + " ")
        lastPress = nil
        didEdit(edits, after: contextBefore)
        spaceFollowsSuggestion = true
        return edits
    }

    /// Finishes the word being typed with a space, leaving it exactly as
    /// typed whatever correction was on offer, and returns the edits to
    /// apply, in order.
    public mutating func keepTypedWord(contextBefore: String) -> [TextEdit] {
        let edits = [TextEdit.insert(" ")]
        lastPress = nil
        didEdit(edits, after: contextBefore)
        spaceFollowsSuggestion = true
        return edits
    }

    /// Whether the word the cursor is at the end of should be left as typed
    /// because the user has just taken back a correction of it.
    public func isAutocorrectionSuppressed(for contextBefore: String) -> Bool {
        keptWord.map { Autocomplete.partialWord(in: contextBefore) == $0 } ?? false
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
        didMoveOn(to: contextBefore)
        updateAutomaticShift(for: contextBefore)
    }

    private mutating func didEdit(_ edits: [TextEdit], after contextBefore: String) {
        let context = edits.applied(to: contextBefore)
        knownContext = context
        didMoveOn(to: context)
        updateAutomaticShift(for: context)
    }

    /// Forgets what was only true of the text as it was.
    private mutating func didMoveOn(to context: String) {
        spaceFollowsSuggestion = false
        lastCorrection = nil
        if !isAutocorrectionSuppressed(for: context) {
            keptWord = nil
        }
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

    /// The edits that turn `old`, which the text ends in, into `new`. Only
    /// what differs is retyped: "hel" needs just "lo " to be "hello ".
    private static func replacing(_ old: some StringProtocol, with new: String) -> [TextEdit] {
        let kept = zip(old, new).prefix { $0 == $1 }.count
        let edits = Array(repeating: TextEdit.deleteBackward, count: old.count - kept)
        return kept < new.count ? edits + [.insert(String(new.dropFirst(kept)))] : edits
    }

    private static let sentenceTerminators: Set<Character> = [".", "!", "?"]
    private static let closingPunctuation: Set<Character> = ["\"", "'", ")", "]", "}", "”", "’"]
    /// Punctuation that belongs right after a word, with no space between.
    private static let punctuationJoiningWord: Set<String> = [".", ",", "?", "!", ":", ";"]
    /// Punctuation that finishes the word before it and triggers any pending
    /// autocorrection, including closing quotes and brackets.
    private static let punctuationFinishingWord: Set<String> = punctuationJoiningWord.union([")", "]", "}", "\""])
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
