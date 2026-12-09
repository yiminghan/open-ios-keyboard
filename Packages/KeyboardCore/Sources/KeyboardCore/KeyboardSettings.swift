import Foundation

public struct KeyboardSettings: Equatable, Sendable {
    public static let defaultAppGroupIdentifier = "group.org.openkeyboard.OpenKeyboard"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.settingsDidChange"

    public enum Key {
        public static let autoCapitalize = "autoCapitalize"
        public static let skipAllAutoCapitalization = "skipAllAutoCapitalization"
    }

    /// Enables automatic shift according to the host field’s capitalization trait.
    public var autoCapitalize: Bool

    /// Overrides automatic shift and capitalization by corrections or suggestions.
    public var skipAllAutoCapitalization: Bool

    public init(
        autoCapitalize: Bool = false,
        skipAllAutoCapitalization: Bool = false
    ) {
        self.autoCapitalize = autoCapitalize
        self.skipAllAutoCapitalization = skipAllAutoCapitalization
    }

    public var allowsAutoShift: Bool {
        autoCapitalize && !skipAllAutoCapitalization
    }

    public func autocapitalization(forField fieldAutocapitalization: Autocapitalization) -> Autocapitalization {
        allowsAutoShift ? fieldAutocapitalization : .none
    }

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

    public static func appGroupIdentifier(forBundleIdentifier bundleIdentifier: String?) -> String {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return defaultAppGroupIdentifier
        }
        let keyboardExtensionSuffix = ".Keyboard"
        let hostBundleIdentifier = bundleIdentifier.hasSuffix(keyboardExtensionSuffix)
            ? String(bundleIdentifier.dropLast(keyboardExtensionSuffix.count))
            : bundleIdentifier
        return "group.\(hostBundleIdentifier)"
    }

    public static func sharedDefaults(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> UserDefaults? {
        UserDefaults(suiteName: appGroupIdentifier(forBundleIdentifier: bundleIdentifier))
    }
}
