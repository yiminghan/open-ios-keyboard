/// A language the keyboard can type, and the keyboard types it offers.
///
/// To add a language, add a conforming type and list it in
/// `InputModeRegistry.standard`.
public protocol Language: Sendable {
    /// A BCP 47 tag, such as "en" or "zh-Hans". Unique in a registry.
    var id: String { get }
    /// The name to show the user, in the language itself.
    var name: String { get }
    /// A label of a character or two for the key that switches input mode.
    var shortLabel: String { get }
    /// At least one, the default first.
    var keyboardTypes: [KeyboardType] { get }
}

/// One way of typing a language: a layout together with its input method,
/// such as QWERTY for English, or pinyin on a 9-key pad for Chinese.
public struct KeyboardType: Sendable {
    /// Unique within its language, such as "qwerty" or "pinyin-9key".
    public var id: String
    /// The name to show the user.
    public var name: String
    /// Replaces the language's short label, to tell apart several keyboard
    /// types of one language.
    public var shortLabel: String?
    /// Creates the input method. Called each time this keyboard type becomes
    /// active; the result is released when the user switches away.
    public var makeInputMethod: @Sendable () -> any InputMethod

    public init(
        id: String,
        name: String,
        shortLabel: String? = nil,
        makeInputMethod: @escaping @Sendable () -> any InputMethod
    ) {
        self.id = id
        self.name = name
        self.shortLabel = shortLabel
        self.makeInputMethod = makeInputMethod
    }
}

/// Names a language and keyboard type pair. Stable, so it can be saved.
public struct InputModeID: Hashable, Sendable, LosslessStringConvertible {
    public var language: String
    public var keyboardType: String

    public init(language: String, keyboardType: String) {
        self.language = language
        self.keyboardType = keyboardType
    }

    /// Parses the `description` form, "language/keyboardType".
    public init?(_ description: String) {
        let parts = description.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self.init(language: String(parts[0]), keyboardType: String(parts[1]))
    }

    public var description: String { "\(language)/\(keyboardType)" }
}

/// A language and one of its keyboard types: what the user switches between.
public struct InputMode: Sendable, Identifiable {
    public var language: any Language
    public var keyboardType: KeyboardType

    public var id: InputModeID {
        InputModeID(language: language.id, keyboardType: keyboardType.id)
    }

    public var name: String { "\(language.name) – \(keyboardType.name)" }
    public var shortLabel: String { keyboardType.shortLabel ?? language.shortLabel }
}

/// The languages the keyboard knows about.
public struct InputModeRegistry: Sendable {
    public private(set) var languages: [any Language] = []

    public init(languages: [any Language] = []) {
        languages.forEach { register($0) }
    }

    /// Adds a language, replacing any registered with the same `id`.
    public mutating func register(_ language: any Language) {
        if let index = languages.firstIndex(where: { $0.id == language.id }) {
            languages[index] = language
        } else {
            languages.append(language)
        }
    }

    /// Every language and keyboard type pair, in registration order.
    public var modes: [InputMode] {
        languages.flatMap { language in
            language.keyboardTypes.map { InputMode(language: language, keyboardType: $0) }
        }
    }

    public func mode(_ id: InputModeID) -> InputMode? {
        modes.first { $0.id == id }
    }

    /// Everything the keyboard ships with. Add new languages here.
    public static let standard = InputModeRegistry(languages: [
        English(),
        SimplifiedChinese(),
    ])
}
