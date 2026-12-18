import Foundation
import Testing
@testable import KeyboardCore

@Test func defaultSettingsEnableAutoCapitalization() {
    let settings = KeyboardSettings()
    #expect(settings.autoCapitalize)
    #expect(!settings.skipAllAutoCapitalization)
    #expect(settings.predictiveText)
    #expect(settings.personalizedLearning)
    #expect(settings.autoSwitchForOneTimeCode)
    #expect(settings.allowsAutoShift)
    #expect(settings.allowsWordAutoCapitalization)
    #expect(settings.keyboardAlignment == .full)
    #expect(settings.keySound == .tactile)
    #expect(settings.resolvedMechanicalThemeSound == .tactile)
    #expect(settings.keySoundVolume == 0.7)
    #expect(!settings.mechanicalKeycaps)
}

@Test func mechanicalThemePersistsWhenKeySoundIsMuted() throws {
    let suiteName = "org.openkeyboard.tests.theme.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let mutedWithTheme = KeyboardSettings(
        keySound: .off,
        mechanicalKeycaps: true,
        mechanicalThemeSound: .softPebble
    )
    #expect(mutedWithTheme.resolvedMechanicalThemeSound == .softPebble)
    mutedWithTheme.save(to: defaults)

    let loaded = KeyboardSettings.load(from: defaults)
    #expect(loaded.keySound == .off)
    #expect(loaded.mechanicalThemeSound == .softPebble)
    #expect(loaded.resolvedMechanicalThemeSound == .softPebble)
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

    let updated = KeyboardSettings(
        autoCapitalize: false,
        skipAllAutoCapitalization: true,
        predictiveText: false,
        personalizedLearning: false,
        autoSwitchForOneTimeCode: false,
        keyboardAlignment: .right,
        keySound: .creamy,
        keySoundVolume: 0.25,
        mechanicalKeycaps: true,
        mechanicalThemeSound: .creamy
    )
    updated.save(to: defaults)
    #expect(KeyboardSettings.load(from: defaults) == updated)
}

@Test func alignmentStorePersistsLocallyAndSyncsSharedChanges() throws {
    let sharedSuite = "org.openkeyboard.tests.shared.\(UUID().uuidString)"
    let localSuite = "org.openkeyboard.tests.local.\(UUID().uuidString)"
    let shared = try #require(UserDefaults(suiteName: sharedSuite))
    let local = try #require(UserDefaults(suiteName: localSuite))
    defer {
        shared.removePersistentDomain(forName: sharedSuite)
        local.removePersistentDomain(forName: localSuite)
    }

    // Without shared defaults (no Allow Full Access), switches still persist in local defaults.
    var localOnly = KeyboardAlignmentStore(sharedDefaults: nil, localDefaults: local)
    #expect(localOnly.load() == .full)
    localOnly.save(.left)
    var reopenedLocalOnly = KeyboardAlignmentStore(sharedDefaults: nil, localDefaults: local)
    #expect(reopenedLocalOnly.load() == .left)
    #expect(reopenedLocalOnly.syncFromShared() == nil)

    // With shared defaults (Allow Full Access), saves sync to shared and host changes propagate back.
    var synced = KeyboardAlignmentStore(sharedDefaults: shared, localDefaults: local)
    synced.save(.right)
    #expect(KeyboardSettings.load(from: shared).keyboardAlignment == .right)
    #expect(synced.syncFromShared() == nil)

    shared.set(KeyboardAlignment.full.rawValue, forKey: KeyboardSettings.Key.keyboardAlignment)
    #expect(synced.syncFromShared() == .full)
    #expect(synced.syncFromShared() == nil)

    // Folded width persists locally and ignores out-of-range widths.
    #expect(synced.loadFoldedWidth() == nil)
    synced.saveFoldedWidth(100)
    synced.saveFoldedWidth(800)
    #expect(synced.loadFoldedWidth() == nil)
    synced.saveFoldedWidth(466)
    #expect(synced.loadFoldedWidth() == 466)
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
