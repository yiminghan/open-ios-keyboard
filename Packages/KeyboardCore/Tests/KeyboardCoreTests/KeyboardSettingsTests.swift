import Foundation
import Testing
@testable import KeyboardCore

@Test func defaultSettingsDisableAutoShiftOnly() {
    let settings = KeyboardSettings()
    #expect(!settings.autoCapitalize)
    #expect(!settings.skipAllAutoCapitalization)
    #expect(!settings.allowsAutoShift)
    #expect(settings.allowsWordAutoCapitalization)
}

@Test func skipAllAutoCapitalizationOverridesAutoShift() {
    let shiftEnabled = KeyboardSettings(autoCapitalize: true, skipAllAutoCapitalization: false)
    #expect(shiftEnabled.allowsAutoShift)
    #expect(shiftEnabled.allowsWordAutoCapitalization)

    let skipAll = KeyboardSettings(autoCapitalize: true, skipAllAutoCapitalization: true)
    #expect(!skipAll.allowsAutoShift)
    #expect(!skipAll.allowsWordAutoCapitalization)
}

@Test func settingsRoundTripThroughUserDefaults() throws {
    let suiteName = "org.openkeyboard.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    #expect(KeyboardSettings.load(from: defaults) == KeyboardSettings())
    #expect(KeyboardSettings.load(from: nil) == KeyboardSettings())

    let updated = KeyboardSettings(autoCapitalize: true, skipAllAutoCapitalization: true)
    updated.save(to: defaults)
    #expect(KeyboardSettings.load(from: defaults) == updated)
}

@Test func derivesAppGroupIdentifierFromBundleIdentifier() {
    #expect(
        KeyboardSettings.appGroupIdentifier(forBundleIdentifier: "org.openkeyboard.OpenKeyboard")
            == "group.org.openkeyboard.OpenKeyboard"
    )
    #expect(
        KeyboardSettings.appGroupIdentifier(forBundleIdentifier: "org.openkeyboard.OpenKeyboard.Keyboard")
            == "group.org.openkeyboard.OpenKeyboard"
    )
    #expect(
        KeyboardSettings.appGroupIdentifier(forBundleIdentifier: "com.example.OpenKeyboard.Keyboard")
            == "group.com.example.OpenKeyboard"
    )
    #expect(
        KeyboardSettings.appGroupIdentifier(forBundleIdentifier: nil)
            == KeyboardSettings.defaultAppGroupIdentifier
    )
}
