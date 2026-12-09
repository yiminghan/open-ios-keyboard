import Foundation

/// What the user has typed towards some pinyin, in the codes of a
/// `PinyinKeyCoding`, and what they have said about how to read it.
public struct PinyinInput: Equatable, Sendable {
    /// One code per letter: digits on a 9-key pad, where a code stands for
    /// several letters, or the letters themselves on a full keyboard.
    public var codes: [UInt8]
    /// Positions in `codes` where one syllable must end and the next start,
    /// counted in codes from the front. `codes.count` means the last syllable
    /// is complete.
    public var boundaries: Set<Int>
    /// The letters the leading codes stand for, where the user has chosen.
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

/// Text that some leading part of the input can be read as.
public struct PinyinMatch: Equatable, Sendable {
    public var text: String
    /// How many codes, from the front, the text stands for.
    public var codeCount: Int
}

public struct PinyinAnalysis: Equatable, Sendable {
    /// The likeliest reading of the whole input, syllable by syllable, with
    /// "v" for ü, as far as each syllable was typed: the last one is cut
    /// short if the input ends inside it, and a syllable typed by its
    /// initial is only that ("n", "zh").
    public var reading: [String] = []
    /// Best first: text for the whole input, then for shorter and shorter
    /// leading parts of it. Words typed by their initials are placed among
    /// these by how likely they are.
    public var candidates: [PinyinMatch] = []
}

/// A way to read the first codes of an input as the start of pinyin.
public struct PinyinReading: Equatable, Sendable {
    /// One letter per code, with "v" for ü.
    public var letters: String
    /// Whether this is all the codes of one syllable: a whole syllable, or
    /// an initial standing for one ("n", "zh" with more codes after it).
    /// Otherwise it is the start of a syllable that is still being typed.
    public var isComplete: Bool
}

/// Turns typed codes into candidates. It works in the codes of whichever
/// coding its index was built for, so pinyin on a 9-key pad and on a full
/// keyboard share it.
///
/// A syllable can be typed in full or by its initial alone: its first letter
/// or, for zh, ch and sh, also the two letters. So 你好 is "nihao", "nh",
/// "nih" and "nhao". How candidates typed these ways are ranked:
///
/// - An entry typed in full counts with its weight, as a probability.
/// - An entry with syllables given by their initials counts
///   `initialsFactor` of that, once, however many they are: typing by
///   initials is a choice made for a word, not for each syllable. So a word
///   by initials has to be ten times as common as a reading in full of the
///   same codes to come before it, and no more than that however long it
///   is: the longer the input, the fewer readings in full there are for it
///   to compete with.
/// - An entry whose last syllable the input stops inside counts
///   `incompleteFactor` of its weight, and one that is short in both ways
///   ("zh'gu" for 中国) both factors.
/// - A candidate for only the front of the input is judged together with the
///   best reading of the rest. Candidates typed in full keep their order
///   (everything typed, then shorter leading parts); one typed by initials
///   goes after the last of those that reads the input at least as well, and
///   is left out if it reads the input far worse than the best reading does.
/// - While everything typed reads as pinyin in full, that reading is the one
///   shown and its candidate stays first. If it also ends with a whole
///   syllable, words by initials are only offered for all of the input, not
///   for leading parts; while the last syllable is unfinished they are, since
///   such input may as well be initials. So what someone typing in full sees
///   first does not change, and the common words with those initials follow
///   from the second place on. Only a reading with
///   initials that is more than ten times likelier takes over: nearly any
///   keys read as some pinyin in full (25, "bj", is a'l), and 北京 should
///   not wait behind 阿里.
public struct PinyinEngine: Sendable {
    public let index: PinyinIndex

    /// How much less a word counts when the input stops inside its last
    /// syllable, so "64" prefers 你 (ni) to 能 (neng).
    public var incompleteFactor = 0.1
    /// How much less a word counts when syllables of it are typed by their
    /// initials. For "64", 你 and 米 come before 那个 (n'g) and 你好 (n'h),
    /// which follow among the characters a tenth as common as they are.
    public var initialsFactor = 0.1
    /// The most candidates offered. Each kind has places kept for it, so
    /// that one long list (the 130 characters read ying or xing, for 9464)
    /// cannot leave the others without any; see `Query.candidates`.
    public var candidateLimit = 150

    /// Words offered for each shorter leading part of the input.
    static let wordsPerPrefix = 10
    /// Entries offered that the input stops inside the last syllable of.
    static let incompleteWholeMatches = 40
    /// The log-probability given to a code that fits no reading, far below
    /// any real entry's.
    static let unreadableScore = -30.0
    /// Words typed by initials offered for the whole input, for each
    /// shorter leading part of it, and for all the leading parts together.
    static let abbreviatedWholeMatches = 40
    static let abbreviatedMatchesPerPrefix = 8
    static let abbreviatedPrefixMatches = 24
    /// Characters offered for the first code alone when nothing reads it as
    /// a syllable.
    static let initialCharacters = 40
    /// Places kept for the words and for the single characters of leading
    /// parts of the input, however many candidates there are for all of it.
    static let reservedForWords = 20
    static let reservedForCharacters = 40
    /// The longest word matched by initials, in syllables.
    static let maximumAbbreviatedSyllables = 4
    /// An entry typed by initials is not offered if the best reading of the
    /// input that starts with it is this much less likely, as a difference
    /// of log-probabilities, than the best reading there is: one in ten
    /// thousand.
    static let abbreviationFloor = log(10_000.0)
    /// Input that reads as pinyin in full is taken as that unless a reading
    /// with initials is this much likelier, as a difference of
    /// log-probabilities: ten times.
    static let inFullLead = log(10.0)

    public init(index: PinyinIndex) {
        self.index = index
    }

    // MARK: - Candidates

    public func analyze(_ input: PinyinInput) -> PinyinAnalysis {
        let query = Query(engine: self, input: input)
        guard query.count > 0 else { return PinyinAnalysis() }
        return query.analysis()
    }

    /// How the leading codes of `codes` can be read as one syllable, longest
    /// first: the whole syllables that some leading codes spell, and, if
    /// `allowsIncomplete`, what `codes` as a whole could be the start of.
    ///
    /// - Parameters:
    ///   - maximumLength: The longest syllable to consider, in codes.
    ///   - prefix: Letters the reading must start with.
    ///   - allowsInitials: Also list the initials the first codes can be, on
    ///     their own, for a word typed by initials: each letter of the first
    ///     code that starts a syllable, and "zh", "ch" or "sh". They come
    ///     after the syllables of the same length.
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
            // The start of a syllable already says as much.
            initials[letters] = nil
        }
        // Whole syllables, then starts of syllables, then initials.
        let all = complete.map { (reading: PinyinReading(letters: $0.letters, isComplete: true), kind: 0, weight: $0.weight) }
            + incomplete.map { (reading: PinyinReading(letters: $0.key, isComplete: false), kind: 1, weight: $0.value) }
            + initials.map { (reading: PinyinReading(letters: $0.key, isComplete: true), kind: 2, weight: $0.value) }
        return all.sorted { a, b in
            if a.reading.letters.count != b.reading.letters.count {
                return a.reading.letters.count > b.reading.letters.count
            }
            if a.kind != b.kind { return a.kind < b.kind }
            if a.weight != b.weight { return a.weight > b.weight }
            return a.reading.letters < b.reading.letters
        }.map(\.reading)
    }

    // MARK: - Display

    /// A syllable as it is written, with ü where the input spells it "v".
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

/// One analysis: the input, unpacked, and the search over it.
private struct Query {
    let index: PinyinIndex
    let codes: [UInt8]
    let count: Int
    /// `isBoundary[p]`: a syllable must end at code `p`.
    let isBoundary: [Bool]
    /// The number of required boundaries before each position, to see
    /// quickly whether a span holds any.
    let boundariesBefore: [Int]
    let pinned: [UInt8]
    let incompleteFactor: Double
    /// The logarithms of the engine's factors, to add to log-probabilities.
    let incompleteCost: Double
    let initialsCost: Double
    let candidateLimit: Int
    let wordsPerPrefix = PinyinEngine.wordsPerPrefix
    let incompleteWholeMatches = PinyinEngine.incompleteWholeMatches
    let unreadableScore = PinyinEngine.unreadableScore

    /// How many codes each syllable of a word was typed with: all of the
    /// syllable's, or one or two for its initial, or some for a last
    /// syllable the input stops inside. Holds up to four syllables.
    struct Typed: Equatable {
        var packed: UInt32 = 0

        subscript(syllable: Int) -> Int {
            get { Int(packed >> UInt32(8 * syllable) & 0xFF) }
            set {
                let shift = UInt32(8 * syllable)
                packed = packed & ~(0xFF << shift) | UInt32(newValue) << shift
            }
        }

        /// Every syllable by one code.
        static func initials(_ count: Int) -> Typed {
            Typed(packed: 0x0101_0101 >> UInt32(8 * (4 - count)))
        }
    }

    /// What a stretch of the input is read as.
    enum Piece {
        /// A code that fits nothing.
        case unreadable
        /// An entry of the main index typed in full, or up to somewhere in
        /// its last syllable.
        case entry(Int, isIncomplete: Bool)
        /// An entry of the initials order, with a syllable typed short.
        case abbreviated(Int, Typed)
    }

    /// One piece of the best reading from some position on.
    struct Step {
        /// The log-probability of the best reading from here to the end.
        var score: Double
        var end: Int
        var piece: Piece
    }

    /// An entry read from the start of the input with a syllable typed by
    /// its initial.
    struct Abbreviation {
        /// Its place in the initials order.
        var entry: Int
        var end: Int
        var typed: Typed
        /// The log-probability of the best reading of the whole input that
        /// starts with it.
        var total: Double
    }

    /// A candidate on its way into the list.
    struct Offer {
        enum Source {
            case text(String)
            /// A place in the main index.
            case entry(Int)
            /// A place in the initials order.
            case abbreviated(Int)
        }

        var source: Source
        var codeCount: Int
        /// As for `Abbreviation`.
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

    /// Whether the entry may be read at `start`, covering `length` codes. If
    /// `isIncomplete`, the input ends inside the entry's last syllable.
    func accepts(_ record: PinyinIndex.Record, at start: Int, length: Int, isIncomplete: Bool) -> Bool {
        if record.hasSyllableWithoutVowel {
            // "n", "ng" and the like would fit almost anywhere, so they only
            // count when they are all that was typed.
            guard start == 0, length == count, !isIncomplete else { return false }
        }
        let end = start + length
        let hasBoundaryInside = boundariesBefore[end] - boundariesBefore[start + 1] > 0
        guard start < pinned.count || hasBoundaryInside else { return true }

        var position = start
        for syllable in 0..<record.syllableCount {
            let letters = index.dictionary.letters(ofSyllable: index.syllableID(syllable, of: record))
            for (offset, letter) in letters.enumerated() {
                guard position < end else { return true }
                if position < pinned.count, pinned[position] != letter { return false }
                position += 1
                // A required boundary has to fall between two syllables.
                if position < end, isBoundary[position], offset != letters.count - 1 { return false }
            }
        }
        return true
    }

    func logProbability(_ weight: Double) -> Double {
        log(max(weight, 1e-9) / index.dictionary.totalWeight)
    }

    // MARK: - Initials

    /// Whether `length` codes at `position` can stand for the syllable: all
    /// of its codes, its first, or the two of zh, ch and sh.
    func syllable(_ id: Int, isTypedAt position: Int, length: Int) -> Bool {
        if length == 1 { return true }
        if length == 2, index.syllableHasTwoLetterInitial(id), codes[position + 1] == index.codeOfH { return true }
        return length == index.letterCount(ofSyllable: id) && syllable(id, startsWithCodesAt: position, length: length)
    }

    /// Whether the syllable's codes begin with the `length` codes at
    /// `position`. The first is known to be the same.
    func syllable(_ id: Int, startsWithCodesAt position: Int, length: Int) -> Bool {
        for offset in 1..<length where index.code(offset, ofSyllable: id) != codes[position + offset] {
            return false
        }
        return true
    }

    /// What typing an entry this way costs, as a log-probability to add to
    /// its own: `initialsCost` if any syllable is given by its initial, and
    /// `incompleteCost` if the input stops inside the last one. `nil` if
    /// this is not a reading by initials to offer: no syllable is short, or
    /// only the end of the last syllable is missing at the end of the input,
    /// which the main index finds.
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
                // More than the initial, less than the syllable.
                stopsInside = length > 1 && !(length == 2 && index.syllableHasTwoLetterInitial(id))
            }
        }
        guard short > 0 else { return nil }
        if lastIsShort, end == count {
            if isBoundary[count] {
                // A separator after everything says the last syllable is
                // not unfinished. An initial is as much as will be typed.
                if stopsInside { return nil }
            } else if short == 1 {
                return nil
            }
        }
        return (short > 1 || !stopsInside ? initialsCost : 0) + (stopsInside ? incompleteCost : 0)
    }

    /// Whether the separators and the chosen letters allow the entry at
    /// `start` with its syllables typed as in `typed`.
    ///
    /// What a separator closes is whole syllables or one initial: in fan'g
    /// the fan is not f'an (方案) nor f'a'n, while n'h and zh'g are initials.
    func admits(_ record: PinyinIndex.InitialsRecord, at start: Int, typed: Typed, end: Int) -> Bool {
        let hasBoundaryAfter = boundariesBefore[count + 1] - boundariesBefore[start + 1] > 0
        guard start < pinned.count || hasBoundaryAfter else { return true }
        var position = start
        for syllable in 0..<record.syllableCount {
            let length = typed[syllable]
            // A required boundary has to fall between two syllables.
            if length > 1, boundariesBefore[position + length] - boundariesBefore[position + 1] > 0 { return false }
            // A syllable by its initial, with a separator somewhere after
            // it: the initial is all there is between two boundaries.
            if boundariesBefore[count + 1] - boundariesBefore[position + length] > 0,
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
            // The letters were chosen syllable by syllable, each closed with
            // a boundary, so among them a syllable ends nowhere else: "zh"
            // chosen for 94 is not z'h.
            if position < pinned.count, !isBoundary[position] { return false }
        }
        return true
    }

    /// Finds the entries of two to four syllables that some leading codes
    /// stand for with at least one syllable typed in full or stopped inside
    /// and at least one by its initial ("nhao", "zhg", "nihm"). Words typed
    /// by first letters alone are a plain lookup and are not reported here.
    ///
    /// The search goes syllable by syllable. The codes a syllable takes are
    /// one, two where they can be zh, ch or sh, or those of a whole syllable,
    /// and each choice narrows the initials order by the next syllable's
    /// first code. With at most four syllables, and the runs of entries
    /// shrinking about eightfold at each, the work stays small whatever the
    /// length of the input.
    func abbreviations(_ found: (_ entry: Int, _ end: Int, _ typed: Typed, _ score: Double) -> Void) {
        // The largest runs, of two-character words, hold a few thousand
        // entries, so each entry is first looked up in two small tables made
        // once for its place in the input: can its last syllable be typed
        // here with more than its first code, and can its first syllable be
        // typed with the codes taken for it.
        let twoLetterInitial: UInt8 = 1, whole: UInt8 = 2, unfinished: UInt8 = 4
        var lastSyllableTables = [[UInt8]](repeating: [], count: count)
        func lastSyllables(at position: Int) -> [UInt8] {
            if !lastSyllableTables[position].isEmpty { return lastSyllableTables[position] }
            let remaining = count - position
            let canBeTwoLetterInitial = remaining >= 2 && codes[position + 1] == index.codeOfH
            var table = [UInt8](repeating: 0, count: index.dictionary.syllableCount)
            for id in table.indices where index.code(0, ofSyllable: id) == codes[position] {
                let letters = index.letterCount(ofSyllable: id)
                var ways: UInt8 = 0
                if canBeTwoLetterInitial, index.syllableHasTwoLetterInitial(id) { ways |= twoLetterInitial }
                if letters > 1, letters <= remaining {
                    if syllable(id, startsWithCodesAt: position, length: letters) { ways |= whole }
                } else if remaining > 1, remaining < letters, !isBoundary[count], !(remaining == 2 && ways != 0),
                          syllable(id, startsWithCodesAt: position, length: remaining) {
                    ways |= unfinished
                }
                table[id] = ways
            }
            lastSyllableTables[position] = table
            return table
        }
        var firstSyllableTables = [[Bool]](repeating: [], count: 7)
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
                if last == 1, allInitials, ways[secondSyllable] == 0 { continue }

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
                if ways[id] & twoLetterInitial != 0 { offer(2) }
                if ways[id] & whole != 0 { offer(index.letterCount(ofSyllable: id)) }
                if ways[id] & unfinished != 0 { offer(remaining) }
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
            for length in 1...6 {
                let next = position + length
                // A syllable cannot run over a required boundary.
                guard next < count, length == 1 || !isBoundary[next - 1] else { break }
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

    /// The best few of the entries read by initials from the start of the
    /// input, for all of it and for each leading part.
    struct Abbreviations {
        var whole: [Abbreviation] = []
        /// By the number of codes they stand for.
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

        /// The likeliest of those for leading parts, likeliest first.
        var bestLeading: [Abbreviation] {
            Array(leading.joined().sorted { $0.total > $1.total }.prefix(PinyinEngine.abbreviatedPrefixMatches))
        }
    }

    // MARK: - Analysis

    func analysis() -> PinyinAnalysis {
        // steps[i] is the best way to read the codes from i to the end,
        // filled in from the back, and inFull[i] the best way that takes no
        // syllable for its initial. Reading from the front, the entries
        // typed with exactly the first `end` codes are kept for the
        // candidates.
        var steps = [Step](repeating: Step(score: 0, end: count, piece: .unreadable), count: count + 1)
        var inFull = steps
        // Whether inFull[i] reads every code from i on.
        var readsInFull = [Bool](repeating: true, count: count + 1)
        var exactFromStart = [Range<Int>](repeating: 0..<0, count: count + 1)
        var longerFromStart = 0..<0
        var abbreviations = Abbreviations(count: count)
        // The single characters that start with the first code, heaviest first.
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

                // Sorted heaviest first, so the first that fits is the best.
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
                // Entries the input stops inside the last syllable of.
                let longer = exact.upperBound..<range.upperBound
                if start == 0 { longerFromStart = longer }
                var heaviest: (entry: Int, weight: Float)?
                for entry in longer {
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

            // Words typed by the first letter of each syllable, one code a
            // syllable: each more code narrows the run of entries.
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
                    // A character by its first letter. As the last code it
                    // is the unfinished syllable found above.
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

                // Heaviest first: the first that fits is the best, and at the
                // start of the input the next ones are candidates too.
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
                // Words typed partly in full and partly by initials.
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

        // Walk the best path for the reading and the text of the whole input.
        // Input that reads as pinyin in full is shown as that, even where
        // words by initials are somewhat likelier: the candidate and the
        // pinyin someone typing in full sees first do not change under them.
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

        let candidates = candidates(
            sentence: pieces > 1 && isReadable ? sentence : nil,
            sentenceScore: path[0].score,
            steps: steps,
            exactFromStart: exactFromStart,
            longerFromStart: longerFromStart,
            charactersForFirstCode: charactersForFirstCode,
            abbreviations: abbreviations,
            readsInFull: isInFull,
            offersLeadingInitials: !isInFull || stopsInsideASyllable
        )
        return PinyinAnalysis(reading: reading, candidates: candidates)
    }

    // MARK: - Candidates

    /// Puts the list together.
    ///
    /// The candidates typed in full come in a fixed order of kinds:
    ///
    /// 1. several words that together read the whole input;
    /// 2. single entries for the whole input, typed in full or up to
    ///    somewhere in the last syllable, likeliest first;
    /// 3. words for shorter leading parts, longest part first;
    /// 4. single characters for the first syllable, longest reading first,
    ///    or, where the first codes are no syllable ("55"), the characters
    ///    that start with the first code.
    ///
    /// The list holds `candidateLimit` candidates, and one kind could fill
    /// it and leave the later ones out, so that a character could not be
    /// picked at all. Each kind therefore takes what it has only up to what
    /// is left once the later kinds have their reserved places (or all they
    /// have, if that is less), and the characters share theirs evenly among
    /// the readings of different lengths.
    ///
    /// Entries typed by initials are then placed among these: each goes
    /// after the last candidate typed in full that is at least as likely as
    /// it, both judged by the best reading of everything typed that starts
    /// with them. So they never come before a likelier reading in full, and
    /// for input that is no pinyin in full they lead. Those that read the
    /// input far worse than the best reading (`abbreviationFloor`) are left
    /// out. If `readsInFull`, the input is taken as pinyin in full from end
    /// to end: then the first candidate stays the one in full. Unless
    /// `offersLeadingInitials`, none by initials are offered for leading
    /// parts: that is for input in full that ends with a whole syllable
    /// (fangan must not offer 方案 for its f and a). Input that stops inside
    /// a syllable may as well be initials (5849 reads kui'y, and is j t g z
    /// to someone who wants to pick 今天 first), so there they are offered.
    func candidates(
        sentence: String?,
        sentenceScore: Double,
        steps: [Step],
        exactFromStart: [Range<Int>],
        longerFromStart: Range<Int>,
        charactersForFirstCode: Range<Int>,
        abbreviations: Abbreviations,
        readsInFull: Bool,
        offersLeadingInitials: Bool
    ) -> [PinyinMatch] {
        // The candidates are gathered as places in the indexes. Their texts
        // are only read for those that make it into the list.
        func offer(_ entry: Int, weight: Double, codeCount: Int) -> Offer {
            Offer(source: .entry(entry), codeCount: codeCount, total: logProbability(weight) + steps[codeCount].score)
        }

        // 1. Several words that together read the whole input.
        let first = sentence.map { [Offer(source: .text($0), codeCount: count, total: sentenceScore)] } ?? []

        // 2. Single entries for the whole input: typed in full, or up to
        // somewhere in the last syllable.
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
        // Both lists are in order already, so this merges them.
        matches = (matches + incomplete).sorted { $0.score > $1.score }
        var whole = matches.map { offer($0.entry, weight: $0.score, codeCount: count) }

        // 3. Words for shorter leading parts, longest part first.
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

        // 4. Single characters for the first syllable, a group for each
        // length it can have.
        var characters: [[Offer]] = []
        for length in stride(from: min(count - 1, 6), through: 1, by: -1) {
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
        // Nothing reads even the first code as a syllable ("55"): offer the
        // characters that start with it, so there is always a way forward.
        if !offersCharacter {
            var group: [Offer] = []
            for entry in charactersForFirstCode where group.count < PinyinEngine.initialCharacters {
                let record = index.initialsRecord(at: entry)
                guard admits(record, at: 0, typed: Typed.initials(1), end: 1) else { continue }
                group.append(Offer(
                    source: .abbreviated(entry),
                    codeCount: 1,
                    total: logProbability(Double(record.weight) * incompleteFactor) + steps[1].score
                ))
            }
            if !group.isEmpty { characters.append(group) }
        }

        // Entries typed by initials, likeliest first.
        let floor = steps[0].score - PinyinEngine.abbreviationFloor
        func offers(_ matches: [Abbreviation]) -> [Offer] {
            matches.filter { $0.total >= floor }.map {
                Offer(source: .abbreviated($0.entry), codeCount: $0.end, total: $0.total)
            }
        }
        var abbreviatedWhole = offers(abbreviations.whole)
        var abbreviatedLeading = offersLeadingInitials ? offers(abbreviations.bestLeading) : []

        // Share out the places.
        var places = max(candidateLimit - first.count, 0)
        let characterCount = characters.reduce(0) { $0 + $1.count }
        let forCharacters = min(characterCount, PinyinEngine.reservedForCharacters)
        let forLeading = min(abbreviatedLeading.count, PinyinEngine.abbreviatedPrefixMatches)
        let forWords = min(words.count, PinyinEngine.reservedForWords)

        // Those for the whole input, in full or by initials, are one kind:
        // the least likely of them are the ones left out.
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

        // The characters: an even share for each group, and what a small
        // group does not use goes to the others.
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

        // bestFrom[i]: the best total among the candidates in full from i on.
        var bestFrom = [Double](repeating: -.infinity, count: inFull.count + 1)
        for position in stride(from: inFull.count - 1, through: 0, by: -1) {
            bestFrom[position] = max(bestFrom[position + 1], inFull[position].total)
        }
        var candidates: [PinyinMatch] = []
        candidates.reserveCapacity(inFull.count + byInitials.count)
        var seen: Set<String> = []
        func add(_ offer: Offer) {
            let text = switch offer.source {
            case .text(let text): text
            case .entry(let entry): index.text(of: index.record(at: entry))
            case .abbreviated(let entry): index.text(of: index.record(of: index.initialsRecord(at: entry)))
            }
            if seen.insert(text).inserted {
                candidates.append(PinyinMatch(text: text, codeCount: offer.codeCount))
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
        return candidates
    }
}
