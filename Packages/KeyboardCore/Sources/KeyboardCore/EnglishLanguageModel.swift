import Foundation

/// Previous 1–2 in-vocabulary word IDs extracted in O(1) by walking backward from the cursor.
public struct LeftContext: Equatable, Sendable {
    public enum Boundary: Equatable, Sendable {
        case none
        case sentenceStart
        case clauseStart
    }

    /// Immediate preceding word ID (`bosID` at sentence start, `nil` after OOV or clause boundary).
    public var w2: UInt16?
    /// Preceding word ID before `w2` (`bosID` when `w2` starts a sentence, `nil` otherwise).
    public var w1: UInt16?
    public var boundary: Boundary

    public init(w2: UInt16? = nil, w1: UInt16? = nil, boundary: Boundary = .none) {
        self.w2 = w2
        self.w1 = w1
        self.boundary = boundary
    }

    /// True when `w2` is an actual preceding lexical word (not `nil` and not `bosID`).
    public func hasLexicalWord(bosID: UInt16) -> Bool {
        guard let w2 else { return false }
        return w2 != bosID
    }

    private static let maxTokenCharacters = 64
    private static let hardSentenceTerminators: Set<Character> = [".", "!", "?"]
    private static let clauseBoundaries: Set<Character> = [",", ";", ":", "—", "–"]
    private static let openingPunctuation: Set<Character> = ["\"", "'", "(", "[", "{", "“", "‘"]
    private static let closingPunctuation: Set<Character> = ["\"", "'", ")", "]", "}", "”", "’"]
    private static let apostrophes: Set<Character> = ["'", "’"]

    private enum BackwardStep {
        case sentenceStart
        case clauseStart
        case token(Substring, nextCursor: String.Index)
        case nonWord
    }

    /// Extracts up to two preceding word IDs before `endIndex` in O(1) without splitting the full string.
    public static func extract(
        in text: String,
        before endIndex: String.Index,
        bosID: UInt16,
        lookupWordID: (Substring) -> UInt16?
    ) -> LeftContext {
        var cursor = endIndex
        // Skip any opening punctuation immediately preceding the current word (e.g. `say "hel`).
        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            if openingPunctuation.contains(text[prev]) {
                cursor = prev
            } else {
                break
            }
        }

        switch readPreviousStep(in: text, before: cursor) {
        case .sentenceStart:
            return LeftContext(w2: bosID, w1: nil, boundary: .sentenceStart)
        case .clauseStart:
            return LeftContext(w2: nil, w1: nil, boundary: .clauseStart)
        case .nonWord:
            return LeftContext(w2: nil, w1: nil, boundary: .none)
        case .token(let token2, let nextCursor):
            guard let w2 = lookupWordID(token2) else {
                return LeftContext(w2: nil, w1: nil, boundary: .none)
            }
            var cursorBeforeW2 = nextCursor
            while cursorBeforeW2 > text.startIndex {
                let prev = text.index(before: cursorBeforeW2)
                if openingPunctuation.contains(text[prev]) {
                    cursorBeforeW2 = prev
                } else {
                    break
                }
            }
            switch readPreviousStep(in: text, before: cursorBeforeW2) {
            case .sentenceStart:
                return LeftContext(w2: w2, w1: bosID, boundary: .none)
            case .clauseStart, .nonWord:
                return LeftContext(w2: w2, w1: nil, boundary: .none)
            case .token(let token1, _):
                return LeftContext(w2: w2, w1: lookupWordID(token1), boundary: .none)
            }
        }
    }

    public static func extract(
        from contextBefore: String,
        bosID: UInt16,
        lookupWordID: (Substring) -> UInt16?
    ) -> LeftContext {
        extract(in: contextBefore, before: contextBefore.endIndex, bosID: bosID, lookupWordID: lookupWordID)
    }

    public enum PreviousContextToken: Equatable, Sendable {
        case sentenceStart
        case clauseStart
        case word(String)
        case none
    }

    /// Extracts the immediate preceding normalized context token in O(1) without splitting the full string.
    public static func extractPreviousToken(in text: String, before endIndex: String.Index) -> PreviousContextToken {
        var cursor = endIndex
        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            if openingPunctuation.contains(text[prev]) {
                cursor = prev
            } else {
                break
            }
        }
        switch readPreviousStep(in: text, before: cursor) {
        case .sentenceStart:
            return .sentenceStart
        case .clauseStart:
            return .clauseStart
        case .nonWord:
            return .none
        case .token(let token, _):
            let normalized = Autocomplete.normalizedUserWordKey(String(token))
            return normalized.isEmpty ? .none : .word(normalized)
        }
    }

    private static func readPreviousStep(in text: String, before startCursor: String.Index) -> BackwardStep {
        var cursor = startCursor
        var sawNewline = false

        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            let ch = text[prev]
            if ch.isNewline {
                sawNewline = true
                cursor = prev
            } else if ch.isWhitespace {
                cursor = prev
            } else {
                break
            }
        }

        if sawNewline || cursor == text.startIndex {
            return .sentenceStart
        }

        // Skip closing quotes/brackets (e.g. `She said "hi." `) before checking punctuation or word end.
        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            if closingPunctuation.contains(text[prev]) {
                cursor = prev
            } else {
                break
            }
        }

        if cursor == text.startIndex {
            return .sentenceStart
        }

        let lastChar = text[text.index(before: cursor)]
        if hardSentenceTerminators.contains(lastChar) {
            return .sentenceStart
        }
        if clauseBoundaries.contains(lastChar) {
            return .clauseStart
        }

        // Scan backward across the previous token up to whitespace or boundary punctuation.
        let tokenEnd = cursor
        var scanned = 0
        var hasLetter = false
        var hasInvalidChar = false

        while cursor > text.startIndex && scanned < maxTokenCharacters {
            let prev = text.index(before: cursor)
            let ch = text[prev]
            if ch.isWhitespace || clauseBoundaries.contains(ch)
                || (openingPunctuation.contains(ch) && !apostrophes.contains(ch)) {
                break
            }
            if ch.isLetter {
                hasLetter = true
            } else if !apostrophes.contains(ch) {
                hasInvalidChar = true
            }
            cursor = prev
            scanned += 1
        }

        if scanned == maxTokenCharacters && cursor > text.startIndex {
            let prev = text.index(before: cursor)
            if !text[prev].isWhitespace {
                return .nonWord
            }
        }

        guard hasLetter, !hasInvalidChar else {
            return .nonWord
        }

        // Strip any leading/trailing apostrophes (quotes) left on the token.
        var trimmedStart = cursor
        var trimmedEnd = tokenEnd
        while trimmedStart < trimmedEnd && apostrophes.contains(text[trimmedStart]) {
            trimmedStart = text.index(after: trimmedStart)
        }
        while trimmedEnd > trimmedStart {
            let prev = text.index(before: trimmedEnd)
            if apostrophes.contains(text[prev]) {
                trimmedEnd = prev
            } else {
                break
            }
        }

        guard trimmedStart < trimmedEnd else {
            return .nonWord
        }
        return .token(text[trimmedStart..<trimmedEnd], nextCursor: cursor)
    }
}

/// Memory-mapped static English n-gram language model (`OKLM` v1: unigram + CSR bigram + entropy-pruned trigram).
/// Format (little-endian, 4-byte aligned sections) is built by `Tools/english/build_ngram_lm.py`.
public final class EnglishLanguageModel: @unchecked Sendable {
    public enum LoadError: Error, Equatable {
        case missingResource
        case malformed(String)
        case vocabHashMismatch(expected: UInt64, actual: UInt64)
    }

    public struct SyntheticUnigram: Sendable {
        public var wordID: UInt16
        public var probability: Double
        public var backoffAlpha: Double

        public init(wordID: UInt16, probability: Double, backoffAlpha: Double = 1.0) {
            self.wordID = wordID
            self.probability = probability
            self.backoffAlpha = backoffAlpha
        }
    }

    public struct SyntheticBigram: Sendable {
        public var w1: UInt16
        public var w2: UInt16
        public var probability: Double

        public init(w1: UInt16, w2: UInt16, probability: Double) {
            self.w1 = w1
            self.w2 = w2
            self.probability = probability
        }
    }

    public struct SyntheticTrigram: Sendable {
        public var w1: UInt16
        public var w2: UInt16
        public var w3: UInt16
        public var probability: Double

        public init(w1: UInt16, w2: UInt16, w3: UInt16, probability: Double) {
            self.w1 = w1
            self.w2 = w2
            self.w3 = w3
            self.probability = probability
        }
    }

    public static let magic = Data("OKLM".utf8)
    public static let formatVersion: UInt16 = 1

    public static let defaultLambdaCtx: Double = 0.35
    public static let defaultMinDelta: Double = -0.55
    public static let defaultMaxDelta: Double = 0.25

    private enum Header {
        static let size = 32
        static let versionOffset = 4
        static let flagsOffset = 6
        static let vocabCountOffset = 8
        static let vocabHashOffset = 12
        static let sectionCountOffset = 20
        static let quantScaleOffset = 24
        static let backoffScaleOffset = 28
        static let sectionEntrySize = 12
    }

    private enum SectionTag {
        static let ugrv = "UGRV"
        static let brow = "BROW"
        static let bval = "BVAL"
        static let btix = "BTIX"
        static let btop = "BTOP"
        static let tctx = "TCTX"
        static let tval = "TVAL"
    }

    private static let btopMinDegree = 32
    private static let btopLimit = 24
    private static let trigramBackoffScale: Double = 128.0
    private static let invTrigramBackoffScale: Double = 1.0 / 128.0

    // `base` points into `backingData`, kept alive for the lifetime of this instance.
    private let backingData: NSData
    private let ugrvPtr: UnsafeRawPointer
    private let browPtr: UnsafeRawPointer
    private let bvalPtr: UnsafeRawPointer
    private let btixPtr: UnsafeRawPointer
    private let btopPtr: UnsafeRawPointer
    private let tctxPtr: UnsafeRawPointer
    private let tvalPtr: UnsafeRawPointer

    public let vocabCount: Int
    public let bosID: UInt16
    public let vocabHash: UInt64
    public let flags: UInt16
    public let quantScale: Float
    public let backoffScale: Float
    public let byteCount: Int
    public let bigramCount: Int
    public let highDegreeRowCount: Int
    public let trigramContextCount: Int
    public let trigramCount: Int

    private let invQuantScale: Double
    private let invBackoffScale: Double
    private let topUnigrams: [(wordID: UInt16, negLog10Prob: Double)]

    public static var bundledURL: URL? {
        Bundle.module.url(forResource: "en_lm", withExtension: "bin")
    }

    /// Computes FNV-1a 64-bit hash over normalized vocabulary keys in rank order, separated by `\n`.
    public static func vocabHash(forNormalizedKeys keys: [String]) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let prime: UInt64 = 1_099_511_628_211
        for key in keys {
            for byte in key.utf8 {
                hash ^= UInt64(byte)
                hash &*= prime
            }
            hash ^= 0x0A
            hash &*= prime
        }
        return hash
    }

    /// Loads the bundled `en_lm.bin`, degrading cleanly to `nil` if missing, corrupted, or hash-mismatched.
    public static func loadBundled(expectedVocabHash: UInt64) -> EnglishLanguageModel? {
        guard let url = bundledURL else { return nil }
        return try? EnglishLanguageModel(contentsOf: url, expectedVocabHash: expectedVocabHash)
    }

    public convenience init(contentsOf url: URL, expectedVocabHash: UInt64? = nil) throws {
        let mapped = try NSData(contentsOf: url, options: .alwaysMapped)
        try self.init(nsData: mapped, expectedVocabHash: expectedVocabHash)
    }

    public convenience init(data: Data, expectedVocabHash: UInt64? = nil) throws {
        try self.init(nsData: data as NSData, expectedVocabHash: expectedVocabHash)
    }

    /// Deterministic in-memory initializer for unit tests with small synthetic vocabularies.
    public convenience init(
        vocabCount: Int,
        vocabHash: UInt64 = 0,
        unigrams: [SyntheticUnigram],
        bosBackoffAlpha: Double = 1.0,
        bigrams: [SyntheticBigram] = [],
        trigrams: [SyntheticTrigram] = [],
        quantScale: Float = 4096.0,
        backoffScale: Float = 4096.0
    ) throws {
        let data = Self.serialize(
            vocabCount: vocabCount,
            vocabHash: vocabHash,
            unigrams: unigrams,
            bosBackoffAlpha: bosBackoffAlpha,
            bigrams: bigrams,
            trigrams: trigrams,
            quantScale: quantScale,
            backoffScale: backoffScale
        )
        try self.init(nsData: data as NSData, expectedVocabHash: vocabHash)
    }

    private init(nsData: NSData, expectedVocabHash: UInt64? = nil) throws {
        self.backingData = nsData
        let length = nsData.length
        self.byteCount = length
        let base = nsData.bytes

        guard length >= Header.size else {
            throw LoadError.malformed("file too short for header")
        }
        guard nsData.subdata(with: NSRange(location: 0, length: Self.magic.count)) == Self.magic else {
            throw LoadError.malformed("invalid magic")
        }
        let version = base.loadUnaligned(fromByteOffset: Header.versionOffset, as: UInt16.self)
        guard version == Self.formatVersion else {
            throw LoadError.malformed("unsupported version \(version)")
        }
        let flags = base.loadUnaligned(fromByteOffset: Header.flagsOffset, as: UInt16.self)
        let vocabCountU32 = base.loadUnaligned(fromByteOffset: Header.vocabCountOffset, as: UInt32.self)
        guard vocabCountU32 > 0, vocabCountU32 < UInt32(UInt16.max) else {
            throw LoadError.malformed("invalid vocabCount \(vocabCountU32)")
        }
        let vocabCount = Int(vocabCountU32)
        let vocabHash = base.loadUnaligned(fromByteOffset: Header.vocabHashOffset, as: UInt64.self)
        if let expectedVocabHash, vocabHash != expectedVocabHash {
            throw LoadError.vocabHashMismatch(expected: expectedVocabHash, actual: vocabHash)
        }
        let sectionCount = Int(base.loadUnaligned(fromByteOffset: Header.sectionCountOffset, as: UInt16.self))
        let quantScale = base.loadUnaligned(fromByteOffset: Header.quantScaleOffset, as: Float.self)
        let backoffScale = base.loadUnaligned(fromByteOffset: Header.backoffScaleOffset, as: Float.self)
        guard quantScale.isFinite, quantScale > 0, backoffScale.isFinite, backoffScale > 0 else {
            throw LoadError.malformed("invalid quantization scale")
        }
        guard length >= Header.size + sectionCount * Header.sectionEntrySize else {
            throw LoadError.malformed("truncated section table")
        }

        var sections: [String: Range<Int>] = [:]
        sections.reserveCapacity(sectionCount)
        for index in 0..<sectionCount {
            let entry = Header.size + index * Header.sectionEntrySize
            let tag = String(decoding: UnsafeRawBufferPointer(start: base + entry, count: 4), as: UTF8.self)
            let offset = Int(base.loadUnaligned(fromByteOffset: entry + 4, as: UInt32.self))
            let size = Int(base.loadUnaligned(fromByteOffset: entry + 8, as: UInt32.self))
            guard offset >= Header.size, size >= 0, offset + size <= length else {
                throw LoadError.malformed("section \(tag) out of bounds")
            }
            sections[tag] = offset..<(offset + size)
        }

        guard let ugrv = sections[SectionTag.ugrv],
              let brow = sections[SectionTag.brow],
              let bval = sections[SectionTag.bval],
              let btix = sections[SectionTag.btix],
              let btop = sections[SectionTag.btop],
              let tctx = sections[SectionTag.tctx],
              let tval = sections[SectionTag.tval]
        else {
            throw LoadError.malformed("missing required section")
        }

        guard ugrv.count >= (vocabCount + 1) * 4,
              brow.count >= (vocabCount + 2) * 4,
              bval.count % 4 == 0,
              btix.count % 8 == 0,
              btop.count % 4 == 0,
              tctx.count % 8 == 0,
              tval.count % 4 == 0
        else {
            throw LoadError.malformed("invalid section sizing")
        }

        let browBase = base + brow.lowerBound
        let bvalElemCount = bval.count / 4
        let totalBigrams = Int(browBase.loadUnaligned(fromByteOffset: (vocabCount + 1) * 4, as: UInt32.self))
        guard totalBigrams <= bvalElemCount else {
            throw LoadError.malformed("BROW sentinel exceeds BVAL")
        }

        self.vocabCount = vocabCount
        self.bosID = UInt16(vocabCount)
        self.vocabHash = vocabHash
        self.flags = flags
        self.quantScale = quantScale
        self.backoffScale = backoffScale
        self.invQuantScale = 1.0 / Double(quantScale)
        self.invBackoffScale = 1.0 / Double(backoffScale)
        self.bigramCount = totalBigrams
        self.highDegreeRowCount = btix.count / 8
        self.trigramContextCount = tctx.count / 8
        self.trigramCount = tval.count / 4

        let ugrvBase = base + ugrv.lowerBound
        self.ugrvPtr = ugrvBase
        self.browPtr = browBase
        self.bvalPtr = base + bval.lowerBound
        self.btixPtr = base + btix.lowerBound
        self.btopPtr = base + btop.lowerBound
        self.tctxPtr = base + tctx.lowerBound
        self.tvalPtr = base + tval.lowerBound

        // Precompute top-8 unigrams by lowest negLog10Prob for fast backoff completion.
        let topLimit = min(8, vocabCount)
        var topList: [(wordID: UInt16, qProb: UInt16)] = []
        topList.reserveCapacity(topLimit + 1)
        var worstQ: UInt16 = .max
        for wid in 0..<vocabCount {
            let q = ugrvBase.loadUnaligned(fromByteOffset: wid * 4, as: UInt16.self)
            if topList.count < topLimit || q < worstQ {
                var insertAt = topList.count
                while insertAt > 0 && q < topList[insertAt - 1].qProb {
                    insertAt -= 1
                }
                topList.insert((UInt16(wid), q), at: insertAt)
                if topList.count > topLimit {
                    topList.removeLast()
                }
                if topList.count == topLimit {
                    worstQ = topList[topLimit - 1].qProb
                }
            }
        }
        let invQ = 1.0 / Double(quantScale)
        self.topUnigrams = topList.map { ($0.wordID, Double($0.qProb) * invQ) }
    }

    // MARK: - Probability Queries

    @inline(__always)
    public func unigramNegLog10Prob(wordID: UInt16) -> Double {
        let idx = Int(wordID)
        guard idx < vocabCount else { return 10.0 }
        let q = ugrvPtr.loadUnaligned(fromByteOffset: idx * 4, as: UInt16.self)
        return Double(q) * invQuantScale
    }

    @inline(__always)
    public func backoffNegLog10(wordID: UInt16) -> Double {
        let idx = Int(wordID)
        guard idx <= vocabCount else { return 0.0 }
        let q = ugrvPtr.loadUnaligned(fromByteOffset: idx * 4 + 2, as: UInt16.self)
        return Double(q) * invBackoffScale
    }

    public func bigramNegLog10Prob(w1: UInt16, w2: UInt16) -> Double {
        let row = Int(w1)
        guard row <= vocabCount, Int(w2) < vocabCount else {
            return unigramNegLog10Prob(wordID: w2)
        }
        var lo = Int(browPtr.loadUnaligned(fromByteOffset: row * 4, as: UInt32.self))
        var hi = Int(browPtr.loadUnaligned(fromByteOffset: (row + 1) * 4, as: UInt32.self))
        while lo < hi {
            let mid = (lo + hi) >> 1
            let entryW2 = bvalPtr.loadUnaligned(fromByteOffset: mid * 4, as: UInt16.self)
            if entryW2 == w2 {
                let q = bvalPtr.loadUnaligned(fromByteOffset: mid * 4 + 2, as: UInt16.self)
                return Double(q) * invQuantScale
            }
            if entryW2 < w2 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return backoffNegLog10(wordID: w1) + unigramNegLog10Prob(wordID: w2)
    }

    public func conditionalNegLog10Prob(wordID: UInt16, w1: UInt16?, w2: UInt16?) -> Double {
        guard Int(wordID) < vocabCount else { return 10.0 }
        guard let w2, Int(w2) <= vocabCount else {
            return unigramNegLog10Prob(wordID: wordID)
        }
        var trigramBackoff = 0.0
        if let w1, Int(w1) <= vocabCount, let entry = trigramRange(w1: w1, w2: w2) {
            for k in 0..<entry.count {
                let byteOff = (entry.offset + k) * 4
                let entryW3 = tvalPtr.loadUnaligned(fromByteOffset: byteOff, as: UInt16.self)
                if entryW3 == wordID {
                    let q = tvalPtr.loadUnaligned(fromByteOffset: byteOff + 2, as: UInt16.self)
                    return Double(q) * invQuantScale
                }
            }
            trigramBackoff = entry.backoffNegLog10
        }
        return trigramBackoff + bigramNegLog10Prob(w1: w2, w2: wordID)
    }

    /// Zero-centered clamped log-likelihood ratio cost adjustment:
    /// `clamp(lambda * (log10 P_unigram(w) - log10 P_LM(w | h)), [minDelta, maxDelta])`.
    /// Negative values reward contextually probable words; positive values penalize improbable ones.
    @inline(__always)
    public func deltaLM(
        wordID: UInt16,
        context: LeftContext,
        lambda: Double = defaultLambdaCtx,
        minDelta: Double = defaultMinDelta,
        maxDelta: Double = defaultMaxDelta
    ) -> Double {
        guard let w2 = context.w2, Int(wordID) < vocabCount else { return 0 }
        let uni = unigramNegLog10Prob(wordID: wordID)
        let cond = conditionalNegLog10Prob(wordID: wordID, w1: context.w1, w2: w2)
        // log10(P_uni) - log10(P_LM) == (-uni) - (-cond) == cond - uni
        let raw = lambda * (cond - uni)
        return min(max(raw, minDelta), maxDelta)
    }

    /// Direct variant taking `(w1, w2)` explicitly (useful for scoring internal bigrams/trigrams in word splits).
    @inline(__always)
    public func deltaLM(
        wordID: UInt16,
        w1: UInt16?,
        w2: UInt16?,
        lambda: Double = defaultLambdaCtx,
        minDelta: Double = defaultMinDelta,
        maxDelta: Double = defaultMaxDelta
    ) -> Double {
        guard let w2, Int(wordID) < vocabCount else { return 0 }
        let uni = unigramNegLog10Prob(wordID: wordID)
        let cond = conditionalNegLog10Prob(wordID: wordID, w1: w1, w2: w2)
        let raw = lambda * (cond - uni)
        return min(max(raw, minDelta), maxDelta)
    }

    // MARK: - Top-K Followers (Next-Word Prediction & Contextual Word-Start Weights)

    /// Returns up to `limit` highest-probability followers of `(w1, w2)`, merging trigram overrides
    /// (`TVAL`), precomputed top bigram followers (`BTOP` or small `BVAL` row), and unigram backoff.
    public func topFollowers(
        w1: UInt16?,
        w2: UInt16,
        limit: Int,
        excluding excludedWordID: UInt16? = nil
    ) -> [(wordID: UInt16, negLog10Prob: Double)] {
        guard limit > 0, Int(w2) <= vocabCount else { return [] }

        var candidates: [(wordID: UInt16, negLog10Prob: Double)] = []
        candidates.reserveCapacity(min(limit + 32, 64))

        @inline(__always)
        func contains(_ id: UInt16) -> Bool {
            for item in candidates where item.wordID == id { return true }
            return false
        }

        // 1. High-gain trigram followers for `(w1, w2)` (stored best-first in TVAL).
        var trigramBackoff = 0.0
        if let w1, Int(w1) <= vocabCount, let entry = trigramRange(w1: w1, w2: w2) {
            trigramBackoff = entry.backoffNegLog10
            for k in 0..<entry.count {
                let byteOff = (entry.offset + k) * 4
                let w3 = tvalPtr.loadUnaligned(fromByteOffset: byteOff, as: UInt16.self)
                if w3 == excludedWordID || Int(w3) >= vocabCount { continue }
                let q = tvalPtr.loadUnaligned(fromByteOffset: byteOff + 2, as: UInt16.self)
                candidates.append((w3, Double(q) * invQuantScale))
            }
        }

        // 2. Bigram followers for `w2` from BTOP (O(1) for deg > 32) or direct BVAL scan (deg <= 32).
        if let (offset, count) = btopRange(w1: w2) {
            for k in 0..<count {
                let byteOff = (offset + k) * 4
                let nextW = btopPtr.loadUnaligned(fromByteOffset: byteOff, as: UInt16.self)
                if nextW == excludedWordID || Int(nextW) >= vocabCount || contains(nextW) { continue }
                let q = btopPtr.loadUnaligned(fromByteOffset: byteOff + 2, as: UInt16.self)
                candidates.append((nextW, trigramBackoff + Double(q) * invQuantScale))
            }
        } else {
            let row = Int(w2)
            let start = Int(browPtr.loadUnaligned(fromByteOffset: row * 4, as: UInt32.self))
            let end = Int(browPtr.loadUnaligned(fromByteOffset: (row + 1) * 4, as: UInt32.self))
            let clampedEnd = min(end, bigramCount)
            if start < clampedEnd {
                for idx in start..<clampedEnd {
                    let byteOff = idx * 4
                    let nextW = bvalPtr.loadUnaligned(fromByteOffset: byteOff, as: UInt16.self)
                    if nextW == excludedWordID || Int(nextW) >= vocabCount || contains(nextW) { continue }
                    let q = bvalPtr.loadUnaligned(fromByteOffset: byteOff + 2, as: UInt16.self)
                    candidates.append((nextW, trigramBackoff + Double(q) * invQuantScale))
                }
            }
        }

        // 3. Back off to top unigrams if fewer than `limit` stored followers exist.
        if candidates.count < limit {
            let alpha = trigramBackoff + backoffNegLog10(wordID: w2)
            for item in topUnigrams {
                if item.wordID == excludedWordID || contains(item.wordID) { continue }
                candidates.append((item.wordID, alpha + item.negLog10Prob))
                if candidates.count >= limit + 4 { break }
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.negLog10Prob != rhs.negLog10Prob { return lhs.negLog10Prob < rhs.negLog10Prob }
            return lhs.wordID < rhs.wordID
        }
        if candidates.count > limit {
            candidates.removeSubrange(limit...)
        }
        return candidates
    }

    private func btopRange(w1: UInt16) -> (offset: Int, count: Int)? {
        var lo = 0
        var hi = highDegreeRowCount
        while lo < hi {
            let mid = (lo + hi) >> 1
            let byteOff = mid * 8
            let entryW1 = btixPtr.loadUnaligned(fromByteOffset: byteOff, as: UInt16.self)
            if entryW1 == w1 {
                let count = Int(btixPtr.loadUnaligned(fromByteOffset: byteOff + 2, as: UInt16.self))
                let offset = Int(btixPtr.loadUnaligned(fromByteOffset: byteOff + 4, as: UInt32.self))
                return (offset, count)
            }
            if entryW1 < w1 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return nil
    }

    private func trigramRange(w1: UInt16, w2: UInt16) -> (offset: Int, count: Int, backoffNegLog10: Double)? {
        let target = (UInt32(w1) << 16) | UInt32(w2)
        var lo = 0
        var hi = trigramContextCount
        while lo < hi {
            let mid = (lo + hi) >> 1
            let byteOff = mid * 8
            let packed = tctxPtr.loadUnaligned(fromByteOffset: byteOff, as: UInt32.self)
            if packed == target {
                let meta = tctxPtr.loadUnaligned(fromByteOffset: byteOff + 4, as: UInt32.self)
                let offset = Int(meta >> 14)
                let qBackoff = Int((meta >> 5) & 0x1FF)
                let count = Int(meta & 0x1F)
                guard offset + count <= trigramCount else { return nil }
                return (offset, count, Double(qBackoff) * Self.invTrigramBackoffScale)
            }
            if packed < target {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return nil
    }

    // MARK: - OKLM v1 Binary Serializer (for tests & tooling)

    public static func serialize(
        vocabCount: Int,
        vocabHash: UInt64,
        unigrams: [SyntheticUnigram],
        bosBackoffAlpha: Double = 1.0,
        bigrams: [SyntheticBigram] = [],
        trigrams: [SyntheticTrigram] = [],
        quantScale: Float = 4096.0,
        backoffScale: Float = 4096.0
    ) -> Data {
        func quantize(_ value: Double, scale: Float) -> UInt16 {
            let clamped = max(0.0, value) * Double(scale)
            return UInt16(min(65535.0, max(0.0, clamped.rounded())))
        }
        func negLog10(_ prob: Double) -> Double {
            -log10(max(prob, 1e-15))
        }
        func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendFloatLE(_ value: Float, to data: inout Data) {
            appendLE(value.bitPattern, to: &data)
        }
        func pad4(_ data: inout Data) {
            let rem = data.count % 4
            if rem != 0 { data.append(contentsOf: [UInt8](repeating: 0, count: 4 - rem)) }
        }

        // UGRV
        var ugrvRows = [(qProb: UInt16, qAlpha: UInt16)](
            repeating: (quantize(negLog10(1e-6), scale: quantScale), 0),
            count: vocabCount + 1
        )
        for u in unigrams where Int(u.wordID) < vocabCount {
            ugrvRows[Int(u.wordID)] = (
                quantize(negLog10(u.probability), scale: quantScale),
                quantize(negLog10(u.backoffAlpha), scale: backoffScale)
            )
        }
        ugrvRows[vocabCount] = (0, quantize(negLog10(bosBackoffAlpha), scale: backoffScale))

        var ugrv = Data(capacity: (vocabCount + 1) * 4)
        for row in ugrvRows {
            appendLE(row.qProb, to: &ugrv)
            appendLE(row.qAlpha, to: &ugrv)
        }

        // BROW, BVAL, BTIX, BTOP
        var biByRow = [[(w2: UInt16, qProb: UInt16)]](repeating: [], count: vocabCount + 1)
        for b in bigrams where Int(b.w1) <= vocabCount && Int(b.w2) < vocabCount {
            biByRow[Int(b.w1)].append((b.w2, quantize(negLog10(b.probability), scale: quantScale)))
        }

        var brow = Data(capacity: (vocabCount + 2) * 4)
        var bval = Data()
        var btix = Data()
        var btop = Data()
        var bvalOffset: UInt32 = 0
        var btopOffset: UInt32 = 0

        for w1 in 0...vocabCount {
            appendLE(bvalOffset, to: &brow)
            var dedup: [UInt16: UInt16] = [:]
            for item in biByRow[w1] {
                dedup[item.w2] = item.qProb
            }
            let sortedByW2 = dedup.sorted { $0.key < $1.key }
            for (w2, qProb) in sortedByW2 {
                appendLE(w2, to: &bval)
                appendLE(qProb, to: &bval)
            }
            bvalOffset += UInt32(sortedByW2.count)

            if sortedByW2.count > btopMinDegree {
                let top = sortedByW2.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.prefix(btopLimit)
                appendLE(UInt16(w1), to: &btix)
                appendLE(UInt16(top.count), to: &btix)
                appendLE(btopOffset, to: &btix)
                for (w2, qProb) in top {
                    appendLE(w2, to: &btop)
                    appendLE(qProb, to: &btop)
                }
                btopOffset += UInt32(top.count)
            }
        }
        appendLE(bvalOffset, to: &brow)

        // TCTX, TVAL (with 9-bit trigram backoff alpha3 packed in TCTX metadata)
        var biProbMap: [UInt32: Double] = [:]
        for b in bigrams where Int(b.w1) <= vocabCount && Int(b.w2) < vocabCount {
            biProbMap[(UInt32(b.w1) << 16) | UInt32(b.w2)] = b.probability
        }
        var triByCtx: [UInt32: [UInt16: (qProb: UInt16, prob: Double)]] = [:]
        for t in trigrams where Int(t.w1) <= vocabCount && Int(t.w2) < vocabCount && Int(t.w3) < vocabCount {
            let ctx = (UInt32(t.w1) << 16) | UInt32(t.w2)
            triByCtx[ctx, default: [:]][t.w3] = (quantize(negLog10(t.probability), scale: quantScale), t.probability)
        }

        var tctx = Data()
        var tval = Data()
        var tvalOffset: UInt32 = 0
        for ctx in triByCtx.keys.sorted() {
            let w2 = UInt16(ctx & 0xFFFF)
            let followers = triByCtx[ctx]!.sorted { ($0.value.qProb, $0.key) < ($1.value.qProb, $1.key) }.prefix(31)
            let sumTri = followers.reduce(0.0) { $0 + $1.value.prob }
            let sumBi = followers.reduce(0.0) { acc, item in
                acc + (biProbMap[(UInt32(w2) << 16) | UInt32(item.key)] ?? 0.0)
            }
            let num = max(1e-4, 1.0 - sumTri)
            let den = max(1e-4, 1.0 - sumBi)
            let alpha3 = min(1.0, max(pow(10.0, -3.9), num / den))
            let qBackoff3 = UInt32(min(511.0, max(0.0, (-log10(alpha3) * Self.trigramBackoffScale).rounded())))
            let meta = (tvalOffset << 14) | (qBackoff3 << 5) | UInt32(followers.count)
            appendLE(ctx, to: &tctx)
            appendLE(meta, to: &tctx)
            for (w3, entry) in followers {
                appendLE(w3, to: &tval)
                appendLE(entry.qProb, to: &tval)
            }
            tvalOffset += UInt32(followers.count)
        }

        var sections: [(String, Data)] = [
            (SectionTag.ugrv, ugrv),
            (SectionTag.brow, brow),
            (SectionTag.bval, bval),
            (SectionTag.btix, btix),
            (SectionTag.btop, btop),
            (SectionTag.tctx, tctx),
            (SectionTag.tval, tval),
        ]
        for i in sections.indices {
            pad4(&sections[i].1)
        }

        var out = Data()
        out.append(Self.magic)
        appendLE(Self.formatVersion, to: &out)
        appendLE(UInt16(0), to: &out)
        appendLE(UInt32(vocabCount), to: &out)
        appendLE(vocabHash, to: &out)
        appendLE(UInt16(sections.count), to: &out)
        appendLE(UInt16(0), to: &out)
        appendFloatLE(quantScale, to: &out)
        appendFloatLE(backoffScale, to: &out)
        assert(out.count == Header.size)

        var cursor = UInt32(Header.size + sections.count * Header.sectionEntrySize)
        for (tag, payload) in sections {
            out.append(contentsOf: tag.utf8)
            appendLE(cursor, to: &out)
            appendLE(UInt32(payload.count), to: &out)
            cursor += UInt32(payload.count)
        }
        for (_, payload) in sections {
            out.append(payload)
        }
        return out
    }
}
