import Foundation

public struct PinyinInput: Equatable, Sendable {
    public var codes: [UInt8]
    /// Code positions where a syllable must end; `codes.count` marks the last
    /// syllable as complete.
    public var boundaries: Set<Int>
    public var pinnedLetters: [UInt8]

    public init(codes: [UInt8] = [], boundaries: Set<Int> = [], pinnedLetters: [UInt8] = []) {
        self.codes = codes
        self.boundaries = boundaries
        self.pinnedLetters = pinnedLetters
    }

    public init(_ codes: String) {
        self.init(codes: Array(codes.utf8))
    }
}

public struct PinyinMatch: Equatable, Sendable {
    public var text: String
    /// How many leading codes `text` stands for.
    public var codeCount: Int
}

public struct PinyinAnalysis: Equatable, Sendable {
    struct CandidateReading: Equatable, Sendable {
        var syllables: [String]
        var isComplete: Bool
    }

    /// The likeliest reading per syllable ("v" for ü), each only as far as
    /// typed: an unfinished syllable is cut short, an initial is just "zh".
    public var reading: [String] = []
    /// Best first: whole input, then shorter leading parts, initials words interleaved.
    public var candidates: [PinyinMatch] = []
    /// Parallel to `candidates`: the syllable reading and completeness for each match.
    var candidateReadings: [CandidateReading] = []
}

public struct PinyinReading: Equatable, Sendable {
    public var letters: String
    /// A whole syllable or an initial standing for one ("zh" with more codes
    /// after it); `false` for the start of a syllable still being typed.
    public var isComplete: Bool
}

/// A syllable may be typed in full or by its initial (incl. zh/ch/sh): 你好 is
/// "nihao", "nh", "nih" or "nhao". Initials cost `initialsFactor` once per word,
/// not per syllable, since it is a choice made for the word. A leading-part
/// candidate is scored with the best reading of the rest. Full-pinyin input
/// keeps its reading unless initials are `inFullLead` likelier: nearly any keys
/// read as some pinyin (25 "bj" is a'l), yet 北京 should not wait behind 阿里.
public struct PinyinEngine: Sendable {
    public let index: PinyinIndex

    /// Penalty for an unfinished last syllable, so "64" prefers 你 (ni) to 能 (neng).
    public var incompleteFactor = 0.1
    public var initialsFactor = 0.1
    /// Split into reserved places per kind; see `Query.candidates`.
    public var candidateLimit = 150

    static let wordsPerPrefix = 10
    static let incompleteWholeMatches = 40
    /// Per code that fits no reading; far below any real entry.
    static let unreadableScore = -30.0
    static let abbreviatedWholeMatches = 40
    static let abbreviatedMatchesPerPrefix = 8
    static let abbreviatedPrefixMatches = 24
    /// Offered for the first code when nothing reads it as a syllable.
    static let initialCharacters = 40
    static let reservedForWords = 20
    static let reservedForCharacters = 40
    static let maximumAbbreviatedSyllables = 4
    static let abbreviationFloor = log(10_000.0)
    static let inFullLead = log(10.0)

    public init(index: PinyinIndex) {
        self.index = index
    }

    public func analyze(_ input: PinyinInput) -> PinyinAnalysis {
        let query = Query(engine: self, input: input)
        guard query.count > 0 else { return PinyinAnalysis() }
        return query.analysis()
    }

    /// Readings of the leading codes as one syllable, longest first; at equal
    /// length, whole syllables, then (if `allowsIncomplete`) starts of syllables
    /// spanning all of `codes`, then (if `allowsInitials`) initials incl. zh/ch/sh.
    public func readings(
        of codes: ArraySlice<UInt8>,
        maximumLength: Int,
        startingWith prefix: [UInt8] = [],
        allowsIncomplete: Bool,
        allowsInitials: Bool = false
    ) -> [PinyinReading] {
        guard !codes.isEmpty else { return [] }
        let dictionary = index.dictionary
        var complete: [(letters: String, weight: Float)] = []
        var incomplete: [String: Float] = [:]
        var initials: [String: Float] = [:]
        for id in 0..<dictionary.syllableCount where !dictionary.syllableHasNoVowel(id) {
            let syllableCodes = index.codes(ofSyllable: id)
            let letters = dictionary.letters(ofSyllable: id)
            let weight = dictionary.weight(ofSyllable: id)
            if allowsInitials, syllableCodes.count > 1 {
                let length = index.syllableHasTwoLetterInitial(id) && codes.count > 2 && maximumLength >= 2 ? 2 : 1
                for length in 1...length {
                    let initial = letters.prefix(length)
                    if codes.starts(with: syllableCodes.prefix(length)), initial.starts(with: prefix) {
                        initials[String(decoding: initial, as: UTF8.self), default: 0] += weight
                    }
                }
            }
            if syllableCodes.count <= min(maximumLength, codes.count) {
                if codes.starts(with: syllableCodes), letters.starts(with: prefix) {
                    complete.append((String(decoding: letters, as: UTF8.self), weight))
                }
            } else if allowsIncomplete, codes.count <= maximumLength, syllableCodes.starts(with: codes) {
                let start = letters.prefix(codes.count)
                if start.starts(with: prefix) {
                    incomplete[String(decoding: start, as: UTF8.self), default: 0] += weight
                }
            }
        }
        for reading in complete {
            incomplete[reading.letters] = nil
            initials[reading.letters] = nil
        }
        for letters in incomplete.keys {
            initials[letters] = nil
        }
        let all = complete.map { (reading: PinyinReading(letters: $0.letters, isComplete: true), kind: ReadingKind.whole, weight: $0.weight) }
            + incomplete.map { (reading: PinyinReading(letters: $0.key, isComplete: false), kind: ReadingKind.start, weight: $0.value) }
            + initials.map { (reading: PinyinReading(letters: $0.key, isComplete: true), kind: ReadingKind.initial, weight: $0.value) }
        return all.sorted { a, b in
            if a.reading.letters.count != b.reading.letters.count {
                return a.reading.letters.count > b.reading.letters.count
            }
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            if a.weight != b.weight { return a.weight > b.weight }
            return a.reading.letters < b.reading.letters
        }.map(\.reading)
    }

    public static func displayForm(ofSyllable letters: String) -> String {
        switch letters {
        case "lv": "lü"
        case "nv": "nü"
        case "lue": "lüe"
        case "nue": "nüe"
        default: letters
        }
    }
}

private enum ReadingKind: Int {
    case whole, start, initial
}

private struct Query {
    let index: PinyinIndex
    let codes: [UInt8]
    let count: Int
    let isBoundary: [Bool]
    /// `boundariesBefore[p]`: required boundaries at positions below `p`.
    let boundariesBefore: [Int]
    let pinned: [UInt8]
    let incompleteFactor: Double
    let incompleteCost: Double
    let initialsCost: Double
    let candidateLimit: Int
    let wordsPerPrefix = PinyinEngine.wordsPerPrefix
    let incompleteWholeMatches = PinyinEngine.incompleteWholeMatches
    let unreadableScore = PinyinEngine.unreadableScore
    static let maximumSyllableCodes = 6

    /// Codes typed per syllable, one byte each for up to four syllables.
    struct Typed: Equatable {
        var packed: UInt32 = 0

        subscript(syllable: Int) -> Int {
            get { Int(packed >> UInt32(8 * syllable) & 0xFF) }
            set {
                let shift = UInt32(8 * syllable)
                packed = packed & ~(0xFF << shift) | UInt32(newValue) << shift
            }
        }

        static func initials(_ count: Int) -> Typed {
            Typed(packed: 0x0101_0101 >> UInt32(8 * (4 - count)))
        }
    }

    enum Piece {
        case unreadable
        case entry(Int, isIncomplete: Bool)
        /// Index into the initials order.
        case abbreviated(Int, Typed)
    }

    struct Step {
        /// Log-probability of the best reading from here to the end.
        var score: Double
        var end: Int
        var piece: Piece
    }

    struct Abbreviation {
        /// Index into the initials order.
        var entry: Int
        var end: Int
        var typed: Typed
        /// Log-probability of the best whole-input reading starting with it.
        var total: Double
    }

    struct Offer {
        enum Source {
            case text(String, reading: [String], isComplete: Bool)
            case entry(Int)
            case abbreviated(Int, Typed)
        }

        var source: Source
        var codeCount: Int
        var total: Double
    }

    init(engine: PinyinEngine, input: PinyinInput) {
        index = engine.index
        codes = input.codes
        count = codes.count
        var isBoundary = [Bool](repeating: false, count: count + 1)
        for boundary in input.boundaries where boundary > 0 && boundary <= count {
            isBoundary[boundary] = true
        }
        self.isBoundary = isBoundary
        var before = [Int](repeating: 0, count: count + 2)
        for position in 0...count {
            before[position + 1] = before[position] + (isBoundary[position] ? 1 : 0)
        }
        boundariesBefore = before
        pinned = Array(input.pinnedLetters.prefix(count))
        incompleteFactor = engine.incompleteFactor
        incompleteCost = log(max(engine.incompleteFactor, 1e-9))
        initialsCost = log(max(engine.initialsFactor, 1e-9))
        candidateLimit = engine.candidateLimit
    }

    func hasBoundary(from lower: Int, upTo upper: Int) -> Bool {
        boundariesBefore[upper] - boundariesBefore[lower] > 0
    }

    func accepts(_ record: PinyinIndex.Record, at start: Int, length: Int, isIncomplete: Bool) -> Bool {
        if record.hasSyllableWithoutVowel {
            // "n", "ng" etc. would fit almost anywhere, so only as the entire input.
            guard start == 0, length == count, !isIncomplete else { return false }
        }
        let end = start + length
        let hasBoundaryInside = hasBoundary(from: start + 1, upTo: end)
        guard start < pinned.count || hasBoundaryInside else { return true }

        var position = start
        for syllable in 0..<record.syllableCount {
            let letters = index.dictionary.letters(ofSyllable: index.syllableID(syllable, of: record))
            for (offset, letter) in letters.enumerated() {
                guard position < end else { return true }
                if position < pinned.count, pinned[position] != letter { return false }
                position += 1
                let boundarySplitsSyllable = position < end && isBoundary[position] && offset != letters.count - 1
                if boundarySplitsSyllable { return false }
            }
        }
        return true
    }

    func logProbability(_ weight: Double) -> Double {
        log(max(weight, 1e-9) / index.dictionary.totalWeight)
    }

    /// Both `syllable(_:…)` helpers assume the first code already matches.
    func syllable(_ id: Int, isTypedAt position: Int, length: Int) -> Bool {
        if length == 1 { return true }
        if length == 2, index.syllableHasTwoLetterInitial(id), codes[position + 1] == index.codeOfH { return true }
        return length == index.letterCount(ofSyllable: id) && syllable(id, startsWithCodesAt: position, length: length)
    }

    func syllable(_ id: Int, startsWithCodesAt position: Int, length: Int) -> Bool {
        for offset in 1..<length where index.code(offset, ofSyllable: id) != codes[position + offset] {
            return false
        }
        return true
    }

    /// Log-probability penalty for typing the entry as `typed`; `nil` if no
    /// syllable is short, or only an unfinished last one (the main index has those).
    func cost(of record: PinyinIndex.InitialsRecord, typed: Typed, end: Int) -> Double? {
        var short = 0
        var lastIsShort = false
        var stopsInside = false
        for syllable in 0..<record.syllableCount {
            let id = index.syllableID(syllable, of: record)
            let length = typed[syllable]
            guard length != index.letterCount(ofSyllable: id) else { continue }
            short += 1
            if syllable == record.syllableCount - 1 {
                lastIsShort = true
                stopsInside = length > 1 && !(length == 2 && index.syllableHasTwoLetterInitial(id))
            }
        }
        guard short > 0 else { return nil }
        if lastIsShort, end == count {
            if isBoundary[count] {
                // A trailing separator means the last syllable is finished, so it can only be an initial.
                if stopsInside { return nil }
            } else if short == 1 {
                return nil
            }
        }
        let usesInitials = short > 1 || !stopsInside
        return (usesInitials ? initialsCost : 0) + (stopsInside ? incompleteCost : 0)
    }

    /// A separator closes whole syllables or exactly one initial: fan'g is not
    /// f'an (方案) nor f'a'n, while n'h and zh'g are initials.
    func admits(_ record: PinyinIndex.InitialsRecord, at start: Int, typed: Typed, end: Int) -> Bool {
        let hasBoundaryAfter = hasBoundary(from: start + 1, upTo: count + 1)
        guard start < pinned.count || hasBoundaryAfter else { return true }
        var position = start
        for syllable in 0..<record.syllableCount {
            let length = typed[syllable]
            if length > 1, hasBoundary(from: position + 1, upTo: position + length) { return false }
            if hasBoundary(from: position + length, upTo: count + 1),
               length != index.letterCount(ofSyllable: index.syllableID(syllable, of: record)) {
                guard isBoundary[position + length], position == 0 || isBoundary[position] else { return false }
            }
            if position < pinned.count {
                let letters = index.dictionary.letters(ofSyllable: index.syllableID(syllable, of: record))
                for offset in 0..<min(length, letters.count, pinned.count - position)
                    where pinned[position + offset] != letters[offset] {
                    return false
                }
            }
            position += length
            // Pinned letters were chosen one syllable at a time, so "zh" chosen for 94 is not z'h.
            if position < pinned.count, !isBoundary[position] { return false }
        }
        return true
    }

    /// Leading 2-4 syllable words mixing full syllables and initials ("nhao",
    /// "zhg"). Each choice narrows the initials order by the next initial, and
    /// runs shrink ~8x per level, so work stays small for any input length.
    func abbreviations(_ found: (_ entry: Int, _ end: Int, _ typed: Typed, _ score: Double) -> Void) {
        // Two-character runs hold thousands of entries: precompute per-position syllable tables.
        var lastSyllableTables = [[LastSyllableWays]](repeating: [], count: count)
        func lastSyllables(at position: Int) -> [LastSyllableWays] {
            if !lastSyllableTables[position].isEmpty { return lastSyllableTables[position] }
            let remaining = count - position
            let canBeTwoLetterInitial = remaining >= 2 && codes[position + 1] == index.codeOfH
            var table = [LastSyllableWays](repeating: [], count: index.dictionary.syllableCount)
            for id in table.indices where index.code(0, ofSyllable: id) == codes[position] {
                let letters = index.letterCount(ofSyllable: id)
                var ways: LastSyllableWays = []
                if canBeTwoLetterInitial, index.syllableHasTwoLetterInitial(id) { ways.insert(.twoLetterInitial) }
                if letters > 1, letters <= remaining {
                    if syllable(id, startsWithCodesAt: position, length: letters) { ways.insert(.whole) }
                } else if remaining > 1, remaining < letters, !isBoundary[count], !(remaining == 2 && !ways.isEmpty),
                          syllable(id, startsWithCodesAt: position, length: remaining) {
                    ways.insert(.unfinished)
                }
                table[id] = ways
            }
            lastSyllableTables[position] = table
            return table
        }
        var firstSyllableTables = [[Bool]](repeating: [], count: Self.maximumSyllableCodes + 1)
        func firstSyllables(typedWith length: Int) -> [Bool] {
            if firstSyllableTables[length].isEmpty {
                firstSyllableTables[length] = (0..<index.dictionary.syllableCount).map {
                    syllable($0, isTypedAt: 0, length: length)
                }
            }
            return firstSyllableTables[length]
        }

        func scan(_ range: Range<Int>, last: Int, position: Int, typed: Typed) {
            let remaining = count - position
            let allInitials = typed == Typed.initials(last)
            let ways = lastSyllables(at: position)
            let first = typed[0] > 1 ? firstSyllables(typedWith: typed[0]) : []
            for entry in range {
                let (firstSyllable, secondSyllable) = index.firstSyllables(ofInitialsRecordAt: entry)
                if !first.isEmpty, !first[firstSyllable] { continue }
                if last == 1, allInitials, ways[secondSyllable].isEmpty { continue }

                let record = index.initialsRecord(at: entry)
                var at = typed[0]
                var fits = true
                for earlier in 1..<max(last, 1) {
                    let length = typed[earlier]
                    if length > 1, !syllable(index.syllableID(earlier, of: record), isTypedAt: at, length: length) {
                        fits = false
                        break
                    }
                    at += length
                }
                guard fits else { continue }

                let id = index.syllableID(last, of: record)
                func offer(_ length: Int) {
                    var typed = typed
                    typed[last] = length
                    let end = position + length
                    guard let cost = cost(of: record, typed: typed, end: end),
                          admits(record, at: 0, typed: typed, end: end) else { return }
                    found(entry, end, typed, logProbability(Double(record.weight)) + cost)
                }
                if !allInitials { offer(1) }
                if ways[id].contains(.twoLetterInitial) { offer(2) }
                if ways[id].contains(.whole) { offer(index.letterCount(ofSyllable: id)) }
                if ways[id].contains(.unfinished) { offer(remaining) }
            }
        }

        func search(syllable: Int, position: Int, range: Range<Int>?, typed: Typed) {
            let entries = index.entries(withInitial: codes[position], atDepth: syllable, in: range)
            guard !entries.isEmpty else { return }
            let longer = index.endOfExactInitials(in: entries, count: syllable + 1)
            if syllable > 0 {
                scan(entries.lowerBound..<longer, last: syllable, position: position, typed: typed)
            }
            guard syllable + 1 < PinyinEngine.maximumAbbreviatedSyllables, longer < entries.upperBound else { return }
            for length in 1...Self.maximumSyllableCodes {
                let next = position + length
                guard next < count else { break }
                let runsOverBoundary = length > 1 && isBoundary[next - 1]
                guard !runsOverBoundary else { break }
                guard length == 1 || (length == 2 && codes[position + 1] == index.codeOfH)
                    || index.isWholeSyllable(codes[position..<next]) else { continue }
                var typed = typed
                typed[syllable] = length
                search(syllable: syllable + 1, position: next, range: longer..<entries.upperBound, typed: typed)
            }
        }

        guard count > 1, index.initialsCount > 0 else { return }
        search(syllable: 0, position: 0, range: nil, typed: Typed())
    }

    struct Abbreviations {
        var whole: [Abbreviation] = []
        var leading: [[Abbreviation]]

        init(count: Int) {
            leading = [[Abbreviation]](repeating: [], count: count)
        }

        mutating func add(_ match: Abbreviation) {
            func insert(into list: inout [Abbreviation], limit: Int) {
                guard list.count < limit || match.total > list[list.count - 1].total else { return }
                if let same = list.firstIndex(where: { $0.entry == match.entry }) {
                    guard match.total > list[same].total else { return }
                    list.remove(at: same)
                }
                let place = list.firstIndex { $0.total < match.total } ?? list.count
                list.insert(match, at: place)
                if list.count > limit { list.removeLast() }
            }
            if match.end == leading.count {
                insert(into: &whole, limit: PinyinEngine.abbreviatedWholeMatches)
            } else {
                insert(into: &leading[match.end], limit: PinyinEngine.abbreviatedMatchesPerPrefix)
            }
        }

        var bestLeading: [Abbreviation] {
            Array(leading.joined().sorted { $0.total > $1.total }.prefix(PinyinEngine.abbreviatedPrefixMatches))
        }
    }

    func analysis() -> PinyinAnalysis {
        // Backward DP: steps[i] is the best reading of codes i..<count, and
        // inFull[i] the best one using no initials.
        var steps = [Step](repeating: Step(score: 0, end: count, piece: .unreadable), count: count + 1)
        var inFull = steps
        var readsInFull = [Bool](repeating: true, count: count + 1)
        var exactFromStart = [Range<Int>](repeating: 0..<0, count: count + 1)
        var longerFromStart = 0..<0
        var abbreviations = Abbreviations(count: count)
        var charactersForFirstCode = 0..<0

        for start in stride(from: count - 1, through: 0, by: -1) {
            var best = Step(score: unreadableScore + steps[start + 1].score, end: start + 1, piece: .unreadable)
            var bestInFull = Step(score: unreadableScore + inFull[start + 1].score, end: start + 1, piece: .unreadable)
            var range = 0..<index.count
            for end in (start + 1)...count {
                range = index.entries(withKeyPrefix: codes[start..<end], in: range)
                if range.isEmpty { break }
                let length = end - start
                let exact = range.lowerBound..<index.endOfExactMatches(in: range, length: length)
                if start == 0 { exactFromStart[end] = exact }

                // Heaviest first, so the first that fits is the best.
                for entry in exact {
                    let record = index.record(at: entry)
                    guard accepts(record, at: start, length: length, isIncomplete: false) else { continue }
                    let score = logProbability(Double(record.weight))
                    if score + steps[end].score > best.score {
                        best = Step(score: score + steps[end].score, end: end, piece: .entry(entry, isIncomplete: false))
                    }
                    if score + inFull[end].score > bestInFull.score {
                        bestInFull = Step(
                            score: score + inFull[end].score, end: end, piece: .entry(entry, isIncomplete: false)
                        )
                    }
                    break
                }

                guard end == count, !isBoundary[count] else { continue }
                let unfinishedEntries = exact.upperBound..<range.upperBound
                if start == 0 { longerFromStart = unfinishedEntries }
                var heaviest: (entry: Int, weight: Float)?
                for entry in unfinishedEntries {
                    let record = index.record(at: entry)
                    guard record.lastSyllableStart < length, record.weight > heaviest?.weight ?? 0,
                          accepts(record, at: start, length: length, isIncomplete: true) else { continue }
                    heaviest = (entry, record.weight)
                }
                if let heaviest {
                    let score = logProbability(Double(heaviest.weight) * incompleteFactor)
                    if score > best.score {
                        best = Step(score: score, end: count, piece: .entry(heaviest.entry, isIncomplete: true))
                    }
                    if score > bestInFull.score {
                        bestInFull = Step(score: score, end: count, piece: .entry(heaviest.entry, isIncomplete: true))
                    }
                }
            }
            inFull[start] = bestInFull
            if case .unreadable = bestInFull.piece {
                readsInFull[start] = false
            } else {
                readsInFull[start] = readsInFull[bestInFull.end]
            }

            var entries: Range<Int>?
            for syllables in 1...min(PinyinEngine.maximumAbbreviatedSyllables, count - start) {
                let end = start + syllables
                let found = index.entries(withInitial: codes[end - 1], atDepth: syllables - 1, in: entries)
                if found.isEmpty { break }
                let exact = found.lowerBound..<index.endOfExactInitials(in: found, count: syllables)
                entries = exact.upperBound..<found.upperBound
                let typed = Typed.initials(syllables)

                if syllables == 1 {
                    if start == 0 { charactersForFirstCode = exact }
                    // As the last code, this is the unfinished syllable already handled above.
                    guard end < count else { continue }
                    for entry in exact {
                        let record = index.initialsRecord(at: entry)
                        guard index.letterCount(ofSyllable: record.firstSyllable) > 1,
                              admits(record, at: start, typed: typed, end: end) else { continue }
                        let score = logProbability(Double(record.weight)) + initialsCost + steps[end].score
                        if score > best.score {
                            best = Step(score: score, end: end, piece: .abbreviated(entry, typed))
                        }
                        break
                    }
                    continue
                }

                // Heaviest first; at the start the runners-up are kept as candidates too.
                var wanted = 1
                if start == 0 {
                    wanted = end == count ? PinyinEngine.abbreviatedWholeMatches : PinyinEngine.abbreviatedMatchesPerPrefix
                }
                for entry in exact {
                    let record = index.initialsRecord(at: entry)
                    guard let cost = cost(of: record, typed: typed, end: end),
                          admits(record, at: start, typed: typed, end: end) else { continue }
                    let total = logProbability(Double(record.weight)) + cost + steps[end].score
                    if total > best.score {
                        best = Step(score: total, end: end, piece: .abbreviated(entry, typed))
                    }
                    if start == 0 {
                        abbreviations.add(Abbreviation(entry: entry, end: end, typed: typed, total: total))
                    }
                    wanted -= 1
                    if wanted == 0 { break }
                }
            }

            if start == 0 {
                self.abbreviations { entry, end, typed, score in
                    let total = score + steps[end].score
                    if total > best.score {
                        best = Step(score: total, end: end, piece: .abbreviated(entry, typed))
                    }
                    abbreviations.add(Abbreviation(entry: entry, end: end, typed: typed, total: total))
                }
            }
            steps[start] = best
        }

        // A full typist's reading must not flip to a slightly likelier initials one.
        let isInFull = readsInFull[0] && inFull[0].score >= steps[0].score - PinyinEngine.inFullLead
        let path = isInFull ? inFull : steps
        var reading: [String] = []
        var sentence = ""
        var pieces = 0
        var isReadable = true
        var stopsInsideASyllable = false
        var position = 0
        while position < count {
            let step = path[position]
            pieces += 1
            switch step.piece {
            case .entry(let entry, let isIncomplete):
                stopsInsideASyllable = isIncomplete
                let record = index.record(at: entry)
                var syllables = index.syllables(of: record)
                if isIncomplete, let last = syllables.last {
                    syllables[syllables.count - 1] = String(last.prefix(count - position - record.lastSyllableStart))
                }
                reading += syllables
                sentence += index.text(of: record)
            case .abbreviated(let entry, let typed):
                let record = index.record(of: index.initialsRecord(at: entry))
                for (syllable, letters) in index.syllables(of: record).enumerated() {
                    reading.append(String(letters.prefix(typed[syllable])))
                }
                sentence += index.text(of: record)
            case .unreadable:
                let letter = position < pinned.count
                    ? pinned[position]
                    : index.coding.placeholderLetter(forCode: codes[position])
                reading.append(String(decoding: [letter], as: UTF8.self))
                isReadable = false
            }
            position = step.end
        }

        let result = candidates(
            sentence: pieces > 1 && isReadable ? sentence : nil,
            sentenceReading: reading,
            sentenceIsComplete: !stopsInsideASyllable,
            sentenceScore: path[0].score,
            steps: steps,
            exactFromStart: exactFromStart,
            longerFromStart: longerFromStart,
            charactersForFirstCode: charactersForFirstCode,
            abbreviations: abbreviations,
            readsInFull: isInFull,
            // Unfinished input may be initials: 5849 reads kui'y, yet may mean 今天.
            offersLeadingInitials: !isInFull || stopsInsideASyllable
        )
        return PinyinAnalysis(
            reading: reading,
            candidates: result.candidates,
            candidateReadings: result.candidateReadings
        )
    }

    /// Full-pinyin kinds in fixed order (sentence, whole input, leading words,
    /// first characters), each capped so later kinds keep reserved places; then
    /// initials entries merged in by score. No leading initials for full input
    /// ending on a whole syllable (fangan must not offer 方案 for f'a).
    func candidates(
        sentence: String?,
        sentenceReading: [String],
        sentenceIsComplete: Bool,
        sentenceScore: Double,
        steps: [Step],
        exactFromStart: [Range<Int>],
        longerFromStart: Range<Int>,
        charactersForFirstCode: Range<Int>,
        abbreviations: Abbreviations,
        readsInFull: Bool,
        offersLeadingInitials: Bool
    ) -> (candidates: [PinyinMatch], candidateReadings: [PinyinAnalysis.CandidateReading]) {
        // Offers are index positions; text is only decoded for those that make the list.
        func offer(_ entry: Int, weight: Double, codeCount: Int) -> Offer {
            Offer(source: .entry(entry), codeCount: codeCount, total: logProbability(weight) + steps[codeCount].score)
        }

        let first = sentence.map {
            [Offer(
                source: .text($0, reading: sentenceReading, isComplete: sentenceIsComplete),
                codeCount: count,
                total: sentenceScore
            )]
        } ?? []

        var matches: [(entry: Int, score: Double)] = []
        var offersCharacter = false
        for entry in exactFromStart[count] where matches.count < candidateLimit {
            let record = index.record(at: entry)
            if accepts(record, at: 0, length: count, isIncomplete: false) {
                matches.append((entry, Double(record.weight)))
                if record.syllableCount == 1 { offersCharacter = true }
            }
        }
        var incomplete: [(entry: Int, score: Double)] = []
        for entry in longerFromStart {
            let record = index.record(at: entry)
            let score = Double(record.weight) * incompleteFactor
            guard record.lastSyllableStart < count,
                  incomplete.count < incompleteWholeMatches || score > incomplete[incomplete.count - 1].score,
                  accepts(record, at: 0, length: count, isIncomplete: true) else { continue }
            let place = incomplete.firstIndex { $0.score < score } ?? incomplete.count
            incomplete.insert((entry, score), at: place)
            if incomplete.count > incompleteWholeMatches { incomplete.removeLast() }
            if record.syllableCount == 1 { offersCharacter = true }
        }
        matches = (matches + incomplete).sorted { $0.score > $1.score }
        var whole = matches.map { offer($0.entry, weight: $0.score, codeCount: count) }

        var words: [Offer] = []
        for length in stride(from: count - 1, through: 1, by: -1) where words.count < candidateLimit {
            var added = 0
            for entry in exactFromStart[length] where added < wordsPerPrefix {
                let record = index.record(at: entry)
                guard record.syllableCount > 1, accepts(record, at: 0, length: length, isIncomplete: false) else {
                    continue
                }
                words.append(offer(entry, weight: Double(record.weight), codeCount: length))
                added += 1
            }
        }

        var characters: [[Offer]] = []
        for length in stride(from: min(count - 1, Self.maximumSyllableCodes), through: 1, by: -1) {
            var group: [Offer] = []
            for entry in exactFromStart[length] where group.count < candidateLimit {
                let record = index.record(at: entry)
                guard record.syllableCount == 1, accepts(record, at: 0, length: length, isIncomplete: false) else {
                    continue
                }
                group.append(offer(entry, weight: Double(record.weight), codeCount: length))
            }
            if !group.isEmpty {
                characters.append(group)
                offersCharacter = true
            }
        }
        // Nothing reads even the first code as a syllable ("55"); always offer a way forward.
        if !offersCharacter {
            var group: [Offer] = []
            for entry in charactersForFirstCode where group.count < PinyinEngine.initialCharacters {
                let record = index.initialsRecord(at: entry)
                guard admits(record, at: 0, typed: Typed.initials(1), end: 1) else { continue }
                group.append(Offer(
                    source: .abbreviated(entry, Typed.initials(1)),
                    codeCount: 1,
                    total: logProbability(Double(record.weight) * incompleteFactor) + steps[1].score
                ))
            }
            if !group.isEmpty { characters.append(group) }
        }

        let floor = steps[0].score - PinyinEngine.abbreviationFloor
        func offers(_ matches: [Abbreviation]) -> [Offer] {
            matches.filter { $0.total >= floor }.map {
                Offer(source: .abbreviated($0.entry, $0.typed), codeCount: $0.end, total: $0.total)
            }
        }
        var abbreviatedWhole = offers(abbreviations.whole)
        var abbreviatedLeading = offersLeadingInitials ? offers(abbreviations.bestLeading) : []

        var places = max(candidateLimit - first.count, 0)
        let characterCount = characters.reduce(0) { $0 + $1.count }
        let forCharacters = min(characterCount, PinyinEngine.reservedForCharacters)
        let forLeading = min(abbreviatedLeading.count, PinyinEngine.abbreviatedPrefixMatches)
        let forWords = min(words.count, PinyinEngine.reservedForWords)

        // Whole-input entries compete as one kind, full and initials alike.
        let forWhole = max(min(whole.count + abbreviatedWhole.count, places - forWords - forLeading - forCharacters), 0)
        while whole.count + abbreviatedWhole.count > forWhole {
            if let last = abbreviatedWhole.last, last.total <= whole.last?.total ?? -.infinity {
                abbreviatedWhole.removeLast()
            } else if !whole.isEmpty {
                whole.removeLast()
            } else {
                abbreviatedWhole.removeLast()
            }
        }
        places -= forWhole
        words.removeLast(max(words.count - max(places - forLeading - forCharacters, 0), 0))
        places -= words.count
        abbreviatedLeading.removeLast(max(abbreviatedLeading.count - max(places - forCharacters, 0), 0))
        places -= abbreviatedLeading.count

        var shares = [Int](repeating: 0, count: characters.count)
        var open = Array(characters.indices)
        places = max(places, 0)
        while places > 0, !open.isEmpty {
            let share = max(places / open.count, 1)
            var stillOpen: [Int] = []
            for group in open where places > 0 {
                let taken = min(share, characters[group].count - shares[group], places)
                shares[group] += taken
                places -= taken
                if shares[group] < characters[group].count { stillOpen.append(group) }
            }
            open = stillOpen
        }

        var inFull = first + whole + words
        for (group, share) in zip(characters, shares) {
            inFull += group.prefix(share)
        }
        let byInitials = (abbreviatedWhole + abbreviatedLeading).sorted { $0.total > $1.total }

        var bestFrom = [Double](repeating: -.infinity, count: inFull.count + 1)
        for position in stride(from: inFull.count - 1, through: 0, by: -1) {
            bestFrom[position] = max(bestFrom[position + 1], inFull[position].total)
        }
        var candidates: [PinyinMatch] = []
        var candidateReadings: [PinyinAnalysis.CandidateReading] = []
        candidates.reserveCapacity(inFull.count + byInitials.count)
        candidateReadings.reserveCapacity(inFull.count + byInitials.count)
        var seen: Set<String> = []
        func add(_ offer: Offer) {
            let text: String
            let candidateReading: PinyinAnalysis.CandidateReading
            switch offer.source {
            case .text(let sentenceText, let reading, let isComplete):
                text = sentenceText
                candidateReading = PinyinAnalysis.CandidateReading(syllables: reading, isComplete: isComplete)
            case .entry(let entry):
                let record = index.record(at: entry)
                text = index.text(of: record)
                guard seen.insert(text).inserted else { return }
                var syllables = index.syllables(of: record)
                let isIncomplete = offer.codeCount < record.keyLength
                if isIncomplete, let last = syllables.last {
                    syllables[syllables.count - 1] = String(last.prefix(offer.codeCount - record.lastSyllableStart))
                }
                candidates.append(PinyinMatch(text: text, codeCount: offer.codeCount))
                candidateReadings.append(PinyinAnalysis.CandidateReading(syllables: syllables, isComplete: !isIncomplete))
                return
            case .abbreviated(let entry, let typed):
                let initialsRecord = index.initialsRecord(at: entry)
                let record = index.record(of: initialsRecord)
                text = index.text(of: record)
                guard seen.insert(text).inserted else { return }
                let fullSyllables = index.syllables(of: record)
                let syllables = fullSyllables.enumerated().map { String($0.element.prefix(typed[$0.offset])) }
                let isComplete: Bool
                if fullSyllables.count == 1 {
                    isComplete = typed[0] == fullSyllables[0].count
                } else {
                    let lastIndex = fullSyllables.count - 1
                    let lastID = index.syllableID(lastIndex, of: initialsRecord)
                    let lastTyped = typed[lastIndex]
                    let stopsInside = lastTyped < fullSyllables[lastIndex].count
                        && lastTyped > 1
                        && !(lastTyped == 2 && index.syllableHasTwoLetterInitial(lastID))
                    isComplete = !stopsInside
                }
                candidates.append(PinyinMatch(text: text, codeCount: offer.codeCount))
                candidateReadings.append(PinyinAnalysis.CandidateReading(syllables: syllables, isComplete: isComplete))
                return
            }
            if seen.insert(text).inserted {
                candidates.append(PinyinMatch(text: text, codeCount: offer.codeCount))
                candidateReadings.append(candidateReading)
            }
        }
        var position = 0
        if readsInFull, !inFull.isEmpty {
            add(inFull[0])
            position = 1
        }
        for offer in byInitials {
            while position < inFull.count, bestFrom[position] >= offer.total {
                add(inFull[position])
                position += 1
            }
            add(offer)
        }
        inFull[position...].forEach(add)
        return (candidates, candidateReadings)
    }
}

private struct LastSyllableWays: OptionSet {
    let rawValue: UInt8
    static let twoLetterInitial = LastSyllableWays(rawValue: 1)
    static let whole = LastSyllableWays(rawValue: 2)
    static let unfinished = LastSyllableWays(rawValue: 4)
}
