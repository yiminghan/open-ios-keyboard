public protocol Language: Sendable {
    /// BCP 47 tag, unique in the registry.
    var id: String { get }
    /// Display name in the language itself.
    var name: String { get }
    /// One or two characters for the input-mode switch key.
    var shortLabel: String { get }
    /// At least one, with the default first.
    var keyboardTypes: [KeyboardType] { get }
}

public struct KeyboardType: Sendable {
    /// Unique within the language.
    public var id: String
    public var name: String
    public var shortLabel: String?
    /// Called on every activation. The session releases the method on switch.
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

/// A stable, persistable identifier.
public struct InputModeID: Hashable, Sendable, LosslessStringConvertible {
    public var language: String
    public var keyboardType: String

    public init(language: String, keyboardType: String) {
        self.language = language
        self.keyboardType = keyboardType
    }

    /// Parses the persisted `language/keyboardType` form.
    public init?(_ description: String) {
        let components = description.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard components.count == 2, !components[0].isEmpty, !components[1].isEmpty else { return nil }
        self.init(language: String(components[0]), keyboardType: String(components[1]))
    }

    public var description: String { "\(language)/\(keyboardType)" }
}

public struct InputMode: Sendable, Identifiable {
    public var language: any Language
    public var keyboardType: KeyboardType

    public var id: InputModeID {
        InputModeID(language: language.id, keyboardType: keyboardType.id)
    }

    public var name: String { "\(language.name) – \(keyboardType.name)" }
    public var shortLabel: String { keyboardType.shortLabel ?? language.shortLabel }
}

public struct InputModeRegistry: Sendable {
    public private(set) var languages: [any Language] = []

    public init(languages: [any Language] = []) {
        languages.forEach { register($0) }
    }

    public mutating func register(_ language: any Language) {
        if let index = languages.firstIndex(where: { $0.id == language.id }) {
            languages[index] = language
        } else {
            languages.append(language)
        }
    }

    /// In registration order.
    public var modes: [InputMode] {
        languages.flatMap { language in
            language.keyboardTypes.map { InputMode(language: language, keyboardType: $0) }
        }
    }

    public func mode(_ id: InputModeID) -> InputMode? {
        modes.first { $0.id == id }
    }

    public static let standard = InputModeRegistry(languages: [
        English(),
        SimplifiedChinese(),
    ])
}
