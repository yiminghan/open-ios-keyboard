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
    /// Intercepted by the session to cycle enabled input modes. With a single mode the host changes keyboards.
    case globe
    /// Opens or dismisses the emoji keyboard.
    case emoji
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
        case active
        case prominent
    }

    public var action: KeyAction
    public var label: Label
    public var labelSize: LabelSize
    public var secondaryLabel: String?
    public var accessibilityLabel: String?
    public var style: Style

    public init(
        action: KeyAction,
        label: Label,
        labelSize: LabelSize = .small,
        secondaryLabel: String? = nil,
        accessibilityLabel: String? = nil,
        style: Style = .modifier
    ) {
        self.action = action
        self.label = label
        self.labelSize = labelSize
        self.secondaryLabel = secondaryLabel
        self.accessibilityLabel = accessibilityLabel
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
            label = .symbol("return.left")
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
        case .emoji:
            label = .symbol("face.smiling")
            accessibilityLabel = "Emoji"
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
    /// Visual gap before this key in layout grid units; split evenly across adjacent touch frames.
    public var leadingGap: Double
    /// Visual gap after this key in layout grid units; split evenly across adjacent touch frames.
    public var trailingGap: Double

    public init(_ key: Key, width: Width = .units(1), leadingGap: Double = 0, trailingGap: Double = 0) {
        self.key = key
        self.width = width
        self.leadingGap = leadingGap
        self.trailingGap = trailingGap
    }

    public init(_ action: KeyAction, width: Width = .units(1), leadingGap: Double = 0, trailingGap: Double = 0) {
        self.init(Key(action), width: width, leadingGap: leadingGap, trailingGap: trailingGap)
    }
}
