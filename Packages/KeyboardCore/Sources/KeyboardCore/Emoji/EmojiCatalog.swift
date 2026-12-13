import CoreText
import Foundation

public enum EmojiCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case recents
    case smileysAndPeople
    case animalsAndNature
    case foodAndDrink
    case activities
    case travelAndPlaces
    case objects
    case symbols
    case flags

    public var id: String { rawValue }

    /// Standard ordered Unicode categories excluding the dynamic recents section.
    public static let catalogCategories: [EmojiCategory] = [
        .smileysAndPeople,
        .animalsAndNature,
        .foodAndDrink,
        .activities,
        .travelAndPlaces,
        .objects,
        .symbols,
        .flags,
    ]

    public var symbolName: String {
        switch self {
        case .recents: "clock"
        case .smileysAndPeople: "face.smiling"
        case .animalsAndNature: "pawprint"
        case .foodAndDrink: "fork.knife"
        case .activities: "figure.run"
        case .travelAndPlaces: "car"
        case .objects: "lightbulb"
        case .symbols: "number"
        case .flags: "flag"
        }
    }

    public func title(forLanguage languageID: String) -> String {
        if languageID.hasPrefix("zh") {
            switch self {
            case .recents: return "常用"
            case .smileysAndPeople: return "表情与人物"
            case .animalsAndNature: return "动物与自然"
            case .foodAndDrink: return "食物与饮料"
            case .activities: return "活动"
            case .travelAndPlaces: return "旅行与地点"
            case .objects: return "物体"
            case .symbols: return "符号"
            case .flags: return "旗帜"
            }
        }
        switch self {
        case .recents: return "Frequently Used"
        case .smileysAndPeople: return "Smileys & People"
        case .animalsAndNature: return "Animals & Nature"
        case .foodAndDrink: return "Food & Drink"
        case .activities: return "Activities"
        case .travelAndPlaces: return "Travel & Places"
        case .objects: return "Objects"
        case .symbols: return "Symbols"
        case .flags: return "Flags"
        }
    }
}

public struct EmojiCatalog: Sendable {
    public struct Section: Equatable, Sendable {
        public let category: EmojiCategory
        public let emojis: [String]

        public init(category: EmojiCategory, emojis: [String]) {
            self.category = category
            self.emojis = emojis
        }
    }

    private struct IndexedKeyword: Sendable {
        let normalized: String
        let words: [String]
        let isPrimary: Bool
    }

    public static let supportedKeywordLanguages = ["en", "zh-Hans"]

    public static let defaultPopularEmojis: [String] = [
        "😂", "❤️", "🤣", "👍", "😭", "🙏", "😘", "🥰",
        "😍", "😊", "🎉", "😁", "💕", "🥺", "😅", "🔥",
        "✨", "😉", "🤔", "😎", "🥳", "🙌", "👏", "💯",
    ]

    public static let shared: EmojiCatalog = bundled()

    public let sections: [Section]
    public let allEmojis: [String]
    /// Per-language maps of `emoji -> [keywords]`, sourced from official Unicode CLDR annotations.
    public let keywordsByLanguage: [String: [String: [String]]]

    /// Indexed parallel to `allEmojis` per language for fast allocation-light search.
    private let indexedKeywordsByLanguage: [String: [[IndexedKeyword]]]

    public init(
        sections: [Section],
        keywordsByLanguage: [String: [String: [String]]]
    ) {
        self.sections = sections
        var seen = Set<String>()
        var ordered: [String] = []
        for section in sections {
            for emoji in section.emojis where seen.insert(emoji).inserted {
                ordered.append(emoji)
            }
        }
        self.allEmojis = ordered
        self.keywordsByLanguage = keywordsByLanguage

        var indexed: [String: [[IndexedKeyword]]] = [:]
        for (languageID, map) in keywordsByLanguage {
            indexed[languageID] = ordered.map { emoji in
                guard let rawKeywords = map[emoji] else { return [] }
                return rawKeywords.enumerated().compactMap { index, keyword in
                    let normalized = Self.normalize(keyword)
                    guard !normalized.isEmpty else { return nil }
                    let words = normalized.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
                        .map(String.init)
                    return IndexedKeyword(
                        normalized: normalized,
                        words: words,
                        isPrimary: index == 0
                    )
                }
            }
        }
        self.indexedKeywordsByLanguage = indexed
    }

    public static func bundled(
        bundle: Bundle? = nil,
        filterUnsupportedBySystemFont: Bool = true
    ) -> EmojiCatalog {
        let resourceBundle = bundle ?? Bundle.module
        guard let catalogURL = resourceBundle.url(forResource: "catalog", withExtension: "json", subdirectory: "Emoji"),
              let catalogData = try? Data(contentsOf: catalogURL),
              let decodedCatalog = try? JSONDecoder().decode(RawCatalog.self, from: catalogData)
        else {
            return EmojiCatalog(sections: [], keywordsByLanguage: [:])
        }

        let emojiFont: CTFont? = filterUnsupportedBySystemFont
            ? CTFontCreateWithName("AppleColorEmoji" as CFString, 32, nil)
            : nil

        let sections: [Section] = decodedCatalog.categories.compactMap { rawCategory in
            guard let category = EmojiCategory(rawValue: rawCategory.id) else { return nil }
            let emojis = if let emojiFont {
                rawCategory.emojis.filter { Self.isSupportedByAppleColorEmoji($0, font: emojiFont) }
            } else {
                rawCategory.emojis
            }
            return Section(category: category, emojis: emojis)
        }

        var keywordsByLanguage: [String: [String: [String]]] = [:]
        let decoder = JSONDecoder()
        for languageID in supportedKeywordLanguages {
            guard let url = resourceBundle.url(
                forResource: "keywords-\(languageID)",
                withExtension: "json",
                subdirectory: "Emoji"
            ),
                  let data = try? Data(contentsOf: url),
                  let map = try? decoder.decode([String: [String]].self, from: data)
            else { continue }
            keywordsByLanguage[languageID] = map
        }

        return EmojiCatalog(sections: sections, keywordsByLanguage: keywordsByLanguage)
    }

    /// Checks whether the host OS's `AppleColorEmoji` font actually renders this emoji.
    /// Keeps older iOS versions free of missing-glyph boxes while automatically unlocking new Apple emojis on OS updates.
    public static func isSupportedByAppleColorEmoji(_ emoji: String, font: CTFont? = nil) -> Bool {
        let resolvedFont = font ?? CTFontCreateWithName("AppleColorEmoji" as CFString, 32, nil)
        let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
        let attributed = NSAttributedString(string: emoji, attributes: [fontKey: resolvedFont])
        let line = CTLineCreateWithAttributedString(attributed)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], !runs.isEmpty else { return false }

        var totalGlyphs = 0
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            totalGlyphs += count

            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            if glyphs.contains(0) { return false }

            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let runFont = attributes[kCTFontAttributeName] else { return false }
            let postScriptName = CTFontCopyPostScriptName(runFont as! CTFont) as String
            if postScriptName != "AppleColorEmoji" { return false }
        }

        if totalGlyphs == 1 {
            return true
        }
        // AppleColorEmoji composites couple-with-heart / kiss sequences (ZWJ + U+2764) as 2 emoji glyphs.
        let hasHeartZWJ = emoji.unicodeScalars.contains("\u{200D}") && emoji.unicodeScalars.contains("\u{2764}")
        return totalGlyphs > 1 && totalGlyphs <= 3 && hasHeartZWJ
    }

    /// Languages searched for a given active keyboard language.
    /// Non-English languages (such as Chinese) also include English keywords.
    public static func searchLanguageIDs(for languageID: String) -> [String] {
        if languageID == "en" {
            return ["en"]
        }
        return [languageID, "en"]
    }

    public func keywords(for emoji: String, languageID: String) -> [String] {
        keywordsByLanguage[languageID]?[emoji] ?? []
    }

    public func search(
        _ query: String,
        forLanguage languageID: String,
        extraQueries: [String] = [],
        limit: Int = 80
    ) -> [String] {
        search(
            query,
            languageIDs: Self.searchLanguageIDs(for: languageID),
            extraQueries: extraQueries,
            limit: limit
        )
    }

    public func search(
        _ query: String,
        languageIDs: [String],
        extraQueries: [String] = [],
        limit: Int = 80
    ) -> [String] {
        guard limit > 0, !allEmojis.isEmpty else { return [] }

        var uniqueLanguages: [String] = []
        for id in languageIDs where indexedKeywordsByLanguage[id] != nil && !uniqueLanguages.contains(id) {
            uniqueLanguages.append(id)
        }
        guard !uniqueLanguages.isEmpty else { return [] }

        let primaryQuery = Self.normalize(query)
        let extras = extraQueries
            .map(Self.normalize)
            .filter { !$0.isEmpty && $0 != primaryQuery }

        guard !primaryQuery.isEmpty || !extras.isEmpty else { return [] }

        let activeIndexes = uniqueLanguages.compactMap { indexedKeywordsByLanguage[$0] }
        let primaryTokens = Self.tokens(of: primaryQuery)

        var scored: [(index: Int, score: Int)] = []
        scored.reserveCapacity(min(limit, 128))

        for emojiIndex in allEmojis.indices {
            let emoji = allEmojis[emojiIndex]
            var bestScore = 0

            if !primaryQuery.isEmpty {
                bestScore = scoreEmoji(
                    emoji,
                    at: emojiIndex,
                    query: primaryQuery,
                    tokens: primaryTokens,
                    in: activeIndexes
                )
            }

            if bestScore == 0, !extras.isEmpty {
                for (extraRank, extra) in extras.enumerated() {
                    let raw = scoreEmoji(
                        emoji,
                        at: emojiIndex,
                        query: extra,
                        tokens: Self.tokens(of: extra),
                        in: activeIndexes
                    )
                    if raw > 0 {
                        // Prefer earlier candidates (e.g. top Pinyin candidate before secondary candidates).
                        let candidateScore = max(1, raw - (extraRank + 1) * 5)
                        if candidateScore > bestScore {
                            bestScore = candidateScore
                        }
                    }
                }
            }

            if bestScore > 0 {
                scored.append((emojiIndex, bestScore))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }

        return scored.prefix(limit).map { allEmojis[$0.index] }
    }

    private func scoreEmoji(
        _ emoji: String,
        at emojiIndex: Int,
        query: String,
        tokens: [String],
        in languageIndexes: [[[IndexedKeyword]]]
    ) -> Int {
        if emoji == query {
            return 1000
        }

        var directScore = 0
        for index in languageIndexes {
            let score = Self.matchSingleTerm(query, against: index[emojiIndex])
            if score > directScore {
                directScore = score
            }
        }

        guard tokens.count > 1 else {
            return directScore
        }

        // Multi-word queries (e.g. "red heart", "happy cat"): every token must match at least one keyword.
        var tokenTotal = 0
        for token in tokens {
            var tokenBest = 0
            for index in languageIndexes {
                let score = Self.matchSingleTerm(token, against: index[emojiIndex])
                if score > tokenBest {
                    tokenBest = score
                }
            }
            guard tokenBest > 0 else { return directScore }
            tokenTotal += tokenBest
        }

        let multiTokenScore = (tokenTotal / tokens.count) + 5
        return max(directScore, multiTokenScore)
    }

    private static func matchSingleTerm(_ term: String, against keywords: [IndexedKeyword]) -> Int {
        guard !term.isEmpty, !keywords.isEmpty else { return 0 }
        let allowSubstring = term.count >= 2 || term.unicodeScalars.contains { !$0.isASCII }
        var best = 0
        var primaryHasExactWord = false

        for keyword in keywords {
            let hasExactWord = keyword.words.contains(where: { $0 == term })
            if keyword.isPrimary && hasExactWord {
                primaryHasExactWord = true
            }
            let score: Int
            if keyword.normalized == term {
                score = keyword.isPrimary ? 110 : (primaryHasExactWord ? 100 : 90)
            } else if keyword.normalized.hasPrefix(term) {
                score = keyword.isPrimary ? 84 : 68
            } else if hasExactWord {
                score = keyword.isPrimary ? 96 : 74
            } else if keyword.words.contains(where: { $0.hasPrefix(term) }) {
                score = keyword.isPrimary ? 66 : 56
            } else if allowSubstring, keyword.normalized.contains(term) {
                score = keyword.isPrimary ? 46 : 38
            } else {
                score = 0
            }
            if score > best {
                best = score
                if best == 110 { break }
            }
        }
        return best
    }

    private static func normalize(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }

    private static func tokens(of normalizedQuery: String) -> [String] {
        normalizedQuery
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    private struct RawCatalog: Decodable {
        struct RawCategory: Decodable {
            let id: String
            let emojis: [String]
        }
        let categories: [RawCategory]
    }
}

public struct EmojiRecentsStore {
    public static let storageKey = "emoji.recents"
    public static let defaultMaxCount = 32

    private let defaults: UserDefaults
    private let maxCount: Int

    public init(defaults: UserDefaults = .standard, maxCount: Int = defaultMaxCount) {
        self.defaults = defaults
        self.maxCount = max(1, maxCount)
    }

    public func load() -> [String] {
        defaults.stringArray(forKey: Self.storageKey) ?? []
    }

    @discardableResult
    public func record(_ emoji: String) -> [String] {
        var recents = load()
        recents.removeAll { $0 == emoji }
        recents.insert(emoji, at: 0)
        if recents.count > maxCount {
            recents.removeLast(recents.count - maxCount)
        }
        defaults.set(recents, forKey: Self.storageKey)
        return recents
    }
}
