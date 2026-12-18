import CoreGraphics
import Foundation

public enum KeyboardAlignment: String, CaseIterable, Hashable, Sendable {
    case full
    case left
    case right
}

public struct KeyboardSettings: Equatable, Sendable {
    public static let defaultAppGroupIdentifier = "group.org.openkeyboard.OpenKeyboard"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.settingsDidChange"

    public enum Key {
        public static let autoCapitalize = "autoCapitalize"
        public static let skipAllAutoCapitalization = "skipAllAutoCapitalization"
        public static let predictiveText = "predictiveText"
        public static let personalizedLearning = "personalizedLearning"
        public static let autoSwitchForOneTimeCode = "autoSwitchForOneTimeCode"
        public static let keyboardAlignment = "keyboardAlignment"
        public static let keySound = "keySound"
        public static let keySoundVolume = "keySoundVolume"
        public static let mechanicalKeycaps = "mechanicalKeycaps"
        public static let mechanicalThemeSound = "mechanicalThemeSound"
    }

    public static let defaultAutoCapitalize = true
    public static let defaultPredictiveText = true
    public static let defaultPersonalizedLearning = true
    public static let defaultAutoSwitchForOneTimeCode = true
    public static let defaultKeySound = KeySound.tactile
    public static let defaultKeySoundVolume = 0.7
    public static let defaultMechanicalKeycaps = false

    /// Enables automatic shift according to the host field’s capitalization trait.
    public var autoCapitalize: Bool

    /// Overrides automatic shift and capitalization by corrections or suggestions.
    public var skipAllAutoCapitalization: Bool

    /// Shows next-word predictions in the suggestion bar at word boundaries.
    public var predictiveText: Bool

    /// Learns personal English phrase predictions and thumb touch offsets locally on device.
    public var personalizedLearning: Bool

    /// Switches to the next keyboard on one-time verification code fields so iOS can AutoFill SMS codes.
    public var autoSwitchForOneTimeCode: Bool

    /// Preferred horizontal alignment on wide screens.
    public var keyboardAlignment: KeyboardAlignment

    /// Switch sound played while typing.
    public var keySound: KeySound

    /// Linear gain from 0 to 1 applied to key sounds.
    public var keySoundVolume: Double

    /// Renders keys as physical mechanical keycaps styled after the selected switch.
    public var mechanicalKeycaps: Bool

    /// Preferred switch colorway for mechanical keycaps, preserved even when key sounds are muted.
    public var mechanicalThemeSound: KeySound

    public init(
        autoCapitalize: Bool = KeyboardSettings.defaultAutoCapitalize,
        skipAllAutoCapitalization: Bool = false,
        predictiveText: Bool = KeyboardSettings.defaultPredictiveText,
        personalizedLearning: Bool = KeyboardSettings.defaultPersonalizedLearning,
        autoSwitchForOneTimeCode: Bool = KeyboardSettings.defaultAutoSwitchForOneTimeCode,
        keyboardAlignment: KeyboardAlignment = .full,
        keySound: KeySound = KeyboardSettings.defaultKeySound,
        keySoundVolume: Double = KeyboardSettings.defaultKeySoundVolume,
        mechanicalKeycaps: Bool = KeyboardSettings.defaultMechanicalKeycaps,
        mechanicalThemeSound: KeySound? = nil
    ) {
        self.autoCapitalize = autoCapitalize
        self.skipAllAutoCapitalization = skipAllAutoCapitalization
        self.predictiveText = predictiveText
        self.personalizedLearning = personalizedLearning
        self.autoSwitchForOneTimeCode = autoSwitchForOneTimeCode
        self.keyboardAlignment = keyboardAlignment
        self.keySound = keySound
        self.keySoundVolume = min(max(keySoundVolume, 0), 1)
        self.mechanicalKeycaps = mechanicalKeycaps
        let fallbackTheme = keySound == .off ? KeyboardSettings.defaultKeySound : keySound
        let requestedTheme = mechanicalThemeSound ?? fallbackTheme
        self.mechanicalThemeSound = requestedTheme == .off ? fallbackTheme : requestedTheme
    }

    /// Non-`.off` switch sound used to resolve the mechanical keyboard colorway.
    public var resolvedMechanicalThemeSound: KeySound {
        if keySound != .off {
            return keySound
        }
        return mechanicalThemeSound == .off ? Self.defaultKeySound : mechanicalThemeSound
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
        let alignment = defaults.string(forKey: Key.keyboardAlignment)
            .flatMap(KeyboardAlignment.init(rawValue:)) ?? .full
        let autoCapitalize = (defaults.object(forKey: Key.autoCapitalize) as? Bool) ?? defaultAutoCapitalize
        let predictiveText = (defaults.object(forKey: Key.predictiveText) as? Bool) ?? defaultPredictiveText
        let personalizedLearning = (defaults.object(forKey: Key.personalizedLearning) as? Bool)
            ?? defaultPersonalizedLearning
        let autoSwitchForOneTimeCode = (defaults.object(forKey: Key.autoSwitchForOneTimeCode) as? Bool)
            ?? defaultAutoSwitchForOneTimeCode
        let keySound = defaults.string(forKey: Key.keySound).flatMap(KeySound.init(rawValue:)) ?? defaultKeySound
        let mechanicalThemeSound = defaults.string(forKey: Key.mechanicalThemeSound).flatMap(KeySound.init(rawValue:))
        return KeyboardSettings(
            autoCapitalize: autoCapitalize,
            skipAllAutoCapitalization: defaults.bool(forKey: Key.skipAllAutoCapitalization),
            predictiveText: predictiveText,
            personalizedLearning: personalizedLearning,
            autoSwitchForOneTimeCode: autoSwitchForOneTimeCode,
            keyboardAlignment: alignment,
            keySound: keySound,
            keySoundVolume: (defaults.object(forKey: Key.keySoundVolume) as? Double) ?? defaultKeySoundVolume,
            mechanicalKeycaps: defaults.bool(forKey: Key.mechanicalKeycaps),
            mechanicalThemeSound: mechanicalThemeSound
        )
    }

    public func save(to defaults: UserDefaults?) {
        defaults?.set(autoCapitalize, forKey: Key.autoCapitalize)
        defaults?.set(skipAllAutoCapitalization, forKey: Key.skipAllAutoCapitalization)
        defaults?.set(predictiveText, forKey: Key.predictiveText)
        defaults?.set(personalizedLearning, forKey: Key.personalizedLearning)
        defaults?.set(autoSwitchForOneTimeCode, forKey: Key.autoSwitchForOneTimeCode)
        defaults?.set(keyboardAlignment.rawValue, forKey: Key.keyboardAlignment)
        defaults?.set(keySound.rawValue, forKey: Key.keySound)
        defaults?.set(keySoundVolume, forKey: Key.keySoundVolume)
        defaults?.set(mechanicalKeycaps, forKey: Key.mechanicalKeycaps)
        defaults?.set(mechanicalThemeSound.rawValue, forKey: Key.mechanicalThemeSound)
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

/// Persists the wide-screen keyboard alignment across shared App Group defaults and extension-local defaults.
public struct KeyboardAlignmentStore {
    private static let foldedWidthKey = "keyboardFoldedWidth"

    private let sharedDefaults: UserDefaults?
    private let localDefaults: UserDefaults
    private var lastSharedValue: KeyboardAlignment?

    public init(sharedDefaults: UserDefaults?, localDefaults: UserDefaults) {
        self.sharedDefaults = sharedDefaults
        self.localDefaults = localDefaults
        self.lastSharedValue = Self.read(from: sharedDefaults)
    }

    public mutating func load() -> KeyboardAlignment {
        let shared = Self.read(from: sharedDefaults)
        lastSharedValue = shared
        if let shared {
            localDefaults.set(shared.rawValue, forKey: KeyboardSettings.Key.keyboardAlignment)
            return shared
        }
        return Self.read(from: localDefaults) ?? .full
    }

    public mutating func syncFromShared() -> KeyboardAlignment? {
        let shared = Self.read(from: sharedDefaults)
        guard shared != lastSharedValue else { return nil }
        lastSharedValue = shared
        guard let shared else { return nil }
        localDefaults.set(shared.rawValue, forKey: KeyboardSettings.Key.keyboardAlignment)
        return shared
    }

    public mutating func save(_ alignment: KeyboardAlignment) {
        localDefaults.set(alignment.rawValue, forKey: KeyboardSettings.Key.keyboardAlignment)
        sharedDefaults?.set(alignment.rawValue, forKey: KeyboardSettings.Key.keyboardAlignment)
        lastSharedValue = Self.read(from: sharedDefaults)
    }

    public func loadFoldedWidth() -> CGFloat? {
        let width = localDefaults.double(forKey: Self.foldedWidthKey)
        return width >= KeyboardGeometry.minimumOneHandedWidth ? CGFloat(width) : nil
    }

    public func saveFoldedWidth(_ width: CGFloat) {
        guard width >= KeyboardGeometry.minimumOneHandedWidth,
              width < KeyboardGeometry.minimumWideWidth else { return }
        localDefaults.set(Double(width), forKey: Self.foldedWidthKey)
    }

    private static func read(from defaults: UserDefaults?) -> KeyboardAlignment? {
        defaults?.string(forKey: KeyboardSettings.Key.keyboardAlignment)
            .flatMap(KeyboardAlignment.init(rawValue:))
    }
}
