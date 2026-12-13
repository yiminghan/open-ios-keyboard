import Foundation
import Testing
@testable import KeyboardCore

@Test func englishUserWordsStoreValidatesDeduplicatesAndUpdatesCapitalization() {
    let store = EnglishUserWordsStore()

    #expect(store.add("a") == .invalid)
    #expect(store.add("hello world") == .invalid)
    #expect(store.add("mp3") == .invalid)
    #expect(store.add("   ") == .invalid)

    #expect(store.add("  OpenKeyboard  ") == .added("OpenKeyboard"))
    #expect(store.add("OpenKeyboard") == .duplicate)
    #expect(store.add("yiming") == .added("yiming"))
    #expect(store.add("YiMing") == .updatedCase("YiMing"))
    #expect(store.add("don't've") == .added("don't've"))

    // Oldest-first in allWords (for Autocomplete), newest-first in displayWords.
    #expect(store.allWords == ["OpenKeyboard", "YiMing", "don't've"])
    #expect(store.displayWords == ["don't've", "YiMing", "OpenKeyboard"])

    // Case- and apostrophe-insensitive removal.
    store.remove("don’t’ve")
    store.remove("openkeyboard")
    #expect(store.allWords == ["YiMing"])

    store.clear()
    #expect(store.allWords.isEmpty)
}

@Test func englishUserWordsStoreSyncsBetweenKeyboardAndHostAppAndMigratesLegacyLocal() throws {
    let sharedSuite = "EnglishUserWordsStoreTests.shared.\(UUID().uuidString)"
    let localSuite = "EnglishUserWordsStoreTests.local.\(UUID().uuidString)"
    let sharedDefaults = try #require(UserDefaults(suiteName: sharedSuite))
    let localDefaults = try #require(UserDefaults(suiteName: localSuite))
    defer {
        sharedDefaults.removePersistentDomain(forName: sharedSuite)
        localDefaults.removePersistentDomain(forName: localSuite)
    }

    // Legacy words stored only in extension-local defaults before App Group sync.
    localDefaults.set(["Zylophone"], forKey: EnglishUserWordsStore.defaultStorageKey)

    let keyboardStore = EnglishUserWordsStore(sharedDefaults: sharedDefaults, localDefaults: localDefaults)
    let appStore = EnglishUserWordsStore(defaults: sharedDefaults)
    #expect(appStore.allWords == ["Zylophone"])

    // Host app adds a custom word; keyboard syncs and Autocomplete immediately recognizes it.
    #expect(appStore.add("OpenKeyboard") == .added("OpenKeyboard"))
    #expect(keyboardStore.syncFromShared())
    #expect(keyboardStore.allWords == ["Zylophone", "OpenKeyboard"])

    var autocomplete = Autocomplete(words: ["open", "keyboard"], userWords: keyboardStore.allWords)
    #expect(autocomplete.contains("OpenKeyboard"))
    #expect(autocomplete.suggestions(for: "OpenK").first == "OpenKeyboard")

    // Keyboard saves a new word via replaceAll; host app sees it after reload.
    autocomplete.addUserWord("SwiftUI")
    keyboardStore.replaceAll(autocomplete.userWords)
    appStore.reload()
    #expect(appStore.displayWords == ["SwiftUI", "OpenKeyboard", "Zylophone"])

    // Host app deletes a word; keyboard syncs the removal into both memory and localDefaults.
    appStore.remove("Zylophone")
    #expect(keyboardStore.syncFromShared())
    #expect(keyboardStore.allWords == ["OpenKeyboard", "SwiftUI"])
    #expect(EnglishUserWordsStore(defaults: localDefaults).allWords == ["OpenKeyboard", "SwiftUI"])
}

@Test func englishUserWordsStoreFallsBackToLocalDefaultsWithoutSharedAccess() throws {
    let localSuite = "EnglishUserWordsStoreTests.localOnly.\(UUID().uuidString)"
    let localDefaults = try #require(UserDefaults(suiteName: localSuite))
    defer { localDefaults.removePersistentDomain(forName: localSuite) }

    let keyboardStore = EnglishUserWordsStore(sharedDefaults: nil, localDefaults: localDefaults)
    keyboardStore.replaceAll(["LocalWord"])
    #expect(!keyboardStore.syncFromShared())
    #expect(keyboardStore.allWords == ["LocalWord"])

    let reloaded = EnglishUserWordsStore(sharedDefaults: nil, localDefaults: localDefaults)
    #expect(reloaded.allWords == ["LocalWord"])
}
