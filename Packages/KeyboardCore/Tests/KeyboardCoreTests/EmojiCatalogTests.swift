import Foundation
import Testing
@testable import KeyboardCore

@Test func bundledEmojiCatalogLoadsOfficialCategoriesAndMaps() {
    let catalog = EmojiCatalog.shared
    let unfiltered = EmojiCatalog.bundled(filterUnsupportedBySystemFont: false)
    #expect(catalog.sections.map(\.category) == EmojiCategory.catalogCategories)
    #expect(catalog.allEmojis.count >= 1900)
    #expect(unfiltered.keywordsByLanguage["en"]?.count == unfiltered.allEmojis.count)
    #expect(unfiltered.keywordsByLanguage["zh-Hans"]?.count == unfiltered.allEmojis.count)

    // Verify per-language emoji -> keywords structure.
    #expect(catalog.keywords(for: "😀", languageID: "en").contains("happy"))
    #expect(catalog.keywords(for: "😀", languageID: "zh-Hans").contains("笑脸"))
    #expect(catalog.keywords(for: "❤️", languageID: "en").contains("heart"))
    #expect(catalog.keywords(for: "❤️", languageID: "zh-Hans").contains("红心"))
}

@Test func latestAppleEmoji17SetIsIncludedAndSearchableInEnglishAndChinese() {
    let catalog = EmojiCatalog.shared
    let emoji17: [(emoji: String, en: String, zh: String)] = [
        ("🫪", "distorted face", "变形的脸"),
        ("🫯", "fight cloud", "打斗云团"),
        ("🫈", "bigfoot", "毛怪"),
        ("🧑‍🩰", "ballet", "芭蕾"),
        ("🫍", "orca", "虎鲸"),
        ("🛘", "landslide", "山体滑坡"),
        ("🪊", "trombone", "长号"),
        ("🪎", "treasure chest", "宝箱"),
    ]
    for item in emoji17 {
        #expect(catalog.allEmojis.contains(item.emoji), "Missing Emoji 17.0 \(item.en)")
        #expect(catalog.search(item.en, forLanguage: "en").contains(item.emoji))
        #expect(catalog.search(item.zh, forLanguage: "zh-Hans").contains(item.emoji))
        #expect(catalog.search(item.en, forLanguage: "zh-Hans").contains(item.emoji))
    }
    // Couple-with-heart composite glyphs in AppleColorEmoji are preserved.
    #expect(catalog.allEmojis.contains("👩‍❤️‍👨"))
}

@Test func englishSearchFindsEmojisByOfficialKeywords() {
    let catalog = EmojiCatalog.shared

    let happy = catalog.search("happy", forLanguage: "en")
    #expect(happy.contains("😀"))

    let heart = catalog.search("red heart", forLanguage: "en")
    #expect(heart.first == "❤️")

    let dog = catalog.search("puppy", forLanguage: "en")
    #expect(dog.contains("🐶"))

    let fire = catalog.search("fire", forLanguage: "en")
    #expect(fire.first == "🔥")
}

@Test func chineseSearchMatchesBothChineseAndEnglishKeywords() {
    let catalog = EmojiCatalog.shared
    #expect(EmojiCatalog.searchLanguageIDs(for: "zh-Hans") == ["zh-Hans", "en"])
    #expect(EmojiCatalog.searchLanguageIDs(for: "en") == ["en"])

    // Chinese keyword in Chinese mode
    let laughChinese = catalog.search("笑哭", forLanguage: "zh-Hans")
    #expect(laughChinese.contains("😂"))

    let dogChinese = catalog.search("小狗", forLanguage: "zh-Hans")
    #expect(dogChinese.contains("🐶"))

    let chinaFlag = catalog.search("中国", forLanguage: "zh-Hans")
    #expect(chinaFlag.contains("🇨🇳"))

    // English keyword also works in Chinese mode
    let heartEnglish = catalog.search("heart", forLanguage: "zh-Hans")
    #expect(heartEnglish.contains("❤️"))

    let pizzaEnglish = catalog.search("pizza", forLanguage: "zh-Hans")
    #expect(pizzaEnglish.first == "🍕")
}

@Test func searchSupportsLivePinyinCandidateExtraQueries() {
    let catalog = EmojiCatalog.shared
    let results = catalog.search("", forLanguage: "zh-Hans", extraQueries: ["笑", "小"])
    #expect(results.contains("😂") || results.contains("😀"))
}

@Test func searchInEnglishOnlyDoesNotMatchChineseKeywords() {
    let catalog = EmojiCatalog.shared
    #expect(catalog.search("小狗", forLanguage: "en").isEmpty)
}

@Test func recentsStoreDeduplicatesAndCapsOrder() {
    let suiteName = "EmojiRecentsStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = EmojiRecentsStore(defaults: defaults, maxCount: 3)
    #expect(store.load().isEmpty)

    store.record("😀")
    store.record("❤️")
    store.record("🔥")
    #expect(store.load() == ["🔥", "❤️", "😀"])

    store.record("😀")
    #expect(store.load() == ["😀", "🔥", "❤️"])

    store.record("🐶")
    #expect(store.load() == ["🐶", "😀", "🔥"])
}

@Test func bothEnglishAndNineKeyLayoutsIncludeEmojiKey() {
    let english = LatinInputMethod(layout: .englishQWERTY)
    #expect(english.state.layout.keys.contains { $0.key.action == .emoji })

    let nineKey = PinyinNineKeyInputMethod()
    #expect(nineKey.state.layout.keys.contains { $0.key.action == .emoji })
    let emojiKey = nineKey.state.layout.keys.first { $0.key.action == .emoji }
    #expect(emojiKey?.frame == CGRect(x: 3, y: 3, width: 1, height: 1))
}

@Test func textEmojiCatalogAndRecentsStoreWork() {
    let catalog = TextEmojiCatalog.shared
    #expect(catalog.sections.map(\.category) == TextEmojiCategory.catalogCategories)
    #expect(catalog.sections.allSatisfy { !$0.items.isEmpty })
    let allItems = catalog.sections.flatMap(\.items)
    #expect(allItems.contains("¯\\_(ツ)_/¯"))
    #expect(allItems.contains("(╯°□°）╯︵ ┻━┻"))
    #expect(allItems.contains("(◕‿◕✿)"))

    let suiteName = "TextEmojiRecentsStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = TextEmojiRecentsStore(defaults: defaults, maxCount: 2)
    store.record("ಠ_ಠ")
    store.record("(◕‿◕✿)")
    store.record("¯\\_(ツ)_/¯")
    #expect(store.load() == ["¯\\_(ツ)_/¯", "(◕‿◕✿)"])
}

@Test func stickerStoreRoundTripsAndDeletesCustomStickers() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("StickerStoreTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = StickerStore(directoryURL: tempDir)
    #expect(store.isAvailable)
    #expect(store.list().isEmpty)

    let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let saved = try store.save(pngData: samplePNG, id: "sample-1")
    #expect(store.list().map(\.id) == ["sample-1"])
    #expect(store.pngData(for: saved) == samplePNG)

    store.delete(id: "sample-1")
    #expect(store.list().isEmpty)
    #expect(store.pngData(for: saved) == nil)
    #expect(!BuiltInStickers.emojiStickers.isEmpty)
}
