import Foundation

/// Preferences shared between the host app and the keyboard extension.
public struct KeyboardSettings: Equatable, Sendable {
    public static let defaultAppGroupIdentifier = "group.org.openkeyboard.OpenKeyboard"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.settingsDidChange"

    public enum Key {
        public static let autoCapitalize = "autoCapitalize"
        public static let skipAllAutoCapitalization = "skipAllAutoCapitalization"
    }

    /// Whether the keyboard turns shift on automatically at the start of a
    /// field, sentence or word, following the text field's autocapitalization
    /// trait. Off by default.
    public var autoCapitalize: Bool

    /// Whether to skip every kind of automatic capitalization, including
    /// autocorrect and suggestions capitalizing lowercase words (such as "i"
    /// to "I", "im" to "I'm", or "monday" to "Monday"). Off by default.
    public var skipAllAutoCapitalization: Bool

    public init(
        autoCapitalize: Bool = false,
        skipAllAutoCapitalization: Bool = false
    ) {
        self.autoCapitalize = autoCapitalize
        self.skipAllAutoCapitalization = skipAllAutoCapitalization
    }

    /// Whether automatic shift is active under these settings.
    public var allowsAutoShift: Bool {
        autoCapitalize && !skipAllAutoCapitalization
    }

    /// The automatic capitalization to use in a field that asks for
    /// `fieldAutocapitalization`: none at all unless automatic shift is on.
    public func autocapitalization(forField fieldAutocapitalization: Autocapitalization) -> Autocapitalization {
        allowsAutoShift ? fieldAutocapitalization : .none
    }

    /// Whether autocorrect and suggestions may capitalize lowercase words to
    /// match their listed spelling (such as "i" -> "I" or "monday" -> "Monday").
    public var allowsWordAutoCapitalization: Bool {
        !skipAllAutoCapitalization
    }

    public static func load(from defaults: UserDefaults?) -> KeyboardSettings {
        guard let defaults else { return KeyboardSettings() }
        return KeyboardSettings(
            autoCapitalize: defaults.bool(forKey: Key.autoCapitalize),
            skipAllAutoCapitalization: defaults.bool(forKey: Key.skipAllAutoCapitalization)
        )
    }

    public func save(to defaults: UserDefaults?) {
        defaults?.set(autoCapitalize, forKey: Key.autoCapitalize)
        defaults?.set(skipAllAutoCapitalization, forKey: Key.skipAllAutoCapitalization)
    }

    /// Derives the shared App Group identifier from either the host app or
    /// keyboard extension bundle identifier.
    public static func appGroupIdentifier(forBundleIdentifier bundleIdentifier: String?) -> String {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return defaultAppGroupIdentifier
        }
        let hostIdentifier = bundleIdentifier.hasSuffix(".Keyboard")
            ? String(bundleIdentifier.dropLast(".Keyboard".count))
            : bundleIdentifier
        return "group.\(hostIdentifier)"
    }

    public static func sharedDefaults(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> UserDefaults? {
        UserDefaults(suiteName: appGroupIdentifier(forBundleIdentifier: bundleIdentifier))
    }
}
