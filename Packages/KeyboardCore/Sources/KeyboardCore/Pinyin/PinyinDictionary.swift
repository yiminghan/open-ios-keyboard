import Foundation

/// The code a key sends for each pinyin letter; `PinyinEngine` works only in codes.
public struct PinyinKeyCoding: Sendable {
    public let indexTag: String
    public let initialsIndexTag: String
    let codes: [UInt8]

    private static let letterA = UInt8(ascii: "a")

    init(indexTag: String, initialsIndexTag: String, code: (Character) -> Character) {
        self.indexTag = indexTag
        self.initialsIndexTag = initialsIndexTag
        codes = "abcdefghijklmnopqrstuvwxyz".map { code($0).asciiValue ?? 0 }
    }

    func code(forLetter letter: UInt8) -> UInt8 {
        let index = Int(letter) - Int(Self.letterA)
        return codes.indices.contains(index) ? codes[index] : 0
    }

    func placeholderLetter(forCode code: UInt8) -> UInt8 {
        codes.firstIndex(of: code).map { Self.letterA + UInt8($0) } ?? code
    }

    public static let nineKey = PinyinKeyCoding(indexTag: "IX9K", initialsIndexTag: "IN9K") { letter in
        let keys: [(digit: Character, letters: String)] = [
            ("2", "abc"), ("3", "def"), ("4", "ghi"), ("5", "jkl"),
            ("6", "mno"), ("7", "pqrs"), ("8", "tuv"), ("9", "wxyz"),
        ]
        return keys.first { $0.letters.contains(letter) }?.digit ?? letter
    }
}

/// Memory-mapped and never parsed: lookups binary-search the sorted indexes.
/// Format (little-endian) is documented in `Tools/pinyin/build_dictionary.py`.
public final class PinyinDictionary: @unchecked Sendable {
    public enum LoadError: Error, Equatable {
        case missingResource
        case malformed(String)
    }

    private enum Header {
        static let magic = Data("OKPD".utf8)
        static let versionOffset = 4
        static let sectionCountOffset = 6
        static let totalWeightOffset = 8
        static let size = 16
        static let sectionEntrySize = 12
    }

    private enum SectionTag {
        static let syllables = "SYLL"
        static let entries = "ENTR"
    }

    private enum SyllableField {
        static let letterCount = 6
        static let flags = 7
        static let weight = 8
        static let hasNoVowelFlag: UInt8 = 1
    }

    // `base` points into `data`, which stays mapped for this object's lifetime.
    private let data: NSData
    private let base: UnsafeRawPointer
    private let sections: [String: Range<Int>]

    public let syllableCount: Int
    public let totalWeight: Double

    private static let syllableSize = 12
    static let recordSize = 12
    static let initialsRecordSize = 12
    static let formatVersion: UInt16 = 2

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
        guard length >= Header.size,
              data.subdata(with: NSRange(location: 0, length: Header.magic.count)) == Header.magic else {
            throw LoadError.malformed("not a pinyin dictionary")
        }
        let version = base.loadUnaligned(fromByteOffset: Header.versionOffset, as: UInt16.self)
        guard version == Self.formatVersion else { throw LoadError.malformed("unknown version \(version)") }
        let sectionCount = Int(base.loadUnaligned(fromByteOffset: Header.sectionCountOffset, as: UInt16.self))
        totalWeight = base.loadUnaligned(fromByteOffset: Header.totalWeightOffset, as: Double.self)
        guard length >= Header.size + Header.sectionEntrySize * sectionCount, totalWeight > 0 else {
            throw LoadError.malformed("truncated header")
        }

        var sections: [String: Range<Int>] = [:]
        for index in 0..<sectionCount {
            let entry = Header.size + Header.sectionEntrySize * index
            let tag = String(decoding: UnsafeRawBufferPointer(start: base + entry, count: 4), as: UTF8.self)
            let offset = Int(base.loadUnaligned(fromByteOffset: entry + 4, as: UInt32.self))
            let size = Int(base.loadUnaligned(fromByteOffset: entry + 8, as: UInt32.self))
            guard offset + size <= length else { throw LoadError.malformed("section \(tag) runs past the end") }
            sections[tag] = offset..<(offset + size)
        }
        self.sections = sections
        guard let syllables = sections[SectionTag.syllables], sections[SectionTag.entries] != nil else {
            throw LoadError.malformed("missing sections")
        }
        syllableCount = syllables.count / Self.syllableSize
    }

    private func syllableRecord(_ id: Int) -> UnsafeRawPointer {
        base + sections[SectionTag.syllables]!.lowerBound + id * Self.syllableSize
    }

    func letters(ofSyllable id: Int) -> UnsafeRawBufferPointer {
        let record = syllableRecord(id)
        return UnsafeRawBufferPointer(
            start: record,
            count: Int(record.load(fromByteOffset: SyllableField.letterCount, as: UInt8.self))
        )
    }

    func syllableHasNoVowel(_ id: Int) -> Bool {
        syllableRecord(id).load(fromByteOffset: SyllableField.flags, as: UInt8.self) & SyllableField.hasNoVowelFlag != 0
    }

    func weight(ofSyllable id: Int) -> Float {
        syllableRecord(id).loadUnaligned(fromByteOffset: SyllableField.weight, as: Float.self)
    }

    public var syllables: [String] {
        (0..<syllableCount).map { String(decoding: letters(ofSyllable: $0), as: UTF8.self) }
    }

    /// `nil` if the file was built without this coding's index. A missing
    /// initials section only disables lookup by initials.
    public func index(for coding: PinyinKeyCoding) -> PinyinIndex? {
        guard let records = sections[coding.indexTag], let entries = sections[SectionTag.entries] else { return nil }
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

/// Entries sorted by key under one coding; equal keys form one run, heaviest first.
public struct PinyinIndex: @unchecked Sendable {
    struct Record {
        var entryOffset: Int
        /// On the scale of `PinyinDictionary.totalWeight`.
        var weight: Float
        var syllableCount: Int
        var keyLength: Int
        var lastSyllableStart: Int
        var hasSyllableWithoutVowel: Bool
        var isRare: Bool
    }

    private enum RecordField {
        static let weight = 4
        static let syllableCount = 8
        static let keyLength = 9
        static let lastSyllableStart = 10
        static let flags = 11
        static let hasSyllableWithoutVowelFlag: UInt8 = 1
        static let rareFlag: UInt8 = 2
    }

    private enum InitialsField {
        static let weight = 4
        static let packed = 8

        static func syllableCount(_ packed: UInt32) -> Int { Int(packed & 0xFF) }
        static func firstSyllable(_ packed: UInt32) -> Int { Int(packed >> 8 & 0xFFF) }
        static func secondSyllable(_ packed: UInt32) -> Int { Int(packed >> 20) }
    }

    private enum SyllableSlot {
        static let maximumCodes = 6
        static let codeCount = 6
        static let hasTwoLetterInitial = 7
        static let size = 8
    }

    // Keeps the mapping alive; the pointers point into it.
    let dictionary: PinyinDictionary
    let coding: PinyinKeyCoding
    private let records: UnsafeRawPointer
    public let count: Int
    private let initials: UnsafeRawPointer
    /// Excludes entries with a vowelless syllable; zero if the file has no
    /// initials section.
    public let initialsCount: Int
    private let entries: UnsafeRawPointer
    private let entriesSize: Int
    private let syllableCodes: [UInt8]
    private let wholeSyllables: Set<UInt64>
    /// The second letter of zh, ch and sh.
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
        var codes = [UInt8](repeating: 0, count: dictionary.syllableCount * SyllableSlot.size)
        var whole: Set<UInt64> = []
        for id in 0..<dictionary.syllableCount {
            let slot = id * SyllableSlot.size
            let letters = dictionary.letters(ofSyllable: id)
            for (position, letter) in letters.prefix(SyllableSlot.maximumCodes).enumerated() {
                codes[slot + position] = coding.code(forLetter: letter)
            }
            let codeCount = min(letters.count, SyllableSlot.maximumCodes)
            codes[slot + SyllableSlot.codeCount] = UInt8(codeCount)
            let isZhChSh = letters.count > 2 && letters[1] == UInt8(ascii: "h")
            if isZhChSh { codes[slot + SyllableSlot.hasTwoLetterInitial] = 1 }
            if !dictionary.syllableHasNoVowel(id) {
                whole.insert(Self.pack(codes[slot..<(slot + codeCount)]))
            }
        }
        syllableCodes = codes
        wholeSyllables = whole
        codeOfH = coding.code(forLetter: UInt8(ascii: "h"))
    }

    /// The length prefix keeps "a" and "\0a" apart.
    private static func pack(_ codes: ArraySlice<UInt8>) -> UInt64 {
        var packed = UInt64(codes.count)
        for code in codes { packed = packed << 8 | UInt64(code) }
        return packed
    }

    func isWholeSyllable(_ codes: ArraySlice<UInt8>) -> Bool {
        codes.count <= SyllableSlot.maximumCodes && wholeSyllables.contains(Self.pack(codes))
    }

    func syllableHasTwoLetterInitial(_ id: Int) -> Bool {
        syllableCodes[id * SyllableSlot.size + SyllableSlot.hasTwoLetterInitial] != 0
    }

    func letterCount(ofSyllable id: Int) -> Int {
        Int(syllableCodes[id * SyllableSlot.size + SyllableSlot.codeCount])
    }

    func code(_ position: Int, ofSyllable id: Int) -> UInt8 {
        syllableCodes[id * SyllableSlot.size + position]
    }

    func record(at index: Int) -> Record {
        let record = records + index * PinyinDictionary.recordSize
        let flags = record.load(fromByteOffset: RecordField.flags, as: UInt8.self)
        return Record(
            entryOffset: Int(record.loadUnaligned(as: UInt32.self)),
            weight: record.loadUnaligned(fromByteOffset: RecordField.weight, as: Float.self),
            syllableCount: Int(record.load(fromByteOffset: RecordField.syllableCount, as: UInt8.self)),
            keyLength: Int(record.load(fromByteOffset: RecordField.keyLength, as: UInt8.self)),
            lastSyllableStart: Int(record.load(fromByteOffset: RecordField.lastSyllableStart, as: UInt8.self)),
            hasSyllableWithoutVowel: flags & RecordField.hasSyllableWithoutVowelFlag != 0,
            isRare: flags & RecordField.rareFlag != 0
        )
    }

    func keyLength(at index: Int) -> Int {
        Int((records + index * PinyinDictionary.recordSize).load(fromByteOffset: RecordField.keyLength, as: UInt8.self))
    }

    /// Clamps out-of-range data to syllable 0 rather than trapping.
    private func storedSyllableID(entryOffset: Int, position: Int) -> Int {
        let offset = entryOffset + 2 * position
        guard offset + 2 <= entriesSize else { return 0 }
        let id = Int(entries.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        return id < dictionary.syllableCount ? id : 0
    }

    func syllableID(_ position: Int, of record: Record) -> Int {
        storedSyllableID(entryOffset: record.entryOffset, position: position)
    }

    func text(of record: Record) -> String {
        let offset = record.entryOffset + 2 * record.syllableCount
        guard offset + 2 * record.syllableCount <= entriesSize else { return "" }
        let units = (0..<record.syllableCount).map {
            entries.loadUnaligned(fromByteOffset: offset + 2 * $0, as: UInt16.self)
        }
        return String(decoding: units, as: UTF16.self)
    }

    func syllables(of record: Record) -> [String] {
        (0..<record.syllableCount).map {
            String(decoding: dictionary.letters(ofSyllable: syllableID($0, of: record)), as: UTF8.self)
        }
    }

    func codes(ofSyllable id: Int) -> ArraySlice<UInt8> {
        let slot = id * SyllableSlot.size
        return syllableCodes[slot..<(slot + Int(syllableCodes[slot + SyllableSlot.codeCount]))]
    }

    /// Negative if the entry's key sorts before every key starting with
    /// `codes`, zero if it starts with them, positive if it sorts after.
    private func compareKey(at index: Int, withPrefix codes: ArraySlice<UInt8>) -> Int {
        let record = record(at: index)
        var position = codes.startIndex
        for syllable in 0..<record.syllableCount {
            let slot = syllableID(syllable, of: record) * SyllableSlot.size
            for offset in 0..<Int(syllableCodes[slot + SyllableSlot.codeCount]) {
                guard position < codes.endIndex else { return 0 }
                let difference = Int(syllableCodes[slot + offset]) - Int(codes[position])
                if difference != 0 { return difference }
                position += 1
            }
        }
        let keyIsShorterThanPrefix = position < codes.endIndex
        return keyIsShorterThanPrefix ? -1 : 0
    }

    /// Exact matches first. Pass a shorter prefix's result as `range` to narrow the search.
    func entries(withKeyPrefix codes: ArraySlice<UInt8>, in range: Range<Int>? = nil) -> Range<Int> {
        let range = range ?? 0..<count
        let lower = partitionPoint(in: range) { compareKey(at: $0, withPrefix: codes) >= 0 }
        let upper = partitionPoint(in: lower..<range.upperBound) { compareKey(at: $0, withPrefix: codes) > 0 }
        return lower..<upper
    }

    func endOfExactMatches(in range: Range<Int>, length: Int) -> Int {
        partitionPoint(in: range) { keyLength(at: $0) > length }
    }

    func entries(withKey codes: ArraySlice<UInt8>) -> Range<Int> {
        let range = entries(withKeyPrefix: codes)
        return range.lowerBound..<endOfExactMatches(in: range, length: codes.count)
    }

    struct InitialsRecord {
        var entryOffset: Int
        var weight: Float
        var syllableCount: Int
        var firstSyllable: Int
        /// Zero for a single character.
        var secondSyllable: Int
    }

    private func initialsPacked(at index: Int) -> UInt32 {
        (initials + index * PinyinDictionary.initialsRecordSize)
            .loadUnaligned(fromByteOffset: InitialsField.packed, as: UInt32.self)
    }

    func initialsRecord(at index: Int) -> InitialsRecord {
        let record = initials + index * PinyinDictionary.initialsRecordSize
        let packed = record.loadUnaligned(fromByteOffset: InitialsField.packed, as: UInt32.self)
        return InitialsRecord(
            entryOffset: Int(record.loadUnaligned(as: UInt32.self)),
            weight: record.loadUnaligned(fromByteOffset: InitialsField.weight, as: Float.self),
            syllableCount: InitialsField.syllableCount(packed),
            firstSyllable: min(InitialsField.firstSyllable(packed), dictionary.syllableCount - 1),
            secondSyllable: min(InitialsField.secondSyllable(packed), dictionary.syllableCount - 1)
        )
    }

    func firstSyllables(ofInitialsRecordAt index: Int) -> (Int, Int) {
        let packed = initialsPacked(at: index)
        let last = dictionary.syllableCount - 1
        return (min(InitialsField.firstSyllable(packed), last), min(InitialsField.secondSyllable(packed), last))
    }

    /// For text and syllables only: the code lengths and flags are not filled in.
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
        default: return storedSyllableID(entryOffset: record.entryOffset, position: position)
        }
    }

    /// Within `range`, whose entries share their first `depth` initials, those
    /// with a further syllable whose initial is `code`. Entries with exactly
    /// `depth + 1` syllables come first; see `endOfExactInitials`.
    func entries(withInitial code: UInt8, atDepth depth: Int, in range: Range<Int>? = nil) -> Range<Int> {
        let range = range ?? 0..<initialsCount
        func compare(_ index: Int) -> Int {
            let record = initials + index * PinyinDictionary.initialsRecordSize
            let packed = record.loadUnaligned(fromByteOffset: InitialsField.packed, as: UInt32.self)
            guard InitialsField.syllableCount(packed) > depth else { return -1 }
            var id: Int
            switch depth {
            case 0: id = InitialsField.firstSyllable(packed)
            case 1: id = InitialsField.secondSyllable(packed)
            default:
                let offset = Int(record.loadUnaligned(as: UInt32.self)) + 2 * depth
                id = offset + 2 <= entriesSize ? Int(entries.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) : 0
            }
            if id >= dictionary.syllableCount { id = 0 }
            return Int(syllableCodes[id * SyllableSlot.size]) - Int(code)
        }
        let lower = partitionPoint(in: range) { compare($0) >= 0 }
        let upper = partitionPoint(in: lower..<range.upperBound) { compare($0) > 0 }
        return lower..<upper
    }

    func endOfExactInitials(in range: Range<Int>, count: Int) -> Int {
        partitionPoint(in: range) { InitialsField.syllableCount(initialsPacked(at: $0)) > count }
    }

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
