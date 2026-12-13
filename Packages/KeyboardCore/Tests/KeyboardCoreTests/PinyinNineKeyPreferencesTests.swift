import Foundation
import Testing
@testable import KeyboardCore

private final class PreferencePadTypist {
    let store: PinyinNineKeyPreferenceStore
    let session: KeyboardSession
    var host = FakeHost()
    private var time = 0.0

    init(
        store: PinyinNineKeyPreferenceStore = PinyinNineKeyPreferenceStore(),
        includeEnglish: Bool = false
    ) {
        self.store = store
        let languages: [any Language] = includeEnglish
            ? [SimplifiedChinese(preferences: store), English()]
            : [SimplifiedChinese(preferences: store)]
        session = KeyboardSession(registry: InputModeRegistry(languages: languages))
        session.contextDidChange("")
    }

    var state: InputMethodState { session.state }
    var candidates: [String] { state.candidates.map(\.text) }
    var alternatives: [String] { state.alternatives.map(\.text) }

    func press(_ keys: KeyAction...) {
        for key in keys {
            time += 1
            host.apply(session.press(key, contextBefore: host.text, at: time))
        }
    }

    func typeDigits(_ digits: String) {
        for digit in digits {
            press(.character(String(digit)))
        }
    }

    func pick(_ text: String) throws {
        let candidate = try #require(state.candidates.first { $0.text == text })
        time += 1
        host.apply(session.select(candidate, contextBefore: host.text, at: time))
    }

    func pickAlternative(_ text: String) throws {
        let alternative = try #require(state.alternatives.first { $0.text == text })
        time += 1
        host.apply(session.selectAlternative(alternative, contextBefore: host.text, at: time))
    }
}

@Test func selectingOForKeySixIsRememberedNextTime() throws {
    let typist = PreferencePadTypist()

    // First try on key 6 (mno): default is not "o" / "哦".
    typist.typeDigits("6")
    #expect(typist.host.markedText != "o")
    #expect(typist.candidates.first != "哦")
    #expect(typist.candidates.contains("哦"))

    // Select "哦" (reading "o") directly from candidates.
    try typist.pick("哦")
    #expect(typist.host.text == "哦")
    #expect(typist.store.preference(forKey: "6")?.candidates.first?.text == "哦")
    #expect(typist.store.preference(forKey: "6")?.candidates.first?.reading == ["o"])

    // Next time key 6 is typed, "o" and "哦" come first immediately.
    typist.typeDigits("6")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")
    #expect(typist.candidates.contains("你"))

    // Pressing space commits the remembered preference.
    typist.press(.space)
    #expect(typist.host.text == "哦哦")
}

@Test func pinningOAlternativeAndCommittingWithSpaceIsRemembered() throws {
    let typist = PreferencePadTypist()

    typist.typeDigits("6")
    #expect(typist.alternatives == ["o", "n", "m"])
    try typist.pickAlternative("o")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")
    typist.press(.space)
    #expect(typist.host.text == "哦")

    // Next time typing 6 without picking an alternative remembers "o" / "哦".
    typist.typeDigits("6")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")
}

@Test func pinningOAlternativeAndCommittingLettersWithReturnRemembersReading() throws {
    let typist = PreferencePadTypist()

    typist.typeDigits("6")
    try typist.pickAlternative("o")
    typist.press(.return)
    #expect(typist.host.text == "o")

    // Next time typing 6 remembers reading "o" and promotes "o" candidates to the front.
    typist.typeDigits("6")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")
    #expect(typist.candidates.contains("你"))

    typist.press(.return)
    #expect(typist.host.text == "oo")
}

@Test func changingDecisionUpdatesPreferenceOrderAndAlternatives() throws {
    let typist = PreferencePadTypist()

    // First prefer "哦" ("o") for "6".
    typist.typeDigits("6")
    try typist.pick("哦")

    // Next prefer "吗" ("m") for "6".
    typist.typeDigits("6")
    #expect(typist.candidates.first == "哦")
    try typist.pick("吗")

    // Now "吗" ("m") leads, "哦" stays second, and "m" moves to the top of alternatives.
    typist.typeDigits("6")
    #expect(typist.host.markedText == "m")
    #expect(typist.candidates.prefix(2) == ["吗", "哦"])
    #expect(typist.alternatives.first == "m")

    // Pinning "o" and pressing Return overrides the older "吗" candidate choice.
    try typist.pickAlternative("o")
    typist.press(.return)

    typist.typeDigits("6")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")
}

@Test func preferenceIsScopedToTheSpecificDigitCombination() throws {
    let typist = PreferencePadTypist()

    // Prefer "哦" for "6".
    typist.typeDigits("6")
    try typist.pick("哦")

    // Typing "64" still resolves to "ni" / "你", and "64426" still resolves to "ni'hao" / "你好".
    typist.typeDigits("6")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")

    typist.typeDigits("4")
    #expect(typist.host.markedText == "ni")
    #expect(typist.candidates.first == "你")

    typist.typeDigits("426")
    #expect(typist.host.markedText == "ni'hao")
    #expect(typist.candidates.first == "你好")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))

    // Prefer "米" for "64".
    typist.typeDigits("64")
    try typist.pick("米")

    typist.typeDigits("64")
    #expect(typist.host.markedText == "mi")
    #expect(typist.candidates.first == "米")
    #expect(typist.alternatives.first == "mi")

    // Extending to "64426" still recommends "你好".
    typist.typeDigits("426")
    #expect(typist.host.markedText == "ni'hao")
    #expect(typist.candidates.first == "你好")
}

@Test func ambiguousMultiKeyAndUmlautCombinationsRememberDecisions() throws {
    let typist = PreferencePadTypist()

    // "32" defaults to "打"; selecting "大" promotes "大".
    typist.typeDigits("32")
    #expect(typist.candidates.first == "打")
    try typist.pick("大")

    typist.typeDigits("32")
    #expect(typist.candidates.first == "大")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))

    // "9426" defaults to "小"; selecting "西安" remembers two-syllable reading "xi'an".
    typist.typeDigits("9426")
    try typist.pick("西安")

    typist.typeDigits("9426")
    #expect(typist.host.markedText == "xi'an")
    #expect(typist.candidates.first == "西安")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))

    // "68" with umlaut reading "nü" / "女".
    typist.typeDigits("68")
    try typist.pickAlternative("nü")
    try typist.pick("女")

    typist.typeDigits("68")
    #expect(typist.host.markedText == "nü")
    #expect(typist.candidates.first == "女")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))

    // "94" with incomplete syllable reading "zh" / "中".
    typist.typeDigits("94")
    try typist.pickAlternative("zh")
    try typist.pick("中")

    typist.typeDigits("94")
    #expect(typist.host.markedText == "zh")
    #expect(typist.candidates.first == "中")
}

@Test func explicitAlternativePinStillOverridesStoredPreference() throws {
    let typist = PreferencePadTypist()

    typist.typeDigits("6")
    try typist.pick("哦")

    typist.typeDigits("6")
    #expect(typist.candidates.first == "哦")

    // Manually pinning "m" filters out "哦" even though "哦" is preferred when unpinned.
    try typist.pickAlternative("m")
    #expect(typist.host.markedText == "m")
    #expect(!typist.candidates.contains("哦"))
    #expect(typist.candidates.contains("没"))
}

@Test func cancellingAPinnedAlternativeDoesNotRecordAPreference() throws {
    let typist = PreferencePadTypist()

    typist.typeDigits("6")
    try typist.pickAlternative("o")
    #expect(typist.host.markedText == "o")
    typist.press(.backspace)
    #expect(typist.store.allPreferences.isEmpty)

    typist.typeDigits("6")
    try typist.pickAlternative("o")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))
    #expect(typist.store.allPreferences.isEmpty)

    typist.typeDigits("6")
    #expect(typist.host.markedText != "o")
    #expect(typist.candidates.first != "哦")
}

@Test func pickingALeadingCandidateLearnsItsPrefixAndKeepsComposing() throws {
    let typist = PreferencePadTypist()

    typist.typeDigits("64426")
    try typist.pick("米")
    #expect(typist.host.text == "米")
    #expect(typist.host.markedText == "hao")
    typist.press(.space)
    #expect(typist.host.text == "米好")

    // The prefix "64" learned "米", while "64426" still recommends "你好".
    typist.typeDigits("64")
    #expect(typist.host.markedText == "mi")
    #expect(typist.candidates.first == "米")

    typist.typeDigits("426")
    #expect(typist.candidates.first == "你好")
}

@Test func separatorKeyCombinationIsStoredSeparatelyFromUnseparatedDigits() throws {
    let typist = PreferencePadTypist()

    // Type "94126" (xi'an) and pick "西安".
    typist.typeDigits("94126")
    #expect(typist.host.markedText == "xi'an")
    try typist.pick("西安")

    #expect(typist.store.preference(forKey: "94'26")?.candidates.first?.text == "西安")
    #expect(typist.store.preference(forKey: "9426") == nil)

    // Unseparated "9426" still behaves normally.
    typist.typeDigits("9426")
    #expect(typist.candidates.first != "西安")
}

@Test func passiveSpaceAcceptingDefaultDoesNotPollutePreferences() {
    let typist = PreferencePadTypist()

    typist.typeDigits("64426")
    typist.press(.space)
    #expect(typist.host.text == "你好")
    #expect(typist.store.allPreferences.isEmpty)
}

@Test func preferencesSurviveSwitchingInputModes() throws {
    let store = PinyinNineKeyPreferenceStore()
    let typist = PreferencePadTypist(store: store, includeEnglish: true)

    typist.typeDigits("6")
    try typist.pick("哦")

    // Switch to English and back to Chinese 9-key.
    typist.press(.globe)
    #expect(typist.session.activeMode.id == InputModeID(language: "en", keyboardType: "qwerty"))
    typist.press(.globe)
    #expect(typist.session.activeMode.id == InputModeID(language: "zh-Hans", keyboardType: "pinyin-9key"))

    typist.typeDigits("6")
    #expect(typist.host.markedText == "o")
    #expect(typist.candidates.first == "哦")
}

@Test func preferencesPersistInUserDefaultsAcrossRestarts() throws {
    let suiteName = "PinyinNineKeyPreferencesTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    do {
        let store = PinyinNineKeyPreferenceStore(defaults: defaults)
        let typist = PreferencePadTypist(store: store)
        typist.typeDigits("6")
        try typist.pick("哦")
        typist.typeDigits("64")
        try typist.pick("米")
    }

    // Re-open with a brand-new store and session backed by the same UserDefaults.
    let reloadedStore = PinyinNineKeyPreferenceStore(defaults: defaults)
    let reloadedTypist = PreferencePadTypist(store: reloadedStore)

    reloadedTypist.typeDigits("6")
    #expect(reloadedTypist.host.markedText == "o")
    #expect(reloadedTypist.candidates.first == "哦")
    reloadedTypist.press(.custom(PinyinNineKeyInputMethod.clearKey))

    reloadedTypist.typeDigits("64")
    #expect(reloadedTypist.host.markedText == "mi")
    #expect(reloadedTypist.candidates.first == "米")
}

@Test func preferencesPersistInLocalJSONFileAcrossRestarts() throws {
    let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("pinyin-9key-prefs-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: fileURL) }

    do {
        let store = PinyinNineKeyPreferenceStore(fileURL: fileURL)
        let typist = PreferencePadTypist(store: store)
        typist.typeDigits("6")
        try typist.pick("哦")
    }

    #expect(FileManager.default.fileExists(atPath: fileURL.path))

    let reloadedStore = PinyinNineKeyPreferenceStore(fileURL: fileURL)
    let reloadedTypist = PreferencePadTypist(store: reloadedStore)

    reloadedTypist.typeDigits("6")
    #expect(reloadedTypist.host.markedText == "o")
    #expect(reloadedTypist.candidates.first == "哦")

    // Corrupted files fail gracefully without crashing.
    try Data("not valid json".utf8).write(to: fileURL)
    let fallbackStore = PinyinNineKeyPreferenceStore(fileURL: fileURL)
    #expect(fallbackStore.allPreferences.isEmpty)
}

@Test func preferenceStoreEnforcesLRUCapacityAndPerKeyCandidateLimit() {
    let store = PinyinNineKeyPreferenceStore(maxEntries: 2, maxCandidatesPerKey: 2)

    store.recordCandidate("哦", reading: ["o"], forKey: "6")
    store.recordCandidate("噢", reading: ["o"], forKey: "6")
    store.recordCandidate("喔", reading: ["o"], forKey: "6")
    #expect(store.preference(forKey: "6")?.candidates.map(\.text) == ["喔", "噢"])

    // Add a second key, refresh "6", then add a third key -> "64" is evicted, "6" stays.
    store.recordCandidate("米", reading: ["mi"], forKey: "64")
    store.recordCandidate("哦", reading: ["o"], forKey: "6")
    store.recordCandidate("大", reading: ["da"], forKey: "32")

    #expect(store.preference(forKey: "64") == nil)
    #expect(store.preference(forKey: "6")?.candidates.first?.text == "哦")
    #expect(store.preference(forKey: "32")?.candidates.first?.text == "大")

    store.removePreference(forKey: "32")
    #expect(store.preference(forKey: "32") == nil)

    store.clear()
    #expect(store.allPreferences.isEmpty)
}

@Test func syncedStoreMirrorsBetweenKeyboardAndHostAppAndRespectsAppDeletions() throws {
    let sharedSuite = "PinyinNineKeyPreferencesTests.shared.\(UUID().uuidString)"
    let localSuite = "PinyinNineKeyPreferencesTests.local.\(UUID().uuidString)"
    let sharedDefaults = try #require(UserDefaults(suiteName: sharedSuite))
    let localDefaults = try #require(UserDefaults(suiteName: localSuite))
    defer {
        sharedDefaults.removePersistentDomain(forName: sharedSuite)
        localDefaults.removePersistentDomain(forName: localSuite)
    }

    // Seed pre-existing local-only preference (simulating upgrade before App Group sync).
    let legacyLocalStore = PinyinNineKeyPreferenceStore(defaults: localDefaults)
    legacyLocalStore.recordCandidate("大", reading: ["da"], forKey: "32")

    // Keyboard opens synced store -> migrates legacy local entry into shared App Group defaults.
    let keyboardStore = PinyinNineKeyPreferenceStore(sharedDefaults: sharedDefaults, localDefaults: localDefaults)
    let typist = PreferencePadTypist(store: keyboardStore)
    let appStore = PinyinNineKeyPreferenceStore(defaults: sharedDefaults)
    #expect(appStore.preference(forKey: "32")?.candidates.first?.text == "大")

    // Keyboard learns "6" -> "哦"; host app sees it after reload, sorted most-recent first.
    typist.typeDigits("6")
    try typist.pick("哦")

    appStore.reload()
    #expect(appStore.sortedEntries().map(\.key) == ["6", "32"])
    #expect(appStore.preference(forKey: "6")?.candidates.first?.text == "哦")

    // Host app deletes "6"; keyboard syncs and immediately reverts "6" to default ranking.
    appStore.removePreference(forKey: "6")
    #expect(keyboardStore.syncFromShared())
    #expect(keyboardStore.preference(forKey: "6") == nil)
    #expect(keyboardStore.preference(forKey: "32")?.candidates.first?.text == "大")

    typist.typeDigits("6")
    #expect(typist.host.markedText != "o")
    #expect(typist.candidates.first != "哦")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))

    // Host app clears everything; keyboard syncs and clears both memory and localDefaults.
    appStore.clear()
    #expect(keyboardStore.syncFromShared())
    #expect(keyboardStore.allPreferences.isEmpty)
    #expect(PinyinNineKeyPreferenceStore(defaults: localDefaults).allPreferences.isEmpty)
}

@Test func syncedStoreFallsBackToLocalDefaultsWithoutSharedAccess() throws {
    let localSuite = "PinyinNineKeyPreferencesTests.localOnly.\(UUID().uuidString)"
    let localDefaults = try #require(UserDefaults(suiteName: localSuite))
    defer { localDefaults.removePersistentDomain(forName: localSuite) }

    let keyboardStore = PinyinNineKeyPreferenceStore(sharedDefaults: nil, localDefaults: localDefaults)
    let typist = PreferencePadTypist(store: keyboardStore)
    typist.typeDigits("6")
    try typist.pick("哦")

    #expect(!keyboardStore.syncFromShared())
    #expect(keyboardStore.preference(forKey: "6")?.candidates.first?.text == "哦")

    let reloaded = PinyinNineKeyPreferenceStore(sharedDefaults: nil, localDefaults: localDefaults)
    #expect(reloaded.preference(forKey: "6")?.candidates.first?.text == "哦")
}

