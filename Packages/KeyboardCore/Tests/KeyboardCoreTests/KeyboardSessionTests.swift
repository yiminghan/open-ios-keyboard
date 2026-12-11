import Foundation
import Testing
@testable import KeyboardCore

private final class Typist {
    let session: KeyboardSession
    var host = FakeHost()
    private var time = 0.0

    init(_ session: KeyboardSession) {
        self.session = session
        session.contextDidChange("")
    }

    convenience init(_ languages: any Language...) {
        self.init(KeyboardSession(registry: InputModeRegistry(languages: languages)))
    }

    func press(_ keys: KeyAction...) {
        for key in keys {
            time += 1
            host.apply(session.press(key, contextBefore: host.text, at: time))
        }
    }

    func type(_ string: String) {
        for character in string {
            press(character == " " ? .space : .character(String(character)))
        }
    }

    func pick(_ text: String) throws {
        let candidate = try #require(session.state.candidates.first { $0.text == text })
        time += 1
        host.apply(session.select(candidate, contextBefore: host.text, at: time))
    }

    var candidates: [String] { session.state.candidates.map(\.text) }
}

private let english = InputModeID(language: "en", keyboardType: "qwerty")
private let fakePinyin = InputModeID(language: "zh-Hans", keyboardType: "fake-pinyin")

@Test func standardRegistryHasEnglishThenChinese() {
    let pinyin = InputModeID(language: "zh-Hans", keyboardType: "pinyin-9key")
    #expect(InputModeRegistry.standard.modes.map(\.id) == [english, pinyin])
    #expect(InputModeRegistry.standard.mode(english)?.name == "English – QWERTY")
    #expect(InputModeRegistry.standard.mode(pinyin)?.name == "简体中文 – 拼音九宫格")
    #expect(InputModeRegistry.standard.mode(pinyin)?.shortLabel == "中")
}

private struct TwoChineseTypes: Language {
    let id = "zh-Hans"
    let name = "简体中文"
    let shortLabel = "中"
    var keyboardTypes: [KeyboardType] {
        [
            KeyboardType(id: "pinyin-9key", name: "拼音九宫格", shortLabel: "九") { FakeComposingInputMethod() },
            KeyboardType(id: "pinyin-qwerty", name: "拼音全键盘") { FakeComposingInputMethod() },
        ]
    }
}

@Test func registeringALanguageAddsItsKeyboardTypes() {
    var registry = InputModeRegistry.standard
    registry.register(TwoChineseTypes())
    #expect(registry.modes.map(\.id.description) == ["en/qwerty", "zh-Hans/pinyin-9key", "zh-Hans/pinyin-qwerty"])
    #expect(registry.modes.map(\.shortLabel) == ["EN", "九", "中"])
}

@Test func reRegisteringALanguageReplacesItsKeyboardTypes() {
    var registry = InputModeRegistry.standard
    registry.register(TwoChineseTypes())
    registry.register(FakeChinese())
    #expect(registry.modes.map(\.id) == [english, fakePinyin])
}

@Test func inputModeIDRoundTripsThroughItsDescription() {
    #expect(InputModeID("zh-Hans/pinyin-9key") == InputModeID(language: "zh-Hans", keyboardType: "pinyin-9key"))
    #expect(InputModeID(english.description) == english)
    #expect(InputModeID("en") == nil)
    #expect(InputModeID("/qwerty") == nil)
}

@Test func englishTypesThroughTheSession() {
    let typist = Typist(KeyboardSession())
    typist.type("hi. there")
    typist.press(.page(.numbers), .character("1"), .backspace, .return)
    #expect(typist.host.text == "Hi. There\n")
    #expect(typist.host.markedText == "")
    #expect(!typist.session.state.showsCandidateBar)
}

@Test func aSingleModeHasNoSwitchKey() {
    let typist = Typist(English())
    #expect(!typist.session.state.layout.keys.contains { $0.key.action == .nextInputMode })
    typist.press(.nextInputMode)
    #expect(typist.session.activeMode.id == english)
}

@Test func switchKeyCyclesModesAndShowsNextModeLabel() throws {
    let typist = Typist(English(), FakeChinese())
    #expect(typist.session.enabledModes.map(\.id) == [english, fakePinyin])
    #expect(typist.session.activeMode.id == english)

    var switchKey = try #require(typist.session.state.layout.keys.first { $0.key.action == .nextInputMode })
    #expect(switchKey.key.label == .text("中"))

    typist.press(.nextInputMode)
    #expect(typist.session.activeMode.id == fakePinyin)
    switchKey = try #require(typist.session.state.layout.keys.first { $0.key.action == .nextInputMode })
    #expect(switchKey.key.label == .text("EN"))
    #expect(typist.session.state.reservesCandidateBar)

    typist.press(.nextInputMode)
    #expect(typist.session.activeMode.id == english)
}

@Test func eachModeTypesItsOwnWay() throws {
    let typist = Typist(English(), FakeChinese())
    typist.type("hi ")
    typist.press(.nextInputMode)
    typist.type("nihao")
    typist.press(.space, .nextInputMode)
    typist.type("ni")
    #expect(typist.host.text == "Hi 你好ni")
}

@Test func switchingAwayCommitsCompositionIntoNewModeContext() {
    let typist = Typist(FakeChinese(), English())
    typist.type("ni")
    typist.press(.nextInputMode)
    #expect(typist.host.text == "ni")
    #expect(typist.host.markedText == "")
    #expect(typist.session.state.composition == nil)
    typist.type("a")
    #expect(typist.host.text == "nia")
}

@Test func switchingMakesAFreshInputMethodAndReleasesTheOldOne() {
    final class Counter: @unchecked Sendable {
        var alive = 0
        var made = 0
    }
    final class Resource {
        let counter: Counter
        init(_ counter: Counter) {
            self.counter = counter
            counter.alive += 1
            counter.made += 1
        }
        deinit { counter.alive -= 1 }
    }
    struct Heavy: InputMethod {
        let resource: Resource
        var traits = HostTraits()
        var state: InputMethodState { InputMethodState(layout: KeyboardLayout(rows: [])) }
        mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] { [] }
    }
    struct HeavyLanguage: Language {
        let counter: Counter
        let id = "heavy"
        let name = "Heavy"
        let shortLabel = "H"
        var keyboardTypes: [KeyboardType] {
            [KeyboardType(id: "only", name: "Only") { [counter] in Heavy(resource: Resource(counter)) }]
        }
    }

    let counter = Counter()
    let typist = Typist(English(), HeavyLanguage(counter: counter))
    #expect(counter.made == 0)
    typist.press(.nextInputMode)
    #expect(counter.alive == 1)
    typist.press(.nextInputMode)
    #expect(counter.alive == 0)
    typist.press(.nextInputMode)
    #expect(counter.alive == 1)
    #expect(counter.made == 2)
}

@Test func activeModeIsRememberedAcrossSessions() throws {
    let suite = "KeyboardSessionTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let registry = InputModeRegistry(languages: [English(), FakeChinese()])

    let first = KeyboardSession(registry: registry, preferences: UserDefaultsInputModePreferences(defaults: defaults))
    #expect(first.activeMode.id == english)
    _ = first.switchToNextMode(contextBefore: "")

    let second = KeyboardSession(registry: registry, preferences: UserDefaultsInputModePreferences(defaults: defaults))
    #expect(second.activeMode.id == fakePinyin)
}

@Test func fallsBackToFirstEnabledModeWhenSavedActiveModeIsDisabled() {
    let registry = InputModeRegistry(languages: [English(), FakeChinese()])
    let preferences = InMemoryInputModePreferences(
        enabledModeIDs: [fakePinyin, InputModeID(language: "xx", keyboardType: "gone")],
        activeModeID: english
    )
    let session = KeyboardSession(registry: registry, preferences: preferences)
    #expect(session.enabledModes.map(\.id) == [fakePinyin])
    #expect(session.activeMode.id == fakePinyin)
    #expect(!session.state.layout.keys.contains { $0.key.action == .nextInputMode })
    #expect(session.activate(english, contextBefore: "") == [])
    #expect(session.activeMode.id == fakePinyin)
}

@Test func updatingEnabledModesUpdatesActiveModeAndSwitchKey() {
    let registry = InputModeRegistry(languages: [English(), FakeChinese()])
    let preferences = InMemoryInputModePreferences(
        enabledModeIDs: [fakePinyin],
        activeModeID: fakePinyin
    )
    let session = KeyboardSession(registry: registry, preferences: preferences)
    #expect(session.setEnabledModes([english], contextBefore: "") == [])
    #expect(session.activeMode.id == english)

    _ = session.setEnabledModes([english, fakePinyin], contextBefore: "")
    #expect(session.activeMode.id == english)
    #expect(session.state.layout.keys.contains { $0.key.action == .nextInputMode })
    _ = session.activate(fakePinyin, contextBefore: "")
    #expect(session.activeMode.id == fakePinyin)
}

@Test func keysComposeInsteadOfTyping() {
    let typist = Typist(FakeChinese())
    #expect(typist.session.state.showsCandidateBar)
    #expect(typist.candidates == [])

    typist.type("ni")
    #expect(typist.host.text == "")
    #expect(typist.host.markedText == "ni")
    #expect(typist.session.state.composition == Composition(text: "ni", presentation: .inline))
    #expect(typist.candidates == ["你", "尼"])
    #expect(typist.session.state.alternatives.map(\.text) == ["ni"])

    typist.type("hao")
    #expect(typist.host.markedText == "nihao")
    #expect(typist.candidates == ["你好", "你", "尼"])
}

@Test func eachKeySendsOnlyTheMarkedTextChange() {
    let session = KeyboardSession(registry: InputModeRegistry(languages: [FakeChinese()]))
    #expect(session.press(.character("n"), contextBefore: "", at: 1) == [.setMarkedText("n")])
    #expect(session.press(.character("i"), contextBefore: "", at: 2) == [.setMarkedText("ni")])
    #expect(session.press(.shift, contextBefore: "", at: 3) == [])
    #expect(session.contextDidChange("") == [])
}

@Test func spaceCommitsTheFirstCandidate() {
    let typist = Typist(FakeChinese())
    typist.type("nihao")
    typist.press(.space)
    #expect(typist.host.text == "你好")
    #expect(typist.host.markedText == "")
    #expect(typist.session.state.composition == nil)
    #expect(typist.candidates == [])
}

@Test func pickingACandidateCommitsItAndKeepsComposingTheRest() throws {
    let typist = Typist(FakeChinese())
    typist.type("nihao")
    try typist.pick("尼")
    #expect(typist.host.text == "尼")
    #expect(typist.host.markedText == "hao")
    #expect(typist.candidates == ["好", "号"])

    try typist.pick("号")
    #expect(typist.host.text == "尼号")
    #expect(typist.host.markedText == "")
    #expect(typist.candidates == [])
}

@Test func partialCommitReplacesTheMarkedTextThenMarksTheRest() throws {
    let session = KeyboardSession(registry: InputModeRegistry(languages: [FakeChinese()]))
    for (index, character) in "nihao".enumerated() {
        _ = session.press(.character(String(character)), contextBefore: "", at: Double(index))
    }
    let candidate = try #require(session.state.candidates.first { $0.text == "你" })
    #expect(session.select(candidate, contextBefore: "", at: 9) == [.insert("你"), .setMarkedText("hao")])
}

@Test func backspaceEditsTheCompositionBeforeTheText() {
    let typist = Typist(FakeChinese())
    typist.type("ni")
    typist.press(.space)
    typist.type("ha")
    typist.press(.backspace)
    #expect(typist.host.displayed == "你h")
    typist.press(.backspace)
    #expect(typist.host.displayed == "你")
    #expect(typist.host.markedText == "")
    #expect(typist.session.state.composition == nil)
    typist.press(.backspace)
    #expect(typist.host.text == "")
}

@Test func returnCommitsTheRawComposition() {
    let typist = Typist(FakeChinese())
    typist.type("nih")
    typist.press(.return)
    #expect(typist.host.text == "nih")
    #expect(typist.host.markedText == "")
    typist.press(.return)
    #expect(typist.host.text == "nih\n")
}

@Test func pickingAnAlternativeGoesBackToTheInputMethod() throws {
    let typist = Typist(FakeChinese())
    typist.type("nihao")
    let alternative = try #require(typist.session.state.alternatives.first)
    typist.host.apply(typist.session.selectAlternative(alternative, contextBefore: "", at: 99))
    #expect(typist.host.markedText == "ni")
    #expect(typist.candidates == ["你", "尼"])
}

@Test func endingTheCompositionCommitsIt() {
    let typist = Typist(FakeChinese())
    typist.type("ni")
    typist.host.apply(typist.session.endComposition(contextBefore: ""))
    #expect(typist.host.text == "ni")
    #expect(typist.host.markedText == "")
}

@Test func compositionShownInTheBarLeavesTheHostAlone() {
    struct BarChinese: Language {
        let id = "zh-Hans"
        let name = "简体中文"
        let shortLabel = "中"
        var keyboardTypes: [KeyboardType] {
            [KeyboardType(id: "bar", name: "Bar") { FakeComposingInputMethod(presentation: .bar) }]
        }
    }
    let session = KeyboardSession(registry: InputModeRegistry(languages: [BarChinese()]))
    #expect(session.press(.character("n"), contextBefore: "", at: 1) == [])
    #expect(session.state.composition == Composition(text: "n", presentation: .bar))
    #expect(session.press(.character("i"), contextBefore: "", at: 2) == [])
    #expect(session.press(.space, contextBefore: "", at: 3) == [.insert("你")])
}

@Test func markedTextIsClearedBeforeDeleteReachesCommittedText() {
    struct Deleting: InputMethod {
        var traits = HostTraits()
        var composing = true
        var state: InputMethodState {
            InputMethodState(layout: KeyboardLayout(rows: []), composition: composing ? Composition(text: "x") : nil)
        }
        mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] {
            guard event == .key(.backspace) else { return [] }
            composing = false
            return [.deleteBackward]
        }
    }
    struct Odd: Language {
        let id = "odd"
        let name = "Odd"
        let shortLabel = "O"
        var keyboardTypes: [KeyboardType] { [KeyboardType(id: "only", name: "Only") { Deleting() }] }
    }
    let session = KeyboardSession(registry: InputModeRegistry(languages: [Odd()]))
    #expect(session.contextDidChange("a") == [.setMarkedText("x")])
    #expect(session.press(.backspace, contextBefore: "a", at: 1) == [.setMarkedText(""), .deleteBackward])
}

@Test func wordListAppliesOnlyToItsLanguageAndPersistsAcrossSwitches() {
    let session = KeyboardSession(
        registry: InputModeRegistry(languages: [English(), FakeChinese()]),
        traits: HostTraits(autocapitalization: .none)
    )
    let typist = Typist(session)
    session.setAutocomplete(Autocomplete(words: ["hello", "help"]), forLanguage: "en")
    typist.type("hel")
    #expect(session.state.wordSuggestions?.words.contains("hello") == true)
    typist.host.apply(session.selectSuggestion("hello", contextBefore: typist.host.text, at: 100))
    #expect(typist.host.text == "hello ")

    typist.host.apply(session.activate(fakePinyin, contextBefore: typist.host.text))
    #expect(session.state.wordSuggestions == nil)

    typist.host.apply(session.activate(english, contextBefore: typist.host.text))
    typist.type("hel")
    #expect(session.state.wordSuggestions?.words.contains("hello") == true)
    session.setAutocomplete(nil, forLanguage: "en")
    #expect(session.state.wordSuggestions == nil)
}

@Test func undoingCorrectionSavesWordAcrossModeSwitchesAndNotifiesObserver() {
    let session = KeyboardSession(
        registry: InputModeRegistry(languages: [English(), FakeChinese()]),
        traits: HostTraits(autocapitalization: .none)
    )
    var savedUpdates: [(String, [String])] = []
    session.onUserWordsDidChange = { languageID, words in
        savedUpdates.append((languageID, words))
    }
    session.setAutocomplete(Autocomplete.english, forLanguage: "en")
    let typist = Typist(session)

    typist.type("fyold ")
    #expect(typist.host.text == "fold ")
    typist.press(.backspace)
    #expect(typist.host.text == "fyold")
    #expect(savedUpdates.count == 1)
    #expect(savedUpdates[0].0 == "en")
    #expect(savedUpdates[0].1 == ["fyold"])

    // Editing the restored word rolls back the save and notifies the observer.
    typist.press(.backspace)
    #expect(typist.host.text == "fyol")
    #expect(savedUpdates.count == 2)
    #expect(savedUpdates[1].1 == [])

    // Revert and finish with space: word stays saved across mode switches.
    typist.type("d ")
    #expect(typist.host.text == "fold ")
    typist.press(.backspace)
    #expect(typist.host.text == "fyold")
    typist.press(.space)
    #expect(typist.host.text == "fyold ")
    #expect(savedUpdates.last?.1 == ["fyold"])

    typist.host.apply(session.activate(fakePinyin, contextBefore: typist.host.text))
    typist.host.apply(session.activate(english, contextBefore: typist.host.text))
    typist.type("fyold ")
    #expect(typist.host.text == "fyold fyold ")
}
