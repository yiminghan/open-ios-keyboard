import Foundation

/// A change to make to the text being edited.
public enum TextEdit: Equatable, Sendable {
    case insert(String)
    case deleteBackward
}

/// The typing rules: shift, page switching, auto-capitalization, the
/// double-space period, accepting a suggested word, and making and undoing
/// automatic corrections. It knows nothing about UIKit. Key presses go in with
/// the text before the cursor, and the edits to make come out.
public struct KeyboardEngine: Sendable {
    public enum ShiftState: Sendable {
        case off
        /// Capitalizes the next letter only.
        case on
        /// Caps lock.
        case locked
    }

    public enum Autocapitalization: Sendable {
        case none
        case words
        case sentences
        case allCharacters
    }

    public private(set) var page: KeyboardPage = .letters
    public private(set) var shift: ShiftState = .off

    public var autocapitalization: Autocapitalization = .sentences {
        didSet {
            // Makes the next `contextDidChange` recompute shift under the new
            // mode even if the text is the same.
            if autocapitalization != oldValue { knownContext = nil }
        }
    }
    public var doubleSpaceInsertsPeriod = true
    /// How close two presses must be to count as a double tap.
    public var doubleTapInterval: TimeInterval = 0.3

    private var lastPress: (key: Key, time: TimeInterval)?
    private var knownContext: String?
    /// Whether the text ends in the space that came with a suggestion.
    private var spaceFollowsSuggestion = false
    /// The correction the text ends in, while backspace can still undo it.
    private var lastCorrection: Correction?
    /// A word the user took back a correction of. It is not corrected again
    /// while the cursor stays at the end of it.
    private var keptWord: String?

    /// A word that was replaced as it was finished.
    private struct Correction: Sendable {
        /// The word as typed.
        var original: String
        /// What replaced it, with the text that finished the word, such as a
        /// space.
        var replacement: String
    }

    public init() {}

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
        _ key: Key,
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

        case .globe:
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
        let context = Self.applying(edits, to: contextBefore)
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
        shift = Self.shouldCapitalize(after: context, mode: autocapitalization) ? .on : .off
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

    private static func applying(_ edits: [TextEdit], to context: String) -> String {
        var context = context
        for edit in edits {
            switch edit {
            case .insert(let text):
                context += text
            case .deleteBackward:
                if !context.isEmpty { context.removeLast() }
            }
        }
        return context
    }

    private static let sentenceTerminators: Set<Character> = [".", "!", "?"]
    private static let closingPunctuation: Set<Character> = ["\"", "'", ")", "]", "}", "”", "’"]
    /// Punctuation that belongs right after a word, with no space between.
    private static let punctuationJoiningWord: Set<String> = [".", ",", "?", "!", ":", ";"]
    /// Punctuation that finishes the word before it and triggers any pending
    /// autocorrection, including closing quotes and brackets.
    private static let punctuationFinishingWord: Set<String> = punctuationJoiningWord.union([")", "]", "}", "\""])
}
