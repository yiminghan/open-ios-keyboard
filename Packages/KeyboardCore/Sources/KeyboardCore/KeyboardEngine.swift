import Foundation

/// A change to make to the text being edited.
public enum TextEdit: Equatable, Sendable {
    case insert(String)
    case deleteBackward
}

/// The typing rules: shift, page switching, auto-capitalization and the
/// double-space period. It knows nothing about UIKit. Key presses go in with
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

    public init() {}

    /// Handles a key press and returns the edits to apply, in order.
    ///
    /// - Parameters:
    ///   - contextBefore: The text before the cursor, as far back as the host
    ///     app provides it.
    ///   - time: When the press happened, on any monotonic clock.
    public mutating func press(_ key: Key, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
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

        case .globe:
            break
        }

        if !edits.isEmpty {
            let context = Self.applying(edits, to: contextBefore)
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
}
