import Foundation

/// A change to make to the text being edited.
public enum TextEdit: Equatable, Sendable {
    /// Inserts text at the cursor. If the host is showing marked text, the
    /// inserted text replaces it.
    case insert(String)
    case deleteBackward
    /// Shows text at the cursor as marked (still being composed), replacing
    /// any marked text already there. An empty string removes the marked text.
    ///
    /// `KeyboardSession` adds these from `InputMethodState.composition`; input
    /// methods do not return them.
    case setMarkedText(String)
}

extension [TextEdit] {
    /// The text before the cursor after these edits, leaving marked text out.
    func applied(to context: String) -> String {
        var context = context
        for edit in self {
            switch edit {
            case .insert(let text):
                context += text
            case .deleteBackward:
                if !context.isEmpty { context.removeLast() }
            case .setMarkedText:
                break
            }
        }
        return context
    }
}

public enum Autocapitalization: Sendable {
    case none
    case words
    case sentences
    case allCharacters
}

/// What the host's return key does. Input methods pick the label, so each can
/// use its own language.
public enum ReturnKeyType: Sendable {
    case `default`
    case go
    case search
    case join
    case next
    case route
    case send
    case done
    case `continue`
    case emergencyCall
}

/// What an input method needs to know about where it is typing.
public struct HostTraits: Equatable, Sendable {
    public var autocapitalization: Autocapitalization
    public var returnKeyType: ReturnKeyType
    /// Whether the layout must include a `.globe` key.
    public var showsGlobeKey: Bool
    /// When set, the layout should include a `.nextInputMode` key with this
    /// label. `KeyboardSession` sets it when more than one mode is enabled.
    public var inputModeSwitchLabel: String?
    /// Whether the field wants words suggested and corrected, and likely
    /// letters favored. A field that turns autocorrection off, or asks for a
    /// URL or an email address, does not.
    public var allowsAutocorrection: Bool

    public init(
        autocapitalization: Autocapitalization = .sentences,
        returnKeyType: ReturnKeyType = .default,
        showsGlobeKey: Bool = false,
        inputModeSwitchLabel: String? = nil,
        allowsAutocorrection: Bool = true
    ) {
        self.autocapitalization = autocapitalization
        self.returnKeyType = returnKeyType
        self.showsGlobeKey = showsGlobeKey
        self.inputModeSwitchLabel = inputModeSwitchLabel
        self.allowsAutocorrection = allowsAutocorrection
    }
}

/// One choice an input method offers, such as a word for the current
/// composition.
public struct Candidate: Hashable, Sendable, Identifiable {
    /// Identifies the candidate within the list it was reported in. The input
    /// method chooses it, typically an index into its own results.
    public var id: Int
    public var text: String
    /// Extra text to show with the candidate, such as its reading.
    public var annotation: String?

    public init(id: Int, text: String, annotation: String? = nil) {
        self.id = id
        self.text = text
        self.annotation = annotation
    }
}

/// Text the user is still composing: typed, but not yet committed to the host.
public struct Composition: Hashable, Sendable {
    public enum Presentation: Hashable, Sendable {
        /// As marked text in the host's text field.
        case inline
        /// In the candidate bar, leaving the host's text untouched.
        case bar
    }

    /// What to show the user, which need not be the raw input: a 9-key method
    /// holding "64426" might show "ni'hao".
    public var text: String
    public var presentation: Presentation

    public init(text: String, presentation: Presentation = .inline) {
        self.text = text
        self.presentation = presentation
    }
}

/// Words offered for the word before the cursor by an input method that types
/// directly, for the suggestion bar.
public struct WordSuggestions: Equatable, Sendable {
    /// A replacement that will be made for the word being typed when it is
    /// finished.
    public struct Autocorrection: Equatable, Sendable {
        public var typed: String
        public var replacement: String

        public init(typed: String, replacement: String) {
            self.typed = typed
            self.replacement = replacement
        }
    }

    /// Best first. Picking one comes back as `InputEvent.suggestion`.
    public var words: [String]
    /// Shown with the word as typed, which `InputEvent.keepTypedWord` keeps.
    public var autocorrection: Autocorrection?
    /// What the bar can offer to do with the user's own words when it has no
    /// words to show.
    public var userWordAction: Autocomplete.UserWordAction?

    public init(
        words: [String] = [],
        autocorrection: Autocorrection? = nil,
        userWordAction: Autocomplete.UserWordAction? = nil
    ) {
        self.words = words
        self.autocorrection = autocorrection
        self.userWordAction = userWordAction
    }
}

/// Everything the keyboard draws for an input method. The views render this
/// and nothing else, so anything a method wants on screen goes here.
public struct InputMethodState: Equatable, Sendable {
    public var layout: KeyboardLayout
    /// `nil` when nothing is being composed.
    public var composition: Composition?
    /// Ranked choices for the composition, best first, for the candidate bar.
    public var candidates: [Candidate]
    /// A second list to choose from besides the candidates, such as the
    /// pinyin syllables the digits typed so far on a 9-key pad could stand
    /// for. Choices come back as `InputEvent.alternative`.
    public var alternatives: [Candidate]
    /// Words for the bar above the keys while nothing is being composed, for
    /// a method that types directly. `nil` when it has none to offer.
    public var wordSuggestions: WordSuggestions?
    /// How likely each character is to be typed next, from 0 to 1. A likely
    /// character's key takes touches that land just outside it; nothing is
    /// drawn differently.
    public var characterWeights: [Character: Double]
    /// Keeps the candidate bar on screen even while it is empty, so the
    /// keyboard does not change height each time composing starts and ends.
    public var reservesCandidateBar: Bool

    public init(
        layout: KeyboardLayout,
        composition: Composition? = nil,
        candidates: [Candidate] = [],
        alternatives: [Candidate] = [],
        wordSuggestions: WordSuggestions? = nil,
        characterWeights: [Character: Double] = [:],
        reservesCandidateBar: Bool = false
    ) {
        self.layout = layout
        self.composition = composition
        self.candidates = candidates
        self.alternatives = alternatives
        self.wordSuggestions = wordSuggestions
        self.characterWeights = characterWeights
        self.reservesCandidateBar = reservesCandidateBar
    }

    public var showsCandidateBar: Bool {
        reservesCandidateBar || !candidates.isEmpty || composition?.presentation == .bar
    }

    /// The marked text the host should be showing.
    var markedText: String {
        composition?.presentation == .inline ? composition?.text ?? "" : ""
    }
}

/// Something that happened which the input method should react to.
public enum InputEvent: Equatable, Sendable {
    /// A key from the method's own layout was pressed.
    case key(KeyAction)
    /// The user picked one of `InputMethodState.candidates`.
    case candidate(Candidate)
    /// The user picked one of `InputMethodState.alternatives`.
    case alternative(Candidate)
    /// The user picked a word from `InputMethodState.wordSuggestions`, the
    /// autocorrection among them.
    case suggestion(String)
    /// The user chose to finish the word being typed as it is, rather than
    /// have `WordSuggestions.autocorrection` replace it.
    case keepTypedWord
    /// The text or cursor may have changed for a reason other than this
    /// keyboard's last edits, such as the user moving the cursor or the
    /// keyboard appearing. The system also reports the keyboard's own edits
    /// this way, so methods should compare against the text they expect.
    ///
    /// A composing method that finds the change was not its own should drop
    /// its composition and return no edits: the host has already settled the
    /// marked text (text fields commit it as it is), and the session then
    /// leaves the host's text alone.
    case contextChanged
    /// The method is about to be put away (mode switch, keyboard dismissed).
    /// It should return edits that commit or drop what is being composed and
    /// end up with no composition.
    case endComposition
}

public struct InputContext: Equatable, Sendable {
    /// The text before the cursor, as far back as the host app provides it.
    /// While the host shows marked text, whether that text is included is up
    /// to the host.
    public var textBefore: String
    /// When the event happened, on any monotonic clock.
    public var time: TimeInterval

    public init(textBefore: String, time: TimeInterval) {
        self.textBefore = textBefore
        self.time = time
    }
}

/// The logic of one keyboard type of one language: it decides which keys to
/// show and what key presses do.
///
/// Events go in, the text edits to commit come out, and `state` says what to
/// draw afterwards. A method that types directly (English) returns an insert
/// per key. A method that composes (pinyin) returns nothing while keys build
/// up its buffer, reports the buffer and candidates through `state`, and
/// returns an insert when the user commits.
///
/// Only the active method is kept alive: `KeyboardSession` creates it when its
/// mode is switched to and releases it when switched away from. So a method
/// can hold a large dictionary, and should load it lazily from its own
/// initializer or first use rather than from static storage.
public protocol InputMethod {
    /// Set by the session before the first event and whenever the host
    /// changes. `state` must reflect it.
    var traits: HostTraits { get set }

    /// The words to suggest and correct to for the method's language, set by
    /// the session once they have loaded. A method that does not suggest
    /// words can leave this out and ignore it.
    var autocomplete: Autocomplete? { get set }

    var state: InputMethodState { get }

    /// Handles an event and returns the edits to apply, in order. Return only
    /// `.insert` and `.deleteBackward`; marked text follows from `state`.
    mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit]
}

extension InputMethod {
    public var autocomplete: Autocomplete? {
        get { nil }
        set {}
    }
}
