import CoreGraphics
import Foundation

/// Completes, corrects, and predicts English words with optional static n-gram language model context.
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
        let rawEntries: [Entry]

        init(_ entries: [Entry]) {
            self.rawEntries = entries.sorted { $0.key < $1.key }
        }

        func entries(withPrefix prefix: String) -> ArraySlice<Entry> {
            let start = partitioningIndex { !($0.key < prefix) }
            return rawEntries[start..<partitioningIndex { !($0.key < prefix || $0.key.hasPrefix(prefix)) }]
        }

        func entries(for key: String) -> ArraySlice<Entry> {
            let start = partitioningIndex { !($0.key < key) }
            return rawEntries[start...].prefix { $0.key == key }
        }

        func mostCommon(for key: String) -> Entry? {
            entries(for: key).min { $0.rank < $1.rank }
        }

        func mostCommon(extending key: String) -> Entry? {
            entries(withPrefix: key).lazy.filter { $0.key != key }.min { $0.rank < $1.rank }
        }

        private func partitioningIndex(where passes: (Entry) -> Bool) -> Int {
            var low = 0
            var high = rawEntries.count
            while low < high {
                let middle = (low + high) / 2
                if passes(rawEntries[middle]) {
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
    private let entryIndexByRank: [Int32]
    private let vocabCount: Int
    private let mainTrie: WordTrie
    private let baseWordStartLetterWeights: LetterWeights
    public let languageModel: EnglishLanguageModel?

    /// Oldest first. Suggested newest first, ahead of the built-in list, and never corrected.
    public var userWords: [String] {
        didSet { updateUserIndexes() }
    }

    public var autoCapitalizesWords: Bool

    private var userKeys: [String]
    private var userContractionsWithoutApostrophe: [Entry]
    private var userWordsByKey: [String: String]
    private var userContractionsByKey: [String: String]
    private var userTrie: WordTrie
    private var cachedWordStartNormalized: [Character: Double]
    private var cachedWordStartWeights: [Character: Double]

    /// Number of nodes in the built-in compact Trie.
    public var trieNodeCount: Int { mainTrie.nodes.count }

    /// Approximate resident memory of the built-in compact Trie arrays in bytes.
    public var trieMemoryFootprintBytes: Int { mainTrie.memoryFootprintBytes }

    /// Visual center of a QWERTY letter key in layout key-grid units, or `nil` for non-QWERTY characters.
    public static func keyCenter(for character: Character) -> TouchPoint? {
        SpatialKeyModel.keyCenter(for: character)
    }

    /// - Parameter words: Most common first, with the capitals each is written with ("I", "Monday").
    public init(
        words: [String],
        userWords: [String] = [],
        autoCapitalizesWords: Bool = true,
        languageModel: EnglishLanguageModel? = nil
    ) {
        let entryList = words.enumerated()
            .map { Entry(key: Self.key(for: $0.element), word: $0.element, rank: $0.offset) }
        let entriesIndex = Index(entryList)
        let contractionsIndex = Index(entryList.compactMap {
            Self.contractionWithoutApostrophe(key: $0.key, word: $0.word, rank: $0.rank)
        })
        self.entries = entriesIndex
        self.contractionsWithoutApostrophe = contractionsIndex

        var indexByRank = [Int32](repeating: -1, count: words.count)
        for (rawIndex, entry) in entriesIndex.rawEntries.enumerated()
        where entry.rank >= 0 && entry.rank < words.count {
            indexByRank[entry.rank] = Int32(rawIndex)
        }
        self.entryIndexByRank = indexByRank
        self.vocabCount = words.count
        if let languageModel, languageModel.vocabCount == words.count {
            self.languageModel = languageModel
        } else {
            self.languageModel = nil
        }

        let wordInputs = entriesIndex.rawEntries.enumerated().map { index, entry in
            WordTrie.KeyInput(key: entry.key, index: Int32(index), rank: Int32(entry.rank))
        }
        let contractionInputs = contractionsIndex.rawEntries.enumerated().map { index, entry in
            WordTrie.KeyInput(key: entry.key, index: Int32(index), rank: Int32(entry.rank))
        }
        self.mainTrie = WordTrie(sortedWords: wordInputs, sortedContractions: contractionInputs)

        var startWeights = LetterWeights()
        for entry in entriesIndex.rawEntries {
            startWeights.add(Self.weight(ofRank: entry.rank), toLetterAt: 0, of: entry.key)
        }
        self.baseWordStartLetterWeights = startWeights

        self.userWords = userWords
        self.autoCapitalizesWords = autoCapitalizesWords
        self.userKeys = []
        self.userContractionsWithoutApostrophe = []
        self.userWordsByKey = [:]
        self.userContractionsByKey = [:]
        self.userTrie = .empty
        self.cachedWordStartNormalized = [:]
        self.cachedWordStartWeights = [:]
        updateUserIndexes()
    }

    public func lookup(
        for contextBefore: String,
        limit: Int = 3,
        touchPoints: [TouchPoint?] = []
    ) -> Lookup {
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty else { return Lookup(suggestions: [], autocorrection: nil) }
        let leftContext = extractLeftContext(in: contextBefore, before: typed.startIndex)
        let corrections = corrections(
            for: typed,
            in: contextBefore,
            leftContext: leftContext,
            touchPoints: touchPoints
        )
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
                languageModel: languageModel,
                leftContext: leftContext,
                limit: limit
            )
            : []
        return Lookup(suggestions: suggestions, autocorrection: autocorrection)
    }

    /// The `autocorrection(for:)` replacement, user words, completions, then mistypings; never the word as typed.
    public func suggestions(
        for contextBefore: String,
        limit: Int = 3,
        touchPoints: [TouchPoint?] = []
    ) -> [String] {
        guard limit > 0 else { return [] }
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty else { return [] }
        let leftContext = extractLeftContext(in: contextBefore, before: typed.startIndex)
        let corrections = corrections(
            for: typed,
            in: contextBefore,
            leftContext: leftContext,
            touchPoints: touchPoints
        )
        return Self.buildSuggestions(
            for: typed,
            corrections: corrections,
            entries: entries,
            userWords: userWords,
            userKeys: userKeys,
            preservesListedCapitals: autoCapitalizesWords,
            languageModel: languageModel,
            leftContext: leftContext,
            limit: limit
        )
    }

    /// Up to `limit` next-word predictions when the cursor is at word start (empty text or after whitespace).
    /// Returns canonical dictionary casing (or lowercased when `autoCapitalizesWords == false`).
    public func nextWordPredictions(
        for contextBefore: String,
        limit: Int = 3
    ) -> [String] {
        guard limit > 0, let languageModel else { return [] }
        guard Self.partialWord(in: contextBefore).isEmpty else { return [] }
        guard contextBefore.isEmpty || contextBefore.last?.isWhitespace == true else { return [] }

        let context = LeftContext.extract(
            in: contextBefore,
            before: contextBefore.endIndex,
            bosID: languageModel.bosID,
            lookupWordID: { self.wordID(for: $0) }
        )
        let w1: UInt16?
        let w2: UInt16
        if let prev = context.w2 {
            w1 = context.w1
            w2 = prev
        } else if context.boundary == .clauseStart {
            w1 = nil
            w2 = languageModel.bosID
        } else {
            return []
        }

        let excluded: UInt16? = w2 == languageModel.bosID ? nil : w2
        let followers = languageModel.topFollowers(w1: w1, w2: w2, limit: limit, excluding: excluded)
        var predictions: [String] = []
        predictions.reserveCapacity(followers.count)
        for follower in followers {
            let rank = Int(follower.wordID)
            guard rank < entryIndexByRank.count else { continue }
            let rawIdx = Int(entryIndexByRank[rank])
            guard rawIdx >= 0 else { continue }
            let word = entries.rawEntries[rawIdx].word
            let formatted = autoCapitalizesWords ? word : word.lowercased()
            if !predictions.contains(formatted) {
                predictions.append(formatted)
                if predictions.count == limit { break }
            }
        }
        return predictions
    }

    /// Extracts the O(1) backward `LeftContext` using this dictionary's vocabulary, or `nil` if no LM is loaded.
    public func leftContext(for contextBefore: String, before endIndex: String.Index? = nil) -> LeftContext? {
        extractLeftContext(in: contextBefore, before: endIndex ?? contextBefore.endIndex)
    }

    private func extractLeftContext(in text: String, before endIndex: String.Index) -> LeftContext? {
        guard let languageModel else { return nil }
        return LeftContext.extract(
            in: text,
            before: endIndex,
            bosID: languageModel.bosID,
            lookupWordID: { self.wordID(for: $0) }
        )
    }

    private func wordID(for token: Substring) -> UInt16? {
        let normalized = Self.key(for: token)
        guard let nodeID = mainTrie.node(for: normalized) else { return nil }
        let wordIdx = mainTrie.nodes[Int(nodeID)].bestWordIndex
        guard wordIdx >= 0 else { return nil }
        let rank = entries.rawEntries[Int(wordIdx)].rank
        guard rank >= 0, rank < vocabCount, rank < Int(UInt16.max) else { return nil }
        return UInt16(rank)
    }

    private static func buildSuggestions(
        for typed: Substring,
        corrections: Corrections,
        entries: Index,
        userWords: [String],
        userKeys: [String],
        preservesListedCapitals: Bool,
        languageModel: EnglishLanguageModel?,
        leftContext: LeftContext?,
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

        // One letter can match thousands of entries: select top candidates in a single pass,
        // and contextually re-rank the top ~24 completions when a preceding lexical word exists.
        let matches = entries.entries(withPrefix: prefix)
        if suggestions.count < limit, !matches.isEmpty {
            if let lm = languageModel, let ctx = leftContext, ctx.hasLexicalWord(bosID: lm.bosID) {
                let poolSize = Self.completionRerankPool
                var pool: [Entry] = []
                pool.reserveCapacity(poolSize + 1)
                var worstRank = Int.max
                for entry in matches {
                    if pool.count < poolSize || entry.rank < worstRank {
                        var insertAt = pool.count
                        while insertAt > 0 && entry.rank < pool[insertAt - 1].rank {
                            insertAt -= 1
                        }
                        pool.insert(entry, at: insertAt)
                        if pool.count > poolSize {
                            pool.removeLast()
                        }
                        if pool.count == poolSize {
                            worstRank = pool[poolSize - 1].rank
                        }
                    }
                }
                let scored = pool.map { entry -> (entry: Entry, score: Double) in
                    let delta = entry.rank < lm.vocabCount
                        ? lm.deltaLM(wordID: UInt16(entry.rank), context: ctx)
                        : 0
                    return (entry, Cost.rarity(ofRank: entry.rank) + delta)
                }.sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score < rhs.score }
                    return lhs.entry.rank < rhs.entry.rank
                }
                for item in scored where suggestions.count < limit {
                    offer(item.entry.word)
                }
            } else {
                var lastRank = -1
                while suggestions.count < limit,
                      let next = matches.lazy.filter({ $0.rank > lastRank }).min(by: { $0.rank < $1.rank }) {
                    offer(next.word)
                    lastRank = next.rank
                }
            }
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

    /// Known words only get their listed capitals ("i" -> "I"), usual apostrophe ("cant" -> "can't"),
    /// or spatial boundary disambiguation when a touch landed close to a much more probable neighbor;
    /// unknown words are replaced if likely mistyped, unless they look like a name or an unfinished word.
    /// Pass `isWordComplete: true` when the user commits a word (Space, Return, punctuation) to allow
    /// unknown words to autocorrect without being suppressed by longer dictionary prefixes.
    public func autocorrection(
        for contextBefore: String,
        isWordComplete: Bool = false,
        touchPoints: [TouchPoint?] = []
    ) -> String? {
        let typed = Self.partialWord(in: contextBefore)
        let leftContext = typed.isEmpty ? nil : extractLeftContext(in: contextBefore, before: typed.startIndex)
        let corrections = corrections(
            for: typed,
            in: contextBefore,
            leftContext: leftContext,
            isWordComplete: isWordComplete,
            touchPoints: touchPoints
        )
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

    public func nextCharacterWeights(
        for contextBefore: String,
        touchPoints: [TouchPoint?] = []
    ) -> [Character: Double] {
        let typed = Self.partialWord(in: contextBefore)
        if typed.isEmpty {
            return Self.isAtWordStart(in: contextBefore) ? wordStartWeights(for: contextBefore) : [:]
        }
        let prefix = Self.key(for: typed)
        var weights = LetterWeights()
        addNextCharacterWeights(for: prefix, scale: 1.0, into: &weights)

        // Error-tolerant spatial blending: when an early tap landed near a neighbor key's boundary
        // (e.g. 'j' tapped near 'i'), also expand the likely continuations of the intended prefix
        // ('t', 'n', 's' after "i") so the next tap doesn't fat-finger an unrecoverable key.
        if touchPoints.count == typed.count, typed.count <= 3 {
            let bytes = Array(prefix.utf8)
            if bytes.count == typed.count, bytes.allSatisfy({ Self.plainLetters.contains($0) }) {
                blendSpatialNeighborPrefixWeights(
                    bytes: bytes,
                    touches: touchPoints,
                    into: &weights
                )
            }
        }
        return weights.normalized
    }

    private func addNextCharacterWeights(for prefix: String, scale: Double, into weights: inout LetterWeights) {
        let offset = prefix.utf8.count
        for entry in entries.entries(withPrefix: prefix) {
            weights.add(Self.weight(ofRank: entry.rank) * scale, toLetterAt: offset, of: entry.key)
        }
        // Contractions also count apostrophe-less ("youl" -> "you'll"); before the apostrophe they counted above.
        for entry in contractionsWithoutApostrophe.entries(withPrefix: prefix)
        where entry.hasPassedApostrophe(atUTF8Offset: offset) {
            weights.add(Self.weight(ofRank: entry.rank) * scale, toLetterAt: offset, of: entry.key)
        }
        for key in userKeys where key.hasPrefix(prefix) {
            weights.add(Self.weight(ofRank: Self.userWordRank) * scale, toLetterAt: offset, of: key)
        }
        for entry in userContractionsWithoutApostrophe
        where entry.hasPassedApostrophe(atUTF8Offset: offset) && entry.key.hasPrefix(prefix) {
            weights.add(Self.weight(ofRank: entry.rank) * scale, toLetterAt: offset, of: entry.key)
        }
    }

    private func blendSpatialNeighborPrefixWeights(
        bytes: [UInt8],
        touches: [TouchPoint?],
        into weights: inout LetterWeights
    ) {
        var hasBoundaryTouch = false
        for pos in bytes.indices {
            guard let touch = touches[pos],
                  let typedIdx = SpatialKeyModel.letterIndex(for: bytes[pos])
            else { continue }
            for c in 0..<SpatialKeyModel.letterCount where c != typedIdx {
                if SpatialKeyModel.normalizedDistance(touch: touch, letterIndex: c)
                    < SpatialKeyModel.realWordBoundaryMaxDistance {
                    hasBoundaryTouch = true
                    break
                }
            }
            if hasBoundaryTouch { break }
        }
        guard hasBoundaryTouch else { return }

        let costTable = SpatialKeyModel.WordCostTable(typed: bytes, touches: touches)
        var candidate = bytes
        for pos in bytes.indices {
            guard let touch = touches[pos],
                  let typedIdx = SpatialKeyModel.letterIndex(for: bytes[pos])
            else { continue }
            let original = bytes[pos]
            for c in 0..<SpatialKeyModel.letterCount where c != typedIdx {
                guard SpatialKeyModel.normalizedDistance(touch: touch, letterIndex: c)
                    < SpatialKeyModel.realWordBoundaryMaxDistance
                else { continue }
                candidate[pos] = SpatialKeyModel.asciiLowerA + UInt8(c)
                guard mainTrie.node(for: candidate) != nil else { continue }
                let delta = costTable.pureDelta(at: pos, forLetterIndex: c)
                let spatialScale = exp(-delta) * 0.5
                guard spatialScale > 0.05 else { continue }
                let altPrefix = String(decoding: candidate, as: UTF8.self)
                addNextCharacterWeights(for: altPrefix, scale: spatialScale, into: &weights)
            }
            candidate[pos] = original
        }
    }

    public func contains(_ word: String) -> Bool {
        let key = Self.key(for: word)
        if let nodeID = mainTrie.node(for: key), mainTrie.nodes[Int(nodeID)].bestWordIndex >= 0 {
            return true
        }
        return userWord(matching: key) != nil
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

    /// True when the cursor sits at the beginning of a new word (empty text, after whitespace, or after
    /// standalone opening punctuation), and false after digits/symbols/identifiers like `"th1"` or `"user_"`.
    private static func isAtWordStart(in contextBefore: String) -> Bool {
        let end = contextBefore.lastIndex { !openingPunctuation.contains($0) }
            .map(contextBefore.index(after:)) ?? contextBefore.startIndex
        return contextBefore[..<end].last?.isWhitespace ?? true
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

        if userKeys.isEmpty {
            userTrie = .empty
        } else {
            let sortedWordInputs = userKeys.enumerated()
                .map { WordTrie.KeyInput(key: $0.element, index: Int32($0.offset), rank: Int32(Self.userWordRank)) }
                .sorted { $0.key < $1.key }
            let sortedContractionInputs = userContractionsWithoutApostrophe.enumerated()
                .map { WordTrie.KeyInput(key: $0.element.key, index: Int32($0.offset), rank: Int32($0.element.rank)) }
                .sorted { $0.key < $1.key }
            userTrie = WordTrie(sortedWords: sortedWordInputs, sortedContractions: sortedContractionInputs)
        }

        var startWeights = baseWordStartLetterWeights
        for key in userKeys {
            startWeights.add(Self.weight(ofRank: Self.userWordRank), toLetterAt: 0, of: key)
        }
        cachedWordStartNormalized = startWeights.normalized
        cachedWordStartWeights = startWeights.normalizedScaled(by: Self.wordStartWeightScale)
    }

    private func wordStartWeights(for contextBefore: String) -> [Character: Double] {
        guard let languageModel, !cachedWordStartNormalized.isEmpty else {
            return cachedWordStartWeights
        }
        let context = LeftContext.extract(
            in: contextBefore,
            before: contextBefore.endIndex,
            bosID: languageModel.bosID,
            lookupWordID: { self.wordID(for: $0) }
        )
        let w1: UInt16?
        let w2: UInt16
        if let prev = context.w2 {
            w1 = context.w1
            w2 = prev
        } else if context.boundary == .clauseStart {
            w1 = nil
            w2 = languageModel.bosID
        } else {
            return cachedWordStartWeights
        }
        let excluded: UInt16? = w2 == languageModel.bosID ? nil : w2
        let followers = languageModel.topFollowers(
            w1: w1,
            w2: w2,
            limit: Self.wordStartContextFollowerLimit,
            excluding: excluded
        )
        guard !followers.isEmpty else { return cachedWordStartWeights }

        var ctxWeights = LetterWeights()
        for follower in followers {
            let rank = Int(follower.wordID)
            guard rank < entryIndexByRank.count else { continue }
            let rawIdx = Int(entryIndexByRank[rank])
            guard rawIdx >= 0 else { continue }
            let prob = pow(10.0, -follower.negLog10Prob)
            ctxWeights.add(prob, toLetterAt: 0, of: entries.rawEntries[rawIdx].key)
        }
        let ctxNormalized = ctxWeights.normalized
        guard !ctxNormalized.isEmpty else { return cachedWordStartWeights }

        let alpha = Self.wordStartContextBlendAlpha
        let staticWeight = (1.0 - alpha) * Self.wordStartWeightScale
        let ctxWeight = alpha * Self.wordStartWeightScale
        var blended: [Character: Double] = Dictionary(minimumCapacity: cachedWordStartNormalized.count)
        for (letter, sVal) in cachedWordStartNormalized {
            blended[letter] = sVal * staticWeight + (ctxNormalized[letter] ?? 0) * ctxWeight
        }
        for (letter, cVal) in ctxNormalized where blended[letter] == nil {
            blended[letter] = cVal * ctxWeight
        }
        return blended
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

    private static let bottomRowSpaceNeighbors: Set<UInt8> = [
        UInt8(ascii: "c"), UInt8(ascii: "v"), UInt8(ascii: "b"), UInt8(ascii: "n"), UInt8(ascii: "m"),
    ]

    private static let apostrophes: Set<Character> = ["'", "’"]
    private static let openingPunctuation: Set<Character> = ["\"", "'", "(", "[", "{", "“", "‘"]
    private static let apostrophe = UInt8(ascii: "'")
    private static let plainLetters = SpatialKeyModel.plainLetters

    /// Ranked with the common words, since the user went out of their way to add it.
    private static let userWordRank = 50
    private static let rankSmoothingOffset = 10
    private static let contractionDominanceRatio = 10
    /// Conservative scaling for word-start initial-letter weights so anchored hit-target resizing gently
    /// helps frequent starters (t, a, s, i, w, o) while keeping rare starters (j, z, q, x) easy to hit.
    static let wordStartWeightScale = 0.20
    private static let wordStartContextBlendAlpha = 0.35
    private static let wordStartContextFollowerLimit = 24
    private static let completionRerankPool = 24
    private static let beamRerankPool = 16
    private static let realWordContextHysteresis = 0.08
    private static let contextualTwoLetterMaxTargetRank = 120
    /// Fallback adjacency radius for no-touch 2-letter / rare-word overrides (preserving Phase 1 slang safety).
    private static let fallbackAdjacentKeyMaxDistance = 1.2
}

extension Autocomplete {
    private static func weight(ofRank rank: Int) -> Double {
        1 / Double(rank + rankSmoothingOffset)
    }

    /// a–z dominate and one letter starts thousands of words, so they get an array, not a dictionary.
    private struct LetterWeights: Sendable {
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
            normalizedScaled(by: 1.0)
        }

        func normalizedScaled(by scale: Double) -> [Character: Double] {
            var weights = other
            for (letter, weight) in zip(Autocomplete.plainLetters, plain) where weight > 0 {
                weights[Character(UnicodeScalar(letter))] = weight
            }
            let total = weights.values.reduce(0, +)
            guard total > 0 else { return [:] }
            let factor = scale / total
            return weights.mapValues { $0 * factor }
        }
    }
}

extension Autocomplete {
    private struct Correction {
        var word: String
        var score: Double
        var rawScore: Double
        var rank: Int
        var isUserWord: Bool

        init(word: String, score: Double, rawScore: Double? = nil, rank: Int, isUserWord: Bool) {
            self.word = word
            self.score = score
            self.rawScore = rawScore ?? score
            self.rank = rank
            self.isUserWord = isUserWord
        }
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
        static let firstLetterPenalty = 0.2
        /// Prior penalty when stacking a second independent non-repeated mistake, so a 2-edit rewrite
        /// (e.g. "fuld" -> "could") does not outrank a clean 1-edit fix ("fold") without spatial evidence.
        static let secondMistakePenalty = 0.25
        /// Small, so a contraction ranks just behind an otherwise equally likely plain word.
        static let missingApostrophe = 0.05
        static let unfinishedWordPenalty = 0.1
        static let missedSpace = 0.55
        static let spaceSlip = 0.85
        static let strongSingleWordMaxScore = 2.20
        static let rarityPerTenfold = 0.44

        /// Small precomputed rarity table for ranks 0..<1024 to eliminate log10 calls on hot Trie nodes.
        private static let rarityCacheCount = 1024
        private static let rarityCache: [Double] = (0..<rarityCacheCount).map { rank in
            rarityPerTenfold * log10(Double(rank + rankSmoothingOffset))
        }

        @inline(__always)
        static func rarity(ofRank rank: Int) -> Double {
            if rank >= 0 && rank < rarityCacheCount {
                return rarityCache[rank]
            }
            return rarityPerTenfold * log10(Double(rank + rankSmoothingOffset))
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
    private static let beamWidth = 96
    private static let autoReplaceMaxRank = 12_000
    /// Listed 2-letter entries rarer than this (e.g. "mu", "ti", "om", "kt", "kn") yield to an adjacent-key
    /// ultra-common 2-letter word ("my", "to", "on", "it", "in") when typed lowercase without touch points.
    private static let rareTwoLetterOverrideMinRank = 7_500
    /// Capitalized 2-letter symbols between 5,000 and 7,500 (e.g. "Os", "Tl") also yield when overwhelmingly
    /// dominated by an adjacent-key top-45 word ("is", "to") without touch points.
    private static let rareCapitalizedTwoLetterOverrideMinRank = 5_000
    private static let rareTwoLetterDominanceRatio = 500
    private static let twoLetterMaxTargetRank = 45
    private static let twoLetterMaxScore = 1.60
    /// Ultra-rare listed 3–4 letter entries (e.g. "ans", "fir", "nit", "mot", "tine") yield to a top-100
    /// adjacent-key word ("and", "for", "not", "time") when typed without touch coordinates.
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

    @inline(__always)
    private func contextualDeltaLM(forRank rank: Int, isUserWord: Bool, context: LeftContext?) -> Double {
        guard !isUserWord,
              let languageModel,
              let context,
              context.hasLexicalWord(bosID: languageModel.bosID),
              rank >= 0,
              rank < languageModel.vocabCount
        else {
            return 0
        }
        return languageModel.deltaLM(wordID: UInt16(rank), context: context)
    }

    private func corrections(
        for typed: Substring,
        in contextBefore: String,
        leftContext: LeftContext?,
        isWordComplete: Bool = false,
        touchPoints: [TouchPoint?] = []
    ) -> Corrections {
        guard !typed.isEmpty, Self.isStandaloneWord(typed, in: contextBefore) else { return .none }
        let key = Self.key(for: typed)
        guard userWord(matching: key) == nil else { return .none }

        if let userContraction = userContraction(matching: key) {
            return Corrections(words: [userContraction], replaceTyped: true)
        }

        let alignedTouches: [TouchPoint?] = touchPoints.count == typed.count ? touchPoints : []
        let hasRealTouches = alignedTouches.contains(where: { $0 != nil })

        let listed = entries.entries(for: key)
        if let plain = listed.min(by: { $0.rank < $1.rank }) {
            // "cant" -> "can't", but not "well" or "its".
            if let contraction = contractionsWithoutApostrophe.mostCommon(for: key),
               plain.rank >= Self.contractionDominanceRatio * max(contraction.rank, 1) {
                return Corrections(words: [contraction.word], replaceTyped: true)
            }
            if hasRealTouches {
                if let spatialRealWord = spatialRealWordCorrection(
                    for: key,
                    plain: plain,
                    typed: typed,
                    in: contextBefore,
                    leftContext: leftContext,
                    touches: alignedTouches
                ) {
                    return spatialRealWord
                }
            } else {
                if key.count == 2,
                   let twoLetter = twoLetterCorrection(
                       for: key,
                       typed: typed,
                       in: contextBefore,
                       leftContext: leftContext,
                       touches: [],
                       overriding: plain
                   ) {
                    return twoLetter
                }
                if (key.count == 3 || key.count == 4), plain.rank >= Self.rareShortWordOverrideMinRank,
                   let rareOverride = rareShortWordOverride(for: key, plain: plain, typed: typed, in: contextBefore) {
                    return rareOverride
                }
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
        if key.count == 2,
           let twoLetter = twoLetterCorrection(
               for: key,
               typed: typed,
               in: contextBefore,
               leftContext: leftContext,
               touches: alignedTouches
           ) {
            return twoLetter
        }

        let rawUnfinishedWordScore = unfinishedWordScore(for: key)
        let prefixSuppressionScore = isWordComplete ? .infinity : rawUnfinishedWordScore
        let nearby = beamSearchCorrections(
            for: key,
            touches: alignedTouches,
            leftContext: leftContext,
            allowingTwoMistakes: prefixSuppressionScore == .infinity
        )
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
            canAutoReplace($0) && $0.rawScore <= Cost.strongSingleWordMaxScore
        } ?? false

        if !hasStrongSingleWord,
           let split = splitCorrection(for: key, leftContext: leftContext),
           split.rawScore < rawUnfinishedWordScore {
            let words = [split.word] + nearby.map(\.word)
            return Corrections(words: words, replaceTyped: !hasDeliberateCapital)
        }

        guard let likeliest = nearby.first else { return .none }
        let replaceTyped = likeliest.rawScore < prefixSuppressionScore
            && canAutoReplace(likeliest)
            && !hasDeliberateCapital
        return Corrections(words: nearby.map(\.word), replaceTyped: replaceTyped)
    }

    /// How unlikely `key` is to be a prefix rather than a mistake, scored like corrections, so "hel"
    /// is left for "help" while "teh" still becomes "the" despite "Tehran". Infinite if it starts nothing.
    /// Runs in O(L) via precomputed Trie extension ranks.
    private func unfinishedWordScore(for key: String) -> Double {
        var rank = mainTrie.bestWordExtensionRank(for: key)
        if !userTrie.isEmpty, let userRank = userTrie.bestWordExtensionRank(for: key) {
            rank = min(rank ?? .max, userRank)
        }
        return rank.map { Cost.unfinishedWordPenalty + Cost.rarity(ofRank: $0) } ?? .infinity
    }

    /// Real-word spatial boundary disambiguation: when a valid dictionary word was tapped with at least
    /// one touch landing near a neighbor key's boundary (`distance < 0.85u`), compares the typed word
    /// against equal-length dictionary words under the exact 2D Bivariate Gaussian noisy-channel score.
    /// Dead-center taps stay ≥ 1.0u from neighbor centers and are never overwritten.
    private func spatialRealWordCorrection(
        for key: String,
        plain: Entry,
        typed: Substring,
        in contextBefore: String,
        leftContext: LeftContext?,
        touches: [TouchPoint?]
    ) -> Corrections? {
        guard !Self.isMultiLetterAllCaps(typed), !Self.hasDeliberateCapital(typed, in: contextBefore) else {
            return nil
        }
        let bytes = Array(key.utf8)
        let length = bytes.count
        guard length >= 2, bytes.allSatisfy({ Self.plainLetters.contains($0) }) else { return nil }

        let costTable = SpatialKeyModel.WordCostTable(typed: bytes, touches: touches)
        guard costTable.hasTouchPoints else { return nil }

        var typedSpatialCost = 0.0
        for pos in 0..<length {
            if let idx = SpatialKeyModel.letterIndex(for: bytes[pos]) {
                typedSpatialCost += costTable.pureDelta(at: pos, forLetterIndex: idx)
            }
        }
        let activeLM: EnglishLanguageModel?
        let activeCtx: LeftContext?
        if let lm = languageModel, let ctx = leftContext, ctx.hasLexicalWord(bosID: lm.bosID) {
            activeLM = lm
            activeCtx = ctx
        } else {
            activeLM = nil
            activeCtx = nil
        }

        let typedRawScore = typedSpatialCost + Cost.rarity(ofRank: plain.rank)
        let typedDeltaLM: Double
        if let activeLM, let activeCtx, plain.rank < activeLM.vocabCount {
            typedDeltaLM = activeLM.deltaLM(wordID: UInt16(plain.rank), context: activeCtx)
        } else {
            typedDeltaLM = 0
        }
        let typedTotalScore = typedRawScore + typedDeltaLM
        let lmLowerBoundShift = activeLM != nil ? EnglishLanguageModel.defaultMinDelta : 0.0

        // Precompute which candidate letters are within boundary reach at each position.
        // Dead-center taps admit only the typed letter itself, making the search a trivial 1-path walk.
        var anyBoundaryAlternative = false
        var boundaryMasks = [UInt32](repeating: 0, count: length)
        for pos in 0..<length {
            guard let typedIdx = SpatialKeyModel.letterIndex(for: bytes[pos]) else { return nil }
            var mask: UInt32 = 1 << UInt32(typedIdx)
            if let touch = touches[pos] {
                for c in 0..<SpatialKeyModel.letterCount where c != typedIdx {
                    if SpatialKeyModel.normalizedDistance(touch: touch, letterIndex: c)
                        < SpatialKeyModel.realWordBoundaryMaxDistance {
                        mask |= (1 << UInt32(c))
                        anyBoundaryAlternative = true
                    }
                }
            }
            boundaryMasks[pos] = mask
        }
        guard anyBoundaryAlternative else { return nil }

        let typedHasCapital = typed.contains(where: \.isUppercase)
        let maxTargetRank = length == 2
            ? (activeLM != nil ? Self.contextualTwoLetterMaxTargetRank : Self.twoLetterMaxTargetRank)
            : Self.autoReplaceMaxRank
        var best: Correction?

        func dfs(nodeID: UInt32, depth: Int, spatialCost: Double, differed: Bool) {
            if depth == length {
                guard differed else { return }
                let wordIdx = mainTrie.nodes[Int(nodeID)].bestWordIndex
                guard wordIdx >= 0 else { return }
                let entry = entries.rawEntries[Int(wordIdx)]
                guard entry.rank < maxTargetRank else { return }
                if !typedHasCapital && entry.word.contains(where: \.isUppercase) { return }
                let rawScore = spatialCost + Cost.rarity(ofRank: entry.rank)
                let candDeltaLM: Double
                if let activeLM, let activeCtx, entry.rank < activeLM.vocabCount {
                    candDeltaLM = activeLM.deltaLM(wordID: UInt16(entry.rank), context: activeCtx)
                } else {
                    candDeltaLM = 0
                }
                let totalScore = rawScore + candDeltaLM
                let hysteresis = (activeLM != nil && rawScore >= typedRawScore) ? Self.realWordContextHysteresis : 0.0
                guard totalScore + hysteresis < typedTotalScore else { return }
                if best == nil || (totalScore, entry.word) < (best!.score, best!.word) {
                    best = Correction(word: entry.word, score: totalScore, rawScore: rawScore, rank: entry.rank, isUserWord: false)
                }
                return
            }

            let node = mainTrie.nodes[Int(nodeID)]
            let start = Int(node.edgeStart)
            let end = start + Int(node.edgeCount)
            let mask = boundaryMasks[depth]
            let typedByte = bytes[depth]
            let cutoff = best?.score ?? typedTotalScore

            for edgeIndex in start..<end {
                let edgeByte = mainTrie.edgeLabels[edgeIndex]
                guard let letterIdx = SpatialKeyModel.letterIndex(for: edgeByte),
                      (mask & (1 << UInt32(letterIdx))) != 0
                else { continue }
                let childID = mainTrie.edgeTargets[edgeIndex]
                let childSubtreeRank = mainTrie.nodes[Int(childID)].bestSubtreeRank
                guard childSubtreeRank < maxTargetRank else { continue }
                let nextSpatial = spatialCost + costTable.pureDelta(at: depth, forLetterIndex: letterIdx)
                guard nextSpatial + Cost.rarity(ofRank: Int(childSubtreeRank)) + lmLowerBoundShift < cutoff else { continue }
                dfs(
                    nodeID: childID,
                    depth: depth + 1,
                    spatialCost: nextSpatial,
                    differed: differed || edgeByte != typedByte
                )
            }
        }

        dfs(nodeID: 0, depth: 0, spatialCost: 0, differed: false)
        guard let best else { return nil }
        return Corrections(words: [best.word], replaceTyped: true)
    }

    // MARK: - Compact Trie Spatial Beam Search

    private struct BeamState {
        var node: UInt32
        var cost: Double
        var lowerBound: Double
        var editCount: UInt8
        var lastMatchedByte: UInt8
        var lastSubstitutedFrom: UInt8
        var pendingSwapByte: UInt8
        var pendingSwapTouchPos: Int8
    }

    private func beamSearchCorrections(
        for key: String,
        touches: [TouchPoint?],
        leftContext: LeftContext?,
        allowingTwoMistakes: Bool
    ) -> [Correction] {
        let typed = Array(key.utf8)
        let length = typed.count
        guard length >= Self.minLengthForOneMistake,
              typed.allSatisfy({ Self.plainLetters.contains($0) || $0 == Self.apostrophe })
        else { return [] }

        let maxScore = Cost.maxScore(forLength: length)
        let maxEdits: UInt8 = (allowingTwoMistakes
            && length >= Self.minLengthForTwoMistakes
            && length <= Self.maxLengthForTwoMistakes) ? 2 : 1
        let costTable = SpatialKeyModel.WordCostTable(typed: typed, touches: touches)

        var candidates: [String: (score: Double, rank: Int, isUserWord: Bool)] = [:]

        func record(_ word: String, rank: Int, isUserWord: Bool, score: Double) {
            guard score <= maxScore else { return }
            if let existing = candidates[word], existing.score <= score { return }
            candidates[word] = (score, rank, isUserWord)
        }

        runBeamSearch(
            on: mainTrie,
            typed: typed,
            touches: touches,
            costTable: costTable,
            maxScore: maxScore,
            maxEdits: maxEdits,
            resolveWord: { idx in
                let entry = entries.rawEntries[Int(idx)]
                return (entry.word, entry.rank, false)
            },
            resolveContraction: { idx in
                let entry = contractionsWithoutApostrophe.rawEntries[Int(idx)]
                return (entry.word, entry.rank, false)
            },
            record: record
        )

        if !userTrie.isEmpty {
            runBeamSearch(
                on: userTrie,
                typed: typed,
                touches: touches,
                costTable: costTable,
                maxScore: maxScore,
                maxEdits: maxEdits,
                resolveWord: { idx in
                    (userWords[Int(idx)], Self.userWordRank, true)
                },
                resolveContraction: { idx in
                    let entry = userContractionsWithoutApostrophe[Int(idx)]
                    return (entry.word, entry.rank, true)
                },
                record: record
            )
        }

        var ranked = candidates.map {
            Correction(
                word: $0.key,
                score: $0.value.score,
                rawScore: $0.value.score,
                rank: $0.value.rank,
                isUserWord: $0.value.isUserWord
            )
        }
        ranked.sort { ($0.rawScore, $0.word) < ($1.rawScore, $1.word) }

        if let lm = languageModel, let ctx = leftContext, ctx.hasLexicalWord(bosID: lm.bosID), ranked.count > 1 {
            let rerankCount = min(ranked.count, Self.beamRerankPool)
            for idx in 0..<rerankCount {
                let c = ranked[idx]
                if !c.isUserWord && c.rank >= 0 && c.rank < lm.vocabCount {
                    ranked[idx].score = c.rawScore + lm.deltaLM(wordID: UInt16(c.rank), context: ctx)
                }
            }
            ranked[0..<rerankCount].sort { ($0.score, $0.word) < ($1.score, $1.word) }
        }
        return ranked
    }

    private func runBeamSearch(
        on trie: WordTrie,
        typed: [UInt8],
        touches: [TouchPoint?],
        costTable: SpatialKeyModel.WordCostTable,
        maxScore: Double,
        maxEdits: UInt8,
        resolveWord: (Int32) -> (word: String, rank: Int, isUserWord: Bool),
        resolveContraction: (Int32) -> (word: String, rank: Int, isUserWord: Bool),
        record: (_ word: String, _ rank: Int, _ isUserWord: Bool, _ score: Double) -> Void
    ) {
        guard !trie.isEmpty else { return }
        let nodes = trie.nodes
        let edgeLabels = trie.edgeLabels
        let edgeTargets = trie.edgeTargets
        let length = typed.count

        let rootSubtreeRank = nodes[0].bestSubtreeRank
        guard rootSubtreeRank != Int32.max else { return }
        let rootLowerBound = Cost.rarity(ofRank: Int(rootSubtreeRank))
        guard rootLowerBound <= maxScore else { return }

        var currentBeam: [BeamState] = []
        currentBeam.reserveCapacity(Self.beamWidth * 2)
        var nextBeam: [BeamState] = []
        nextBeam.reserveCapacity(Self.beamWidth * 4)
        var seenKeys: Set<UInt64> = []
        seenKeys.reserveCapacity(Self.beamWidth * 2)

        currentBeam.append(BeamState(
            node: 0,
            cost: 0,
            lowerBound: rootLowerBound,
            editCount: 0,
            lastMatchedByte: 0,
            lastSubstitutedFrom: 0,
            pendingSwapByte: 0,
            pendingSwapTouchPos: -1
        ))

        @inline(__always)
        func tryAppend(
            into buffer: inout [BeamState],
            node: UInt32,
            cost: Double,
            editCount: UInt8,
            lastMatchedByte: UInt8,
            lastSubstitutedFrom: UInt8,
            pendingSwapByte: UInt8,
            pendingSwapTouchPos: Int8
        ) {
            let subRank = nodes[Int(node)].bestSubtreeRank
            guard subRank != Int32.max else { return }
            let lb = cost + Cost.rarity(ofRank: Int(subRank))
            guard lb <= maxScore else { return }
            buffer.append(BeamState(
                node: node,
                cost: cost,
                lowerBound: lb,
                editCount: editCount,
                lastMatchedByte: lastMatchedByte,
                lastSubstitutedFrom: lastSubstitutedFrom,
                pendingSwapByte: pendingSwapByte,
                pendingSwapTouchPos: pendingSwapTouchPos
            ))
        }

        func expandInsertions(at position: Int, into beam: inout [BeamState]) {
            let baseCount = beam.count
            for idx in 0..<baseCount {
                let state = beam[idx]
                guard state.pendingSwapByte == 0, state.editCount < maxEdits else { continue }
                let node = nodes[Int(state.node)]
                let start = Int(node.edgeStart)
                let end = start + Int(node.edgeCount)
                for edgeIdx in start..<end {
                    let edgeByte = edgeLabels[edgeIdx]
                    guard Self.plainLetters.contains(edgeByte) else { continue }
                    guard position == 0 || typed[position - 1] != edgeByte else { continue }
                    let isRepeated = position < length && typed[position] == edgeByte
                    let secondPenalty = (!isRepeated && state.editCount >= 1) ? Cost.secondMistakePenalty : 0
                    let insCost = isRepeated
                        ? Cost.repeatedLetter
                        : Cost.missingLetter + Self.firstLetterPenalty(at: position) + secondPenalty
                    tryAppend(
                        into: &beam,
                        node: edgeTargets[edgeIdx],
                        cost: state.cost + insCost,
                        editCount: state.editCount + 1,
                        lastMatchedByte: edgeByte,
                        lastSubstitutedFrom: 0,
                        pendingSwapByte: 0,
                        pendingSwapTouchPos: -1
                    )
                }
            }
        }

        func prune(_ states: inout [BeamState]) {
            guard states.count > 1 else { return }
            states.sort { lhs, rhs in
                if lhs.lowerBound != rhs.lowerBound { return lhs.lowerBound < rhs.lowerBound }
                return lhs.editCount < rhs.editCount
            }
            seenKeys.removeAll(keepingCapacity: true)
            var writeIndex = 0
            for readIndex in 0..<states.count {
                let state = states[readIndex]
                // Because `lowerBound = cost + rarity(node.bestSubtreeRank)`, for the same `(node, pendingSwapByte)`
                // the earliest entry in sorted order has the lowest cost. Keep distinct `(node, pendingSwapByte, editCount)`
                // up to `beamWidth` so a lower-edit-count path can still survive alongside a cheaper higher-edit path.
                let key = (UInt64(state.node) << 16)
                    | (UInt64(state.pendingSwapByte) << 8)
                    | UInt64(state.editCount)
                if seenKeys.insert(key).inserted {
                    states[writeIndex] = state
                    writeIndex += 1
                    if writeIndex == Self.beamWidth { break }
                }
            }
            if writeIndex < states.count {
                states.removeSubrange(writeIndex...)
            }
        }

        for i in 0..<length {
            expandInsertions(at: i, into: &currentBeam)
            nextBeam.removeAll(keepingCapacity: true)

            let ch = typed[i]
            let chIdx = SpatialKeyModel.letterIndex(for: ch)

            // Precompute deletion cost for typed[i] once per step.
            let canDeleteAtI = (i == 0 || ch != typed[i - 1])
            let isRepeatedDeletionAtI = canDeleteAtI && i + 1 < length && ch == typed[i + 1]
            // Deleting inside a 3+ run ("soooo", "helllo") is only allowed as a single-edit fix ("helllo" -> "hello"),
            // never combined with a second mistake ("soooo" -> "solo").
            let isLongRunDeletionAtI = isRepeatedDeletionAtI && i + 2 < length && ch == typed[i + 2]
            let deletionCostAtI: Double = {
                guard canDeleteAtI else { return .infinity }
                let baseCost: Double
                if isRepeatedDeletionAtI {
                    baseCost = Cost.repeatedLetter
                } else {
                    let nearPrevious = i > 0 && Self.isAdjacentForDeletion(
                        deletedByte: ch,
                        deletedTouch: i < touches.count ? touches[i] : nil,
                        neighborByte: typed[i - 1]
                    )
                    let nearNext = i + 1 < length && Self.isAdjacentForDeletion(
                        deletedByte: ch,
                        deletedTouch: i < touches.count ? touches[i] : nil,
                        neighborByte: typed[i + 1]
                    )
                    if nearPrevious || nearNext {
                        let shortTrailing = length <= Self.minLengthForOneMistake && i == length - 1
                            ? Cost.shortWordTrailingExtraLetterPenalty : 0
                        baseCost = Cost.adjacentExtraLetter + shortTrailing
                    } else {
                        let isEdge = i == 0 || i == length - 1
                        baseCost = isEdge ? Cost.edgeExtraLetter : Cost.interiorExtraLetter
                    }
                }
                return baseCost + Self.firstLetterPenalty(at: i)
            }()

            let canStartSwap = (i + 1 < length && ch != typed[i + 1])
            let nextCh: UInt8 = canStartSwap ? typed[i + 1] : 0
            let nextChIdx: Int? = canStartSwap ? SpatialKeyModel.letterIndex(for: nextCh) : nil

            for state in currentBeam {
                let node = nodes[Int(state.node)]
                let edgeStart = Int(node.edgeStart)
                let edgeEnd = edgeStart + Int(node.edgeCount)

                // 1. Complete an in-progress transposition from step i - 1.
                if state.pendingSwapByte != 0 {
                    let expectedByte = state.pendingSwapByte
                    let expectedIdx = SpatialKeyModel.letterIndex(for: expectedByte)
                    let touchPos = Int(state.pendingSwapTouchPos)
                    for edgeIdx in edgeStart..<edgeEnd {
                        let edgeByte = edgeLabels[edgeIdx]
                        let childNode = edgeTargets[edgeIdx]
                        if edgeByte == expectedByte {
                            let selfCost = (costTable.hasTouchPoints && expectedIdx != nil && touchPos >= 0)
                                ? costTable.beamCost(at: touchPos, forLetterIndex: expectedIdx!)
                                : 0
                            tryAppend(
                                into: &nextBeam,
                                node: childNode,
                                cost: state.cost + selfCost,
                                editCount: state.editCount,
                                lastMatchedByte: edgeByte,
                                lastSubstitutedFrom: 0,
                                pendingSwapByte: 0,
                                pendingSwapTouchPos: -1
                            )
                        } else if state.editCount < maxEdits,
                                  expectedIdx != nil,
                                  touchPos >= 0,
                                  let eIdx = SpatialKeyModel.letterIndex(for: edgeByte) {
                            let secondPenalty = state.editCount >= 1 ? Cost.secondMistakePenalty : 0
                            let subCost = costTable.beamCost(at: touchPos, forLetterIndex: eIdx)
                                + Self.firstLetterPenalty(at: touchPos)
                                + secondPenalty
                            tryAppend(
                                into: &nextBeam,
                                node: childNode,
                                cost: state.cost + subCost,
                                editCount: state.editCount + 1,
                                lastMatchedByte: edgeByte,
                                lastSubstitutedFrom: 0,
                                pendingSwapByte: 0,
                                pendingSwapTouchPos: -1
                            )
                        }
                    }
                    continue
                }

                // 2. Exact match or spatial substitution (consuming typed[i]).
                for edgeIdx in edgeStart..<edgeEnd {
                    let edgeByte = edgeLabels[edgeIdx]
                    let childNode = edgeTargets[edgeIdx]
                    if edgeByte == ch {
                        let selfCost = (costTable.hasTouchPoints && chIdx != nil)
                            ? costTable.beamCost(at: i, forLetterIndex: chIdx!)
                            : 0
                        tryAppend(
                            into: &nextBeam,
                            node: childNode,
                            cost: state.cost + selfCost,
                            editCount: state.editCount,
                            lastMatchedByte: edgeByte,
                            lastSubstitutedFrom: 0,
                            pendingSwapByte: 0,
                            pendingSwapTouchPos: -1
                        )
                    } else if state.editCount < maxEdits,
                              chIdx != nil,
                              let eIdx = SpatialKeyModel.letterIndex(for: edgeByte) {
                        // Exact doubled letter on the wrong key ("gppd" -> "good") is one slip made twice;
                        // longer runs like "brrr" are deliberate and pay full substitution cost.
                        let isDoubledSameSlip = i > 0
                            && ch == typed[i - 1]
                            && edgeByte == state.lastMatchedByte
                            && state.lastSubstitutedFrom == ch
                            && (i < 2 || typed[i - 2] != ch)
                            && (i + 1 == length || typed[i + 1] != ch)
                        let secondPenalty = (!isDoubledSameSlip && state.editCount >= 1) ? Cost.secondMistakePenalty : 0
                        let subCost = isDoubledSameSlip
                            ? Cost.repeatedLetter
                            : costTable.beamCost(at: i, forLetterIndex: eIdx) + Self.firstLetterPenalty(at: i) + secondPenalty
                        tryAppend(
                            into: &nextBeam,
                            node: childNode,
                            cost: state.cost + subCost,
                            editCount: state.editCount + 1,
                            lastMatchedByte: edgeByte,
                            lastSubstitutedFrom: ch,
                            pendingSwapByte: 0,
                            pendingSwapTouchPos: -1
                        )
                    }
                }

                // 3. Deletion (skip extra typed letter typed[i]).
                if canDeleteAtI, state.editCount < maxEdits {
                    if !isLongRunDeletionAtI || state.editCount == 0 {
                        let secondPenalty = (!isRepeatedDeletionAtI && state.editCount >= 1) ? Cost.secondMistakePenalty : 0
                        let newEdits = isLongRunDeletionAtI ? maxEdits : state.editCount + 1
                        tryAppend(
                            into: &nextBeam,
                            node: state.node,
                            cost: state.cost + deletionCostAtI + secondPenalty,
                            editCount: newEdits,
                            lastMatchedByte: state.lastMatchedByte,
                            lastSubstitutedFrom: 0,
                            pendingSwapByte: 0,
                            pendingSwapTouchPos: -1
                        )
                    }
                }

                // 4. Start transposition of typed[i] and typed[i + 1].
                if canStartSwap, state.editCount < maxEdits {
                    let secondPenalty = state.editCount >= 1 ? Cost.secondMistakePenalty : 0
                    if let childNode = trie.child(of: state.node, for: nextCh) {
                        let nextSelfCost = (costTable.hasTouchPoints && nextChIdx != nil)
                            ? costTable.beamCost(at: i + 1, forLetterIndex: nextChIdx!)
                            : 0
                        tryAppend(
                            into: &nextBeam,
                            node: childNode,
                            cost: state.cost + Cost.swappedLetters + secondPenalty + nextSelfCost,
                            editCount: state.editCount + 1,
                            lastMatchedByte: nextCh,
                            lastSubstitutedFrom: 0,
                            pendingSwapByte: ch,
                            pendingSwapTouchPos: Int8(i)
                        )
                    }
                    // Also allow transposition + spatial slip on typed[i + 1] when edit budget permits.
                    if state.editCount + 1 < maxEdits, nextChIdx != nil {
                        for edgeIdx in edgeStart..<edgeEnd {
                            let edgeByte = edgeLabels[edgeIdx]
                            guard edgeByte != nextCh,
                                  let eIdx = SpatialKeyModel.letterIndex(for: edgeByte)
                            else { continue }
                            let slipCost = costTable.beamCost(at: i + 1, forLetterIndex: eIdx)
                            guard slipCost <= 1.1 else { continue }
                            tryAppend(
                                into: &nextBeam,
                                node: edgeTargets[edgeIdx],
                                cost: state.cost + Cost.swappedLetters + Cost.secondMistakePenalty + slipCost,
                                editCount: state.editCount + 2,
                                lastMatchedByte: edgeByte,
                                lastSubstitutedFrom: 0,
                                pendingSwapByte: ch,
                                pendingSwapTouchPos: Int8(i)
                            )
                        }
                    }
                }
            }

            if nextBeam.isEmpty { return }
            prune(&nextBeam)
            swap(&currentBeam, &nextBeam)
        }

        // Trailing omitted letter (e.g. "becaus" -> "because", "potao" -> "potato").
        expandInsertions(at: length, into: &currentBeam)

        for state in currentBeam where state.pendingSwapByte == 0 {
            let node = nodes[Int(state.node)]
            if node.bestWordIndex >= 0 {
                let resolved = resolveWord(node.bestWordIndex)
                record(resolved.word, resolved.rank, resolved.isUserWord, state.cost + Cost.rarity(ofRank: resolved.rank))
            }
            if node.bestContractionIndex >= 0 {
                let resolved = resolveContraction(node.bestContractionIndex)
                record(
                    resolved.word,
                    resolved.rank,
                    resolved.isUserWord,
                    state.cost + Cost.missingApostrophe + Cost.rarity(ofRank: resolved.rank)
                )
            }
        }
    }

    private static func isAdjacentForDeletion(
        deletedByte: UInt8,
        deletedTouch: TouchPoint?,
        neighborByte: UInt8
    ) -> Bool {
        if let deletedTouch, let neighborIdx = SpatialKeyModel.letterIndex(for: neighborByte) {
            return SpatialKeyModel.normalizedDistance(touch: deletedTouch, letterIndex: neighborIdx)
                < SpatialKeyModel.adjacentKeyMaxDistance
        }
        return SpatialKeyModel.keyDistance(from: deletedByte, to: neighborByte) < fallbackAdjacentKeyMaxDistance
    }

    /// Single-letter slips on the commonest 2-letter words ("jt" -> "it", "mu" -> "my", "tk" -> "to").
    /// Uses continuous Gaussian spatial costs when touch points are available (including diagonal neighbors),
    /// and falls back to Phase 1's strict 1.2u adjacent-key neighborhood when no touches are provided.
    private func twoLetterCorrection(
        for key: String,
        typed: Substring,
        in contextBefore: String,
        leftContext: LeftContext?,
        touches: [TouchPoint?],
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

        let costTable = SpatialKeyModel.WordCostTable(typed: bytes, touches: touches)
        let hasTouches = costTable.hasTouchPoints
        var best: Correction?

        func consider(_ entry: Entry, rawScore: Double) {
            guard rawScore <= Self.twoLetterMaxScore else { return }
            let ctxScore = rawScore + contextualDeltaLM(forRank: entry.rank, isUserWord: false, context: leftContext)
            if best == nil || (ctxScore, entry.word) < (best!.score, best!.word) {
                best = Correction(word: entry.word, score: ctxScore, rawScore: rawScore, rank: entry.rank, isUserWord: false)
            }
        }

        // Single-substitution walk on the compact Trie (position 0 or position 1 substituted, not both).
        let rootNode = mainTrie.nodes[0]
        let rootStart = Int(rootNode.edgeStart)
        let rootEnd = rootStart + Int(rootNode.edgeCount)

        for e0 in rootStart..<rootEnd {
            let b0 = mainTrie.edgeLabels[e0]
            guard let idx0 = SpatialKeyModel.letterIndex(for: b0) else { continue }
            let changed0 = (b0 != bytes[0])
            if changed0 && !hasTouches
                && SpatialKeyModel.keyDistance(from: bytes[0], to: b0) >= Self.fallbackAdjacentKeyMaxDistance {
                continue
            }
            let node1ID = mainTrie.edgeTargets[e0]
            guard mainTrie.nodes[Int(node1ID)].bestSubtreeRank < Self.twoLetterMaxTargetRank else { continue }
            let cost0 = costTable.beamCost(at: 0, forLetterIndex: idx0)
                + (changed0 ? Self.firstLetterPenalty(at: 0) : 0)
            guard cost0 <= Self.twoLetterMaxScore else { continue }

            if changed0 {
                // Position 0 already substituted; position 1 must match typed[1] exactly.
                guard let node2ID = mainTrie.child(of: node1ID, for: bytes[1]) else { continue }
                let wordIdx = mainTrie.nodes[Int(node2ID)].bestWordIndex
                guard wordIdx >= 0 else { continue }
                let entry = entries.rawEntries[Int(wordIdx)]
                guard entry.rank < Self.twoLetterMaxTargetRank,
                      !entry.word.contains(where: \.isUppercase) else { continue }
                let cost1 = hasTouches
                    ? costTable.beamCost(at: 1, forLetterIndex: SpatialKeyModel.letterIndex(for: bytes[1])!)
                    : 0
                consider(entry, rawScore: cost0 + cost1 + Cost.rarity(ofRank: entry.rank))
            } else {
                // Position 0 matched; try substituting position 1.
                let node1 = mainTrie.nodes[Int(node1ID)]
                let n1Start = Int(node1.edgeStart)
                let n1End = n1Start + Int(node1.edgeCount)
                for e1 in n1Start..<n1End {
                    let b1 = mainTrie.edgeLabels[e1]
                    guard b1 != bytes[1], let idx1 = SpatialKeyModel.letterIndex(for: b1) else { continue }
                    if !hasTouches
                        && SpatialKeyModel.keyDistance(from: bytes[1], to: b1) >= Self.fallbackAdjacentKeyMaxDistance {
                        continue
                    }
                    let node2ID = mainTrie.edgeTargets[e1]
                    let wordIdx = mainTrie.nodes[Int(node2ID)].bestWordIndex
                    guard wordIdx >= 0 else { continue }
                    let entry = entries.rawEntries[Int(wordIdx)]
                    guard entry.rank < Self.twoLetterMaxTargetRank,
                          !entry.word.contains(where: \.isUppercase) else { continue }
                    consider(entry, rawScore: cost0 + costTable.beamCost(at: 1, forLetterIndex: idx1) + Cost.rarity(ofRank: entry.rank))
                }
            }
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
    /// adjacent-key word ("and", "for", "not", "time") when typed without touch coordinates.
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
            let origIdx = SpatialKeyModel.letterIndex(for: original)!
            for neighborIdx in 0..<SpatialKeyModel.letterCount {
                let neighbor = SpatialKeyModel.asciiLowerA + UInt8(neighborIdx)
                guard neighbor != original,
                      SpatialKeyModel.keyDistance(from: original, to: neighbor) < Self.fallbackAdjacentKeyMaxDistance
                else { continue }
                candidate[index] = neighbor
                guard let nodeID = mainTrie.node(for: candidate) else { continue }
                let wordIdx = mainTrie.nodes[Int(nodeID)].bestWordIndex
                guard wordIdx >= 0 else { continue }
                let entry = entries.rawEntries[Int(wordIdx)]
                guard entry.rank < Self.rareShortWordMaxTargetRank,
                      !entry.word.contains(where: \.isUppercase),
                      plain.rank >= Self.rareShortWordDominanceRatio * max(entry.rank, 1)
                else { continue }
                let score = SpatialKeyModel.fallbackSubstitutionCosts[origIdx * SpatialKeyModel.letterCount + neighborIdx]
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
    /// ("itbis" -> "it is") into two high-frequency words using O(L) Trie lookups and internal/left LM deltas.
    private func splitCorrection(for key: String, leftContext: LeftContext?) -> Correction? {
        let bytes = Array(key.utf8)
        guard bytes.count >= Self.minLengthForWordSplit,
              bytes.allSatisfy({ Self.plainLetters.contains($0) })
        else { return nil }

        func commonHalf(_ range: Range<Int>, maxTwoLetterRank: Int, maxWordRank: Int) -> Entry? {
            let count = range.count
            guard count >= 2 else { return nil }
            var current: UInt32 = 0
            for pos in range {
                guard let next = mainTrie.child(of: current, for: bytes[pos]) else { return nil }
                current = next
            }
            let wordIdx = mainTrie.nodes[Int(current)].bestWordIndex
            guard wordIdx >= 0 else { return nil }
            let entry = entries.rawEntries[Int(wordIdx)]
            guard !entry.word.contains(where: \.isUppercase) else { return nil }
            let rankLimit = count == 2 ? maxTwoLetterRank : maxWordRank
            return entry.rank < rankLimit ? entry : nil
        }

        func splitContextualDelta(left: Entry, right: Entry) -> Double {
            guard let lm = languageModel, left.rank < lm.vocabCount, right.rank < lm.vocabCount else {
                return 0
            }
            let leftDelta = contextualDeltaLM(forRank: left.rank, isUserWord: false, context: leftContext)
            let rightDelta = lm.deltaLM(wordID: UInt16(right.rank), w1: leftContext?.w2, w2: UInt16(left.rank))
            return leftDelta + rightDelta
        }

        // Prefer a direct split (keeping all typed characters) over dropping a bottom-row key.
        var bestDirect: Correction?
        for splitIndex in 2...(bytes.count - 2) {
            guard let left = commonHalf(
                    0..<splitIndex,
                    maxTwoLetterRank: Self.directSplitMaxTwoLetterRank,
                    maxWordRank: Self.directSplitMaxWordRank
                  ),
                  let right = commonHalf(
                    splitIndex..<bytes.count,
                    maxTwoLetterRank: Self.directSplitMaxTwoLetterRank,
                    maxWordRank: Self.directSplitMaxWordRank
                  )
            else { continue }
            let rawScore = Cost.missedSpace + Cost.rarity(ofRank: left.rank) + Cost.rarity(ofRank: right.rank)
            let maxScore = splitIndex >= 3 && (bytes.count - splitIndex) >= 3
                ? Self.directSplitLongHalvesMaxScore
                : Self.directSplitMaxScore
            guard rawScore <= maxScore else { continue }
            let ctxScore = rawScore + splitContextualDelta(left: left, right: right)
            let combined = left.word + " " + right.word
            if bestDirect == nil || (ctxScore, combined) < (bestDirect!.score, bestDirect!.word) {
                bestDirect = Correction(
                    word: combined,
                    score: ctxScore,
                    rawScore: rawScore,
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
            guard let left = commonHalf(
                    0..<slipIndex,
                    maxTwoLetterRank: Self.spaceSlipMaxTwoLetterRank,
                    maxWordRank: Self.spaceSlipMaxWordRank
                  ),
                  let right = commonHalf(
                    (slipIndex + 1)..<bytes.count,
                    maxTwoLetterRank: Self.spaceSlipMaxTwoLetterRank,
                    maxWordRank: Self.spaceSlipMaxWordRank
                  )
            else { continue }
            let rawScore = Cost.spaceSlip + Cost.rarity(ofRank: left.rank) + Cost.rarity(ofRank: right.rank)
            guard rawScore <= Self.spaceSlipMaxScore else { continue }
            let ctxScore = rawScore + splitContextualDelta(left: left, right: right)
            let combined = left.word + " " + right.word
            if bestSlip == nil || (ctxScore, combined) < (bestSlip!.score, bestSlip!.word) {
                bestSlip = Correction(
                    word: combined,
                    score: ctxScore,
                    rawScore: rawScore,
                    rank: max(left.rank, right.rank),
                    isUserWord: false
                )
            }
        }
        return bestSlip
    }

    @inline(__always)
    private static func firstLetterPenalty(at index: Int) -> Double {
        index == 0 ? Cost.firstLetterPenalty : 0
    }
}

extension Autocomplete {
    /// The 50,000 most common American English words from `Resources/en.txt` (licensed separately:
    /// see `Resources/en-LICENSE.md`) paired with the static contextual n-gram language model
    /// `Resources/en_lm.bin` (see `Resources/en-lm-LICENSE.md`).
    public static let english: Autocomplete = {
        guard let url = Bundle.module.url(forResource: "en", withExtension: "txt"),
              let list = try? String(contentsOf: url, encoding: .utf8)
        else {
            // A keyboard that cannot suggest is better than one that crashes.
            return Autocomplete(words: [])
        }
        let words = list.split(whereSeparator: \.isNewline).map(String.init)
        let keys = words.map { Self.key(for: $0) }
        let vocabHash = EnglishLanguageModel.vocabHash(forNormalizedKeys: keys)
        let languageModel = EnglishLanguageModel.loadBundled(expectedVocabHash: vocabHash)
        return Autocomplete(words: words, languageModel: languageModel)
    }()
}
