import Foundation

/// How pinyin letters are typed on a keyboard: the code a key sends for each
/// letter. The dictionary has one index per coding, sorted by the entries'
/// codes, and everything else (`PinyinEngine`) works in codes without knowing
/// which coding they came from.
public struct PinyinKeyCoding: Sendable {
    /// The index section built for this coding by `Tools/pinyin/build_dictionary.py`.
    public let indexTag: String
    /// The section sorted by the entries' initials in this coding, for
    /// typing a word by the first letter of each syllable.
    public let initialsIndexTag: String
    /// The code for each letter, "a" to "z".
    let codes: [UInt8]

    init(indexTag: String, initialsIndexTag: String, code: (Character) -> Character) {
        self.indexTag = indexTag
        self.initialsIndexTag = initialsIndexTag
        codes = "abcdefghijklmnopqrstuvwxyz".map { code($0).asciiValue ?? 0 }
    }

    func code(forLetter letter: UInt8) -> UInt8 {
        let index = Int(letter) - 97
        return codes.indices.contains(index) ? codes[index] : 0
    }

    /// A letter to show for a code that could not be read as pinyin.
    func placeholderLetter(forCode code: UInt8) -> UInt8 {
        codes.firstIndex(of: code).map { UInt8(97 + $0) } ?? code
    }

    /// A 9-key pad: "2" for a, b and c, up to "9" for w, x, y and z.
    public static let nineKey = PinyinKeyCoding(indexTag: "IX9K", initialsIndexTag: "IN9K") { letter in
        let keys: [(Character, String)] = [
            ("2", "abc"), ("3", "def"), ("4", "ghi"), ("5", "jkl"),
            ("6", "mno"), ("7", "pqrs"), ("8", "tuv"), ("9", "wxyz"),
        ]
        return keys.first { $0.1.contains(letter) }?.0 ?? letter
    }
}

/// The pinyin word list, read straight from a file mapped into memory.
///
/// Nothing is parsed or copied when it is opened: lookups binary-search the
/// file's sorted index, and only the pages they touch are ever loaded. The
/// format is described in `Tools/pinyin/build_dictionary.py`, which builds
/// the file.
public final class PinyinDictionary: @unchecked Sendable {
    public enum LoadError: Error, Equatable {
        case missingResource
        case malformed(String)
    }

    // Immutable after `init`, and `base` points into `data`, which stays
    // mapped as long as this object lives.
    private let data: NSData
    private let base: UnsafeRawPointer
    private let sections: [String: Range<Int>]

    public let syllableCount: Int
    /// The summed weight of every entry, for turning weights into probabilities.
    public let totalWeight: Double

    private static let syllableSize = 12
    static let recordSize = 12
    static let initialsRecordSize = 12
    /// The format written by `Tools/pinyin/build_dictionary.py`.
    static let formatVersion: UInt16 = 2

    /// The dictionary the keyboard ships with.
    public static var bundledURL: URL? {
        Bundle.module.url(forResource: "pinyin", withExtension: "dict")
    }

    public static func bundled() throws -> PinyinDictionary {
        guard let url = bundledURL else { throw LoadError.missingResource }
        return try PinyinDictionary(contentsOf: url)
    }

    public init(contentsOf url: URL) throws {
        data = try NSData(contentsOf: url, options: .alwaysMapped)
        base = data.bytes
        let length = data.length
        guard length >= 16, data.subdata(with: NSRange(location: 0, length: 4)) == Data("OKPD".utf8) else {
            throw LoadError.malformed("not a pinyin dictionary")
        }
        let version = base.loadUnaligned(fromByteOffset: 4, as: UInt16.self)
        guard version == Self.formatVersion else { throw LoadError.malformed("unknown version \(version)") }
        let sectionCount = Int(base.loadUnaligned(fromByteOffset: 6, as: UInt16.self))
        totalWeight = base.loadUnaligned(fromByteOffset: 8, as: Double.self)
        guard length >= 16 + 12 * sectionCount, totalWeight > 0 else {
            throw LoadError.malformed("truncated header")
        }

        var sections: [String: Range<Int>] = [:]
        for index in 0..<sectionCount {
            let entry = 16 + 12 * index
            let tag = String(decoding: UnsafeRawBufferPointer(start: base + entry, count: 4), as: UTF8.self)
            let offset = Int(base.loadUnaligned(fromByteOffset: entry + 4, as: UInt32.self))
            let size = Int(base.loadUnaligned(fromByteOffset: entry + 8, as: UInt32.self))
            guard offset + size <= length else { throw LoadError.malformed("section \(tag) runs past the end") }
            sections[tag] = offset..<(offset + size)
        }
        self.sections = sections
        guard let syllables = sections["SYLL"], sections["ENTR"] != nil else {
            throw LoadError.malformed("missing sections")
        }
        syllableCount = syllables.count / Self.syllableSize
    }

    // MARK: - Syllables

    /// The letters of a syllable, with "v" for ü.
    func letters(ofSyllable id: Int) -> UnsafeRawBufferPointer {
        let record = base + sections["SYLL"]!.lowerBound + id * Self.syllableSize
        return UnsafeRawBufferPointer(start: record, count: Int(record.load(fromByteOffset: 6, as: UInt8.self)))
    }

    /// Whether the syllable has no vowel, like "n", "ng" and "hng".
    func syllableHasNoVowel(_ id: Int) -> Bool {
        let record = base + sections["SYLL"]!.lowerBound + id * Self.syllableSize
        return record.load(fromByteOffset: 7, as: UInt8.self) & 1 != 0
    }

    /// The summed weight of the single characters read as this syllable.
    func weight(ofSyllable id: Int) -> Float {
        let record = base + sections["SYLL"]!.lowerBound + id * Self.syllableSize
        return record.loadUnaligned(fromByteOffset: 8, as: Float.self)
    }

    /// Every syllable, in the dictionary's (alphabetical) order.
    public var syllables: [String] {
        (0..<syllableCount).map { String(decoding: letters(ofSyllable: $0), as: UTF8.self) }
    }

    // MARK: - Index

    /// The index for a key coding, or `nil` if the file was built without it.
    public func index(for coding: PinyinKeyCoding) -> PinyinIndex? {
        guard let records = sections[coding.indexTag], let entries = sections["ENTR"] else { return nil }
        // Without the initials section the index still works; it only
        // cannot find words by their initials.
        let initials = sections[coding.initialsIndexTag]
        return PinyinIndex(
            dictionary: self,
            coding: coding,
            records: base + records.lowerBound,
            count: records.count / Self.recordSize,
            initials: base + (initials?.lowerBound ?? 0),
            initialsCount: (initials?.count ?? 0) / Self.initialsRecordSize,
            entries: base + entries.lowerBound,
            entriesSize: entries.count
        )
    }
}

/// The dictionary's entries in the order of their codes under one key coding:
/// all entries typed with the same codes sit together, heaviest first.
public struct PinyinIndex: @unchecked Sendable {
    /// One entry, as far as the index describes it.
    struct Record {
        var entryOffset: Int
        /// How common the entry is, on the scale of `PinyinDictionary.totalWeight`.
        var weight: Float
        /// Also the number of characters.
        var syllableCount: Int
        /// The number of codes that type the whole entry.
        var keyLength: Int
        var lastSyllableStart: Int
        var hasSyllableWithoutVowel: Bool
        var isRare: Bool
    }

    // Keeps the mapping alive; the pointers point into it.
    let dictionary: PinyinDictionary
    let coding: PinyinKeyCoding
    private let records: UnsafeRawPointer
    public let count: Int
    private let initials: UnsafeRawPointer
    /// The number of entries in the initials order: all but those with a
    /// syllable that has no vowel, or none if the file has no such section.
    public let initialsCount: Int
    private let entries: UnsafeRawPointer
    private let entriesSize: Int
    /// Each syllable's codes: six bytes, then the count, then 1 if the
    /// syllable starts with a two-letter initial, in eight bytes.
    private let syllableCodes: [UInt8]
    /// The code strings that are a whole syllable, packed by `pack`.
    private let wholeSyllables: Set<UInt64>
    /// The code of "h", the second letter of the initials zh, ch and sh.
    let codeOfH: UInt8

    fileprivate init(
        dictionary: PinyinDictionary,
        coding: PinyinKeyCoding,
        records: UnsafeRawPointer,
        count: Int,
        initials: UnsafeRawPointer,
        initialsCount: Int,
        entries: UnsafeRawPointer,
        entriesSize: Int
    ) {
        self.dictionary = dictionary
        self.coding = coding
        self.records = records
        self.count = count
        self.initials = initials
        self.initialsCount = initialsCount
        self.entries = entries
        self.entriesSize = entriesSize
        var codes = [UInt8](repeating: 0, count: dictionary.syllableCount * 8)
        var whole: Set<UInt64> = []
        for id in 0..<dictionary.syllableCount {
            let letters = dictionary.letters(ofSyllable: id)
            for (position, letter) in letters.prefix(6).enumerated() {
                codes[id * 8 + position] = coding.code(forLetter: letter)
            }
            codes[id * 8 + 6] = UInt8(min(letters.count, 6))
            // zh, ch and sh.
            if letters.count > 2, letters[1] == UInt8(ascii: "h") { codes[id * 8 + 7] = 1 }
            if !dictionary.syllableHasNoVowel(id) {
                whole.insert(Self.pack(codes[(id * 8)..<(id * 8 + Int(codes[id * 8 + 6]))]))
            }
        }
        syllableCodes = codes
        wholeSyllables = whole
        codeOfH = coding.code(forLetter: UInt8(ascii: "h"))
    }

    /// Up to six codes as one number, so that they can be looked up in a set.
    private static func pack(_ codes: ArraySlice<UInt8>) -> UInt64 {
        var packed = UInt64(codes.count)
        for code in codes { packed = packed << 8 | UInt64(code) }
        return packed
    }

    /// Whether the codes are those of a whole syllable.
    func isWholeSyllable(_ codes: ArraySlice<UInt8>) -> Bool {
        codes.count <= 6 && wholeSyllables.contains(Self.pack(codes))
    }

    /// Whether the syllable starts with zh, ch or sh.
    func syllableHasTwoLetterInitial(_ id: Int) -> Bool {
        syllableCodes[id * 8 + 7] != 0
    }

    func letterCount(ofSyllable id: Int) -> Int {
        Int(syllableCodes[id * 8 + 6])
    }

    func code(_ position: Int, ofSyllable id: Int) -> UInt8 {
        syllableCodes[id * 8 + position]
    }

    func record(at index: Int) -> Record {
        let record = records + index * PinyinDictionary.recordSize
        let flags = record.load(fromByteOffset: 11, as: UInt8.self)
        return Record(
            entryOffset: Int(record.loadUnaligned(as: UInt32.self)),
            weight: record.loadUnaligned(fromByteOffset: 4, as: Float.self),
            syllableCount: Int(record.load(fromByteOffset: 8, as: UInt8.self)),
            keyLength: Int(record.load(fromByteOffset: 9, as: UInt8.self)),
            lastSyllableStart: Int(record.load(fromByteOffset: 10, as: UInt8.self)),
            hasSyllableWithoutVowel: flags & 1 != 0,
            isRare: flags & 2 != 0
        )
    }

    func keyLength(at index: Int) -> Int {
        Int((records + index * PinyinDictionary.recordSize).load(fromByteOffset: 9, as: UInt8.self))
    }

    func syllableID(_ position: Int, of record: Record) -> Int {
        let offset = record.entryOffset + 2 * position
        guard offset + 2 <= entriesSize else { return 0 }
        let id = Int(entries.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        return id < dictionary.syllableCount ? id : 0
    }

    func text(of record: Record) -> String {
        let offset = record.entryOffset + 2 * record.syllableCount
        guard offset + 2 * record.syllableCount <= entriesSize else { return "" }
        let units = (0..<record.syllableCount).map {
            entries.loadUnaligned(fromByteOffset: offset + 2 * $0, as: UInt16.self)
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// The entry's syllables, with "v" for ü.
    func syllables(of record: Record) -> [String] {
        (0..<record.syllableCount).map {
            String(decoding: dictionary.letters(ofSyllable: syllableID($0, of: record)), as: UTF8.self)
        }
    }

    /// The codes of a syllable.
    func codes(ofSyllable id: Int) -> ArraySlice<UInt8> {
        syllableCodes[(id * 8)..<(id * 8 + Int(syllableCodes[id * 8 + 6]))]
    }

    /// Compares the start of an entry's key with `codes`: negative if the key
    /// sorts before every key starting with `codes`, zero if it starts with
    /// them, positive if it sorts after.
    private func compareKey(at index: Int, withPrefix codes: ArraySlice<UInt8>) -> Int {
        let record = record(at: index)
        var position = codes.startIndex
        for syllable in 0..<record.syllableCount {
            let start = syllableID(syllable, of: record) * 8
            for offset in 0..<Int(syllableCodes[start + 6]) {
                guard position < codes.endIndex else { return 0 }
                let difference = Int(syllableCodes[start + offset]) - Int(codes[position])
                if difference != 0 { return difference }
                position += 1
            }
        }
        // The key ran out first: a shorter key sorts before its extensions.
        return position < codes.endIndex ? -1 : 0
    }

    /// The entries whose keys start with `codes`. Those typed with exactly
    /// `codes` come first, then the longer ones.
    ///
    /// - Parameter range: A range known to contain them, such as the result
    ///   for a shorter prefix of `codes`, to narrow the search.
    func entries(withKeyPrefix codes: ArraySlice<UInt8>, in range: Range<Int>? = nil) -> Range<Int> {
        let range = range ?? 0..<count
        let lower = partitionPoint(in: range) { compareKey(at: $0, withPrefix: codes) >= 0 }
        let upper = partitionPoint(in: lower..<range.upperBound) { compareKey(at: $0, withPrefix: codes) > 0 }
        return lower..<upper
    }

    /// Where the entries longer than `length` codes begin, within a range
    /// returned by `entries(withKeyPrefix:)` for `length` codes.
    func endOfExactMatches(in range: Range<Int>, length: Int) -> Int {
        partitionPoint(in: range) { keyLength(at: $0) > length }
    }

    /// The entries typed with exactly `codes`, heaviest first.
    func entries(withKey codes: ArraySlice<UInt8>) -> Range<Int> {
        let range = entries(withKeyPrefix: codes)
        return range.lowerBound..<endOfExactMatches(in: range, length: codes.count)
    }

    // MARK: - Initials

    /// One entry as the initials order describes it.
    struct InitialsRecord {
        var entryOffset: Int
        var weight: Float
        var syllableCount: Int
        var firstSyllable: Int
        /// Zero for a single character.
        var secondSyllable: Int
    }

    func initialsRecord(at index: Int) -> InitialsRecord {
        let record = initials + index * PinyinDictionary.initialsRecordSize
        let packed = record.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
        return InitialsRecord(
            entryOffset: Int(record.loadUnaligned(as: UInt32.self)),
            weight: record.loadUnaligned(fromByteOffset: 4, as: Float.self),
            syllableCount: Int(packed & 0xFF),
            firstSyllable: min(Int(packed >> 8 & 0xFFF), dictionary.syllableCount - 1),
            secondSyllable: min(Int(packed >> 20), dictionary.syllableCount - 1)
        )
    }

    /// The first two syllables of an entry, which is all a scan of a long
    /// run needs of most of them.
    func firstSyllables(ofInitialsRecordAt index: Int) -> (Int, Int) {
        let packed = (initials + index * PinyinDictionary.initialsRecordSize)
            .loadUnaligned(fromByteOffset: 8, as: UInt32.self)
        let last = dictionary.syllableCount - 1
        return (min(Int(packed >> 8 & 0xFFF), last), min(Int(packed >> 20), last))
    }

    /// The same entry in the terms of the main index, for its text and
    /// syllables. The lengths in codes are not filled in.
    func record(of record: InitialsRecord) -> Record {
        Record(
            entryOffset: record.entryOffset,
            weight: record.weight,
            syllableCount: record.syllableCount,
            keyLength: 0,
            lastSyllableStart: 0,
            hasSyllableWithoutVowel: false,
            isRare: false
        )
    }

    func syllableID(_ position: Int, of record: InitialsRecord) -> Int {
        switch position {
        case 0: return record.firstSyllable
        case 1: return record.secondSyllable
        default:
            let offset = record.entryOffset + 2 * position
            guard offset + 2 <= entriesSize else { return 0 }
            let id = Int(entries.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            return id < dictionary.syllableCount ? id : 0
        }
    }

    /// Within `range`, whose entries all have the same first `depth`
    /// initials, the entries with at least one more syllable whose initial
    /// is typed `code`. Those with exactly `depth + 1` syllables come first,
    /// heaviest first; `endOfExactInitials` says where they end.
    func entries(withInitial code: UInt8, atDepth depth: Int, in range: Range<Int>? = nil) -> Range<Int> {
        let range = range ?? 0..<initialsCount
        // Negative for an entry that sorts before those wanted, zero for one
        // of them, positive for one after.
        func compare(_ index: Int) -> Int {
            let record = initials + index * PinyinDictionary.initialsRecordSize
            let packed = record.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
            guard Int(packed & 0xFF) > depth else { return -1 }
            var id: Int
            switch depth {
            case 0: id = Int(packed >> 8 & 0xFFF)
            case 1: id = Int(packed >> 20)
            default:
                let offset = Int(record.loadUnaligned(as: UInt32.self)) + 2 * depth
                id = offset + 2 <= entriesSize ? Int(entries.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) : 0
            }
            if id >= dictionary.syllableCount { id = 0 }
            return Int(syllableCodes[id * 8]) - Int(code)
        }
        let lower = partitionPoint(in: range) { compare($0) >= 0 }
        let upper = partitionPoint(in: lower..<range.upperBound) { compare($0) > 0 }
        return lower..<upper
    }

    /// Where the entries with more than `count` syllables begin, within a
    /// range returned by `entries(withInitial:atDepth:in:)` for depth
    /// `count - 1`.
    func endOfExactInitials(in range: Range<Int>, count: Int) -> Int {
        partitionPoint(in: range) {
            let packed = (initials + $0 * PinyinDictionary.initialsRecordSize)
                .loadUnaligned(fromByteOffset: 8, as: UInt32.self)
            return Int(packed & 0xFF) > count
        }
    }

    /// The first index in `range` for which `predicate` holds, given that it
    /// holds for none of the indices before that one and all of them after.
    private func partitionPoint(in range: Range<Int>, where predicate: (Int) -> Bool) -> Int {
        var low = range.lowerBound
        var high = range.upperBound
        while low < high {
            let middle = (low + high) / 2
            if predicate(middle) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }
}
