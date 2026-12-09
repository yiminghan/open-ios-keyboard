import Foundation
import Testing
@testable import KeyboardCore

private let bundledDictionary = try! PinyinDictionary.bundled()
private let index = bundledDictionary.index(for: .nineKey)!
private let engine = PinyinEngine(index: index)

private func analyze(_ pinyin: String, pinned: String = "") -> PinyinAnalysis {
    var codes: [UInt8] = []
    var boundaries: Set<Int> = []
    for character in pinyin.utf8 {
        switch character {
        case UInt8(ascii: " "): break
        case UInt8(ascii: "'"): boundaries.insert(codes.count)
        default: codes.append(PinyinKeyCoding.nineKey.code(forLetter: character))
        }
    }
    return engine.analyze(PinyinInput(codes: codes, boundaries: boundaries, pinnedLetters: Array(pinned.utf8)))
}

private func texts(_ pinyin: String) -> [String] {
    analyze(pinyin).candidates.map(\.text)
}

private func oneBasedRank(of text: String, typing pinyin: String) -> Int? {
    texts(pinyin).firstIndex(of: text).map { $0 + 1 }
}

private func keyCount(_ pinyin: String) -> Int {
    pinyin.filter(\.isLetter).count
}

@Test func initialsIndexIsSortedByInitialsThenWeight() {
    func key(_ record: PinyinIndex.InitialsRecord) -> [UInt8] {
        (0..<record.syllableCount).map { index.code(0, ofSyllable: index.syllableID($0, of: record)) }
    }
    var previous: (key: [UInt8], weight: Float)?
    var isSorted = true
    var skipsSyllablesWithoutVowel = true
    for position in 0..<index.initialsCount {
        let record = index.initialsRecord(at: position)
        let key = key(record)
        if let previous {
            let inOrder = previous.key.lexicographicallyPrecedes(key)
                || (previous.key == key && previous.weight >= record.weight)
            if !inOrder { isSorted = false }
        }
        for syllable in 0..<record.syllableCount
            where bundledDictionary.syllableHasNoVowel(index.syllableID(syllable, of: record)) {
            skipsSyllablesWithoutVowel = false
        }
        previous = (key, record.weight)
    }
    #expect(isSorted)
    #expect(skipsSyllablesWithoutVowel)
    #expect(index.initialsCount > 65000)
    #expect(index.initialsCount < index.count)
}

@Test func theWordsWithGivenInitialsAreOneRunHeaviestFirst() {
    let nMOKey = UInt8(ascii: "6")
    let gHIKey = UInt8(ascii: "4")
    let first = index.entries(withInitial: nMOKey, atDepth: 0)
    let both = index.entries(withInitial: gHIKey, atDepth: 1, in: first)
    let exact = both.lowerBound..<index.endOfExactInitials(in: both, count: 2)
    let words = exact.map { index.text(of: index.record(of: index.initialsRecord(at: $0))) }
    #expect(words.first == "那个")
    #expect(words.contains("你好"))
    #expect(words.contains("美国"))
    #expect(words.allSatisfy { $0.count == 2 })
    let longer = (exact.upperBound..<both.upperBound).map { index.initialsRecord(at: $0).syllableCount }
    #expect(!longer.isEmpty)
    #expect(longer.allSatisfy { $0 > 2 })

    let characters = first.lowerBound..<index.endOfExactInitials(in: first, count: 1)
    #expect(index.text(of: index.record(of: index.initialsRecord(at: characters.lowerBound))) == "你")
    #expect(index.entries(withInitial: UInt8(ascii: "1"), atDepth: 0).isEmpty)
}

@Test(arguments: [
    ("n h", "你好"), ("w m", "我们"), ("z g", "中国"), ("b j", "北京"), ("s m", "什么"),
    ("x h", "喜欢"), ("m y", "没有"), ("p y", "朋友"), ("z d", "知道"), ("k y", "可以"),
    ("w s m", "为什么"), ("z g r", "中国人"), ("d b q", "对不起"), ("m g x", "没关系"),
    ("b k s y", "不可思议"), ("x x y y", "小心翼翼"), ("z y z y", "自言自语"), ("y x y y", "一心一意"),
])
func aWordIsFoundByItsInitials(initials: String, word: String) {
    let candidates = analyze(initials).candidates
    #expect(candidates.contains(PinyinMatch(text: word, codeCount: keyCount(initials))), "\(initials) → \(word)")
}

@Test func completeCharactersLeadWhileCommonTwoKeyInitialsRankNearTheTop() {
    #expect(texts("ni").first == "你")
    #expect(oneBasedRank(of: "那个", typing: "n g")! <= 3)
    #expect(texts("n h").prefix(8).contains("美国"))
    #expect(oneBasedRank(of: "你好", typing: "n h")! <= 16)
    #expect(texts("wo").first == "我")
    #expect(oneBasedRank(of: "我们", typing: "w m")! <= 3)
    #expect(oneBasedRank(of: "怎么", typing: "z m")! <= 4)
    #expect(oneBasedRank(of: "一个", typing: "y g")! <= 5)
    #expect(oneBasedRank(of: "这个", typing: "z g")! <= 5)
}

@Test func whereNothingIsTypedInFullWordsByInitialsLead() {
    #expect(texts("b j").first == "比较")
    #expect(texts("b j").prefix(3).contains("北京"))
    #expect(analyze("b j").reading == ["b", "j"])
    #expect(texts("b k s y").first == "不可思议")
    #expect(analyze("b k s y").reading == ["b", "k", "s", "y"])
    #expect(texts("x x y y").prefix(3).contains("小心翼翼"))
    #expect(texts("w s m").first == "为什么")
    let candidates = analyze("j j").candidates
    let firstCharacter = try! #require(candidates.firstIndex { $0.text.count == 1 })
    #expect(firstCharacter > 0)
    #expect(candidates[firstCharacter].codeCount == 1)
    #expect(candidates.map(\.text).contains("就"))
}

@Test func theLongerTheInitialsTheFewerReadingsInFullCompete() {
    func fullSpanWordsInTopEight(_ pinyin: String) -> Int {
        analyze(pinyin).candidates.prefix(8).filter { $0.text.count > 1 && $0.codeCount == keyCount(pinyin) }.count
    }
    #expect(fullSpanWordsInTopEight("n h") >= 2)
    #expect(fullSpanWordsInTopEight("n h") <= 4)
    #expect(fullSpanWordsInTopEight("b k s y") >= 5)
    #expect(fullSpanWordsInTopEight("b j s j") >= 4)
    #expect(texts("b j s j").first == "北京时间")
}

@Test func zhChAndShAreInitialsOfOneLetterOrTwo() {
    #expect(texts("z g").contains("中国"))
    #expect(oneBasedRank(of: "中国", typing: "zh g")! <= 8)
    #expect(analyze("zh g").candidates.contains(PinyinMatch(text: "中国", codeCount: 3)))
    #expect(oneBasedRank(of: "什么", typing: "s m")! <= 3)
    #expect(oneBasedRank(of: "什么", typing: "sh m")! <= 3)
    #expect(texts("c g").contains("成功"))
    #expect(oneBasedRank(of: "成功", typing: "ch g")! <= 8)
}

@Test func twoLetterInitialsWorkMidWordAndAtTheEnd() {
    #expect(texts("w sh m").contains("为什么"))
    #expect(texts("b zh d").contains("不知道") || !texts("b z d").contains("不知道"))
    #expect(texts("l d b zh").prefix(3).contains("劳动保障"))
    #expect(analyze("l d b zh").candidates.contains(PinyinMatch(text: "劳动保障", codeCount: 5)))
}

@Test func pinningZhKeepsItInTheReadingAndOffersMatchingWords() {
    #expect(analyze("zh'd").reading == ["yi", "d"])
    #expect(analyze("zh'd", pinned: "zh").reading == ["zh", "d"])
    #expect(texts("sh j").prefix(8).contains("时间"))
    #expect(texts("sh j").prefix(8).contains("世界"))
}

@Test func syllablesWithoutAnInitialAreTypedByTheirFirstLetter() {
    #expect(analyze("k a").candidates.contains(PinyinMatch(text: "可爱", codeCount: 2)))
    #expect(analyze("n e").candidates.contains(PinyinMatch(text: "女儿", codeCount: 2)))
    #expect(texts("ke a").prefix(3).contains("可爱"))
    #expect(texts("t a m").contains("天安门"))
    #expect(texts("p an").contains("平安"))
}

@Test func aFullLeadingSyllableCanBeFollowedByInitials() {
    #expect(texts("ni h").first == "你好")
    #expect(oneBasedRank(of: "你好吗", typing: "ni h m")! <= 8)
    #expect(texts("ni h ma").first == "你好吗")
    #expect(oneBasedRank(of: "中国人", typing: "zhong g r")! <= 3)
}

@Test func initialsCanBeFollowedByAFullOrPartialSyllable() {
    #expect(oneBasedRank(of: "你好", typing: "n hao")! <= 8)
    #expect(texts("n ha").contains("你好"))
    #expect(oneBasedRank(of: "我们", typing: "w men")! <= 3)
    #expect(oneBasedRank(of: "喜欢", typing: "x huan")! <= 8)
    #expect(oneBasedRank(of: "中国人", typing: "z g ren")! <= 3)
    #expect(oneBasedRank(of: "为什么", typing: "w s me")! <= 3)
}

@Test func aFullSyllableCanAppearBetweenInitials() {
    #expect(texts("z guo r").contains("中国人"))
    #expect(texts("b ke s y").first == "不可思议")

}

@Test func mixedReadingsConsumeAllTypedKeys() {
    for (typed, word) in [("ni h m", "你好吗"), ("n hao", "你好"), ("n ha", "你好"), ("z guo r", "中国人")] {
        #expect(analyze(typed).candidates.contains(PinyinMatch(text: word, codeCount: keyCount(typed))))
    }
}

@Test func mixedReadingsShowEachSyllableAsTyped() {
    #expect(analyze("ni h ma").reading == ["ni", "h", "ma"])
    #expect(analyze("b ke s y").reading == ["b", "ke", "s", "y"])
}

@Test func vowellessSyllablesAreNotInitials() {
    #expect(!texts("n h").contains { $0.count > 1 && $0.contains("嗯") })
    #expect(!texts("b k s y").contains { $0.contains("嗯") })
}

@Test func fullAndUnfinishedPinyinUsuallyLeadInitials() {
    #expect(texts("po").first == "破")
    #expect(texts("po").prefix(3).contains("什么"))
    #expect(texts("qin").first == "亲")
    #expect(analyze("qin").reading == ["qin"])
    #expect(texts("mo").first == "莫")
    #expect(texts("mo").prefix(3).contains("你们"))
    #expect(texts("yi ge").first == "一个")
    #expect(texts("yi ge").prefix(3).contains("这个"))
    #expect(analyze("yi ge").reading == ["yi", "ge"])
}

@Test func muchMoreLikelyInitialsOutrankAnUnfinishedReading() {
    #expect(analyze("b j").reading == ["b", "j"])
    #expect(!texts("b j").prefix(3).contains("阿里"))
    #expect(texts("b j").contains("阿里"))
}

@Test func fullPinyinSentencesOutrankWordsTypedByInitials() {
    #expect(texts("jin tian tian qi hen hao").first == "今天天气很好")
    #expect(texts("wo ai bei jing tian an men").first == "我爱北京天安门")
}

@Test func pinyinInFullIsNotCrowdedOutOfTheBar() {
    for (typed, expected) in [
        ("ni", ["你", "米", "迷"]),
        ("wo", ["我", "哟"]),
        ("shi", ["是", "时", "事", "市"]),
        ("ni hao", ["你好", "你"]),
        ("zhong guo", ["中国"]),
        ("xi huan", ["喜欢"]),
    ] {
        let leading = texts(typed).prefix(8)
        for text in expected {
            #expect(leading.contains(text), "\(typed) → \(text)")
        }
    }
}

@Test func fullPinyinSentencesExcludeInitialsOnlyPrefixWords() {
    let candidates = analyze("ni hao shi jie").candidates
    #expect(candidates.first == PinyinMatch(text: "你好世界", codeCount: 11))
    #expect(!candidates.contains(PinyinMatch(text: "那个", codeCount: 2)))
    #expect(candidates.filter { $0.codeCount == 2 }.allSatisfy { $0.text.count == 1 })
}

@Test func anInitialPlusAnUnfinishedSyllableRanksBelowAnUnfinishedSyllableAlone() {
    // 9448 is xi'hu(an) and zh'gu(o). 中国 is the commoner word, but it is
    // both by an initial and unfinished.
    let candidates = texts("xi hu")
    let liked = try! #require(candidates.firstIndex(of: "喜欢"))
    let china = try! #require(candidates.firstIndex(of: "中国"))
    #expect(liked == 0)
    #expect(liked < china)
}

@Test func farFetchedReadingsByInitialsAreLeftOut() {
    // fan'gan: 方案 is fang'an, and reading the keys as f'a and then o'gan
    // is not worth offering.
    #expect(!texts("fan'gan").contains("方案"))
    #expect(texts("f'an").first == "方案")
}

@Test func aSeparatorSplitsInitials() {
    let split = analyze("n'h")
    #expect(split.reading == ["n", "g"])
    #expect(split.candidates.first == PinyinMatch(text: "那个", codeCount: 2))
    #expect(split.candidates.map(\.text).contains("你好"))
    #expect(!split.candidates.map(\.text).contains("你"))
    #expect(!split.candidates.map(\.text).contains("年"))

    #expect(texts("x'an").prefix(3).contains("西安"))
    #expect(!analyze("x'an").candidates.contains { $0.text == "先" && $0.codeCount > 1 })
    #expect(texts("fan").first != "方案")
    #expect(texts("f'an").first == "方案")

}

@Test func aSeparatorCannotSplitATwoLetterInitialOrFullSyllable() {
    #expect(texts("zh g").contains("中国"))
    #expect(!analyze("z'h g").candidates.contains(PinyinMatch(text: "中国", codeCount: 3)))
    #expect(!analyze("z'hong g").candidates.contains { $0.text == "中国" })

}

@Test func aTrailingSeparatorKeepsInitialsButRejectsUnfinishedSyllables() {
    #expect(texts("n'h'").first == "那个")
    #expect(texts("ni'").first == "你")
    #expect(!texts("ni'").contains("年"))
    #expect(texts("n ha").contains("你好"))
    #expect(!texts("n ha'").contains("你好"))
}

@Test func chosenLettersHoldInitialsToo() {
    let pinnedN = analyze("n'h", pinned: "n")
    #expect(pinnedN.candidates.first?.text == "那个")
    #expect(pinnedN.candidates.map(\.text).contains("你好"))
    #expect(!pinnedN.candidates.map(\.text).contains("美国"))
    let both = analyze("n'h", pinned: "nh")
    #expect(both.reading == ["n", "h"])
    #expect(both.candidates.first?.text == "你好")
    #expect(!both.candidates.map(\.text).contains("那个"))
    let pinnedZh = analyze("zh'g", pinned: "zh")
    #expect(pinnedZh.reading == ["zh", "g"])
    #expect(pinnedZh.candidates.map(\.text).contains("中国"))
    #expect(pinnedZh.candidates.map(\.text).contains("这个"))
    #expect(!pinnedZh.candidates.map(\.text).contains("一个"))
}

@Test func readingsListTheInitialsAfterTheSyllables() {
    func readings(_ digits: String, maximumLength: Int = 6, allowsIncomplete: Bool = true) -> [String] {
        engine.readings(
            of: ArraySlice(Array(digits.utf8)),
            maximumLength: maximumLength,
            allowsIncomplete: allowsIncomplete,
            allowsInitials: true
        ).map { $0.isComplete ? $0.letters : $0.letters + "-" }
    }
    #expect(readings("64") == ["ni", "mi", "o", "n", "m"])
    #expect(readings("6") == ["o", "n-", "m-"])
    #expect(readings("44") == ["h", "g"])
    #expect(readings("88") == ["tu", "t"])
    #expect(readings("94") == ["yi", "xi", "zi", "zh-", "y", "z", "w", "x"])
    #expect(readings("944").contains("zh"))
    #expect(readings("7426").contains("sh"))
    #expect(!readings("944", maximumLength: 1, allowsIncomplete: false).contains("zh"))
    #expect(readings("944", maximumLength: 1, allowsIncomplete: false) == ["y", "z", "w", "x"])
}

@Test func wordsByInitialsAndInFullReadTogether() {
    #expect(texts("ni hao s j").first?.hasPrefix("你好") == true)
    #expect(analyze("ni hao s j").reading == ["ni", "hao", "s", "j"])
    #expect(analyze("b j huan ying ni").reading == ["b", "j", "huan", "ying", "ni"])
    #expect(texts("b j huan ying ni").first?.hasSuffix("欢迎你") == true)
    #expect(analyze("b j huan ying ni").candidates.contains(PinyinMatch(text: "北京", codeCount: 2)))
    let consecutiveInitialsWords = analyze("b j s j b k s y")
    #expect(consecutiveInitialsWords.reading == ["b", "j", "s", "j", "b", "k", "s", "y"])
    #expect(consecutiveInitialsWords.candidates.first == PinyinMatch(text: "北京时间不可思议", codeCount: 8))
    #expect(consecutiveInitialsWords.candidates.contains(PinyinMatch(text: "北京时间", codeCount: 4)))
}

@Test func fortyInitialsKeysStayWithinTheCandidateLimit() {
    let initialsOnlyDigits = String(repeating: "25792579", count: 5)
    let analysis = engine.analyze(PinyinInput(initialsOnlyDigits))
    #expect(analysis.candidates.count <= engine.candidateLimit)
    #expect(analysis.candidates.first?.codeCount == 40)
    #expect(analysis.reading.joined().count == 40)
    #expect(Set(analysis.candidates.map(\.text)).count == analysis.candidates.count)
}

@Test func candidateLimitsLeaveRoomForShorterReadingsAndInitials() {
    // yin'hang: 9464 is also ying and xing, with over 130 characters that
    // used to leave no room for those read yin or yi.
    let candidates = analyze("yin hang").candidates
    #expect(candidates.count <= engine.candidateLimit)
    #expect(candidates.first?.text == "银行")
    #expect(candidates.contains(PinyinMatch(text: "行", codeCount: 4)))
    #expect(candidates.contains(PinyinMatch(text: "银", codeCount: 3)))
    #expect(candidates.contains(PinyinMatch(text: "新", codeCount: 3)))
    #expect(candidates.contains(PinyinMatch(text: "一", codeCount: 2)))
    let xing = try! #require(candidates.firstIndex { $0.text == "行" })
    let yin = try! #require(candidates.firstIndex { $0.text == "银" })
    let yi = try! #require(candidates.firstIndex { $0.text == "一" })
    #expect(xing < yin)
    #expect(yin < yi)

    let whole = analyze("xing").candidates
    #expect(whole.count <= engine.candidateLimit)
    #expect(whole.first?.text == "行")
    #expect(whole.contains(PinyinMatch(text: "新", codeCount: 3)))
    #expect(whole.contains(PinyinMatch(text: "一", codeCount: 2)))

    // 64 mixes around seventy characters, forty unfinished words, and initials such as n'h.
    let candidatesForNiOrInitials = analyze("ni").candidates
    #expect(candidatesForNiOrInitials.count <= engine.candidateLimit)
    #expect(candidatesForNiOrInitials.contains(PinyinMatch(text: "哦", codeCount: 1)))
    #expect(candidatesForNiOrInitials.filter { $0.text.count == 2 && $0.codeCount == 2 }.count >= 10)
    var engineWithReducedLimit = engine
    engineWithReducedLimit.candidateLimit = 60
    let few = engineWithReducedLimit.analyze(PinyinInput(nineKeyDigits("yinhang"))).candidates
    #expect(few.count <= 60)
    #expect(few.contains { $0.text == "行" })
    #expect(few.contains { $0.text == "银" })
    #expect(few.contains { $0.text == "一" })
}

private struct Pad {
    var method = PinyinNineKeyInputMethod(dictionary: bundledDictionary)
    var text = ""
    private var time = 0.0

    var candidates: [String] { method.state.candidates.map(\.text) }
    var alternatives: [String] { method.state.alternatives.map(\.text) }
    var composition: String? { method.state.composition?.text }

    private mutating func send(_ event: InputEvent) {
        time += 1
        text = method.handle(event, context: InputContext(textBefore: text, time: time)).applied(to: text)
    }

    mutating func type(_ pinyin: String) {
        for letter in pinyin where letter != " " {
            send(.key(.character(letter == "'" ? "1" : nineKeyDigits(String(letter)))))
        }
    }

    mutating func press(_ key: KeyAction) {
        send(.key(key))
    }

    mutating func pick(_ text: String) throws {
        send(.candidate(try #require(method.state.candidates.first { $0.text == text })))
    }

    mutating func pickAlternative(_ text: String) throws {
        send(.alternative(try #require(method.state.alternatives.first { $0.text == text })))
    }
}

@Test func compositionShowsFullReadingsWhenAvailableAndReturnCommitsRawLetters() {
    var pad = Pad()
    pad.type("nh")
    #expect(pad.composition == "ni")
    #expect(pad.candidates.first == "你")
    pad.type("sj")
    #expect(pad.composition == "ni's'j")
    pad.press(.custom(PinyinNineKeyInputMethod.clearKey))
    pad.type("bksy")
    #expect(pad.composition == "b'k's'y")
    #expect(pad.candidates.first == "不可思议")
    pad.press(.return)
    #expect(pad.text == "bksy")
    #expect(pad.composition == nil)
}

@Test func pickingAWordByInitialsKeepsComposingTheRest() throws {
    var pad = Pad()
    pad.type("nhsj")
    try pad.pick("你好")
    #expect(pad.text == "你好")
    #expect(pad.composition == "s'j")
    #expect(pad.candidates.prefix(8).contains("世界"))
    #expect(pad.candidates.first == "时间")
    try pad.pick("世界")
    #expect(pad.text == "你好世界")
    #expect(pad.composition == nil)
    #expect(pad.candidates.isEmpty)

    pad.type("bjhuanyingni")
    #expect(pad.composition == "b'j'huan'ying'ni")
    try pad.pick("北京")
    #expect(pad.composition == "huan'ying'ni")
    #expect(pad.candidates.first == "欢迎你")
    pad.press(.space)
    #expect(pad.text == "你好世界北京欢迎你")

    pad.type("jj")
    try pad.pick("就")
    #expect(pad.text == "你好世界北京欢迎你就")
    #expect(pad.composition?.count == 1)
    pad.press(.space)
    #expect(pad.composition == nil)

    pad.text = ""
    pad.type("bksy")
    pad.press(.backspace)
    #expect(pad.composition == "b'j's")
    #expect(pad.candidates.first == "北京市")
    pad.type("y")
    pad.press(.space)
    #expect(pad.text == "不可思议")
}

@Test func choosingInitialsAdvancesAlternativesAndBackspaceClearsTheChoice() throws {
    var pad = Pad()
    pad.type("nh")
    #expect(pad.alternatives == ["ni", "mi", "o", "n", "m"])
    try pad.pickAlternative("n")
    #expect(pad.composition == "n'g")
    #expect(pad.candidates.first == "那个")
    #expect(!pad.candidates.prefix(8).contains("你"))
    #expect(!pad.candidates.contains("美国"))
    #expect(pad.alternatives == ["h", "g"])
    try pad.pickAlternative("h")
    #expect(pad.composition == "n'h")
    #expect(pad.candidates.first == "你好")
    #expect(!pad.candidates.contains("那个"))
    try pad.pick("你好")
    #expect(pad.text == "你好")
    #expect(pad.composition == nil)

    pad.type("zhg")
    #expect(pad.alternatives.contains("zh"))
    try pad.pickAlternative("zh")
    #expect(pad.composition?.hasPrefix("zh'") == true)
    #expect(pad.candidates.contains("中国"))
    #expect(!pad.candidates.contains("一个"))
    #expect(!pad.candidates.contains("之"))

    pad.press(.custom(PinyinNineKeyInputMethod.clearKey))
    pad.type("nh")
    try pad.pickAlternative("n")
    pad.press(.backspace)
    #expect(pad.composition?.isEmpty == false)
    pad.press(.backspace)
    #expect(pad.composition == nil)
}

@Test func theSeparatorKeySplitsInitials() throws {
    var pad = Pad()
    pad.type("n'h")
    #expect(pad.composition == "n'g")
    #expect(pad.candidates.first == "那个")
    try pad.pick("你好")
    #expect(pad.text == "你好")

    pad.type("f'an")
    #expect(pad.composition == "f'an")
    #expect(pad.candidates.first == "方案")
    pad.press(.space)
    #expect(pad.text == "你好方案")
}

@Test func aLeadingWordByInitialsIsOfferedWhileTheLastSyllableIsUnfinished() {
    let todayThenWorkInitials = "j t g z"
    #expect(analyze(todayThenWorkInitials).reading == ["kui", "y"])
    #expect(analyze(todayThenWorkInitials).candidates.contains(PinyinMatch(text: "今天", codeCount: 2)))
    #expect(!analyze("fangan").candidates.contains(PinyinMatch(text: "方案", codeCount: 2)), "A complete final syllable rules out the initials f a as a leading word")
}

@Test func whatASeparatorClosesIsWholeSyllablesOrOneInitial() {
    #expect(!texts("fan'g").contains("方案"))
    #expect(!texts("fan'gan").contains("方案"))
    #expect(texts("fan'g").contains("反感"))
    #expect(texts("n'h").contains("你好"))
    #expect(texts("zh'g").contains("中国"))
    #expect(texts("fang'a").contains("方案"))
}
