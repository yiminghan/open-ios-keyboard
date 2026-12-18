import Foundation

public enum TextEdit: Equatable, Sendable {
    /// Insertion replaces any marked text.
    case insert(String)
    case deleteBackward
    /// Replaces marked text. An empty string clears it.
    case setMarkedText(String)
}

extension [TextEdit] {
    /// Projects committed text only. Marked text is tracked separately.
    func applied(to context: String) -> String {
        var committedText = context
        for edit in self {
            switch edit {
            case .insert(let text):
                committedText += text
            case .deleteBackward:
                if !committedText.isEmpty { committedText.removeLast() }
            case .setMarkedText:
                break
            }
        }
        return committedText
    }
}

public enum Autocapitalization: Sendable {
    case none
    case words
    case sentences
    case allCharacters
}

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

public struct HostTraits: Equatable, Sendable {
    public var autocapitalization: Autocapitalization
    public var returnKeyType: ReturnKeyType
    /// The system needs the keyboard to offer a way to change keyboards.
    public var needsGlobeKey: Bool
    /// The next enabled input mode’s label. Present only when there is one to switch to.
    public var inputModeSwitchLabel: String?
    /// Gates corrections, suggestions, and predictive touch weighting, including for URL and email fields.
    public var allowsAutocorrection: Bool
    /// Gates next-word predictions when the cursor is at word start (empty partial word).
    public var showsNextWordPredictions: Bool
    /// Gates online recording of personal phrase frequencies and touch-offset calibration.
    public var allowsPersonalizedLearning: Bool
    /// Active keyboard horizontal alignment used to isolate one-handed vs. full-width spatial calibration.
    public var keyboardAlignment: KeyboardAlignment

    public init(
        autocapitalization: Autocapitalization = .sentences,
        returnKeyType: ReturnKeyType = .default,
        needsGlobeKey: Bool = false,
        inputModeSwitchLabel: String? = nil,
        allowsAutocorrection: Bool = true,
        showsNextWordPredictions: Bool = true,
        allowsPersonalizedLearning: Bool = true,
        keyboardAlignment: KeyboardAlignment = .full
    ) {
        self.autocapitalization = autocapitalization
        self.returnKeyType = returnKeyType
        self.needsGlobeKey = needsGlobeKey
        self.inputModeSwitchLabel = inputModeSwitchLabel
        self.allowsAutocorrection = allowsAutocorrection
        self.showsNextWordPredictions = showsNextWordPredictions
        self.allowsPersonalizedLearning = allowsPersonalizedLearning
        self.keyboardAlignment = keyboardAlignment
    }

    /// One globe key switches both input modes and keyboards.
    public var showsGlobeKey: Bool {
        needsGlobeKey || inputModeSwitchLabel != nil
    }
}

public struct Candidate: Hashable, Sendable, Identifiable {
    /// Unique within the list that contains this candidate.
    public var id: Int
    public var text: String
    public var annotation: String?

    public init(id: Int, text: String, annotation: String? = nil) {
        self.id = id
        self.text = text
        self.annotation = annotation
    }
}

public struct Composition: Hashable, Sendable {
    public enum Presentation: Hashable, Sendable {
        /// Uses marked text in the host field.
        case inline
        /// Leaves the host field untouched.
        case bar
    }

    /// Display text may differ from raw keystrokes.
    public var text: String
    public var presentation: Presentation

    public init(text: String, presentation: Presentation = .inline) {
        self.text = text
        self.presentation = presentation
    }
}

public struct WordSuggestions: Equatable, Sendable {
    public struct Autocorrection: Equatable, Sendable {
        public var typed: String
        public var replacement: String

        public init(typed: String, replacement: String) {
            self.typed = typed
            self.replacement = replacement
        }
    }

    /// Ranked best first.
    public var words: [String]
    public var autocorrection: Autocorrection?
    /// Offered when there are no suggestions to display.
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

public struct InputMethodState: Equatable, Sendable {
    public var layout: KeyboardLayout
    public var composition: Composition?
    /// Ranked best first.
    public var candidates: [Candidate]
    public var alternatives: [Candidate]
    public var wordSuggestions: WordSuggestions?
    /// Next-character likelihoods from 0 to 1. Affect hit testing only.
    public var characterWeights: [Character: Double]
    /// Word-finishing Space likelihood from 0 to 1. Affects hit testing only.
    public var spaceWeight: Double
    /// Keeps keyboard height stable when composition starts or ends.
    public var reservesCandidateBar: Bool

    public init(
        layout: KeyboardLayout,
        composition: Composition? = nil,
        candidates: [Candidate] = [],
        alternatives: [Candidate] = [],
        wordSuggestions: WordSuggestions? = nil,
        characterWeights: [Character: Double] = [:],
        spaceWeight: Double = 0,
        reservesCandidateBar: Bool = false
    ) {
        self.layout = layout
        self.composition = composition
        self.candidates = candidates
        self.alternatives = alternatives
        self.wordSuggestions = wordSuggestions
        self.characterWeights = characterWeights
        self.spaceWeight = spaceWeight
        self.reservesCandidateBar = reservesCandidateBar
    }

    public var showsCandidateBar: Bool {
        reservesCandidateBar || !candidates.isEmpty || composition?.presentation == .bar
    }

    var markedText: String {
        composition?.presentation == .inline ? composition?.text ?? "" : ""
    }
}

public enum InputEvent: Equatable, Sendable {
    case key(KeyAction)
    case candidate(Candidate)
    case alternative(Candidate)
    case suggestion(String)
    case keepTypedWord
    /// Includes echoes of the keyboard’s own edits. Compare with the expected context.
    /// For an external change, drop composition without edits because the host has settled its marked text.
    case contextChanged
    /// On mode switch or dismissal, commit or discard pending composition and clear it from state.
    case endComposition
}

public struct InputContext: Equatable, Sendable {
    /// Host-provided context may be truncated and may include marked text.
    public var textBefore: String
    /// Event time on a monotonic clock.
    public var time: TimeInterval
    /// Optional release/commit touch coordinate in layout key-grid units.
    /// `nil` for non-touch input (VoiceOver, hardware keyboards, repeating backspace, unit tests).
    public var touchPoint: TouchPoint?

    public init(textBefore: String, time: TimeInterval, touchPoint: TouchPoint? = nil) {
        self.textBefore = textBefore
        self.time = time
        self.touchPoint = touchPoint
    }
}

/// The session owns only the active method. Load large method-specific data per instance as needed.
public protocol InputMethod {
    /// Set before the first event and on host changes. State must reflect these traits.
    var traits: HostTraits { get set }

    /// Supplied once dictionaries load. Methods without suggestions can use the default no-op.
    var autocomplete: Autocomplete? { get set }

    var state: InputMethodState { get }

    /// Return ordered inserts and deletes. The session derives marked-text edits from state.
    mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit]
}

extension InputMethod {
    public var autocomplete: Autocomplete? {
        get { nil }
        set {}
    }
}
