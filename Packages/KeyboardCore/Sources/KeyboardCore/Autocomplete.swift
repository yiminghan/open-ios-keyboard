import CoreGraphics
import Foundation

/// Suggests words for the one being typed, most likely first: the words that
/// complete it, and the words it may be a mistyping of.
///
/// It works from a ranked word list, the words the user has added and where
/// the letter keys sit, and nothing else: it does not predict the next word or
/// learn from what is typed.
public struct Autocomplete: Sendable {
    /// What the user can do with a word they have just finished typing.
    public enum UserWordAction: Equatable, Sendable {
        case add(String)
        case remove(String)
    }

    /// Suggestions and automatic correction for the word being typed, computed
    /// in a single pass.
    public struct Lookup: Equatable, Sendable {
        public var suggestions: [String]
        public var autocorrection: String?

        public init(suggestions: [String], autocorrection: String?) {
            self.suggestions = suggestions
            self.autocorrection = autocorrection
        }
    }

    private struct Entry: Sendable {
        /// What typed text is matched against: the word lowercased.
        var key: String
        var word: String
        /// Position in the word list. Lower is more common.
        var rank: Int
        /// Byte offset of the first apostrophe in the word's normalized key,
        /// for contraction index entries; -1 otherwise.
        var apostropheOffset: Int = -1
    }

    /// Entries sorted by key, so that one key is found by binary search and
    /// the keys sharing a prefix sit together.
    private struct Index: Sendable {
        private let entries: [Entry]

        init(_ entries: [Entry]) {
            self.entries = entries.sorted { $0.key < $1.key }
        }

        func entries(withPrefix prefix: String) -> ArraySlice<Entry> {
            let start = firstIndex { !($0.key < prefix) }
            return entries[start..<firstIndex { !($0.key < prefix || $0.key.hasPrefix(prefix)) }]
        }

        /// The entries with exactly this key. There is more than one when a
        /// word is listed with different capitals, such as "may" and "May".
        func entries(for key: String) -> ArraySlice<Entry> {
            let start = firstIndex { !($0.key < key) }
            return entries[start...].prefix { $0.key == key }
        }

        func mostCommon(for key: String) -> Entry? {
            entries(for: key).min { $0.rank < $1.rank }
        }

        /// Binary search for the first entry that passes a test which every
        /// entry after it passes too.
        private func firstIndex(where passes: (Entry) -> Bool) -> Int {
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
    /// The words with an apostrophe, under a key that leaves it out, so that
    /// "dont" finds "don't".
    private let contractions: Index

    /// Words the user added, oldest first. They are suggested ahead of the
    /// built-in list, newest first, and are never corrected.
    public var userWords: [String] {
        didSet { updateUserIndexes() }
    }

    /// Whether autocorrect and suggestions may capitalize lowercase words to
    /// match their listed spelling (such as "i" -> "I" or "monday" ->
    /// "Monday"). When false, lowercase input stays lowercase unless the user
    /// types a capital letter.
    public var autoCapitalizesWords: Bool

    /// The key of each of `userWords`, in the same order.
    private var userKeys: [String]
    /// User words that contain an apostrophe, keyed without it.
    private var userContractions: [(strippedKey: String, word: String, apostropheOffset: Int)]

    /// - Parameter words: The vocabulary, most common first. A word keeps the
    ///   capitals it is listed with, such as "I" or "Monday".
    public init(words: [String], userWords: [String] = [], autoCapitalizesWords: Bool = true) {
        let entries = words.enumerated()
            .map { Entry(key: Self.key(for: $0.element), word: $0.element, rank: $0.offset) }
        self.entries = Index(entries)
        contractions = Index(entries.compactMap { entry in
            guard let offset = Self.firstApostropheOffset(in: entry.key) else { return nil }
            return Entry(
                key: entry.key.replacingOccurrences(of: "'", with: ""),
                word: entry.word,
                rank: entry.rank,
                apostropheOffset: offset
            )
        })
        self.userWords = userWords
        self.autoCapitalizesWords = autoCapitalizesWords
        userKeys = []
        userContractions = []
        updateUserIndexes()
    }

    /// Suggestions and automatic correction for the word the cursor is at the
    /// end of, computed together in a single pass.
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

    /// Words for the one the cursor is at the end of, best first: the
    /// replacement `autocorrection(for:)` would make, then the words that
    /// complete what is typed, then the words it may be a mistyping of. The
    /// word as typed is left out.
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
        corrections: (words: [String], replaceTyped: Bool),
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
            if !Self.isSame(word, as: typed), !suggestions.contains(word) {
                suggestions.append(word)
            }
        }

        if corrections.replaceTyped, let replacement = corrections.words.first {
            offer(replacement)
        }

        for index in userKeys.indices.reversed() where userKeys[index].hasPrefix(prefix) {
            offer(userWords[index])
        }

        // A single letter can match thousands of entries, so rather than sort
        // them all, take the most common one that is left until there are
        // enough.
        let matches = entries.entries(withPrefix: prefix)
        var lastRank = -1
        while suggestions.count < limit,
              let next = matches.lazy.filter({ $0.rank > lastRank }).min(by: { $0.rank < $1.rank }) {
            offer(next.word)
            lastRank = next.rank
        }

        // Whatever room is left goes to the words this may be a mistyping of.
        // The likeliest brings its own most common completion, so that "thay"
        // offers "that's" as well as "that".
        for (index, word) in corrections.words.enumerated() where suggestions.count < limit {
            offer(word)
            let key = Self.key(for: word)
            if index == 0, let longer = entries.entries(withPrefix: key).lazy.filter({ $0.key != key })
                .min(by: { $0.rank < $1.rank }) {
                offer(longer.word)
            }
        }
        return Array(suggestions.prefix(limit))
    }

    /// What to replace the word the cursor is at the end of with once it is
    /// finished, or nil to leave it as typed.
    ///
    /// A word the list has, or one the user added, is left alone, apart from
    /// giving it the capitals it is listed with ("i" becomes "I") and the
    /// apostrophe it is nearly always written with ("cant" becomes "can't").
    /// Any other word is replaced when it is a likely mistyping of a known
    /// one, unless it looks like a name or the start of a longer word.
    public func autocorrection(for contextBefore: String) -> String? {
        let typed = Self.partialWord(in: contextBefore)
        let corrections = corrections(for: typed, in: contextBefore)
        return Self.resolvedAutocorrection(
            from: corrections,
            for: typed,
            preservesListedCapitals: autoCapitalizesWords
        )
    }

    private static func resolvedAutocorrection(
        from corrections: (words: [String], replaceTyped: Bool),
        for typed: Substring,
        preservesListedCapitals: Bool
    ) -> String? {
        guard corrections.replaceTyped, let replacement = corrections.words.first else { return nil }
        let word = Self.matchingCase(of: typed, replacement, preservesListedCapitals: preservesListedCapitals)
        return Self.isSame(word, as: typed) ? nil : word
    }

    /// How likely each letter is to be typed next, going by the words that
    /// what is typed so far could be the start of. The weights add up to 1.
    /// There are none when the cursor is not in a word, or in one that starts
    /// nothing known.
    public func nextCharacterWeights(for contextBefore: String) -> [Character: Double] {
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty else { return [:] }
        let prefix = Self.key(for: typed)
        let offset = prefix.utf8.count

        var weights = LetterWeights()
        for entry in entries.entries(withPrefix: prefix) {
            weights.add(Self.weight(ofRank: entry.rank), toLetterAt: offset, of: entry.key)
        }
        // Contractions are often typed without their apostrophe, so they count
        // as if they had none: "don" is on its way to "don't" and "youl" to
        // "you'll". The ones whose apostrophe is still ahead were counted
        // above, by the letter before it.
        for entry in contractions.entries(withPrefix: prefix) where entry.apostropheOffset <= offset {
            weights.add(Self.weight(ofRank: entry.rank), toLetterAt: offset, of: entry.key)
        }
        for key in userKeys where key.hasPrefix(prefix) {
            weights.add(Self.weight(ofRank: Self.userWordRank), toLetterAt: offset, of: key)
        }
        for contraction in userContractions
        where contraction.apostropheOffset <= offset && contraction.strippedKey.hasPrefix(prefix) {
            weights.add(Self.weight(ofRank: Self.userWordRank), toLetterAt: offset, of: contraction.strippedKey)
        }
        return weights.normalized
    }

    /// Whether the word is in the built-in list or the user's words, whatever
    /// its capitals.
    public func contains(_ word: String) -> Bool {
        let key = Self.key(for: word)
        return !entries.entries(for: key).isEmpty || userWord(matching: key) != nil
    }

    /// Adds a word to the user's words, unless it is already known.
    public mutating func addUserWord(_ word: String) {
        guard !contains(word) else { return }
        userWords.append(word)
    }

    public mutating func removeUserWord(_ word: String) {
        let key = Self.key(for: word)
        userWords.removeAll { Self.key(for: $0) == key }
    }

    /// What the user can do with the word they have just finished typing: add
    /// it if it is not known, or remove it if they added it earlier. There is
    /// nothing to do while a word is still being typed, or for a word from the
    /// built-in list.
    public func userWordAction(for contextBefore: String) -> UserWordAction? {
        guard let last = contextBefore.last, !Self.isWordCharacter(last),
              let token = contextBefore.split(whereSeparator: \.isWhitespace).last
        else { return nil }
        // Punctuation around the word, such as quotes or a full stop, is not
        // part of it. Anything left that is not a plain word, such as
        // "mp3" or "e.g", is not offered, and neither is a single letter.
        let isLetterOrNumber = { (character: Character) in character.isLetter || character.isNumber }
        guard let start = token.firstIndex(where: isLetterOrNumber),
              let end = token.lastIndex(where: isLetterOrNumber)
        else { return nil }
        let word = String(token[start...end])
        guard word.count > 1, word.allSatisfy(Self.isWordCharacter) else { return nil }
        if let userWord = userWord(matching: Self.key(for: word)) {
            return .remove(userWord)
        }
        return contains(word) ? nil : .add(word)
    }

    /// The word the cursor is at the end of, which is empty when the text
    /// before the cursor does not end in a word.
    public static func partialWord(in contextBefore: String) -> Substring {
        let wordStart = contextBefore.lastIndex { !isWordCharacter($0) }
            .map(contextBefore.index(after:)) ?? contextBefore.startIndex
        // A leading apostrophe is an opening quote, not part of the word.
        return contextBefore[wordStart...].drop(while: { apostrophes.contains($0) })
    }

    private mutating func updateUserIndexes() {
        userKeys = userWords.map { Self.key(for: $0) }
        userContractions = zip(userKeys, userWords).compactMap { key, word in
            guard let offset = Self.firstApostropheOffset(in: key) else { return nil }
            return (strippedKey: key.replacingOccurrences(of: "'", with: ""), word: word, apostropheOffset: offset)
        }
    }

    private func userWord(matching key: String) -> String? {
        userKeys.firstIndex(of: key).map { userWords[$0] }
    }

    private func userContraction(matching key: String) -> String? {
        userContractions.last { $0.strippedKey == key }?.word
    }

    private static func firstApostropheOffset(in key: String) -> Int? {
        guard let index = key.utf8.firstIndex(of: apostrophe) else { return nil }
        return key.utf8.distance(from: key.utf8.startIndex, to: index)
    }

    /// The form words are compared in: lowercase, with a straight apostrophe.
    private static func key(for word: some StringProtocol) -> String {
        let lowercased = word.lowercased()
        // Nearly every word has no curly apostrophe to replace, and checking
        // first is much cheaper than replacing.
        return lowercased.contains("’") ? lowercased.replacingOccurrences(of: "’", with: "'") : lowercased
    }

    /// Makes a word follow how it is being typed: "Th" gives "The" and "TH"
    /// gives "THE".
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
        if isAllCapitals(typed) {
            return word.uppercased()
        }
        // A word listed with a small first letter and capitals after it, such
        // as "iPhone", is written that way wherever it comes in a sentence.
        if preservesListedCapitals, word.first?.isLowercase == true, word.contains(where: \.isUppercase) {
            return word
        }
        let tail = preservesListedCapitals ? Substring(word.dropFirst()) : Substring(word.dropFirst().lowercased())
        return word.prefix(1).uppercased() + tail
    }

    /// Whether a word of more than one letter has all of them as capitals.
    private static func isAllCapitals(_ word: some StringProtocol) -> Bool {
        let letters = word.filter(\.isLetter)
        return letters.count > 1 && letters.allSatisfy(\.isUppercase)
    }

    /// Whether `typed` stands on its own rather than forming the tail of a
    /// non-word token such as "5mins", "@jsmith", "user_name" or "i.e.".
    private static func isStandaloneWord(_ typed: Substring, in contextBefore: String) -> Bool {
        let before = contextBefore[..<typed.startIndex]
        let trimmed = before.reversed().drop { openingPunctuation.contains($0) }
        return trimmed.first?.isWhitespace ?? true
    }

    /// Whether the word has a capital that the keyboard would not have given
    /// it: it does not start a sentence, and is not typed all in capitals.
    /// Such a word is most likely a name.
    private static func hasDeliberateCapital(_ typed: Substring, in contextBefore: String) -> Bool {
        guard typed.first?.isUppercase == true, !isAllCapitals(typed) else { return false }
        let before = contextBefore[..<typed.startIndex]
        // Opening quotes or brackets before the first word of a sentence, as
        // in `"Teh`, do not make the shift deliberate.
        let withoutOpening = String(before.reversed().drop { openingPunctuation.contains($0) }.reversed())
        return !LatinInputMethod.shouldCapitalize(after: withoutOpening, mode: .sentences)
    }

    /// Whether replacing `typed` with `word` would change nothing but the
    /// style of its apostrophes.
    private static func isSame(_ word: String, as typed: Substring) -> Bool {
        if word == typed { return true }
        let normalizedWord = word.contains("’") ? word.replacingOccurrences(of: "’", with: "'") : word
        let normalizedTyped = typed.contains("’") ? typed.replacingOccurrences(of: "’", with: "'") : String(typed)
        return normalizedWord == normalizedTyped
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || apostrophes.contains(character)
    }

    private static let apostrophes: Set<Character> = ["'", "’"]
    private static let openingPunctuation: Set<Character> = ["\"", "'", "(", "[", "{", "“", "‘"]
    private static let apostrophe = UInt8(ascii: "'")
    private static let plainLetters = UInt8(ascii: "a")...UInt8(ascii: "z")

    /// Where a user's word stands among the built-in ones: with the common
    /// words, since the user went out of their way to add it.
    private static let userWordRank = 50
}

// MARK: - Next letter

extension Autocomplete {
    /// How much a word counts towards the letter that continues it. A word
    /// counts for less the rarer it is.
    private static func weight(ofRank rank: Int) -> Double {
        1 / Double(rank + 10)
    }

    /// Adds up a weight for each letter. A single typed letter starts
    /// thousands of words, and the letters a to z are nearly all that follow,
    /// so those are kept in an array rather than looked up in a dictionary.
    private struct LetterWeights {
        private var plain = [Double](repeating: 0, count: Autocomplete.plainLetters.count)
        private var other: [Character: Double] = [:]

        /// Does nothing if the key is too short or has no letter there.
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

        /// The share of the total that each letter with any weight has.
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

// MARK: - Corrections

extension Autocomplete {
    /// A known word that what was typed may be meant to be.
    private struct Correction {
        var word: String
        /// How unlikely the word is to be what was meant: the cost of the
        /// typing mistakes that would explain it, plus more the rarer the
        /// word is. Lower is better.
        var score: Double
        var rank: Int
        var isUserWord: Bool
    }

    /// What each kind of typing mistake costs. A mistake that is easy to make
    /// costs less, so the words it leads to are likelier corrections.
    private enum Cost {
        /// A letter typed once too often or once too few: "helllo", "helo".
        static let repeatedLetter = 0.2
        /// Two letters the wrong way round: "teh".
        static let swappedLetters = 0.6
        /// A letter missing ("tht") or an extra letter typed on a key next to
        /// one of its neighbors ("thje", "thayts").
        static let strayLetter = 0.9
        /// An extra letter whose key is not next to either neighbor: rarely a
        /// fat-finger slip, more often an inflection or compound ("learnt",
        /// "refactor", "hedgehogs").
        static let unrelatedExtraLetter = 1.75
        /// Added when dropping the final letter of a short three-letter word,
        /// so slang like "ofc" does not become "of".
        static let shortTrailingExtraLetter = 0.4
        /// A wrong letter costs this for each key it is away from the right
        /// one, since the key next to the right one is an easy slip and one
        /// across the keyboard is not, up to `wrongLetterLimit`.
        static let wrongLetterPerKey = 0.7
        static let wrongLetterLimit = 1.6
        /// Added when the mistake is in the first letter, which people
        /// rarely get wrong.
        static let firstLetter = 0.4
        /// Added for a word with an apostrophe that was typed without it.
        /// Small, so that a contraction ranks just behind a plain word that
        /// is otherwise as likely.
        static let missingApostrophe = 0.05
        /// What it costs to have stopped before the end of a word.
        static let unfinishedWord = 0.1
        /// How much a tenfold drop in how common a word is costs.
        static let rarity = 0.44

        static func rarity(ofRank rank: Int) -> Double {
            rarity * log10(Double(rank + 10))
        }

        /// The highest score a correction of a word this long can have and
        /// still be offered. A short word has less to go on, so it needs a
        /// likelier correction.
        static func limit(forLength length: Int) -> Double {
            min(0.25 + 0.45 * Double(length), 3)
        }
    }

    /// The fewest letters a word needs before a mistyping is looked for, and
    /// the length bounds for trying two mistakes.
    private static let lengthForOneMistake = 3
    private static let lengthForTwoMistakes = 4
    private static let maxLengthForTwoMistakes = 16
    /// Only reasonably common built-in words silently replace a mistyped word
    /// on space; rarer candidates can still appear as tappable suggestions.
    private static let autoReplaceMaxRank = 2_500

    /// The words `typed` may be meant to be, likeliest first, and whether the
    /// first of them should replace it without the user asking.
    private func corrections(
        for typed: Substring,
        in contextBefore: String
    ) -> (words: [String], replaceTyped: Bool) {
        let nothing = (words: [String](), replaceTyped: false)
        guard !typed.isEmpty, Self.isStandaloneWord(typed, in: contextBefore) else { return nothing }
        let key = Self.key(for: typed)
        guard userWord(matching: key) == nil else { return nothing }

        if let userContraction = userContraction(matching: key) {
            return ([userContraction], true)
        }

        let listed = entries.entries(for: key)
        if let plain = listed.min(by: { $0.rank < $1.rank }) {
            // A word typed with capitals that no listing of it has: "i". One
            // listed all in capitals, such as "OK", is as often typed without
            // them, so it is left alone. So is one too rare for its length,
            // such as "Np", and one likelier to be the start of another word,
            // such as "Th".
            if autoCapitalizesWords {
                let score = Cost.rarity(ofRank: plain.rank)
                if !Self.isAllCapitals(plain.word),
                   listed.allSatisfy({ !Self.isSame(Self.matchingCase(of: typed, $0.word), as: typed) }),
                   score <= Cost.limit(forLength: key.count), score < unfinishedWordScore(for: key) {
                    return ([plain.word], true)
                }
            }
            // A word that is far more often the contraction it spells without
            // its apostrophe: "cant", but not "well" or "its".
            if let contraction = contractions.mostCommon(for: key), plain.rank >= 10 * max(contraction.rank, 1) {
                return ([contraction.word], true)
            }
            return nothing
        }
        let typedHasCapital = typed.contains(where: \.isUppercase)
        if let contraction = contractions.mostCommon(for: key),
           typedHasCapital || !Self.isAllCapitals(contraction.word.prefix { !Self.apostrophes.contains($0) }) {
            return ([contraction.word], true)
        }

        let unfinishedWordScore = unfinishedWordScore(for: key)
        let nearby = nearbyWords(to: key, allowingTwoMistakes: unfinishedWordScore == .infinity)
        guard let likeliest = nearby.first else { return nothing }
        // A lowercase mistyping should not silently turn into a built-in
        // proper noun or acronym with different letters (such as "https" ->
        // "HTTP" or "jayden" -> "Hayden"), apart from contractions of "I".
        let introducesCapital = !typedHasCapital && !likeliest.isUserWord
            && likeliest.word.contains(where: \.isUppercase)
            && !likeliest.word.hasPrefix("I'")
            && !likeliest.word.hasPrefix("I’")
        let isCommonEnough = likeliest.isUserWord || likeliest.rank < Self.autoReplaceMaxRank
        let replaceTyped = likeliest.score < unfinishedWordScore
            && isCommonEnough
            && !Self.hasDeliberateCapital(typed, in: contextBefore)
            && !introducesCapital
        return (nearby.map(\.word), replaceTyped)
    }

    /// How unlikely it is that `key` is the start of a longer word rather
    /// than a mistake, on the scale corrections are scored on. It goes by
    /// the most common word that starts with it, and is infinite when there
    /// is none. So "hel" is left alone for "help", while "teh" becomes "the"
    /// in spite of "Tehran".
    private func unfinishedWordScore(for key: String) -> Double {
        var rank = entries.entries(withPrefix: key).lazy.filter { $0.key != key }.map(\.rank).min()
        if userKeys.contains(where: { $0 != key && $0.hasPrefix(key) }) {
            rank = min(rank ?? .max, Self.userWordRank)
        }
        return rank.map { Cost.unfinishedWord + Cost.rarity(ofRank: $0) } ?? .infinity
    }

    /// The known words within a typing mistake of `key`, likeliest first,
    /// leaving out those too unlikely to offer. If there are none, and two
    /// mistakes are allowed, the words two mistakes away are looked for.
    ///
    /// Mistakes are tried on the letters a to z, which are the ones on the
    /// keys, so a key with anything else in it has no nearby words.
    private func nearbyWords(to key: String, allowingTwoMistakes: Bool) -> [Correction] {
        let typed = Array(key.utf8)
        guard typed.count >= Self.lengthForOneMistake,
              typed.allSatisfy({ Self.plainLetters.contains($0) || $0 == Self.apostrophe })
        else { return [] }

        let limit = Cost.limit(forLength: typed.count)
        let userWordsByKey = Dictionary(zip(userKeys, userWords)) { first, _ in first }
        let userContractionsByKey = Dictionary(
            userContractions.map { ($0.strippedKey, $0.word) }
        ) { _, newer in newer }
        var candidates: [String: (score: Double, rank: Int, isUserWord: Bool)] = [:]
        func consider(_ candidate: [UInt8], cost: Double) {
            func record(_ word: String, rank: Int, isUserWord: Bool, extraCost: Double = 0) {
                let score = cost + extraCost + Cost.rarity(ofRank: rank)
                if score <= limit, score < candidates[word]?.score ?? .infinity {
                    candidates[word] = (score, rank, isUserWord)
                }
            }
            // No word is common enough to make up for mistakes this costly.
            guard cost + Cost.rarity(ofRank: 0) <= limit else { return }
            let key = String(decoding: candidate, as: UTF8.self)
            if let entry = entries.mostCommon(for: key) {
                record(entry.word, rank: entry.rank, isUserWord: false)
            }
            if let entry = contractions.mostCommon(for: key) {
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
           typed.count >= Self.lengthForTwoMistakes,
           typed.count <= Self.maxLengthForTwoMistakes {
            Self.forEachPairOfMistakes(in: typed, consider)
        }
        return candidates.map {
            Correction(word: $0.key, score: $0.value.score, rank: $0.value.rank, isUserWord: $0.value.isUserWord)
        }
            .sorted { ($0.score, $0.word) < ($1.score, $1.word) }
    }

    /// Calls `body` with each key that `typed` would be one typing mistake
    /// away from, and what that mistake costs.
    private static func forEachMistake(in typed: [UInt8], _ body: (_ candidate: [UInt8], _ cost: Double) -> Void) {
        func firstLetterCost(at index: Int) -> Double {
            index == 0 ? Cost.firstLetter : 0
        }

        // A letter that should not be there. Taking either of two letters
        // that are the same gives the same word, so only the first is taken.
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
                    let shortTrailing = typed.count <= lengthForOneMistake && index == typed.count - 1
                        ? Cost.shortTrailingExtraLetter : 0
                    cost = Cost.strayLetter + shortTrailing
                } else {
                    cost = Cost.unrelatedExtraLetter
                }
            }
            body(candidate, cost + firstLetterCost(at: index))
        }

        // Two letters the wrong way round.
        var candidate = typed
        for index in typed.indices.dropLast() where typed[index] != typed[index + 1] {
            candidate.swapAt(index, index + 1)
            body(candidate, Cost.swappedLetters)
            candidate.swapAt(index, index + 1)
        }

        // A wrong letter.
        for index in typed.indices where plainLetters.contains(typed[index]) {
            for letter in plainLetters where letter != typed[index] {
                candidate[index] = letter
                body(candidate, wrongLetterCost(typed[index], insteadOf: letter) + firstLetterCost(at: index))
            }
            candidate[index] = typed[index]
        }

        // A missing letter. The gap for it starts at the front and moves back
        // one place at a time. Like taking a letter out, repeating a letter
        // gives the same word on either side of it, so only one is tried.
        candidate.insert(0, at: 0)
        for index in 0...typed.count {
            if index > 0 {
                candidate[index - 1] = typed[index - 1]
            }
            for letter in plainLetters where index == 0 || typed[index - 1] != letter {
                candidate[index] = letter
                let isRepeated = index < typed.count && typed[index] == letter
                body(candidate, (isRepeated ? Cost.repeatedLetter : Cost.strayLetter) + firstLetterCost(at: index))
            }
        }
    }

    /// Calls `body` with keys that `typed` would be two typing mistakes away
    /// from. Trying every pair of mistakes would take too long and find too
    /// many unlikely words, so only the pairs that are easy to make are
    /// tried: two letters each swapped for a neighboring key, and a doubled
    /// letter along with any one other mistake.
    private static func forEachPairOfMistakes(
        in typed: [UInt8],
        _ body: (_ candidate: [UInt8], _ cost: Double) -> Void
    ) {
        var candidate = typed
        for first in typed.indices where plainLetters.contains(typed[first]) {
            for second in typed.indices[(first + 1)...] where plainLetters.contains(typed[second]) {
                for firstLetter in neighbors(of: typed[first]) {
                    candidate[first] = firstLetter
                    let firstCost = wrongLetterCost(typed[first], insteadOf: firstLetter)
                        + (first == 0 ? Cost.firstLetter : 0)
                    for secondLetter in neighbors(of: typed[second]) {
                        candidate[second] = secondLetter
                        // A doubled letter typed on the wrong key, as in
                        // "gppd", is one slip made twice rather than two.
                        let isSameSlip = second == first + 1 && typed[first] == typed[second]
                            && firstLetter == secondLetter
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

        // Only collapse a doubled letter (a run of exactly two), not an
        // elongated run like "soooo", which is usually deliberate and would
        // otherwise repeat identical work across every index of the run.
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
        return keyDistance(from: first, to: second) < 1.2
    }

    private static func wrongLetterCost(_ typed: UInt8, insteadOf meant: UInt8) -> Double {
        min(Cost.wrongLetterPerKey * keyDistance(from: typed, to: meant), Cost.wrongLetterLimit)
    }

    /// How far apart two letter keys are, in keys.
    private static func keyDistance(from first: UInt8, to second: UInt8) -> Double {
        let base = plainLetters.lowerBound
        return keyDistances[Int(first - base) * plainLetters.count + Int(second - base)]
    }

    /// The letters whose keys touch a letter's key, side by side or
    /// diagonally.
    private static func neighbors(of letter: UInt8) -> [UInt8] {
        neighboringLetters[Int(letter - plainLetters.lowerBound)]
    }

    /// The distance between the centers of every pair of letter keys, row by
    /// row for the first letter of the pair. It is measured on the English
    /// QWERTY letters, drawn so that a key is one unit wide and one unit tall.
    /// A letter with no key is infinitely far from every other.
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
        // Keys side by side are 1 apart and keys in neighboring rows are a
        // little more, as each row is set in from the one above.
        plainLetters.filter { $0 != letter && keyDistance(from: letter, to: $0) < 1.2 }
    }
}

extension Autocomplete {
    /// The 50,000 most common English words, in American spelling, read from
    /// `Resources/en.txt`. That file has its own license: see
    /// `Resources/en-LICENSE.md`.
    ///
    /// The first use reads and sorts the list, which takes tens of
    /// milliseconds, so make it off the main thread.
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
