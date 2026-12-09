import Foundation
import Testing
@testable import KeyboardCore

// Typing a word by the initials of its syllables (简拼): "nh" or "nhao" for
// 你好. These run against the dictionary the keyboard ships with, on the
// 9-key pad, where "nh" is the digits 64.

private let dictionary = try! PinyinDictionary.bundled()
private let index = dictionary.index(for: .nineKey)!
private let engine = PinyinEngine(index: index)

/// Analyzes pinyin written with a space between syllables, each typed as far
/// as it is written: "n h", "ni h m", "zh g". "'" is a separator.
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

/// Where the text comes among the candidates, from 1.
private func rank(of text: String, typing pinyin: String) -> Int? {
    texts(pinyin).firstIndex(of: text).map { $0 + 1 }
}

/// The number of keys in pinyin written for `analyze`.
private func keyCount(_ pinyin: String) -> Int {
    pinyin.filter(\.isLetter).count
}

// MARK: - The index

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
            where dictionary.syllableHasNoVowel(index.syllableID(syllable, of: record)) {
            skipsSyllablesWithoutVowel = false
        }
        previous = (key, record.weight)
    }
    #expect(isSorted)
    #expect(skipsSyllablesWithoutVowel)
    // Every entry but the readings of 嗯, 哼 and the like.
    #expect(index.initialsCount > 65000)
    #expect(index.initialsCount < index.count)
}

@Test func theWordsWithGivenInitialsAreOneRunHeaviestFirst() {
    // n/m/o then g/h/i.
    let first = index.entries(withInitial: UInt8(ascii: "6"), atDepth: 0)
    let both = index.entries(withInitial: UInt8(ascii: "4"), atDepth: 1, in: first)
    let exact = both.lowerBound..<index.endOfExactInitials(in: both, count: 2)
    let words = exact.map { index.text(of: index.record(of: index.initialsRecord(at: $0))) }
    #expect(words.first == "那个")
    #expect(words.contains("你好"))
    #expect(words.contains("美国"))
    #expect(words.allSatisfy { $0.count == 2 })
    // Longer words with those first initials follow.
    let longer = (exact.upperBound..<both.upperBound).map { index.initialsRecord(at: $0).syllableCount }
    #expect(!longer.isEmpty)
    #expect(longer.allSatisfy { $0 > 2 })

    // The run for one code is the characters that start with it.
    let characters = first.lowerBound..<index.endOfExactInitials(in: first, count: 1)
    #expect(index.text(of: index.record(of: index.initialsRecord(at: characters.lowerBound))) == "你")
    #expect(index.entries(withInitial: UInt8(ascii: "1"), atDepth: 0).isEmpty)
}

// MARK: - Matching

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

@Test func commonWordsByInitialsAreInTheBar() {
    // Two keys: the characters typed in full lead and the commonest words
    // with those initials are among the first eight.
    #expect(texts("ni").first == "你")
    #expect(rank(of: "那个", typing: "n g")! <= 3)
    #expect(texts("n h").prefix(8).contains("美国"))
    #expect(rank(of: "你好", typing: "n h")! <= 16)
    #expect(texts("wo").first == "我")
    #expect(rank(of: "我们", typing: "w m")! <= 3)
    #expect(rank(of: "怎么", typing: "z m")! <= 4)
    #expect(rank(of: "一个", typing: "y g")! <= 5)
    #expect(rank(of: "这个", typing: "z g")! <= 5)
}

@Test func whereNothingIsTypedInFullWordsByInitialsLead() {
    // No syllable is "bj", "bk" or "yy".
    #expect(texts("b j").first == "比较")
    #expect(texts("b j").prefix(3).contains("北京"))
    #expect(analyze("b j").reading == ["b", "j"])
    #expect(texts("b k s y").first == "不可思议")
    #expect(analyze("b k s y").reading == ["b", "k", "s", "y"])
    #expect(texts("x x y y").prefix(3).contains("小心翼翼"))
    #expect(texts("w s m").first == "为什么")
    // The characters that start with the first key follow the words.
    let candidates = analyze("j j").candidates
    let firstCharacter = try! #require(candidates.firstIndex { $0.text.count == 1 })
    #expect(firstCharacter > 0)
    #expect(candidates[firstCharacter].codeCount == 1)
    #expect(candidates.map(\.text).contains("就"))
}

@Test func theLongerTheInitialsTheFewerReadingsInFullCompete() {
    // The share of the first eight candidates that are words by initials.
    func share(_ pinyin: String) -> Int {
        analyze(pinyin).candidates.prefix(8).filter { $0.text.count > 1 && $0.codeCount == keyCount(pinyin) }.count
    }
    #expect(share("n h") >= 2)
    #expect(share("n h") <= 4)
    #expect(share("b k s y") >= 5)
    #expect(share("b j s j") >= 4)
    #expect(texts("b j s j").first == "北京时间")
}

@Test func zhChAndShAreInitialsOfOneLetterOrTwo() {
    // z g and zh g.
    #expect(texts("z g").contains("中国"))
    #expect(rank(of: "中国", typing: "zh g")! <= 8)
    #expect(analyze("zh g").candidates.contains(PinyinMatch(text: "中国", codeCount: 3)))
    // s m and sh m.
    #expect(rank(of: "什么", typing: "s m")! <= 3)
    #expect(rank(of: "什么", typing: "sh m")! <= 3)
    // c g and ch g.
    #expect(texts("c g").contains("成功"))
    #expect(rank(of: "成功", typing: "ch g")! <= 8)
    // In the middle and at the end of a word.
    #expect(texts("w sh m").contains("为什么"))
    #expect(texts("b zh d").contains("不知道") || !texts("b z d").contains("不知道"))
    #expect(texts("l d b zh").prefix(3).contains("劳动保障"))
    #expect(analyze("l d b zh").candidates.contains(PinyinMatch(text: "劳动保障", codeCount: 5)))
    // The reading shows the initial as typed.
    #expect(analyze("zh'd").reading == ["yi", "d"])
    #expect(analyze("zh'd", pinned: "zh").reading == ["zh", "d"])
    #expect(texts("sh j").prefix(8).contains("时间"))
    #expect(texts("sh j").prefix(8).contains("世界"))
}

@Test func syllablesWithoutAnInitialAreTypedByTheirFirstLetter() {
    // 可爱 is ke'ai, 女儿 nü'er, 天安门 tian'an'men.
    #expect(analyze("k a").candidates.contains(PinyinMatch(text: "可爱", codeCount: 2)))
    #expect(analyze("n e").candidates.contains(PinyinMatch(text: "女儿", codeCount: 2)))
    #expect(texts("ke a").prefix(3).contains("可爱"))
    #expect(texts("t a m").contains("天安门"))
    #expect(texts("p an").contains("平安"))
}

@Test func syllablesInFullAndInitialsMix() {
    // The first in full, then initials.
    #expect(texts("ni h").first == "你好")
    #expect(rank(of: "你好吗", typing: "ni h m")! <= 8)
    #expect(texts("ni h ma").first == "你好吗")
    #expect(rank(of: "中国人", typing: "zhong g r")! <= 3)
    // Initials, then the last in full or part of it.
    #expect(rank(of: "你好", typing: "n hao")! <= 8)
    #expect(texts("n ha").contains("你好"))
    #expect(rank(of: "我们", typing: "w men")! <= 3)
    #expect(rank(of: "喜欢", typing: "x huan")! <= 8)
    #expect(rank(of: "中国人", typing: "z g ren")! <= 3)
    #expect(rank(of: "为什么", typing: "w s me")! <= 3)
    // In the middle.
    #expect(texts("z guo r").contains("中国人"))
    #expect(texts("b ke s y").first == "不可思议")

    // Each covers all the keys.
    for (typed, word) in [("ni h m", "你好吗"), ("n hao", "你好"), ("n ha", "你好"), ("z guo r", "中国人")] {
        #expect(analyze(typed).candidates.contains(PinyinMatch(text: word, codeCount: keyCount(typed))))
    }
    // The reading shows each syllable as far as it was typed.
    #expect(analyze("ni h ma").reading == ["ni", "h", "ma"])
    #expect(analyze("b ke s y").reading == ["b", "ke", "s", "y"])
}

@Test func vowellessSyllablesAreNotInitials() {
    // 嗯 is "n" and "ng": never a word's syllable given by its initial.
    #expect(!texts("n h").contains { $0.count > 1 && $0.contains("嗯") })
    #expect(!texts("b k s y").contains { $0.contains("嗯") })
}

// MARK: - Ranking against pinyin in full

@Test func aReadingInFullKeepsTheFirstPlace() {
    // 什么 (s'm, sh'm) is far commoner than 破 or 亲, and still follows them.
    #expect(texts("po").first == "破")
    #expect(texts("po").prefix(3).contains("什么"))
    #expect(texts("qin").first == "亲")
    #expect(analyze("qin").reading == ["qin"])
    #expect(texts("mo").first == "莫")
    #expect(texts("mo").prefix(3).contains("你们"))
    // Unfinished pinyin too: 9443 is yi'ge before zh'ge.
    #expect(texts("yi ge").first == "一个")
    #expect(texts("yi ge").prefix(3).contains("这个"))
    #expect(analyze("yi ge").reading == ["yi", "ge"])
    // But not at any price: 25 reads a'l (阿里), and 比较 and 北京 are over
    // ten times likelier.
    #expect(analyze("b j").reading == ["b", "j"])
    #expect(!texts("b j").prefix(3).contains("阿里"))
    #expect(texts("b j").contains("阿里"))
    // A sentence in full is not replaced by a word with those initials.
    #expect(texts("jin tian tian qi hen hao").first == "今天天气很好")
    #expect(texts("wo ai bei jing tian an men").first == "我爱北京天安门")
}

@Test func pinyinInFullIsNotCrowdedOutOfTheBar() {
    // For each, the candidates in full that led before initials were
    // matched are all still among the first eight.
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
    // Typing in full, nothing by initials is offered for only the first keys.
    let candidates = analyze("ni hao shi jie").candidates
    #expect(candidates.first == PinyinMatch(text: "你好世界", codeCount: 11))
    #expect(!candidates.contains(PinyinMatch(text: "那个", codeCount: 2)))
    #expect(candidates.filter { $0.codeCount == 2 }.allSatisfy { $0.text.count == 1 })
}

@Test func aWordShortInTwoWaysCountsLess() {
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
    // f'an is another matter.
    #expect(texts("f'an").first == "方案")
}

// MARK: - Separators and chosen letters

@Test func aSeparatorSplitsInitials() {
    // 64 is ni; 6'4 is two syllables.
    let split = analyze("n'h")
    #expect(split.reading == ["n", "g"])
    #expect(split.candidates.first == PinyinMatch(text: "那个", codeCount: 2))
    #expect(split.candidates.map(\.text).contains("你好"))
    #expect(!split.candidates.map(\.text).contains("你"))
    #expect(!split.candidates.map(\.text).contains("年"))

    // xi'an and x'an; fan and f'an.
    #expect(texts("x'an").prefix(3).contains("西安"))
    #expect(!analyze("x'an").candidates.contains { $0.text == "先" && $0.codeCount > 1 })
    #expect(texts("fan").first != "方案")
    #expect(texts("f'an").first == "方案")

    // A separator cannot fall inside a syllable in full or the two letters
    // of zh: 9'4 is not zh.
    #expect(texts("zh g").contains("中国"))
    #expect(!analyze("z'h g").candidates.contains(PinyinMatch(text: "中国", codeCount: 3)))
    #expect(!analyze("z'hong g").candidates.contains { $0.text == "中国" })

    // After everything it leaves initials alone and rules out a syllable
    // that is unfinished.
    #expect(texts("n'h'").first == "那个")
    #expect(texts("ni'").first == "你")
    #expect(!texts("ni'").contains("年"))
    #expect(texts("n ha").contains("你好"))
    #expect(!texts("n ha'").contains("你好"))
}

@Test func chosenLettersHoldInitialsToo() {
    // n, not m: 那个 and 你好 stay, 美国 goes.
    let chosen = analyze("n'h", pinned: "n")
    #expect(chosen.candidates.first?.text == "那个")
    #expect(chosen.candidates.map(\.text).contains("你好"))
    #expect(!chosen.candidates.map(\.text).contains("美国"))
    // n then h.
    let both = analyze("n'h", pinned: "nh")
    #expect(both.reading == ["n", "h"])
    #expect(both.candidates.first?.text == "你好")
    #expect(!both.candidates.map(\.text).contains("那个"))
    // zh, not yi or xi.
    let twoLetters = analyze("zh'g", pinned: "zh")
    #expect(twoLetters.reading == ["zh", "g"])
    #expect(twoLetters.candidates.map(\.text).contains("中国"))
    #expect(twoLetters.candidates.map(\.text).contains("这个"))
    #expect(!twoLetters.candidates.map(\.text).contains("一个"))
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
    // One key: the starts of syllables already are the initials.
    #expect(readings("6") == ["o", "n-", "m-"])
    // "i", "u" and "v" start no syllable.
    #expect(readings("44") == ["h", "g"])
    #expect(readings("88") == ["tu", "t"])
    // zh as the start of a syllable (94), and as an initial with more after it.
    #expect(readings("94") == ["yi", "xi", "zi", "zh-", "y", "z", "w", "x"])
    #expect(readings("944").contains("zh"))
    #expect(readings("7426").contains("sh"))
    #expect(!readings("944", maximumLength: 1, allowsIncomplete: false).contains("zh"))
    #expect(readings("944", maximumLength: 1, allowsIncomplete: false) == ["y", "z", "w", "x"])
}

// MARK: - Sentences

@Test func wordsByInitialsAndInFullReadTogether() {
    // 你好 in full, 世界 by initials, and the other way round.
    #expect(texts("ni hao s j").first?.hasPrefix("你好") == true)
    #expect(analyze("ni hao s j").reading == ["ni", "hao", "s", "j"])
    #expect(analyze("b j huan ying ni").reading == ["b", "j", "huan", "ying", "ni"])
    #expect(texts("b j huan ying ni").first?.hasSuffix("欢迎你") == true)
    // A leading word by initials can be picked on its own.
    #expect(analyze("b j huan ying ni").candidates.contains(PinyinMatch(text: "北京", codeCount: 2)))
    // Words by initials one after the other.
    let two = analyze("b j s j b k s y")
    #expect(two.reading == ["b", "j", "s", "j", "b", "k", "s", "y"])
    #expect(two.candidates.first == PinyinMatch(text: "北京时间不可思议", codeCount: 8))
    #expect(two.candidates.contains(PinyinMatch(text: "北京时间", codeCount: 4)))
}

@Test func longInitialsStayQuickAndWithinTheLimit() {
    // Forty keys that are no pinyin in full.
    let digits = String(repeating: "25792579", count: 5)
    let analysis = engine.analyze(PinyinInput(digits))
    #expect(analysis.candidates.count <= engine.candidateLimit)
    #expect(analysis.candidates.first?.codeCount == 40)
    #expect(analysis.reading.joined().count == 40)
    #expect(Set(analysis.candidates.map(\.text)).count == analysis.candidates.count)
}

// MARK: - The candidate limit

@Test func noKindOfCandidateUsesUpTheLimit() {
    // yin'hang: 9464 is also ying and xing, with over 130 characters that
    // used to leave no room for those read yin or yi.
    let candidates = analyze("yin hang").candidates
    #expect(candidates.count <= engine.candidateLimit)
    #expect(candidates.first?.text == "银行")
    #expect(candidates.contains(PinyinMatch(text: "行", codeCount: 4)))
    #expect(candidates.contains(PinyinMatch(text: "银", codeCount: 3)))
    #expect(candidates.contains(PinyinMatch(text: "新", codeCount: 3)))
    #expect(candidates.contains(PinyinMatch(text: "一", codeCount: 2)))
    // Longer readings still come first.
    let xing = try! #require(candidates.firstIndex { $0.text == "行" })
    let yin = try! #require(candidates.firstIndex { $0.text == "银" })
    let yi = try! #require(candidates.firstIndex { $0.text == "一" })
    #expect(xing < yin)
    #expect(yin < yi)

    // The readings of the whole input leave room as well: 9464 alone.
    let whole = analyze("xing").candidates
    #expect(whole.count <= engine.candidateLimit)
    #expect(whole.first?.text == "行")
    #expect(whole.contains(PinyinMatch(text: "新", codeCount: 3)))
    #expect(whole.contains(PinyinMatch(text: "一", codeCount: 2)))

    // And words by initials do not push the others out: 64 has some seventy
    // characters, forty unfinished words and the words n'h, and still the
    // characters read o.
    let short = analyze("ni").candidates
    #expect(short.count <= engine.candidateLimit)
    #expect(short.contains(PinyinMatch(text: "哦", codeCount: 1)))
    #expect(short.filter { $0.text.count == 2 && $0.codeCount == 2 }.count >= 10)
    // With a smaller limit every kind still gets in.
    var small = engine
    small.candidateLimit = 60
    let few = small.analyze(PinyinInput(nineKeyDigits("yinhang"))).candidates
    #expect(few.count <= 60)
    #expect(few.contains { $0.text == "行" })
    #expect(few.contains { $0.text == "银" })
    #expect(few.contains { $0.text == "一" })
}

// MARK: - The input method

/// Types on the pad of a 9-key input method without a session.
private struct Pad {
    var method = PinyinNineKeyInputMethod(dictionary: dictionary)
    var text = ""
    private var time = 0.0

    var candidates: [String] { method.state.candidates.map(\.text) }
    var alternatives: [String] { method.state.alternatives.map(\.text) }
    var composition: String? { method.state.composition?.text }

    private mutating func send(_ event: InputEvent) {
        time += 1
        text = method.handle(event, context: InputContext(textBefore: text, time: time)).applied(to: text)
    }

    /// Presses the keys for pinyin letters; "'" is the separator key.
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

@Test func theCompositionShowsInitialsAsTyped() {
    var pad = Pad()
    // Pinyin in full where there is some: 64 is ni.
    pad.type("nh")
    #expect(pad.composition == "ni")
    #expect(pad.candidates.first == "你")
    // The initials, apart, where there is none.
    pad.type("sj")
    #expect(pad.composition == "ni's'j")
    pad.press(.custom(PinyinNineKeyInputMethod.clearKey))
    pad.type("bksy")
    #expect(pad.composition == "b'k's'y")
    #expect(pad.candidates.first == "不可思议")
    // Return commits what is shown, as letters.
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

    // In full, then by initials, then in full again.
    pad.type("bjhuanyingni")
    #expect(pad.composition == "b'j'huan'ying'ni")
    try pad.pick("北京")
    #expect(pad.composition == "huan'ying'ni")
    #expect(pad.candidates.first == "欢迎你")
    pad.press(.space)
    #expect(pad.text == "你好世界北京欢迎你")

    // A character for the first key alone leaves the other keys.
    pad.type("jj")
    try pad.pick("就")
    #expect(pad.text == "你好世界北京欢迎你就")
    #expect(pad.composition?.count == 1)
    pad.press(.space)
    #expect(pad.composition == nil)

    // Space takes the first candidate; backspace takes back a key.
    pad.text = ""
    pad.type("bksy")
    pad.press(.backspace)
    #expect(pad.composition == "b'j's")
    #expect(pad.candidates.first == "北京市")
    pad.type("y")
    pad.press(.space)
    #expect(pad.text == "不可思议")
}

@Test func anInitialCanBeChosenFromTheAlternatives() throws {
    var pad = Pad()
    pad.type("nh")
    #expect(pad.alternatives == ["ni", "mi", "o", "n", "m"])
    try pad.pickAlternative("n")
    #expect(pad.composition == "n'g")
    #expect(pad.candidates.first == "那个")
    #expect(!pad.candidates.prefix(8).contains("你"))
    #expect(!pad.candidates.contains("美国"))
    // The list moves on to the next key.
    #expect(pad.alternatives == ["h", "g"])
    try pad.pickAlternative("h")
    #expect(pad.composition == "n'h")
    #expect(pad.candidates.first == "你好")
    #expect(!pad.candidates.contains("那个"))
    try pad.pick("你好")
    #expect(pad.text == "你好")
    #expect(pad.composition == nil)

    // zh with more keys after it.
    pad.type("zhg")
    #expect(pad.alternatives.contains("zh"))
    try pad.pickAlternative("zh")
    #expect(pad.composition?.hasPrefix("zh'") == true)
    #expect(pad.candidates.contains("中国"))
    #expect(!pad.candidates.contains("一个"))
    #expect(!pad.candidates.contains("之"))

    // Backspace into a chosen initial drops the choice.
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

// MARK: - Leading words and separators

@Test func aLeadingWordByInitialsIsOfferedWhileTheLastSyllableIsUnfinished() {
    // 5849 reads kui'y in full, which stays first, and is j t g z to someone
    // who picks 今天 and goes on with 工作.
    #expect(analyze("j t g z").reading == ["kui", "y"])
    #expect(analyze("j t g z").candidates.contains(PinyinMatch(text: "今天", codeCount: 2)))
    // Not once the input ends with a whole syllable: fangan is not f a ...
    #expect(!analyze("fangan").candidates.contains(PinyinMatch(text: "方案", codeCount: 2)))
}

@Test func whatASeparatorClosesIsWholeSyllablesOrOneInitial() {
    // fan'g: the fan is neither f'an (方案) nor f'a'n.
    #expect(!texts("fan'g").contains("方案"))
    #expect(!texts("fan'gan").contains("方案"))
    #expect(texts("fan'g").contains("反感"))
    // Initials between separators still are initials.
    #expect(texts("n'h").contains("你好"))
    #expect(texts("zh'g").contains("中国"))
    #expect(texts("fang'a").contains("方案"))
}
