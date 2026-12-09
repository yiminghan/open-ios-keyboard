import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

/// Types on the Chinese 9-key pad through a session, applying the edits to a
/// fake host the way the keyboard extension does. Uses the shipped dictionary.
private final class PadTypist {
    let session: KeyboardSession
    var host = FakeHost()
    private var time = 0.0

    init(languages: [any Language] = [SimplifiedChinese()]) {
        session = KeyboardSession(registry: InputModeRegistry(languages: languages))
        session.contextDidChange("")
    }

    var state: InputMethodState { session.state }
    var candidates: [String] { state.candidates.map(\.text) }
    var alternatives: [String] { state.alternatives.map(\.text) }

    func press(_ keys: KeyAction...) {
        for key in keys {
            time += 1
            host.apply(session.press(key, contextBefore: host.text, at: time))
        }
    }

    /// Presses the digit keys for some pinyin; "'" is the separator key.
    func type(_ pinyin: String) {
        for letter in pinyin {
            press(.character(letter == "'" ? "1" : nineKeyDigits(String(letter))))
        }
    }

    func pick(_ text: String) throws {
        let candidate = try #require(state.candidates.first { $0.text == text })
        time += 1
        host.apply(session.select(candidate, contextBefore: host.text, at: time))
    }

    func pickAlternative(_ text: String) throws {
        let alternative = try #require(state.alternatives.first { $0.text == text })
        time += 1
        host.apply(session.selectAlternative(alternative, contextBefore: host.text, at: time))
    }

    func key(_ action: KeyAction) -> Key? {
        state.layout.keys.first { $0.key.action == action }?.key
    }
}

// MARK: - Composing

@Test func digitsComposeAndShowTheirPinyin() throws {
    let typist = PadTypist()
    #expect(typist.state.composition == nil)
    #expect(typist.state.showsCandidateBar)

    typist.press(.character("6"), .character("4"))
    #expect(typist.state.composition == Composition(text: "ni", presentation: .inline))
    #expect(typist.host.markedText == "ni")
    #expect(typist.candidates.first == "你")

    typist.press(.character("4"), .character("2"), .character("6"))
    #expect(typist.host.markedText == "ni'hao")
    #expect(typist.host.text == "")
    #expect(typist.candidates.first == "你好")

    try typist.pick("你好")
    #expect(typist.host.text == "你好")
    #expect(typist.host.markedText == "")
    #expect(typist.state.composition == nil)
    #expect(typist.candidates.isEmpty)
}

@Test func pickingAShorterCandidateKeepsComposingTheRest() throws {
    let typist = PadTypist()
    typist.type("nihaoshijie")
    #expect(typist.host.markedText == "ni'hao'shi'jie")
    #expect(typist.candidates.first == "你好世界")

    try typist.pick("你好")
    #expect(typist.host.text == "你好")
    #expect(typist.host.markedText == "shi'jie")
    #expect(typist.candidates.first == "世界")

    try typist.pick("是")
    #expect(typist.host.text == "你好是")
    #expect(typist.host.markedText == "jie")

    typist.press(.space)
    #expect(typist.host.displayed == "你好是" + (typist.host.text.last.map(String.init) ?? ""))
    #expect(typist.host.markedText == "")
    #expect(typist.host.text.count == 4)
}

@Test func spaceCommitsTheFirstCandidateAndReturnThePinyin() {
    let typist = PadTypist()
    typist.type("nihao")
    typist.press(.space)
    #expect(typist.host.text == "你好")

    typist.type("nihao")
    typist.press(.return)
    #expect(typist.host.text == "你好nihao")
    #expect(typist.host.markedText == "")

    // With nothing composed they type themselves.
    typist.press(.space, .return)
    #expect(typist.host.text == "你好nihao \n")
}

@Test func backspaceTakesBackTheLastDigitBeforeTheHostsText() {
    let typist = PadTypist()
    typist.type("wo")
    typist.press(.space)
    typist.type("nihao")
    typist.press(.backspace)
    #expect(typist.host.markedText == "ni'ha")
    #expect(typist.candidates.first == "你好")
    typist.press(.backspace, .backspace)
    #expect(typist.host.markedText == "ni")
    #expect(typist.candidates.first == "你")
    typist.press(.backspace, .backspace)
    #expect(typist.host.markedText == "")
    #expect(typist.state.composition == nil)
    #expect(typist.candidates.isEmpty)
    #expect(typist.host.text == "我")

    typist.press(.backspace)
    #expect(typist.host.text == "")
}

@Test func theOneKeySeparatesSyllables() {
    let typist = PadTypist()
    typist.type("xian")
    #expect(typist.host.markedText == "xiao" || typist.host.markedText == "xian")
    typist.press(.custom(PinyinNineKeyInputMethod.clearKey))
    #expect(typist.state.composition == nil)
    #expect(typist.host.markedText == "")

    typist.type("xi'")
    #expect(typist.host.markedText == "xi'" || typist.host.markedText == "yi'")
    typist.type("an")
    #expect(typist.host.markedText == "xi'an")
    #expect(typist.candidates.first == "西安")

    // Backspace takes the separator back like a digit.
    typist.press(.backspace, .backspace)
    #expect(typist.host.markedText.hasSuffix("'"))
    typist.press(.backspace)
    #expect(!typist.host.markedText.contains("'"))
    #expect(typist.host.markedText.count == 2)
}

@Test func uUmlautIsShownButCommittedAsV() {
    let typist = PadTypist()
    typist.type("nvhai")
    #expect(typist.host.markedText == "nü'hai")
    #expect(typist.candidates.first == "女孩")
    typist.press(.return)
    #expect(typist.host.text == "nvhai")
}

@Test func compositionStopsGrowingAtItsLimit() {
    let typist = PadTypist()
    for _ in 0..<60 { typist.press(.character("6")) }
    let letters = typist.host.markedText.filter { $0 != "'" }
    #expect(letters.count == PinyinNineKeyInputMethod.maximumCodes)
}

// MARK: - Alternatives

@Test func alternativesAreTheReadingsOfTheNextSyllable() throws {
    let typist = PadTypist()
    #expect(typist.alternatives.isEmpty)
    typist.type("nihao")
    // The syllables the first digits can be, then the initials.
    #expect(typist.alternatives == ["ni", "mi", "o", "n", "m"])

    try typist.pickAlternative("mi")
    #expect(typist.host.markedText == "mi'gao")
    #expect(typist.candidates.first == "米高")
    #expect(!typist.candidates.contains("你好"))
    #expect(!typist.candidates.contains("你"))
    // The list moves on to the syllable after the chosen one.
    #expect(typist.alternatives.contains("hao"))
    #expect(typist.alternatives.contains("gao"))
    #expect(!typist.alternatives.contains("mi"))

    try typist.pickAlternative("hao")
    #expect(typist.host.markedText == "mi'hao")
    #expect(typist.alternatives.isEmpty)
    #expect(typist.candidates.contains("米"))
    #expect(typist.candidates.allSatisfy { !$0.hasPrefix("你") })

    // Committing the pinned syllable leaves the other pinned.
    try typist.pick("米")
    #expect(typist.host.text == "米")
    #expect(typist.host.markedText == "hao")
    #expect(typist.candidates.first == "好")
    #expect(!typist.candidates.contains("高"))
}

@Test func theStartOfASyllableCanBeChosenAndKeepsHoldingAsDigitsFollow() throws {
    let typist = PadTypist()
    typist.type("zh")
    #expect(typist.alternatives == ["yi", "xi", "zi", "zh", "y", "z", "w", "x"])
    #expect(typist.candidates.first == "一")

    try typist.pickAlternative("zh")
    #expect(typist.host.markedText == "zh")
    #expect(typist.candidates.first == "中")
    #expect(!typist.candidates.contains("一"))

    typist.type("e")
    #expect(typist.host.markedText == "zhe")
    #expect(typist.candidates.first == "这")
    #expect(!typist.candidates.contains("些"))  // xie is the same digits
    #expect(typist.alternatives.first == "zhe")
}

@Test func backspaceDropsAChoiceItCutsInto() throws {
    let typist = PadTypist()
    typist.type("nihao")
    try typist.pickAlternative("mi")
    typist.press(.backspace, .backspace, .backspace)
    #expect(typist.host.markedText == "mi")
    #expect(typist.candidates.first == "米")
    typist.press(.backspace)
    #expect(typist.host.markedText.count == 1)
    typist.press(.character("4"))
    #expect(typist.host.markedText == "ni")
    #expect(typist.candidates.first == "你")
}

@Test func umlautReadingsAreShownWithTheUmlaut() throws {
    let typist = PadTypist()
    typist.type("lv")
    #expect(typist.alternatives.contains("lü"))
    try typist.pickAlternative("lü")
    #expect(typist.host.markedText == "lü")
    #expect(typist.candidates.prefix(3).contains("绿"))
    #expect(!typist.candidates.contains("路"))  // lu is the same digits
}

// MARK: - Punctuation and pages

@Test func punctuationKeysTypeChinesePunctuation() throws {
    let typist = PadTypist()
    #expect(typist.key(.character("，")) != nil)
    #expect(typist.key(.character("。")) != nil)
    typist.press(.character("，"))
    #expect(typist.host.text == "，")

    // While composing, punctuation first commits the best candidates.
    typist.type("nihaoshijie")
    #expect(typist.key(.character("。")) == nil)
    typist.press(.page(.symbols))
    #expect(typist.host.text == "，你好世界")
    typist.press(.character("！"), .page(.letters))
    #expect(typist.host.text == "，你好世界！")
}

@Test func theOneKeyOffersPunctuationWhenNothingIsComposed() throws {
    let typist = PadTypist()
    typist.press(.character("1"))
    #expect(typist.state.composition == nil)
    #expect(typist.candidates.prefix(4) == ["，", "。", "？", "！"])
    try typist.pick("？")
    #expect(typist.host.text == "？")
    #expect(typist.candidates.isEmpty)

    // Any other key puts the list away.
    typist.press(.character("1"))
    #expect(!typist.candidates.isEmpty)
    typist.press(.backspace)
    #expect(typist.candidates.isEmpty)
    #expect(typist.host.text == "？")
}

@Test func numberAndSymbolPagesTypeDirectly() {
    let typist = PadTypist()
    typist.press(.page(.numbers))
    #expect(typist.key(.character("0")) != nil)
    typist.press(.character("2"), .character("0"), .character("."), .character("5"), .space)
    #expect(typist.host.text == "20.5 ")
    #expect(typist.state.composition == nil)

    typist.press(.page(.symbols), .character("《"), .character("》"), .backspace, .return)
    #expect(typist.host.text == "20.5 《\n")
    typist.press(.page(.letters))
    typist.type("wo")
    #expect(typist.host.markedText == "wo")
}

// MARK: - Layout

private let size = CGSize(width: 390, height: 216)

/// Whether the keys, and the room for the alternatives, cover the keyboard
/// exactly.
private func isTiled(_ layout: KeyboardLayout) -> Bool {
    var frames = layout.keys.map(\.touchFrame)
    if let alternatives = layout.alternativesFrame { frames.append(alternatives) }
    let bounds = CGRect(x: 0, y: 0, width: layout.columns, height: layout.rows)
    let area = frames.reduce(0) { $0 + $1.width * $1.height }
    let overlaps = frames.indices.contains { i in
        frames[(i + 1)...].contains { $0.insetBy(dx: 0.001, dy: 0.001).intersects(frames[i]) }
    }
    return abs(area - bounds.width * bounds.height) < 0.001
        && frames.allSatisfy { bounds.insetBy(dx: -0.001, dy: -0.001).contains($0) }
        && !overlaps
}

@Test func thePadHasNineKeysWithFunctionKeysAround() throws {
    let typist = PadTypist()
    let layout = typist.state.layout
    #expect(layout.rows == 4)
    #expect(isTiled(layout))

    let five = try #require(typist.key(.character("5")))
    #expect(five.label == .text("JKL"))
    #expect(five.secondaryLabel == "5")
    #expect(typist.key(.character("9"))?.label == .text("WXYZ"))
    #expect(typist.key(.character("1"))?.secondaryLabel == "1")
    for action in [KeyAction.backspace, .space, .return, .page(.numbers), .page(.symbols)] {
        #expect(typist.key(action) != nil)
    }
    #expect(typist.key(.space)?.label == .text("空格"))
    #expect(typist.key(.return)?.label == .text("换行"))
    #expect(typist.key(.nextInputMode) == nil)
    #expect(typist.key(.globe) == nil)

    // The digit keys are the same size, in three columns.
    let frames = KeyboardGeometry.frames(for: layout, in: size, keySpacing: .zero)
    let digits = frames.filter { $0.key.secondaryLabel != nil }
    #expect(digits.count == 9)
    #expect(Set(digits.map(\.touchFrame.width)).count == 1)
    #expect(Set(digits.map(\.touchFrame.height)).count == 1)
    #expect(Set(digits.map(\.touchFrame.minX)).count == 3)
}

@Test(arguments: [false, true], [false, true])
func thePadMakesRoomForTheSwitchAndGlobeKeys(hasSwitch: Bool, showsGlobe: Bool) {
    let typist = PadTypist(languages: hasSwitch ? [SimplifiedChinese(), English()] : [SimplifiedChinese()])
    typist.session.traits.showsGlobeKey = showsGlobe
    for page in [KeyboardPage.numbers, .symbols, .letters] {
        typist.press(.page(page))
        #expect(isTiled(typist.state.layout))
    }
    #expect((typist.key(.nextInputMode) != nil) == hasSwitch)
    #expect((typist.key(.globe) != nil) == showsGlobe)
    if hasSwitch {
        #expect(typist.key(.nextInputMode)?.label == .text("EN"))
    }
    typist.type("ni")
    #expect(isTiled(typist.state.layout))
}

@Test func composingSwapsThePunctuationColumnForTheAlternatives() throws {
    let typist = PadTypist()
    let idle = typist.state.layout
    #expect(idle.alternativesFrame == nil)
    #expect(KeyboardGeometry.alternativesFrame(for: idle, in: size, keySpacing: .zero) == nil)

    typist.type("ni")
    let composing = typist.state.layout
    let column = try #require(composing.alternativesFrame)
    #expect(column.minX == 0 && column.minY == 0 && column.height == 3)
    #expect(isTiled(composing))
    #expect(!composing.hasSameStructure(as: idle))
    #expect(typist.key(.character("，")) == nil)
    #expect(typist.key(.custom(PinyinNineKeyInputMethod.clearKey)) != nil)
    #expect(typist.key(.return)?.label == .text("确认"))
    #expect(typist.key(.character("1"))?.label == .text("分词"))
    let frame = try #require(KeyboardGeometry.alternativesFrame(
        for: composing, in: size, keySpacing: CGSize(width: 6, height: 10)
    ))
    #expect(frame == CGRect(x: 3, y: 5, width: 52.5, height: 152))

    // The digit keys do not move, so typing on is not disturbed.
    let digit = { (layout: KeyboardLayout) in layout.keys.first { $0.key.action == .character("5") }?.frame }
    #expect(digit(idle) == digit(composing))
    typist.type("hao")
    #expect(typist.state.layout.hasSameStructure(as: composing))
}

@Test func theReturnKeyNamesTheHostsAction() {
    let typist = PadTypist()
    typist.session.traits.returnKeyType = .search
    #expect(typist.key(.return)?.label == .text("搜索"))
    #expect(typist.key(.return)?.style == .prominent)
    typist.session.traits.returnKeyType = .send
    #expect(typist.key(.return)?.label == .text("发送"))
}

// MARK: - The host changing under the composition

@Test func theHostsReportsOfTheKeyboardsOwnEditsKeepTheComposition() throws {
    let typist = PadTypist()
    typist.type("nihaoshijie")
    // Hosts differ in whether the text before the cursor includes marked text.
    #expect(typist.session.contextDidChange("") == [])
    #expect(typist.session.contextDidChange("ni'hao'shi'jie") == [])
    #expect(typist.host.markedText == "ni'hao'shi'jie")

    try typist.pick("你好")
    #expect(typist.session.contextDidChange("你好") == [])
    #expect(typist.session.contextDidChange("你好shi'jie") == [])
    // A report that is one edit behind is still the keyboard's own.
    #expect(typist.session.contextDidChange("ni'hao'shi'jie") == [])
    #expect(typist.state.composition?.text == "shi'jie")
    typist.press(.space)
    #expect(typist.host.text == "你好世界")
}

@Test func movingTheCursorDropsTheComposition() throws {
    let typist = PadTypist()
    typist.press(.character("，"))
    typist.type("nihao")
    #expect(typist.state.composition != nil)

    // The user taps elsewhere: the host commits the marked text as it is and
    // reports different text before the cursor. Nothing is left to commit
    // later, and the host's text is not touched.
    typist.host.text = "，ni'hao"
    typist.host.markedText = ""
    #expect(typist.session.contextDidChange("") == [])
    #expect(typist.state.composition == nil)
    #expect(typist.candidates.isEmpty)
    #expect(typist.alternatives.isEmpty)
    #expect(typist.state.layout.alternativesFrame == nil)

    // Typing starts a new composition at the new place.
    typist.host.text = ""
    typist.type("wo")
    #expect(typist.host.markedText == "wo")
    typist.press(.space)
    #expect(typist.host.text == "我")
}

@Test func switchingAwayCommitsThePinyin() {
    let typist = PadTypist(languages: [SimplifiedChinese(), English()])
    typist.type("nihao")
    typist.press(.nextInputMode)
    #expect(typist.session.activeMode.id == InputModeID(language: "en", keyboardType: "qwerty"))
    #expect(typist.host.text == "nihao")
    #expect(typist.host.markedText == "")

    typist.press(.nextInputMode)
    typist.type("wo")
    typist.host.apply(typist.session.endComposition(contextBefore: typist.host.text))
    #expect(typist.host.text == "nihaowo")
    #expect(typist.state.composition == nil)
}

// MARK: - Without the dictionary

@Test func theShippedDictionaryLoads() {
    #expect(PinyinDictionary.bundledURL != nil)
    #expect(PinyinNineKeyInputMethod().hasDictionary)
}

@Test func withoutADictionaryTheDigitsAreStillTyped() {
    var method = PinyinNineKeyInputMethod(dictionary: nil)
    #expect(!method.hasDictionary)
    let context = InputContext(textBefore: "", time: 0)
    #expect(method.handle(.key(.character("6")), context: context) == [])
    #expect(method.handle(.key(.character("4")), context: context) == [])
    #expect(method.state.composition?.text == "64")
    #expect(method.state.candidates.isEmpty)
    #expect(method.handle(.key(.space), context: context) == [.insert("64")])
    #expect(method.state.composition == nil)
}
