public struct KeyboardPage: Hashable, Sendable, RawRepresentable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let letters = KeyboardPage(rawValue: "letters")
    public static let numbers = KeyboardPage(rawValue: "numbers")
    public static let symbols = KeyboardPage(rawValue: "symbols")
}

public enum KeyAction: Hashable, Sendable {
    /// Carries unshifted text or an input code for a composing method.
    case character(String)
    case shift
    case backspace
    case space
    case `return`
    case page(KeyboardPage)
    /// Handled by the system to change keyboards.
    case globe
    /// Intercepted by the session to cycle enabled input modes.
    case nextInputMode
    case custom(String)
}

public struct Key: Hashable, Sendable {
    public enum Label: Hashable, Sendable {
        case text(String)
        /// An SF Symbol name.
        case symbol(String)
    }

    public enum LabelSize: Hashable, Sendable {
        case large
        case medium
        case small
    }

    public enum Style: Hashable, Sendable {
        case character
        case modifier
        case prominent
    }

    public var action: KeyAction
    public var label: Label
    public var labelSize: LabelSize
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
        case .custom(let actionIdentifier):
            label = .text(actionIdentifier)
        }
    }
}

public struct KeySlot: Hashable, Sendable {
    public enum Width: Hashable, Sendable {
        /// In layout grid units.
        case units(Double)
        /// Shares the width left over after fixed-width keys.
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
