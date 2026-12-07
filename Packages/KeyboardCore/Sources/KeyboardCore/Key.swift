/// A page of keys the keyboard can show.
public enum KeyboardPage: Hashable, Sendable {
    case letters
    case numbers
    case symbols
}

/// What a key does when pressed.
public enum Key: Hashable, Sendable {
    /// Inserts text. Letters are stored lowercase; the engine applies shift.
    case character(String)
    case shift
    case backspace
    case space
    case `return`
    /// Switches to another page.
    case page(KeyboardPage)
    /// Switches to the next system keyboard. The system handles the press.
    case globe
}

/// A key and the room it takes up in its row.
public struct KeySlot: Hashable, Sendable {
    public enum Width: Hashable, Sendable {
        /// A share of the row, where a full row is `KeyboardLayout.unitsPerRow`.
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
}
