/// A page of keys an input method can show. Input methods may define their
/// own pages beyond the common three.
public struct KeyboardPage: Hashable, Sendable, RawRepresentable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let letters = KeyboardPage(rawValue: "letters")
    public static let numbers = KeyboardPage(rawValue: "numbers")
    public static let symbols = KeyboardPage(rawValue: "symbols")
}

/// What a key does when pressed. The active input method decides what each
/// action means; the views only forward it.
public enum KeyAction: Hashable, Sendable {
    /// Input for the input method. For a typing keyboard this is the text to
    /// insert (letters are stored lowercase and the input method applies
    /// shift); for a composing one it is whatever code the method works in,
    /// such as "2" for the "ABC" key of a 9-key pad.
    case character(String)
    case shift
    case backspace
    case space
    case `return`
    /// Switches to another page.
    case page(KeyboardPage)
    /// Switches to the next system keyboard. The system handles the press.
    case globe
    /// Switches to the next enabled language and keyboard type of this
    /// keyboard. `KeyboardSession` handles the press; input methods never see it.
    case nextInputMode
    /// Anything else an input method needs, such as a syllable separator. Only
    /// the input method that put the key in its layout gives it a meaning.
    case custom(String)
}

/// A key as it is drawn: what it does and what it looks like right now. Input
/// methods report keys fully described, so the views need no knowledge of
/// shift states or languages.
public struct Key: Hashable, Sendable {
    public enum Label: Hashable, Sendable {
        case text(String)
        /// An SF Symbol name.
        case symbol(String)
    }

    public enum LabelSize: Hashable, Sendable {
        /// A single lowercase letter or digit.
        case large
        /// A single capital, or a few letters such as "ABC" on a 9-key pad.
        case medium
        /// A word, such as "space" or "return".
        case small
    }

    public enum Style: Hashable, Sendable {
        /// A key that types.
        case character
        /// Shift, backspace, page switches and the like.
        case modifier
        /// A key that stands out, such as a return key labeled "search".
        case prominent
    }

    public var action: KeyAction
    public var label: Label
    public var labelSize: LabelSize
    /// A small second label, such as the "2" on the "ABC" key of a 9-key pad.
    public var secondaryLabel: String?
    public var style: Style

    public init(
        action: KeyAction,
        label: Label,
        labelSize: LabelSize = .small,
        secondaryLabel: String? = nil,
        style: Style = .modifier
    ) {
        self.action = action
        self.label = label
        self.labelSize = labelSize
        self.secondaryLabel = secondaryLabel
        self.style = style
    }

    /// A key with the usual look for its action. Input methods start from this
    /// and change what their state calls for, such as a capital letter.
    public init(_ action: KeyAction) {
        self.init(action: action, label: .text(""))
        switch action {
        case .character(let character):
            label = .text(character)
            labelSize = .large
            style = .character
        case .shift:
            label = .symbol("shift")
        case .backspace:
            label = .symbol("delete.left")
        case .space:
            label = .text("space")
            style = .character
        case .return:
            label = .text("return")
        case .page(.letters):
            label = .text("ABC")
        case .page(.numbers):
            label = .text("123")
        case .page(.symbols):
            label = .text("#+=")
        case .page(let page):
            label = .text(page.rawValue)
        case .globe:
            label = .symbol("globe")
        case .nextInputMode:
            label = .symbol("character.bubble")
        case .custom(let name):
            label = .text(name)
        }
    }
}

/// A key and the room it takes up in its row, for layouts built row by row.
public struct KeySlot: Hashable, Sendable {
    public enum Width: Hashable, Sendable {
        /// A share of the row, in the layout's units.
        case units(Double)
        /// Splits whatever the fixed keys in the row leave over.
        case flexible
    }

    public var key: Key
    public var width: Width

    public init(_ key: Key, width: Width = .units(1)) {
        self.key = key
        self.width = width
    }

    public init(_ action: KeyAction, width: Width = .units(1)) {
        self.init(Key(action), width: width)
    }
}
