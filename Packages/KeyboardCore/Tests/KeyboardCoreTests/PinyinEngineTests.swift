import Foundation
import Testing
@testable import KeyboardCore

// These run against the dictionary the keyboard ships with.

private let dictionary = try! PinyinDictionary.bundled()
private let index = dictionary.index(for: .nineKey)!
private let engine = PinyinEngine(index: index)

/// The digits that type some pinyin on a 9-key pad.
func nineKeyDigits(_ pinyin: String) -> String {
    String(decoding: pinyin.utf8.map { PinyinKeyCoding.nineKey.code(forLetter: $0) }, as: UTF8.self)
}

private func analyze(_ digits: String, boundaries: Set<Int> = [], pinned: String = "") -> PinyinAnalysis {
    engine.analyze(PinyinInput(codes: Array(digits.utf8), boundaries: boundaries, pinnedLetters: Array(pinned.utf8)))
}

private func texts(_ digits: String) -> [String] {
    analyze(digits).candidates.map(\.text)
}

private func key(of record: PinyinIndex.Record) -> [UInt8] {
    (0..<record.syllableCount).flatMap { index.codes(ofSyllable: index.syllableID($0, of: record)) }
}

// MARK: - Dictionary

@Test func dictionaryHasTheSyllablesOfTheWordList() {
    let syllables = dictionary.syllables
    #expect(syllables.count == 416)
    #expect(syllables == syllables.sorted())
    #expect(Set(["a", "ni", "hao", "zhuang", "lv", "nv", "lue", "nue", "ng", "hng"]).isSubset(of: syllables))
    #expect(!syllables.contains("lü"))
    #expect(index.count == 65100)
}

@Test func indexIsSortedByDigitsThenWeight() {
    var previous: (key: [UInt8], weight: Float)?
    var isSorted = true
    for position in 0..<index.count {
        let record = index.record(at: position)
        let key = key(of: record)
        if let previous {
            let inOrder = previous.key.lexicographicallyPrecedes(key)
                || (previous.key == key && previous.weight >= record.weight)
            if !inOrder { isSorted = false }
        }
        if record.keyLength != key.count { isSorted = false }
        previous = (key, record.weight)
    }
    #expect(isSorted)
}

@Test func lookupByDigitsFindsEveryWordTypedThatWay() throws {
    let exact = index.entries(withKey: ArraySlice(Array("64426".utf8)))
    let words = exact.map { index.text(of: index.record(at: $0)) }
    #expect(words.first == "你好")
    #expect(words.contains("米高"))
    #expect(exact.allSatisfy { key(of: index.record(at: $0)) == Array("64426".utf8) })
    #expect(index.syllables(of: index.record(at: exact.lowerBound)) == ["ni", "hao"])

    // A prefix scan also finds the longer words, after the exact ones.
    let prefixed = index.entries(withKeyPrefix: ArraySlice(Array("64426".utf8)))
    #expect(prefixed.lowerBound == exact.lowerBound)
    #expect(prefixed.count > exact.count)
    #expect(prefixed.allSatisfy { key(of: index.record(at: $0)).starts(with: Array("64426".utf8)) })

    #expect(index.entries(withKey: ArraySlice(Array("5555".utf8))).isEmpty)
    #expect(index.entries(withKeyPrefix: []).count == index.count)
}

@Test func overridesFixKnownWrongReadings() {
    func words(_ pinyin: String) -> [String] {
        index.entries(withKey: ArraySlice(Array(nineKeyDigits(pinyin).utf8))).map {
            index.text(of: index.record(at: $0))
        }
    }
    #expect(words("chengdu").contains("成都"))
    #expect(!words("chengdou").contains("成都"))
    #expect(words("muban").first == "模板")
    #expect(!words("moban").contains("模板"))
}

@Test func aFileThatIsNotADictionaryIsRejected() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-dictionary-\(UUID()).dict")
    try Data("OKPD but far too short to be one".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(throws: PinyinDictionary.LoadError.self) { try PinyinDictionary(contentsOf: url) }
}

// MARK: - Segmentation

@Test func digitsAreReadAsSyllables() {
    #expect(analyze(nineKeyDigits("nihao")).reading == ["ni", "hao"])
    #expect(analyze(nineKeyDigits("zhongguo")).reading == ["zhong", "guo"])
    #expect(analyze(nineKeyDigits("jintiantianqihenhao")).reading == ["jin", "tian", "tian", "qi", "hen", "hao"])
}

@Test func ambiguousDigitsOfferEverySegmentation() {
    // 9426 is one syllable (xian, xiao, zhao...) or two (xi'an).
    let analysis = analyze("9426")
    #expect(analysis.reading.count == 1)
    let whole = analysis.candidates.filter { $0.codeCount == 4 }.map(\.text)
    #expect(whole.contains("小"))
    #expect(whole.contains("先"))
    #expect(whole.contains("西安"))

    // A separator after two digits leaves only the two-syllable readings.
    let separated = analyze("9426", boundaries: [2])
    #expect(separated.reading.count == 2)
    #expect(separated.candidates.first?.text == "西安")
    let separatedWhole = separated.candidates.filter { $0.codeCount == 4 }.map(\.text)
    #expect(!separatedWhole.contains { $0.count == 1 })
}

@Test func anIncompleteLastSyllableStillMatches() {
    // "6" is the start of n..., m... and the whole of "o".
    #expect(texts("6").prefix(8).contains("你"))
    #expect(texts("6").prefix(8).contains("呢"))
    #expect(texts("64").first == "你")
    // ni'h and ni'ha already lead to 你好.
    #expect(analyze("644").reading == ["ni", "h"])
    #expect(texts("644").first == "你好")
    #expect(analyze("6442").reading == ["ni", "ha"])
    #expect(texts("6442").first == "你好")
    // zhon is on the way to zhong.
    #expect(analyze(nineKeyDigits("zhon")).reading == ["zhon"])
    #expect(texts(nineKeyDigits("zhon")).first == "中")
    // A separator at the end says the last syllable is complete.
    #expect(!analyze("64", boundaries: [2]).candidates.map(\.text).contains("年"))
    #expect(texts("64").contains("年"))
}

@Test func digitsThatReadAsNothingStillOfferCharacters() {
    // No syllable is typed 5 alone or starts with 55.
    let analysis = analyze("55")
    #expect(analysis.reading.count == 2)
    #expect(!analysis.candidates.isEmpty)
    // The words with those initials come first (PinyinInitialsTests), then
    // the characters that start with the first code.
    let characters = analysis.candidates.filter { $0.text.count == 1 }
    #expect(characters.allSatisfy { $0.codeCount == 1 })
    #expect(characters.map(\.text).contains("就"))
    #expect(analysis.candidates.filter { $0.text.count > 1 }.allSatisfy { $0.codeCount == 2 })
}

// MARK: - Ranking

@Test(arguments: [
    ("nihao", "你好"), ("zhongguo", "中国"), ("wo", "我"), ("women", "我们"), ("shi", "是"),
    ("meiyou", "没有"), ("shenme", "什么"), ("beijing", "北京"), ("pengyou", "朋友"), ("xihuan", "喜欢"),
    ("zaijian", "再见"), ("ninhao", "您好"), ("muban", "模板"),
])
func theCommonestWordComesFirst(pinyin: String, word: String) {
    let candidates = analyze(nineKeyDigits(pinyin)).candidates
    #expect(candidates.first == PinyinMatch(text: word, codeCount: pinyin.count))
}

@Test func wordsSharingDigitsAreAllOffered() {
    // cheng'du and cheng'fu are the same digits.
    let candidates = texts(nineKeyDigits("chengdu")).prefix(5)
    #expect(candidates.contains("成都"))
    #expect(candidates.contains("程度"))
}

@Test func candidatesGoFromTheWholeInputToShorterPrefixes() throws {
    let candidates = analyze(nineKeyDigits("nihaoshijie")).candidates
    // No one word covers it, so the best reading as several words leads.
    #expect(candidates.first == PinyinMatch(text: "你好世界", codeCount: 11))
    let word = try #require(candidates.firstIndex(of: PinyinMatch(text: "你好", codeCount: 5)))
    let character = try #require(candidates.firstIndex(of: PinyinMatch(text: "你", codeCount: 2)))
    #expect(word < character)
    // Words come before single characters, longer prefixes before shorter.
    let lengths = candidates.dropFirst().map(\.codeCount)
    let words = candidates.dropFirst().filter { $0.text.count > 1 }.map(\.codeCount)
    #expect(words == words.sorted(by: >))
    #expect(lengths.last == 1 || lengths.last == 2)
    #expect(Set(candidates.map(\.text)).count == candidates.count)
}

@Test func aLongSentenceIsReadAsWords() {
    #expect(texts(nineKeyDigits("jintiantianqihenhao")).first == "今天天气很好")
    #expect(texts(nineKeyDigits("woaibeijingtiananmen")).first == "我爱北京天安门")
    #expect(texts(nineKeyDigits("zhonghuarenmingongheguo")).first == "中华人民共和国")
}

// MARK: - Edge cases

@Test func uUmlautIsTypedOnTheEightKey() {
    // nv and lv: 女 and 绿 share 68 and 58 with nu, mu, ou and lu, ju, ku.
    #expect(texts("68").prefix(4).contains("女"))
    #expect(texts("58").contains("绿"))
    #expect(texts(nineKeyDigits("lue")).contains("略"))
    let analysis = analyze(nineKeyDigits("nvhai"))
    #expect(analysis.reading == ["nv", "hai"])
    #expect(analysis.candidates.first?.text == "女孩")
    #expect(analysis.reading.map(PinyinEngine.displayForm(ofSyllable:)) == ["nü", "hai"])
    #expect(PinyinEngine.displayForm(ofSyllable: "lue") == "lüe")
    #expect(PinyinEngine.displayForm(ofSyllable: "lu") == "lu")
}

@Test func syllablesWithoutAVowelOnlyMatchOnTheirOwn() {
    // 嗯 is "n" (6) and "ng" (64); 哼 is "hng" (464).
    #expect(texts("6").contains("嗯"))
    #expect(texts("64").contains("嗯"))
    #expect(texts("64").first == "你")
    #expect(texts("464").contains("哼"))
    // Nothing else is typed 464 in full; the rest are words by initials.
    #expect(texts("464").filter { $0.count == 1 } == ["哼"])

    // Inside longer input they would fit nearly anywhere, so they are left out:
    // 64426 is ni'hao, never ng'gao, and 嗯 is not offered for its first digits.
    let longer = analyze("64426")
    #expect(longer.reading == ["ni", "hao"])
    #expect(!longer.candidates.map(\.text).contains("嗯"))
    #expect(!analyze("646426").reading.contains("ng"))
    #expect(!analyze("66").candidates.map(\.text).contains("嗯"))
    #expect(!analyze("666").candidates.map(\.text).contains { $0.contains("嗯") })
    // They are not offered as readings to choose from either.
    let readings = engine.readings(of: ArraySlice(Array("64".utf8)), maximumLength: 6, allowsIncomplete: true)
    #expect(!readings.map(\.letters).contains("ng"))
}

// MARK: - Readings

@Test func readingsListTheSyllablesTheLeadingDigitsCanBe() {
    func readings(_ digits: String, prefix: String = "") -> [String] {
        engine.readings(
            of: ArraySlice(Array(digits.utf8)),
            maximumLength: 6,
            startingWith: Array(prefix.utf8),
            allowsIncomplete: true
        ).map { $0.isComplete ? $0.letters : $0.letters + "-" }
    }
    // Longest first, whole syllables before starts of syllables.
    #expect(readings("64") == ["ni", "mi", "o"])
    #expect(readings("94") == ["yi", "xi", "zi", "zh-"])
    #expect(readings("6") == ["o", "n-", "m-"])
    #expect(readings("58").contains("lv"))
    #expect(readings("64426").prefix(2) == ["ni", "mi"])
    #expect(readings("946", prefix: "zh") == ["zho-"])
    #expect(readings("94664", prefix: "zh") == ["zhong"])
}

@Test func pinnedLettersHoldCandidatesToAReading() {
    let pinned = analyze("64426", boundaries: [2], pinned: "mi")
    #expect(pinned.reading == ["mi", "gao"])
    #expect(pinned.candidates.first?.text == "米高")
    #expect(!pinned.candidates.map(\.text).contains("你好"))
    #expect(!pinned.candidates.map(\.text).contains("你"))
    #expect(pinned.candidates.map(\.text).contains("米"))

    // The start of a syllable can be pinned too.
    let start = analyze("94", pinned: "zh")
    #expect(start.reading == ["zh"])
    #expect(start.candidates.first?.text == "中")
    #expect(!start.candidates.map(\.text).contains("一"))
}

@Test func theEngineCopesWithTheLongestInput() {
    let digits = String(nineKeyDigits("wobuzhidaonizaishuoshenmewobuzhidaonizai").prefix(40))
    let analysis = analyze(digits)
    #expect(analysis.reading.joined().count == 40)
    #expect(analysis.candidates.first?.codeCount == 40)
    #expect(analysis.candidates.count <= engine.candidateLimit)
}
