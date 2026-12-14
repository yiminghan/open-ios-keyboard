import CoreGraphics
import Foundation

/// Completes and corrects the current word only: no next-word prediction.
public struct Autocomplete: Sendable {
    public enum UserWordAction: Equatable, Sendable {
        case add(String)
        case remove(String)
    }

    public struct Lookup: Equatable, Sendable {
        public var suggestions: [String]
        public var autocorrection: String?

        public init(suggestions: [String], autocorrection: String?) {
            self.suggestions = suggestions
            self.autocorrection = autocorrection
        }
    }

    private struct Entry: Sendable {
        var key: String
        var word: String
        var rank: Int
        var apostropheUTF8Offset: Int?

        func hasPassedApostrophe(atUTF8Offset offset: Int) -> Bool {
            apostropheUTF8Offset.map { $0 <= offset } ?? true
        }
    }

    private struct Index: Sendable {
        private let entries: [Entry]

        init(_ entries: [Entry]) {
            self.entries = entries.sorted { $0.key < $1.key }
        }

        func entries(withPrefix prefix: String) -> ArraySlice<Entry> {
            let start = partitioningIndex { !($0.key < prefix) }
            return entries[start..<partitioningIndex { !($0.key < prefix || $0.key.hasPrefix(prefix)) }]
        }

        func entries(for key: String) -> ArraySlice<Entry> {
            let start = partitioningIndex { !($0.key < key) }
            return entries[start...].prefix { $0.key == key }
        }

        func mostCommon(for key: String) -> Entry? {
            entries(for: key).min { $0.rank < $1.rank }
        }

        func mostCommon(extending key: String) -> Entry? {
            entries(withPrefix: key).lazy.filter { $0.key != key }.min { $0.rank < $1.rank }
        }

        private func partitioningIndex(where passes: (Entry) -> Bool) -> Int {
            var low = 0
            var high = entries.count
            while low < high {
                let middle = (low + high) / 2
                if passes(entries[middle]) {
                    high = middle
                } else {
                    low = middle + 1
                }
            }
            return low
        }
    }

    private let entries: Index
    private let contractionsWithoutApostrophe: Index

    /// Oldest first. Suggested newest first, ahead of the built-in list, and never corrected.
    public var userWords: [String] {
        didSet { updateUserIndexes() }
    }

    public var autoCapitalizesWords: Bool

    private var userKeys: [String]
    private var userContractionsWithoutApostrophe: [Entry]
    private var userWordsByKey: [String: String]
    private var userContractionsByKey: [String: String]

    /// - Parameter words: Most common first, with the capitals each is written with ("I", "Monday").
    public init(words: [String], userWords: [String] = [], autoCapitalizesWords: Bool = true) {
        let entries = words.enumerated()
            .map { Entry(key: Self.key(for: $0.element), word: $0.element, rank: $0.offset) }
        self.entries = Index(entries)
        contractionsWithoutApostrophe = Index(entries.compactMap {
            Self.contractionWithoutApostrophe(key: $0.key, word: $0.word, rank: $0.rank)
        })
        self.userWords = userWords
        self.autoCapitalizesWords = autoCapitalizesWords
        userKeys = []
        userContractionsWithoutApostrophe = []
        userWordsByKey = [:]
        userContractionsByKey = [:]
        updateUserIndexes()
    }

    public func lookup(for contextBefore: String, limit: Int = 3) -> Lookup {
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty else { return Lookup(suggestions: [], autocorrection: nil) }
        let corrections = corrections(for: typed, in: contextBefore)
        let autocorrection = Self.resolvedAutocorrection(
            from: corrections,
            for: typed,
            preservesListedCapitals: autoCapitalizesWords
        )
        let suggestions = limit > 0
            ? Self.buildSuggestions(
                for: typed,
                corrections: corrections,
                entries: entries,
                userWords: userWords,
                userKeys: userKeys,
                preservesListedCapitals: autoCapitalizesWords,
                limit: limit
            )
            : []
        return Lookup(suggestions: suggestions, autocorrection: autocorrection)
    }

    /// The `autocorrection(for:)` replacement, user words, completions, then mistypings; never the word as typed.
    public func suggestions(for contextBefore: String, limit: Int = 3) -> [String] {
        guard limit > 0 else { return [] }
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty else { return [] }
        let corrections = corrections(for: typed, in: contextBefore)
        return Self.buildSuggestions(
            for: typed,
            corrections: corrections,
            entries: entries,
            userWords: userWords,
            userKeys: userKeys,
            preservesListedCapitals: autoCapitalizesWords,
            limit: limit
        )
    }

    private static func buildSuggestions(
        for typed: Substring,
        corrections: Corrections,
        entries: Index,
        userWords: [String],
        userKeys: [String],
        preservesListedCapitals: Bool,
        limit: Int
    ) -> [String] {
        let prefix = Self.key(for: typed)

        var suggestions: [String] = []
        func offer(_ match: String) {
            let word = Self.matchingCase(of: typed, match, preservesListedCapitals: preservesListedCapitals)
            if !Self.matchesIgnoringApostropheStyle(word, typed), !suggestions.contains(word) {
                suggestions.append(word)
            }
        }

        if corrections.replaceTyped, let replacement = corrections.words.first {
            offer(replacement)
        }

        for index in userKeys.indices.reversed() where userKeys[index].hasPrefix(prefix) {
            offer(userWords[index])
        }

        // One letter can match thousands of entries: repeatedly take the next most common instead of sorting.
        let matches = entries.entries(withPrefix: prefix)
        var lastRank = -1
        while suggestions.count < limit,
              let next = matches.lazy.filter({ $0.rank > lastRank }).min(by: { $0.rank < $1.rank }) {
            offer(next.word)
            lastRank = next.rank
        }

        // The likeliest correction brings its own most common completion: "thay" offers "that's" too.
        for (index, word) in corrections.words.enumerated() where suggestions.count < limit {
            offer(word)
            if index == 0, let longer = entries.mostCommon(extending: Self.key(for: word)) {
                offer(longer.word)
            }
        }
        return Array(suggestions.prefix(limit))
    }

    /// Known words only get their listed capitals ("i" -> "I") or usual apostrophe ("cant" -> "can't");
    /// others are replaced if likely mistyped, unless they look like a name or an unfinished word.
    /// Pass `isWordComplete: true` when the user commits a word (Space, Return, punctuation) to allow
    /// unknown words to autocorrect without being suppressed by longer dictionary prefixes.
    public func autocorrection(for contextBefore: String, isWordComplete: Bool = false) -> String? {
        let typed = Self.partialWord(in: contextBefore)
        let corrections = corrections(for: typed, in: contextBefore, isWordComplete: isWordComplete)
        return Self.resolvedAutocorrection(
            from: corrections,
            for: typed,
            preservesListedCapitals: autoCapitalizesWords
        )
    }

    private static func resolvedAutocorrection(
        from corrections: Corrections,
        for typed: Substring,
        preservesListedCapitals: Bool
    ) -> String? {
        guard corrections.replaceTyped, let replacement = corrections.words.first else { return nil }
        let word = Self.matchingCase(of: typed, replacement, preservesListedCapitals: preservesListedCapitals)
        return Self.matchesIgnoringApostropheStyle(word, typed) ? nil : word
    }

    public func nextCharacterWeights(for contextBefore: String) -> [Character: Double] {
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty else { return [:] }
        let prefix = Self.key(for: typed)
        let offset = prefix.utf8.count

        var weights = LetterWeights()
        for entry in entries.entries(withPrefix: prefix) {
            weights.add(Self.weight(ofRank: entry.rank), toLetterAt: offset, of: entry.key)
        }
        // Contractions also count apostrophe-less ("youl" -> "you'll"); before the apostrophe they counted above.
        for entry in contractionsWithoutApostrophe.entries(withPrefix: prefix)
        where entry.hasPassedApostrophe(atUTF8Offset: offset) {
            weights.add(Self.weight(ofRank: entry.rank), toLetterAt: offset, of: entry.key)
        }
        for key in userKeys where key.hasPrefix(prefix) {
            weights.add(Self.weight(ofRank: Self.userWordRank), toLetterAt: offset, of: key)
        }
        for entry in userContractionsWithoutApostrophe
        where entry.hasPassedApostrophe(atUTF8Offset: offset) && entry.key.hasPrefix(prefix) {
            weights.add(Self.weight(ofRank: entry.rank), toLetterAt: offset, of: entry.key)
        }
        return weights.normalized
    }

    public func contains(_ word: String) -> Bool {
        let key = Self.key(for: word)
        return !entries.entries(for: key).isEmpty || userWord(matching: key) != nil
    }

    @discardableResult
    public mutating func addUserWord(_ word: String) -> Bool {
        guard Self.isValidUserWord(word), !contains(word) else { return false }
        userWords.append(word)
        return true
    }

    public mutating func removeUserWord(_ word: String) {
        let key = Self.key(for: word)
        userWords.removeAll { Self.key(for: $0) == key }
    }

    public func userWordAction(for contextBefore: String) -> UserWordAction? {
        guard let last = contextBefore.last, !Self.isWordCharacter(last),
              let token = contextBefore.split(whereSeparator: \.isWhitespace).last,
              let word = Self.plainWord(in: token)
        else { return nil }
        if let userWord = userWord(matching: Self.key(for: word)) {
            return .remove(userWord)
        }
        return contains(word) ? nil : .add(word)
    }

    public static func partialWord(in contextBefore: String) -> Substring {
        let wordStart = contextBefore.lastIndex { !isWordCharacter($0) }
            .map(contextBefore.index(after:)) ?? contextBefore.startIndex
        // A leading apostrophe is an opening quote, not part of the word.
        return contextBefore[wordStart...].drop(while: { apostrophes.contains($0) })
    }

    /// `token` without surrounding punctuation; nil for single letters and non-words like "mp3" or "e.g".
    private static func plainWord(in token: Substring) -> String? {
        let isLetterOrNumber = { (character: Character) in character.isLetter || character.isNumber }
        guard let start = token.firstIndex(where: isLetterOrNumber),
              let end = token.lastIndex(where: isLetterOrNumber)
        else { return nil }
        let word = String(token[start...end])
        guard word.count > 1, word.allSatisfy(isWordCharacter) else { return nil }
        return word
    }

    private mutating func updateUserIndexes() {
        userKeys = userWords.map { Self.key(for: $0) }
        userContractionsWithoutApostrophe = zip(userKeys, userWords).compactMap { key, word in
            Self.contractionWithoutApostrophe(key: key, word: word, rank: Self.userWordRank)
        }
        userWordsByKey = Dictionary(zip(userKeys, userWords)) { first, _ in first }
        userContractionsByKey = Dictionary(
            userContractionsWithoutApostrophe.map { ($0.key, $0.word) }
        ) { _, newer in newer }
    }

    private static func contractionWithoutApostrophe(key: String, word: String, rank: Int) -> Entry? {
        guard let offset = firstApostropheUTF8Offset(in: key) else { return nil }
        return Entry(
            key: key.replacingOccurrences(of: "'", with: ""),
            word: word,
            rank: rank,
            apostropheUTF8Offset: offset
        )
    }

    private func userWord(matching key: String) -> String? {
        userWordsByKey[key]
    }

    private func userContraction(matching key: String) -> String? {
        userContractionsByKey[key]
    }

    private static func firstApostropheUTF8Offset(in key: String) -> Int? {
        guard let index = key.utf8.firstIndex(of: apostrophe) else { return nil }
        return key.utf8.distance(from: key.utf8.startIndex, to: index)
    }

    private static func key(for word: some StringProtocol) -> String {
        straighteningApostrophes(word.lowercased())
    }

    private static func straighteningApostrophes(_ text: some StringProtocol) -> String {
        // Checking first is much cheaper than replacing, and almost no text has a curly apostrophe.
        text.contains("’") ? text.replacingOccurrences(of: "’", with: "'") : String(text)
    }

    private static func matchingCase(
        of typed: Substring,
        _ word: String,
        preservesListedCapitals: Bool = true
    ) -> String {
        guard let first = typed.first, first.isUppercase else {
            if !preservesListedCapitals, !typed.contains(where: \.isUppercase) {
                return word.lowercased()
            }
            return word
        }
        if isMultiLetterAllCaps(typed) {
            return word.uppercased()
        }
        // "iPhone" keeps its lowercase first letter even at the start of a sentence.
        if preservesListedCapitals, word.first?.isLowercase == true, word.contains(where: \.isUppercase) {
            return word
        }
        let tail = preservesListedCapitals ? Substring(word.dropFirst()) : Substring(word.dropFirst().lowercased())
        return word.prefix(1).uppercased() + tail
    }

    private static func isMultiLetterAllCaps(_ word: some StringProtocol) -> Bool {
        let letters = word.filter(\.isLetter)
        return letters.count > 1 && letters.allSatisfy(\.isUppercase)
    }

    /// False for the tail of a token like "5mins", "@jsmith", "user_name" or "i.e.".
    private static func isStandaloneWord(_ typed: Substring, in contextBefore: String) -> Bool {
        contextBeforeWord(typed, in: contextBefore).last?.isWhitespace ?? true
    }

    private static func hasDeliberateCapital(_ typed: Substring, in contextBefore: String) -> Bool {
        guard typed.first?.isUppercase == true, !isMultiLetterAllCaps(typed) else { return false }
        let before = String(contextBeforeWord(typed, in: contextBefore))
        return !LatinInputMethod.shouldCapitalize(after: before, mode: .sentences)
    }

    private static func contextBeforeWord(_ typed: Substring, in contextBefore: String) -> Substring {
        let before = contextBefore[..<typed.startIndex]
        let end = before.lastIndex { !openingPunctuation.contains($0) }.map(before.index(after:)) ?? before.startIndex
        return before[..<end]
    }

    private static func matchesIgnoringApostropheStyle(_ word: String, _ typed: Substring) -> Bool {
        word == typed || straighteningApostrophes(word) == straighteningApostrophes(typed)
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || apostrophes.contains(character)
    }

    public static func isValidUserWord(_ word: String) -> Bool {
        word.count > 1 && word.allSatisfy(isWordCharacter)
    }

    public static func normalizedUserWordKey(_ word: String) -> String {
        key(for: word)
    }

    private static let plainVowels: Set<UInt8> = [
        UInt8(ascii: "a"), UInt8(ascii: "e"), UInt8(ascii: "i"), UInt8(ascii: "o"), UInt8(ascii: "u"),
    ]
    private static let bottomRowSpaceNeighbors: Set<UInt8> = [
        UInt8(ascii: "c"), UInt8(ascii: "v"), UInt8(ascii: "b"), UInt8(ascii: "n"), UInt8(ascii: "m"),
    ]

    private static let apostrophes: Set<Character> = ["'", "’"]
    private static let openingPunctuation: Set<Character> = ["\"", "'", "(", "[", "{", "“", "‘"]
    private static let apostrophe = UInt8(ascii: "'")
    private static let plainLetters = UInt8(ascii: "a")...UInt8(ascii: "z")

    /// Ranked with the common words, since the user went out of their way to add it.
    private static let userWordRank = 50
    private static let rankSmoothingOffset = 10
    private static let contractionDominanceRatio = 10
    /// Keys side by side are 1 apart; keys in neighboring rows a little more, as rows are staggered.
    private static let adjacentKeyMaxDistance = 1.2
}

extension Autocomplete {
    private static func weight(ofRank rank: Int) -> Double {
        1 / Double(rank + rankSmoothingOffset)
    }

    /// a–z dominate and one letter starts thousands of words, so they get an array, not a dictionary.
    private struct LetterWeights {
        private var plain = [Double](repeating: 0, count: Autocomplete.plainLetters.count)
        private var other: [Character: Double] = [:]

        mutating func add(_ weight: Double, toLetterAt offset: Int, of key: String) {
            let utf8 = key.utf8
            guard offset < utf8.count else { return }
            let index = utf8.index(utf8.startIndex, offsetBy: offset)
            let byte = utf8[index]
            if Autocomplete.plainLetters.contains(byte) {
                plain[Int(byte - Autocomplete.plainLetters.lowerBound)] += weight
            } else if byte >= 0x80, key[index].isLetter {
                other[key[index], default: 0] += weight
            }
        }

        var normalized: [Character: Double] {
            var weights = other
            for (letter, weight) in zip(Autocomplete.plainLetters, plain) where weight > 0 {
                weights[Character(UnicodeScalar(letter))] = weight
            }
            let total = weights.values.reduce(0, +)
            return weights.mapValues { $0 / total }
        }
    }
}

extension Autocomplete {
    private struct Correction {
        var word: String
        var score: Double
        var rank: Int
        var isUserWord: Bool
    }

    private struct Corrections {
        var words: [String]
        var replaceTyped: Bool

        static let none = Corrections(words: [], replaceTyped: false)
    }

    private enum Cost {
        static let repeatedLetter = 0.2
        static let swappedLetters = 0.6
        static let missingLetter = 0.9
        static let adjacentExtraLetter = 0.9
        /// Brushing an unrelated key mid-word ("fyold" -> "fold") is a real thumb slip.
        static let interiorExtraLetter = 1.15
        /// At word edges, an unrelated extra letter is more often an inflection ("learnt", "hedgehogs").
        static let edgeExtraLetter = 1.80
        /// Keeps slang like "ofc" from becoming "of".
        static let shortWordTrailingExtraLetterPenalty = 0.4
        static let wrongLetterPerKey = 0.7
        static let wrongLetterMax = 1.8
        /// Vowel confusion ("fuld" -> "fold", "definately" -> "definitely") spans wider key distances.
        static let wrongVowelMax = 1.05
        static let firstLetterPenalty = 0.2
        /// Small, so a contraction ranks just behind an otherwise equally likely plain word.
        static let missingApostrophe = 0.05
        static let unfinishedWordPenalty = 0.1
        static let missedSpace = 0.55
        static let spaceSlip = 0.85
        static let strongSingleWordMaxScore = 2.20
        static let rarityPerTenfold = 0.44

        static func rarity(ofRank rank: Int) -> Double {
            rarityPerTenfold * log10(Double(rank + rankSmoothingOffset))
        }

        static func maxScore(forLength length: Int) -> Double {
            switch length {
            case ...3: 0.25 + 0.45 * Double(length)
            case 4: 2.75
            case 5: 2.90
            default: 3.00
            }
        }
    }

    private static let minLengthForOneMistake = 3
    private static let minLengthForTwoMistakes = 4
    private static let maxLengthForTwoMistakes = 16
    private static let autoReplaceMaxRank = 12_000
    /// Listed 2-letter entries rarer than this (e.g. "mu", "ti", "om", "kt", "kn") yield to an adjacent-key
    /// ultra-common 2-letter word ("my", "to", "on", "it", "in") when typed lowercase.
    private static let rareTwoLetterOverrideMinRank = 7_500
    /// Capitalized 2-letter symbols between 5,000 and 7,500 (e.g. "Os", "Tl") also yield when overwhelmingly
    /// dominated by an adjacent-key top-45 word ("is", "to").
    private static let rareCapitalizedTwoLetterOverrideMinRank = 5_000
    private static let rareTwoLetterDominanceRatio = 500
    private static let twoLetterMaxTargetRank = 45
    private static let twoLetterMaxScore = 1.60
    /// Ultra-rare listed 3–4 letter entries (e.g. "ans", "fir", "nit", "mot", "tine") yield to a top-100
    /// adjacent-key word ("and", "for", "not", "time") when overwhelmingly dominated.
    private static let rareShortWordOverrideMinRank = 14_000
    private static let rareShortWordMaxTargetRank = 100
    private static let rareShortWordDominanceRatio = 600
    private static let rareThreeLetterMaxScore = 1.60
    private static let rareFourLetterMaxScore = 1.70
    /// Word-splitting thresholds for missed spaces ("itwas" -> "it was") and bottom-row slips ("itbis" -> "it is").
    private static let minLengthForWordSplit = 4
    private static let minLengthForSpaceSlipSplit = 5
    private static let directSplitMaxTwoLetterRank = 60
    private static let directSplitMaxWordRank = 1_000
    private static let directSplitMaxScore = 2.00
    private static let directSplitLongHalvesMaxScore = 2.30
    private static let spaceSlipMaxTwoLetterRank = 50
    private static let spaceSlipMaxWordRank = 400
    private static let spaceSlipMaxScore = 2.10

    private func corrections(
        for typed: Substring,
        in contextBefore: String,
        isWordComplete: Bool = false
    ) -> Corrections {
        guard !typed.isEmpty, Self.isStandaloneWord(typed, in: contextBefore) else { return .none }
        let key = Self.key(for: typed)
        guard userWord(matching: key) == nil else { return .none }

        if let userContraction = userContraction(matching: key) {
            return Corrections(words: [userContraction], replaceTyped: true)
        }

        let listed = entries.entries(for: key)
        if let plain = listed.min(by: { $0.rank < $1.rank }) {
            // "cant" -> "can't", but not "well" or "its".
            if let contraction = contractionsWithoutApostrophe.mostCommon(for: key),
               plain.rank >= Self.contractionDominanceRatio * max(contraction.rank, 1) {
                return Corrections(words: [contraction.word], replaceTyped: true)
            }
            if key.count == 2,
               let twoLetter = twoLetterCorrection(
                   for: key,
                   typed: typed,
                   in: contextBefore,
                   overriding: plain
               ) {
                return twoLetter
            }
            if (key.count == 3 || key.count == 4), plain.rank >= Self.rareShortWordOverrideMinRank,
               let rareOverride = rareShortWordOverride(for: key, plain: plain, typed: typed, in: contextBefore) {
                return rareOverride
            }
            // Give typed "i" its listed capitals, except for all-caps listings ("OK" is often typed
            // lowercase), words too rare for their length ("Np"), and likely prefixes ("Th").
            if autoCapitalizesWords {
                let score = Cost.rarity(ofRank: plain.rank)
                if !Self.isMultiLetterAllCaps(plain.word),
                   listed.allSatisfy({
                       !Self.matchesIgnoringApostropheStyle(Self.matchingCase(of: typed, $0.word), typed)
                   }),
                   score <= Cost.maxScore(forLength: key.count), score < unfinishedWordScore(for: key) {
                    return Corrections(words: [plain.word], replaceTyped: true)
                }
            }
            return .none
        }
        let typedHasCapital = typed.contains(where: \.isUppercase)
        if let contraction = contractionsWithoutApostrophe.mostCommon(for: key),
           Cost.missingApostrophe + Cost.rarity(ofRank: contraction.rank) <= Cost.maxScore(forLength: key.count),
           typedHasCapital || !Self.isMultiLetterAllCaps(contraction.word.prefix { !Self.apostrophes.contains($0) }) {
            return Corrections(words: [contraction.word], replaceTyped: true)
        }
        if key.count == 2, let twoLetter = twoLetterCorrection(for: key, typed: typed, in: contextBefore) {
            return twoLetter
        }

        let rawUnfinishedWordScore = unfinishedWordScore(for: key)
        let prefixSuppressionScore = isWordComplete ? .infinity : rawUnfinishedWordScore
        let nearby = nearbyWords(to: key, allowingTwoMistakes: prefixSuppressionScore == .infinity)
        let hasDeliberateCapital = Self.hasDeliberateCapital(typed, in: contextBefore)

        func canAutoReplace(_ candidate: Correction) -> Bool {
            // Never silently turn lowercase into a different proper noun/acronym ("jayden" -> "Hayden"), bar "I'…".
            let introducesCapital = !typedHasCapital && !candidate.isUserWord
                && candidate.word.contains(where: \.isUppercase)
                && !candidate.word.hasPrefix("I'")
                && !candidate.word.hasPrefix("I’")
            let isCommonEnough = candidate.isUserWord || candidate.rank < Self.autoReplaceMaxRank
            return isCommonEnough && !introducesCapital
        }

        let hasStrongSingleWord = nearby.first.map {
            canAutoReplace($0) && $0.score <= Cost.strongSingleWordMaxScore
        } ?? false

        if !hasStrongSingleWord, let split = splitCorrection(for: key), split.score < rawUnfinishedWordScore {
            let words = [split.word] + nearby.map(\.word)
            return Corrections(words: words, replaceTyped: !hasDeliberateCapital)
        }

        guard let likeliest = nearby.first else { return .none }
        let replaceTyped = likeliest.score < prefixSuppressionScore
            && canAutoReplace(likeliest)
            && !hasDeliberateCapital
        return Corrections(words: nearby.map(\.word), replaceTyped: replaceTyped)
    }

    /// How unlikely `key` is to be a prefix rather than a mistake, scored like corrections, so "hel"
    /// is left for "help" while "teh" still becomes "the" despite "Tehran". Infinite if it starts nothing.
    private func unfinishedWordScore(for key: String) -> Double {
        var rank = entries.mostCommon(extending: key)?.rank
        if userKeys.contains(where: { $0 != key && $0.hasPrefix(key) }) {
            rank = min(rank ?? .max, Self.userWordRank)
        }
        return rank.map { Cost.unfinishedWordPenalty + Cost.rarity(ofRank: $0) } ?? .infinity
    }

    private func nearbyWords(to key: String, allowingTwoMistakes: Bool) -> [Correction] {
        let typed = Array(key.utf8)
        guard typed.count >= Self.minLengthForOneMistake,
              typed.allSatisfy({ Self.plainLetters.contains($0) || $0 == Self.apostrophe })
        else { return [] }

        let maxScore = Cost.maxScore(forLength: typed.count)
        var candidates: [String: (score: Double, rank: Int, isUserWord: Bool)] = [:]
        func consider(_ candidate: [UInt8], cost: Double) {
            func record(_ word: String, rank: Int, isUserWord: Bool, extraCost: Double = 0) {
                let score = cost + extraCost + Cost.rarity(ofRank: rank)
                if score <= maxScore, score < candidates[word]?.score ?? .infinity {
                    candidates[word] = (score, rank, isUserWord)
                }
            }
            let bestPossibleScore = cost + Cost.rarity(ofRank: 0)
            guard bestPossibleScore <= maxScore else { return }
            let key = String(decoding: candidate, as: UTF8.self)
            if let entry = entries.mostCommon(for: key) {
                record(entry.word, rank: entry.rank, isUserWord: false)
            }
            if let entry = contractionsWithoutApostrophe.mostCommon(for: key) {
                record(entry.word, rank: entry.rank, isUserWord: false, extraCost: Cost.missingApostrophe)
            }
            if let userWord = userWordsByKey[key] {
                record(userWord, rank: Self.userWordRank, isUserWord: true)
            }
            if let userContraction = userContractionsByKey[key] {
                record(userContraction, rank: Self.userWordRank, isUserWord: true, extraCost: Cost.missingApostrophe)
            }
        }

        Self.forEachMistake(in: typed, consider)
        if candidates.isEmpty, allowingTwoMistakes,
           typed.count >= Self.minLengthForTwoMistakes,
           typed.count <= Self.maxLengthForTwoMistakes {
            Self.forEachPairOfMistakes(in: typed, consider)
        }
        return candidates.map {
            Correction(word: $0.key, score: $0.value.score, rank: $0.value.rank, isUserWord: $0.value.isUserWord)
        }
            .sorted { ($0.score, $0.word) < ($1.score, $1.word) }
    }

    /// Adjacent-key single-letter slips on the commonest 2-letter words ("jt" -> "it", "mu" -> "my", "tk" -> "to").
    private func twoLetterCorrection(
        for key: String,
        typed: Substring,
        in contextBefore: String,
        overriding listedEntry: Entry? = nil
    ) -> Corrections? {
        guard !Self.isMultiLetterAllCaps(typed), !Self.hasDeliberateCapital(typed, in: contextBefore) else {
            return nil
        }
        if let listedEntry, listedEntry.rank < Self.rareCapitalizedTwoLetterOverrideMinRank {
            return nil
        }
        let bytes = Array(key.utf8)
        guard bytes.count == 2, bytes.allSatisfy({ Self.plainLetters.contains($0) }) else { return nil }

        var best: Correction?
        var candidate = bytes
        for index in 0..<2 {
            let original = bytes[index]
            for neighbor in Self.neighbors(of: original) {
                candidate[index] = neighbor
                let candidateKey = String(decoding: candidate, as: UTF8.self)
                guard let entry = entries.mostCommon(for: candidateKey),
                      entry.rank < Self.twoLetterMaxTargetRank,
                      !entry.word.contains(where: \.isUppercase) else { continue }
                let score = Self.wrongLetterCost(original, insteadOf: neighbor)
                    + Self.firstLetterPenalty(at: index)
                    + Cost.rarity(ofRank: entry.rank)
                guard score <= Self.twoLetterMaxScore else { continue }
                if best == nil || (score, entry.word) < (best!.score, best!.word) {
                    best = Correction(word: entry.word, score: score, rank: entry.rank, isUserWord: false)
                }
            }
            candidate[index] = original
        }
        guard let best else { return nil }
        if let listedEntry {
            let canOverride = listedEntry.rank >= Self.rareTwoLetterOverrideMinRank
                || (listedEntry.word.contains(where: \.isUppercase)
                    && listedEntry.rank >= Self.rareTwoLetterDominanceRatio * max(best.rank, 1))
            guard canOverride else { return nil }
        }
        return Corrections(words: [best.word], replaceTyped: true)
    }

    /// Ultra-rare listed 3–4 letter entries ("ans", "fir", "nit", "mot", "tine") yielding to a top-100
    /// adjacent-key word ("and", "for", "not", "time").
    private func rareShortWordOverride(
        for key: String,
        plain: Entry,
        typed: Substring,
        in contextBefore: String
    ) -> Corrections? {
        guard !Self.isMultiLetterAllCaps(typed), !Self.hasDeliberateCapital(typed, in: contextBefore) else {
            return nil
        }
        let bytes = Array(key.utf8)
        guard bytes.count == 3 || bytes.count == 4,
              bytes.allSatisfy({ Self.plainLetters.contains($0) })
        else { return nil }

        let maxScore = bytes.count == 3 ? Self.rareThreeLetterMaxScore : Self.rareFourLetterMaxScore
        var best: Correction?
        var candidate = bytes
        for index in bytes.indices {
            let original = bytes[index]
            for neighbor in Self.neighbors(of: original) {
                candidate[index] = neighbor
                let candidateKey = String(decoding: candidate, as: UTF8.self)
                guard let entry = entries.mostCommon(for: candidateKey),
                      entry.rank < Self.rareShortWordMaxTargetRank,
                      !entry.word.contains(where: \.isUppercase),
                      plain.rank >= Self.rareShortWordDominanceRatio * max(entry.rank, 1)
                else { continue }
                let score = Self.wrongLetterCost(original, insteadOf: neighbor)
                    + Self.firstLetterPenalty(at: index)
                    + Cost.rarity(ofRank: entry.rank)
                guard score <= maxScore else { continue }
                if best == nil || (score, entry.word) < (best!.score, best!.word) {
                    best = Correction(word: entry.word, score: score, rank: entry.rank, isUserWord: false)
                }
            }
            candidate[index] = original
        }
        guard let best else { return nil }
        return Corrections(words: [best.word], replaceTyped: true)
    }

    /// Splits a run-together unknown word ("itwas" -> "it was") or replaces an interior bottom-row slip
    /// ("itbis" -> "it is") into two high-frequency words.
    private func splitCorrection(for key: String) -> Correction? {
        let bytes = Array(key.utf8)
        guard bytes.count >= Self.minLengthForWordSplit,
              bytes.allSatisfy({ Self.plainLetters.contains($0) })
        else { return nil }

        func commonHalf(_ slice: ArraySlice<UInt8>, maxTwoLetterRank: Int, maxWordRank: Int) -> Entry? {
            guard slice.count >= 2 else { return nil }
            let halfKey = String(decoding: slice, as: UTF8.self)
            guard let entry = entries.mostCommon(for: halfKey),
                  !entry.word.contains(where: \.isUppercase)
            else { return nil }
            let rankLimit = slice.count == 2 ? maxTwoLetterRank : maxWordRank
            return entry.rank < rankLimit ? entry : nil
        }

        // Prefer a direct split (keeping all typed characters) over dropping a bottom-row key.
        var bestDirect: Correction?
        for splitIndex in 2...(bytes.count - 2) {
            let leftSlice = bytes[..<splitIndex]
            let rightSlice = bytes[splitIndex...]
            guard let left = commonHalf(
                    leftSlice,
                    maxTwoLetterRank: Self.directSplitMaxTwoLetterRank,
                    maxWordRank: Self.directSplitMaxWordRank
                  ),
                  let right = commonHalf(
                    rightSlice,
                    maxTwoLetterRank: Self.directSplitMaxTwoLetterRank,
                    maxWordRank: Self.directSplitMaxWordRank
                  )
            else { continue }
            let score = Cost.missedSpace + Cost.rarity(ofRank: left.rank) + Cost.rarity(ofRank: right.rank)
            let maxScore = leftSlice.count >= 3 && rightSlice.count >= 3
                ? Self.directSplitLongHalvesMaxScore
                : Self.directSplitMaxScore
            guard score <= maxScore else { continue }
            let combined = left.word + " " + right.word
            if bestDirect == nil || (score, combined) < (bestDirect!.score, bestDirect!.word) {
                bestDirect = Correction(
                    word: combined,
                    score: score,
                    rank: max(left.rank, right.rank),
                    isUserWord: false
                )
            }
        }
        if let bestDirect {
            return bestDirect
        }

        guard bytes.count >= Self.minLengthForSpaceSlipSplit else { return nil }
        var bestSlip: Correction?
        for slipIndex in 2...(bytes.count - 3) where Self.bottomRowSpaceNeighbors.contains(bytes[slipIndex]) {
            let leftSlice = bytes[..<slipIndex]
            let rightSlice = bytes[(slipIndex + 1)...]
            guard let left = commonHalf(
                    leftSlice,
                    maxTwoLetterRank: Self.spaceSlipMaxTwoLetterRank,
                    maxWordRank: Self.spaceSlipMaxWordRank
                  ),
                  let right = commonHalf(
                    rightSlice,
                    maxTwoLetterRank: Self.spaceSlipMaxTwoLetterRank,
                    maxWordRank: Self.spaceSlipMaxWordRank
                  )
            else { continue }
            let score = Cost.spaceSlip + Cost.rarity(ofRank: left.rank) + Cost.rarity(ofRank: right.rank)
            guard score <= Self.spaceSlipMaxScore else { continue }
            let combined = left.word + " " + right.word
            if bestSlip == nil || (score, combined) < (bestSlip!.score, bestSlip!.word) {
                bestSlip = Correction(
                    word: combined,
                    score: score,
                    rank: max(left.rank, right.rank),
                    isUserWord: false
                )
            }
        }
        return bestSlip
    }

    private typealias MistakeBody = (_ candidate: [UInt8], _ cost: Double) -> Void

    private static func forEachMistake(in typed: [UInt8], _ body: MistakeBody) {
        forEachDeletion(in: typed, body)
        forEachTransposition(in: typed, body)
        forEachSubstitution(in: typed, body)
        forEachInsertion(in: typed, body)
    }

    private static func firstLetterPenalty(at index: Int) -> Double {
        index == 0 ? Cost.firstLetterPenalty : 0
    }

    private static func forEachDeletion(in typed: [UInt8], _ body: MistakeBody) {
        for index in typed.indices where index == 0 || typed[index] != typed[index - 1] {
            var candidate = typed
            candidate.remove(at: index)
            let deleted = typed[index]
            let isRepeated = index + 1 < typed.count && deleted == typed[index + 1]
            let cost: Double
            if isRepeated {
                cost = Cost.repeatedLetter
            } else {
                let nearPrevious = index > 0 && areAdjacent(deleted, typed[index - 1])
                let nearNext = index + 1 < typed.count && areAdjacent(deleted, typed[index + 1])
                if nearPrevious || nearNext {
                    let shortTrailing = typed.count <= minLengthForOneMistake && index == typed.count - 1
                        ? Cost.shortWordTrailingExtraLetterPenalty : 0
                    cost = Cost.adjacentExtraLetter + shortTrailing
                } else {
                    let isEdge = index == 0 || index == typed.count - 1
                    cost = isEdge ? Cost.edgeExtraLetter : Cost.interiorExtraLetter
                }
            }
            body(candidate, cost + firstLetterPenalty(at: index))
        }
    }

    private static func forEachTransposition(in typed: [UInt8], _ body: MistakeBody) {
        var candidate = typed
        for index in typed.indices.dropLast() where typed[index] != typed[index + 1] {
            candidate.swapAt(index, index + 1)
            body(candidate, Cost.swappedLetters)
            candidate.swapAt(index, index + 1)
        }
    }

    private static func forEachSubstitution(in typed: [UInt8], _ body: MistakeBody) {
        var candidate = typed
        for index in typed.indices where plainLetters.contains(typed[index]) {
            for letter in plainLetters where letter != typed[index] {
                candidate[index] = letter
                body(candidate, wrongLetterCost(typed[index], insteadOf: letter) + firstLetterPenalty(at: index))
            }
            candidate[index] = typed[index]
        }
    }

    private static func forEachInsertion(in typed: [UInt8], _ body: MistakeBody) {
        var candidate = typed
        candidate.insert(0, at: 0)
        for index in 0...typed.count {
            if index > 0 {
                candidate[index - 1] = typed[index - 1]
            }
            for letter in plainLetters where index == 0 || typed[index - 1] != letter {
                candidate[index] = letter
                let isRepeated = index < typed.count && typed[index] == letter
                let cost = isRepeated ? Cost.repeatedLetter : Cost.missingLetter
                body(candidate, cost + firstLetterPenalty(at: index))
            }
        }
    }

    /// Only easy pairs (two neighbor-key slips, or a doubled letter plus one mistake): all pairs is slow and noisy.
    private static func forEachPairOfMistakes(in typed: [UInt8], _ body: MistakeBody) {
        var candidate = typed
        for first in typed.indices where plainLetters.contains(typed[first]) {
            for second in typed.indices[(first + 1)...] where plainLetters.contains(typed[second]) {
                for firstLetter in neighbors(of: typed[first]) {
                    candidate[first] = firstLetter
                    let firstCost = wrongLetterCost(typed[first], insteadOf: firstLetter)
                        + firstLetterPenalty(at: first)
                    for secondLetter in neighbors(of: typed[second]) {
                        candidate[second] = secondLetter
                        // An exact doubled letter on the wrong key ("gppd") is one slip made twice;
                        // longer runs like "brrr" are deliberate.
                        let isExactDouble = second == first + 1 && typed[first] == typed[second]
                            && (first == 0 || typed[first - 1] != typed[first])
                            && (second + 1 == typed.count || typed[second + 1] != typed[second])
                        let isSameSlip = isExactDouble && firstLetter == secondLetter
                        let secondCost = isSameSlip
                            ? Cost.repeatedLetter
                            : wrongLetterCost(typed[second], insteadOf: secondLetter)
                        body(candidate, firstCost + secondCost)
                    }
                }
                candidate[second] = typed[second]
            }
            candidate[first] = typed[first]
        }

        // Only exact doubles: longer runs like "soooo" are usually deliberate and would repeat work.
        for index in typed.indices.dropFirst() where typed[index] == typed[index - 1] {
            let precededBySame = index >= 2 && typed[index - 2] == typed[index]
            let followedBySame = index + 1 < typed.count && typed[index + 1] == typed[index]
            guard !precededBySame, !followedBySame else { continue }
            var shorter = typed
            shorter.remove(at: index)
            forEachMistake(in: shorter) { body($0, $1 + Cost.repeatedLetter) }
        }
    }

    private static func areAdjacent(_ first: UInt8, _ second: UInt8) -> Bool {
        guard plainLetters.contains(first), plainLetters.contains(second) else { return false }
        return keyDistance(from: first, to: second) < adjacentKeyMaxDistance
    }

    private static func wrongLetterCost(_ typed: UInt8, insteadOf meant: UInt8) -> Double {
        let cap = plainVowels.contains(typed) && plainVowels.contains(meant)
            ? Cost.wrongVowelMax
            : Cost.wrongLetterMax
        return min(Cost.wrongLetterPerKey * keyDistance(from: typed, to: meant), cap)
    }

    private static func keyDistance(from first: UInt8, to second: UInt8) -> Double {
        let base = plainLetters.lowerBound
        return keyDistances[Int(first - base) * plainLetters.count + Int(second - base)]
    }

    private static func neighbors(of letter: UInt8) -> [UInt8] {
        neighboringLetters[Int(letter - plainLetters.lowerBound)]
    }

    /// Row-major 26×26 center distances on English QWERTY with 1×1 keys; infinite for a missing key.
    private static let keyDistances: [Double] = {
        let layout = KeyboardLayout(rows: LatinLayout.englishQWERTY.pages[.letters] ?? [])
        let frames = KeyboardGeometry.frames(
            for: layout,
            in: CGSize(width: layout.columns, height: layout.rows),
            keySpacing: .zero
        )
        var centers = [CGPoint?](repeating: nil, count: plainLetters.count)
        for frame in frames {
            guard case .character(let text) = frame.key.action, text.utf8.count == 1,
                  let letter = text.utf8.first, plainLetters.contains(letter)
            else { continue }
            let center = CGPoint(x: frame.visualFrame.midX, y: frame.visualFrame.midY)
            centers[Int(letter - plainLetters.lowerBound)] = center
        }
        return centers.flatMap { first in
            centers.map { second in
                guard let first, let second else { return Double.infinity }
                return Double(hypot(first.x - second.x, first.y - second.y))
            }
        }
    }()

    private static let neighboringLetters: [[UInt8]] = plainLetters.map { letter in
        plainLetters.filter { $0 != letter && keyDistance(from: letter, to: $0) < adjacentKeyMaxDistance }
    }
}

extension Autocomplete {
    /// The 50,000 most common American English words from `Resources/en.txt` (licensed separately:
    /// see `Resources/en-LICENSE.md`). First use takes tens of milliseconds, so load it off the main thread.
    public static let english: Autocomplete = {
        guard let url = Bundle.module.url(forResource: "en", withExtension: "txt"),
              let list = try? String(contentsOf: url, encoding: .utf8)
        else {
            // A keyboard that cannot suggest is better than one that crashes.
            return Autocomplete(words: [])
        }
        return Autocomplete(words: list.split(whereSeparator: \.isNewline).map(String.init))
    }()
}
