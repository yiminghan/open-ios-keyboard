import Testing
@testable import KeyboardCore

private struct Typist {
    private static let nonDoubleTapInterval = 1.0
    private static let quickTapInterval = 0.1

    var engine = LatinInputMethod(layout: .englishQWERTY)
    var text = ""
    var time = 0.0
    var offeredCorrections: [String: String] = [:]

    init(autocapitalization: Autocapitalization = .sentences) {
        engine.traits.autocapitalization = autocapitalization
        engine.contextDidChange("")
    }

    mutating func press(_ keys: KeyAction...) {
        for key in keys {
            time += Self.nonDoubleTapInterval
            apply(key)
        }
    }

    mutating func pressQuickly(_ key: KeyAction) {
        time += Self.quickTapInterval
        apply(key)
    }

    mutating func type(_ string: String) {
        for character in string {
            press(character == " " ? .space : .character(String(character)))
        }
    }

    mutating func accept(_ suggestion: String) {
        time += Self.nonDoubleTapInterval
        apply(engine.accept(suggestion: suggestion, contextBefore: text))
    }

    mutating func keepTypedWord() {
        time += Self.nonDoubleTapInterval
        apply(engine.keepTypedWord(contextBefore: text))
    }

    private mutating func apply(_ key: KeyAction) {
        let autocorrection = offeredCorrections[String(Autocomplete.partialWord(in: text))]
        apply(engine.press(key, contextBefore: text, at: time, autocorrection: autocorrection))
    }

    private mutating func apply(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .insert(let inserted): text += inserted
            case .deleteBackward: if !text.isEmpty { text.removeLast() }
            case .setMarkedText: Issue.record("A typing input method has no marked text")
            }
        }
    }
}

@Test func autoCapitalizesSentencesByDefault() {
    let autocapitalization = KeyboardSettings().autocapitalization(forField: .sentences)
    #expect(autocapitalization == .sentences)
    var engine = LatinInputMethod(layout: .englishQWERTY)
    engine.traits.autocapitalization = autocapitalization
    engine.contextDidChange("")
    #expect(engine.shift == .on)

    var typist = Typist(autocapitalization: autocapitalization)
    typist.type("hi. there")
    typist.press(.return)
    typist.type("again")
    #expect(typist.text == "Hi. There\nAgain")
    #expect(typist.engine.shift == .off)
}

@Test func manualShiftStillCapitalizesWhenAutoCapitalizationIsOff() {
    let autocapitalization = KeyboardSettings(autoCapitalize: false).autocapitalization(forField: .sentences)
    var typist = Typist(autocapitalization: autocapitalization)
    typist.type("hi. there")
    typist.press(.return)
    typist.type("again")
    typist.press(.space, .shift)
    #expect(typist.engine.shift == .on)
    typist.type("ok")
    #expect(typist.text == "hi. there\nagain Ok")
    #expect(typist.engine.shift == .off)
}

@Test func capitalizesFirstLetterOnly() {
    var typist = Typist()
    #expect(typist.engine.shift == .on)
    typist.type("hello")
    #expect(typist.text == "Hello")
    #expect(typist.engine.shift == .off)
}

@Test func capitalizesAfterSentenceEnd() {
    var typist = Typist()
    typist.type("hi. there")
    #expect(typist.text == "Hi. There")
}

@Test func capitalizesAfterNewline() {
    var typist = Typist()
    typist.type("hi")
    typist.press(.return)
    typist.type("there")
    #expect(typist.text == "Hi\nThere")
}

@Test func shiftTurnsOffAutomaticCapital() {
    var typist = Typist()
    typist.press(.shift)
    typist.type("hi")
    #expect(typist.text == "hi")
}

@Test func doubleTapShiftLocksCaps() {
    var typist = Typist()
    typist.type("a ")
    typist.press(.shift)
    typist.pressQuickly(.shift)
    #expect(typist.engine.shift == .locked)
    typist.type("bc")
    #expect(typist.text == "A BC")
    typist.press(.shift)
    #expect(typist.engine.shift == .off)
}

@Test func doubleSpaceInsertsPeriod() {
    var typist = Typist()
    typist.type("hi")
    typist.press(.space)
    typist.pressQuickly(.space)
    #expect(typist.text == "Hi. ")
    typist.pressQuickly(.space)
    #expect(typist.text == "Hi.  ")
}

@Test func slowSecondSpaceStaysASpace() {
    var typist = Typist()
    typist.type("hi")
    typist.press(.space, .space)
    #expect(typist.text == "Hi  ")
}

@Test func spaceReturnsToLetters() {
    var typist = Typist()
    typist.type("a")
    typist.press(.page(.numbers), .character("1"))
    #expect(typist.engine.page == .numbers)
    typist.press(.space)
    #expect(typist.engine.page == .letters)
    #expect(typist.text == "A1 ")
}

@Test func apostropheReturnsToLetters() {
    var typist = Typist()
    typist.type("don")
    typist.press(.page(.numbers), .character("'"))
    #expect(typist.engine.page == .letters)
    typist.type("t")
    #expect(typist.text == "Don't")
}

@Test func ownEditsReportedBackKeepManualShift() {
    var typist = Typist()
    typist.type("hi. ")
    typist.press(.shift)
    #expect(typist.engine.shift == .off)
    typist.engine.contextDidChange(typist.text)
    #expect(typist.engine.shift == .off)
}

@Test func movingCursorRecomputesShift() {
    var typist = Typist()
    typist.type("hi")
    typist.engine.contextDidChange("")
    #expect(typist.engine.shift == .on)
}

@Test func changingCapitalizationModeRecomputesShift() {
    var engine = LatinInputMethod(layout: .englishQWERTY)
    engine.traits.autocapitalization = .none
    engine.contextDidChange("")
    #expect(engine.shift == .off)
    engine.traits.autocapitalization = .sentences
    engine.contextDidChange("")
    #expect(engine.shift == .on)
}

@Test func acceptingSuggestionCompletesWord() {
    var typist = Typist()
    typist.type("say hel")
    #expect(typist.engine.accept(suggestion: "hello", contextBefore: typist.text) == [.insert("lo ")])
    typist.accept("hello")
    #expect(typist.text == "Say hello ")
}

@Test func acceptingSuggestionReplacesDifferentCapitals() {
    var typist = Typist()
    typist.type("so i")
    typist.accept("I'm")
    #expect(typist.text == "So I'm ")
}

@Test func punctuationJoinsAcceptedSuggestion() {
    var typist = Typist()
    typist.type("hel")
    typist.accept("Hello")
    typist.press(.page(.numbers), .character("."))
    #expect(typist.text == "Hello.")
    typist.press(.space)
    #expect(typist.engine.shift == .on)
}

@Test func punctuationKeepsTypedSpace() {
    var typist = Typist()
    typist.type("hello ")
    typist.press(.page(.numbers), .character("."))
    #expect(typist.text == "Hello .")
}

@Test func letterAfterAcceptedSuggestionKeepsSpace() {
    var typist = Typist()
    typist.type("hel")
    typist.accept("Hello")
    typist.type("you")
    typist.press(.page(.numbers), .character("?"))
    #expect(typist.text == "Hello you?")
}

@Test(arguments: [
    ("", true),
    ("Hi", false),
    ("Hi ", false),
    ("Hi. ", true),
    ("Hi.", false),
    ("She said \"hi.\" ", true),
    ("Hi\n", true),
    ("   ", true),
])
func sentenceCapitalization(context: String, expected: Bool) {
    #expect(LatinInputMethod.shouldCapitalize(after: context, mode: .sentences) == expected)
}

private func key(_ action: KeyAction, in method: LatinInputMethod) throws -> Key {
    try #require(method.state.layout.keys.first { $0.key.action == action }).key
}

@Test func keysFollowShift() throws {
    var typist = Typist()
    #expect(try key(.character("q"), in: typist.engine).label == .text("Q"))
    #expect(try key(.shift, in: typist.engine).label == .symbol("shift.fill"))
    typist.type("a")
    #expect(try key(.character("q"), in: typist.engine).label == .text("q"))
    #expect(try key(.shift, in: typist.engine).label == .symbol("shift"))
    typist.press(.shift)
    typist.pressQuickly(.shift)
    #expect(try key(.shift, in: typist.engine).label == .symbol("capslock.fill"))
}

@Test func shiftRestylesKeysWithoutMovingThem() {
    var typist = Typist()
    let shifted = typist.engine.state.layout
    typist.press(.shift)
    #expect(typist.engine.state.layout != shifted)
    #expect(typist.engine.state.layout.hasSameStructure(as: shifted))
    typist.press(.page(.numbers))
    #expect(!typist.engine.state.layout.hasSameStructure(as: shifted))
}

@Test func returnKeyTakesItsLabelFromTheHost() throws {
    var method = LatinInputMethod(layout: .englishQWERTY)
    #expect(try key(.return, in: method) == Key(action: .return, label: .symbol("return.left"), accessibilityLabel: "return", style: .modifier))
    method.traits.returnKeyType = .search
    #expect(try key(.return, in: method) == Key(action: .return, label: .symbol("magnifyingglass"), accessibilityLabel: "search", style: .prominent))
    method.traits.returnKeyType = .go
    #expect(try key(.return, in: method) == Key(action: .return, label: .symbol("arrow.right"), accessibilityLabel: "go", style: .prominent))
    method.traits.returnKeyType = .join
    #expect(try key(.return, in: method) == Key(action: .return, label: .text("join"), accessibilityLabel: "join", style: .prominent))
}

@Test func typingKeyboardShowsNoCandidateBar() {
    var typist = Typist()
    typist.type("hello")
    #expect(!typist.engine.state.showsCandidateBar)
    #expect(typist.engine.state.composition == nil)
}

private func correctingTypist() -> Typist {
    var typist = Typist()
    typist.offeredCorrections = ["thays": "that's", "Thays": "That's", "teh": "the", "helo": "hello", "i": "I"]
    return typist
}

@Test func spaceCorrectsFinishedWord() {
    var typist = correctingTypist()
    typist.type("so thays")
    #expect(typist.text == "So thays")
    typist.press(.space)
    #expect(typist.text == "So that's ")
    typist.type("teh helo i ")
    #expect(typist.text == "So that's the hello I ")
}

@Test func correctionRetypesOnlyWhatDiffers() {
    var engine = LatinInputMethod(layout: .englishQWERTY)
    #expect(engine.press(.space, contextBefore: "so thays", at: 1, autocorrection: "that's")
        == [.deleteBackward, .deleteBackward, .insert("t's ")])
    #expect(engine.press(.space, contextBefore: "helo", at: 2, autocorrection: "hello")
        == [.deleteBackward, .insert("lo ")])
    // Return sends "\n" in its own insert so UIKit submits single-line fields.
    #expect(engine.press(.return, contextBefore: "i", at: 3, autocorrection: "I")
        == [.deleteBackward, .insert("I"), .insert("\n")])
    #expect(engine.press(.return, contextBefore: "teh", at: 4, autocorrection: "the")
        == [.deleteBackward, .deleteBackward, .insert("he"), .insert("\n")])
}

@Test func returnCorrectsFinishedWord() {
    var typist = correctingTypist()
    typist.type("thays")
    typist.press(.return)
    #expect(typist.text == "That's\n")
    #expect(typist.engine.shift == .on)
}

@Test(arguments: [".", ",", "?", "!", ":", ";", ")", "]", "}", "\""])
func punctuationCorrectsFinishedWord(punctuation: String) {
    var typist = correctingTypist()
    typist.type("so thays")
    typist.press(.page(.numbers), .character(punctuation))
    #expect(typist.text == "So that's" + punctuation)
}

@Test func openingQuoteAfterAcceptedSuggestionKeepsSpace() {
    var typist = Typist()
    typist.type("hel")
    typist.accept("Hello")
    typist.press(.page(.numbers), .character("\""))
    #expect(typist.text == "Hello \"")
}

@Test func nonWordEndingKeysDoNotCorrect() {
    var typist = correctingTypist()
    typist.type("so teh")
    typist.press(.shift, .shift, .page(.numbers), .character("'"))
    #expect(typist.text == "So teh'")
    typist.press(.backspace, .page(.numbers), .character("-"))
    #expect(typist.text == "So teh-")
    typist.press(.backspace)
    typist.type("m")
    #expect(typist.text == "So tehm")
}

@Test func correctsOnlyTheWordBeforeTheCursor() {
    var engine = LatinInputMethod(layout: .englishQWERTY)
    #expect(engine.press(.space, contextBefore: "thays ", at: 1, autocorrection: "that's") == [.insert(" ")])
    #expect(engine.press(.return, contextBefore: "", at: 2, autocorrection: "that's") == [.insert("\n")])
    #expect(engine.press(.space, contextBefore: "the", at: 3, autocorrection: "the") == [.insert(" ")])
    #expect(engine.press(.space, contextBefore: "thays", at: 4) == [.insert(" ")])
}

@Test func backspaceUndoesCorrectionAndSuppressesReCorrectionForThatWord() {
    var typist = correctingTypist()
    typist.type("so thays ")
    #expect(typist.text == "So that's ")
    var engine = typist.engine
    #expect(engine.press(.backspace, contextBefore: typist.text, at: 100)
        == [.deleteBackward, .deleteBackward, .deleteBackward, .deleteBackward, .insert("ys")])

    typist.press(.backspace)
    #expect(typist.text == "So thays")
    #expect(typist.engine.isAutocorrectionSuppressed(for: typist.text))
    typist.press(.space)
    #expect(typist.text == "So thays ")
    #expect(!typist.engine.isAutocorrectionSuppressed(for: typist.text))
}

@Test func suppressionAfterUndoAppliesOnlyToThatWord() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.press(.backspace, .space)
    typist.type("thays ")
    #expect(typist.text == "So thays that's ")
}

@Test func backspaceUndoesCorrectionMadeByReturnOrPunctuation() {
    var typist = correctingTypist()
    typist.type("so thays")
    typist.press(.return)
    #expect(typist.text == "So that's\n")
    typist.press(.backspace)
    #expect(typist.text == "So thays")
    typist.press(.page(.numbers), .character("!"))
    #expect(typist.text == "So thays!")
}

@Test func secondBackspaceDeletes() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.press(.backspace, .backspace)
    #expect(typist.text == "So thay")
    #expect(!typist.engine.isAutocorrectionSuppressed(for: typist.text))
}

@Test func changedWordIsCorrectedAgain() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.press(.backspace, .backspace)
    typist.type("s ")
    #expect(typist.text == "So that's ")
}

@Test func onlyTheNextPressUndoesCorrection() {
    var typist = correctingTypist()
    typist.type("so thays x")
    typist.press(.backspace, .backspace)
    #expect(typist.text == "So that's")
}

@Test func cursorMoveClearsCorrectionUndo() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.engine.contextDidChange("So")
    typist.engine.contextDidChange(typist.text)
    typist.press(.backspace)
    #expect(typist.text == "So that's")
}

@Test func shiftDoesNotStandInTheWayOfUndo() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.press(.shift, .backspace)
    #expect(typist.text == "So thays")
}

@Test func doubleSpaceAfterCorrectionInsertsPeriod() {
    var typist = correctingTypist()
    typist.type("so thays")
    typist.press(.space)
    typist.pressQuickly(.space)
    #expect(typist.text == "So that's. ")
}

@Test func keepingTypedWordSkipsCorrection() {
    var typist = correctingTypist()
    typist.type("so thays")
    var engine = typist.engine
    #expect(engine.keepTypedWord(contextBefore: typist.text) == [.insert(" ")])
    typist.keepTypedWord()
    #expect(typist.text == "So thays ")
}

@Test func punctuationJoinsWordAfterKeepingTypedWord() {
    var typist = correctingTypist()
    typist.type("so thays")
    typist.keepTypedWord()
    typist.press(.page(.numbers), .character("."))
    #expect(typist.text == "So thays.")
}

@Test func backspaceAfterKeepingTypedWordDeletesWithoutSuppressingCorrection() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.press(.backspace)
    typist.keepTypedWord()
    #expect(typist.text == "So thays ")
    #expect(!typist.engine.isAutocorrectionSuppressed(for: typist.text))
    typist.press(.backspace)
    #expect(typist.text == "So thays")
    #expect(!typist.engine.isAutocorrectionSuppressed(for: typist.text))
    typist.press(.space)
    #expect(typist.text == "So that's ")
}

@Test func acceptingSuggestionLeavesNothingToUndo() {
    var typist = correctingTypist()
    typist.type("so thays")
    typist.accept("that's")
    typist.press(.backspace)
    #expect(typist.text == "So that's")
}

@Test func autocorrectionEndToEnd() {
    var typist = Typist()
    func correction() -> String? {
        guard !typist.engine.isAutocorrectionSuppressed(for: typist.text) else { return nil }
        return Autocomplete.english.autocorrection(for: typist.text)
    }
    for character in "i think thays" {
        typist.offeredCorrections = [:]
        if let correction = correction() {
            typist.offeredCorrections[String(Autocomplete.partialWord(in: typist.text))] = correction
        }
        typist.press(character == " " ? .space : .character(String(character)))
    }
    #expect(correction() == "that's")
    typist.offeredCorrections = ["thays": "that's"]
    typist.press(.space)
    #expect(typist.text == "I think that's ")
    typist.press(.backspace)
    #expect(typist.text == "I think thays")
    #expect(correction() == nil)
    typist.press(.space)
    #expect(typist.text == "I think thays ")
    #expect(Autocomplete.english.userWordAction(for: typist.text) == .add("thays"))
}

private struct SuggestingTypist {
    var method = LatinInputMethod(layout: .englishQWERTY)
    var text = ""
    var time = 0.0

    init(autocomplete: Autocomplete) {
        method.traits.autocapitalization = .none
        method.autocomplete = autocomplete
        send(.contextChanged)
    }

    init(words: [String] = ["the", "that's", "hello", "help", "say"]) {
        self.init(autocomplete: Autocomplete(words: words))
    }

    mutating func type(_ string: String) {
        for character in string {
            send(.key(character == " " ? .space : .character(String(character))))
        }
    }

    mutating func send(_ event: InputEvent) {
        time += 1
        let edits = method.handle(event, context: InputContext(textBefore: text, time: time))
        text = edits.applied(to: text)
    }

    mutating func replaceHostTextSilently(with newText: String) {
        text = newText
    }
}

@Test func wordListSuggestsAndCorrects() throws {
    var typist = SuggestingTypist()
    #expect(typist.method.state.reservesCandidateBar)
    typist.type("hel")
    let suggestions = try #require(typist.method.state.wordSuggestions)
    #expect(suggestions.words.contains("hello"))
    typist.send(.suggestion("hello"))
    #expect(typist.text == "hello ")

    typist.type("teh")
    #expect(typist.method.state.wordSuggestions?.autocorrection
        == WordSuggestions.Autocorrection(typed: "teh", replacement: "the"))
    typist.type(" ")
    #expect(typist.text == "hello the ")
}

@Test func keepTypedWordEventSkipsCorrection() {
    var typist = SuggestingTypist()
    typist.type("teh")
    typist.send(.keepTypedWord)
    #expect(typist.text == "teh ")
}

@Test func skipsCorrectionWhenHostTextChangedUnannounced() {
    var typist = SuggestingTypist()
    typist.type("teh")
    typist.replaceHostTextSilently(with: "tex")
    typist.send(.key(.space))
    #expect(typist.text == "tex ")
}

@Test func lettersAreWeighedOnlyOnTheLettersPage() {
    var typist = SuggestingTypist()
    typist.type("hel")
    #expect(!typist.method.state.characterWeights.isEmpty)
    typist.send(.key(.page(.numbers)))
    #expect(typist.method.state.characterWeights.isEmpty)
}

@Test func fieldWithoutAutocorrectionGetsNoSuggestions() {
    var typist = SuggestingTypist()
    typist.method.traits.allowsAutocorrection = false
    typist.type("teh ")
    #expect(typist.text == "teh ")
    #expect(typist.method.state.wordSuggestions == nil)
    #expect(typist.method.state.characterWeights.isEmpty)
}

@Test func backspaceUndoesCorrectionAndSavesOriginalWord() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("fyold ")
    #expect(typist.text == "fold ")

    typist.send(.key(.backspace))
    #expect(typist.text == "fyold")
    #expect(typist.method.autocomplete?.userWords == ["fyold"])
    #expect(typist.method.state.wordSuggestions?.autocorrection == nil)

    typist.type(" ")
    #expect(typist.text == "fyold ")
    #expect(typist.method.state.wordSuggestions?.userWordAction == .remove("fyold"))

    typist.type("fyold ")
    #expect(typist.text == "fyold fyold ")

    typist.type("fyo")
    #expect(typist.method.state.wordSuggestions?.words.first == "fyold")
}

@Test func undoSavedWordSurvivesExternalContextChange() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("fyold ")
    #expect(typist.text == "fold ")
    typist.send(.key(.backspace))
    #expect(typist.text == "fyold")

    // Submitting a message clears the field without typing a trailing space.
    typist.replaceHostTextSilently(with: "")
    typist.send(.contextChanged)
    #expect(typist.method.autocomplete?.userWords == ["fyold"])

    typist.type("fyold ")
    #expect(typist.text == "fyold ")
}

@Test func editingRevertedWordRollsBackTentativelySavedWord() {
    var backspaceTypist = SuggestingTypist(autocomplete: Autocomplete.english)
    backspaceTypist.type("fyold ")
    #expect(backspaceTypist.text == "fold ")
    backspaceTypist.send(.key(.backspace))
    #expect(backspaceTypist.method.autocomplete?.userWords == ["fyold"])
    backspaceTypist.send(.key(.backspace))
    #expect(backspaceTypist.text == "fyol")
    #expect(backspaceTypist.method.autocomplete?.userWords == [])

    var extendTypist = SuggestingTypist(autocomplete: Autocomplete.english)
    extendTypist.type("fyold ")
    extendTypist.send(.key(.backspace))
    #expect(extendTypist.method.autocomplete?.userWords == ["fyold"])
    extendTypist.type("s")
    #expect(extendTypist.text == "fyolds")
    #expect(extendTypist.method.autocomplete?.userWords == [])

    var suggestionTypist = SuggestingTypist(autocomplete: Autocomplete.english)
    suggestionTypist.type("fyold ")
    suggestionTypist.send(.key(.backspace))
    #expect(suggestionTypist.method.autocomplete?.userWords == ["fyold"])
    suggestionTypist.send(.suggestion("fold"))
    #expect(suggestionTypist.text == "fold ")
    #expect(suggestionTypist.method.autocomplete?.userWords == [])
}

@Test func keepingTypedWordFromBarSavesOriginalWord() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("fuld")
    #expect(typist.method.state.wordSuggestions?.autocorrection
        == WordSuggestions.Autocorrection(typed: "fuld", replacement: "fold"))
    typist.send(.keepTypedWord)
    #expect(typist.text == "fuld ")
    #expect(typist.method.autocomplete?.userWords == ["fuld"])
    #expect(typist.method.state.wordSuggestions?.userWordAction == .remove("fuld"))

    typist.type("fuld ")
    #expect(typist.text == "fuld fuld ")
}

@Test func undoingKnownWordCorrectionDoesNotAddUserWord() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("cant ")
    #expect(typist.text == "can't ")
    typist.send(.key(.backspace))
    #expect(typist.text == "cant")
    #expect(typist.method.autocomplete?.userWords == [])
    typist.type(" ")
    #expect(typist.text == "cant ")
    #expect(typist.method.autocomplete?.userWords == [])
}

@Test func backspaceUndoesPunctuationAndReturnCorrectionsAndSavesWord() {
    var punctuationTypist = SuggestingTypist(autocomplete: Autocomplete.english)
    punctuationTypist.type("fyold")
    punctuationTypist.send(.key(.page(.numbers)))
    punctuationTypist.send(.key(.character(".")))
    #expect(punctuationTypist.text == "fold.")
    punctuationTypist.send(.key(.backspace))
    #expect(punctuationTypist.text == "fyold")
    #expect(punctuationTypist.method.autocomplete?.userWords == ["fyold"])
    punctuationTypist.send(.key(.page(.numbers)))
    punctuationTypist.send(.key(.character("!")))
    #expect(punctuationTypist.text == "fyold!")
    #expect(punctuationTypist.method.autocomplete?.userWords == ["fyold"])
    #expect(punctuationTypist.method.state.wordSuggestions?.userWordAction == .remove("fyold"))

    var returnTypist = SuggestingTypist(autocomplete: Autocomplete.english)
    returnTypist.type("fuld")
    returnTypist.send(.key(.return))
    #expect(returnTypist.text == "fold\n")
    returnTypist.send(.key(.backspace))
    #expect(returnTypist.text == "fuld")
    #expect(returnTypist.method.autocomplete?.userWords == ["fuld"])
    returnTypist.send(.key(.return))
    #expect(returnTypist.text == "fuld\n")
    #expect(returnTypist.method.autocomplete?.userWords == ["fuld"])
}

@Test func removingAutoSavedWordReEnablesAutocorrection() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("fyold ")
    #expect(typist.text == "fold ")
    typist.send(.key(.backspace))
    typist.type(" ")
    #expect(typist.text == "fyold ")
    #expect(typist.method.autocomplete?.userWords == ["fyold"])

    typist.method.autocomplete?.removeUserWord("fyold")
    typist.type("fyold ")
    #expect(typist.text == "fyold fold ")
}

@Test func shiftBeforeUndoBackspaceStillRevertsAndSavesWord() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("fyold ")
    #expect(typist.text == "fold ")
    typist.send(.key(.shift))
    typist.send(.key(.backspace))
    #expect(typist.text == "fyold")
    #expect(typist.method.autocomplete?.userWords == ["fyold"])
    typist.type(" ")
    #expect(typist.text == "fyold ")
    #expect(typist.method.autocomplete?.userWords == ["fyold"])
}

@Test func commitTimeAutocorrectionCorrectsPrefixSuppressedWordsOnCommit() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)

    // Mid-word, "thr" stays calm in the suggestion bar (prefix of "through"), then commits as "the ".
    typist.type("thr")
    #expect(typist.method.state.wordSuggestions?.autocorrection == nil)
    #expect(typist.method.state.wordSuggestions?.words.contains("through") == true)
    typist.type(" ")
    #expect(typist.text == "the ")

    typist.type("gove")
    #expect(typist.method.state.wordSuggestions?.autocorrection == nil)
    typist.send(.key(.page(.numbers)))
    typist.send(.key(.character(".")))
    #expect(typist.text == "the give.")

    typist.type(" eith")
    #expect(typist.method.state.wordSuggestions?.autocorrection == nil)
    typist.send(.key(.return))
    #expect(typist.text == "the give. with\n")
}

@Test func commitTimeAutocorrectionPreservesUndoToSaveUserWordFlow() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("thr ")
    #expect(typist.text == "the ")

    typist.send(.key(.backspace))
    #expect(typist.text == "thr")
    #expect(typist.method.autocomplete?.userWords == ["thr"])
    #expect(typist.method.state.wordSuggestions?.autocorrection == nil)

    // Re-committing after undo keeps "thr" as typed and retains it in userWords.
    typist.type(" ")
    #expect(typist.text == "thr ")
    #expect(typist.method.autocomplete?.userWords == ["thr"])
    #expect(typist.method.state.wordSuggestions?.userWordAction == .remove("thr"))

    // Subsequent occurrences are not autocorrected either.
    typist.type("thr ")
    #expect(typist.text == "thr thr ")

    // Editing a reverted word rolls back the tentative user word.
    var rollbackTypist = SuggestingTypist(autocomplete: Autocomplete.english)
    rollbackTypist.type("gove ")
    #expect(rollbackTypist.text == "give ")
    rollbackTypist.send(.key(.backspace))
    #expect(rollbackTypist.text == "gove")
    #expect(rollbackTypist.method.autocomplete?.userWords == ["gove"])
    rollbackTypist.type("r")
    #expect(rollbackTypist.text == "gover")
    #expect(rollbackTypist.method.autocomplete?.userWords == [])
}

@Test func commitTimeAutocorrectionSkipsWhenHostTextChangedUnannounced() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("th")
    typist.replaceHostTextSilently(with: "thr")
    typist.send(.key(.space))
    #expect(typist.text == "thr ")
}

@Test func staggeredTwoLetterAndWordSplitWorkEndToEndWithUndo() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)
    typist.type("jt ")
    #expect(typist.text == "it ")
    typist.send(.key(.backspace))
    #expect(typist.text == "jt")
    #expect(typist.method.autocomplete?.userWords == ["jt"])
    typist.type(" ")
    #expect(typist.text == "jt ")

    typist.type("itwas ")
    #expect(typist.text == "jt it was ")
    typist.send(.key(.backspace))
    #expect(typist.text == "jt itwas")
    #expect(typist.method.autocomplete?.userWords == ["jt", "itwas"])
    typist.type(" ")
    #expect(typist.text == "jt itwas ")

    typist.type("itbis ")
    #expect(typist.text == "jt itwas it is ")
}

private func touchAtCenter(of character: Character, aspectRatio: Double = 1.0) -> TouchPoint {
    var point = Autocomplete.keyCenter(for: character)!
    point.keyAspectRatio = aspectRatio
    return point
}

private func touchShifted(
    from base: Character,
    toward target: Character,
    fraction: Double,
    aspectRatio: Double = 1.0
) -> TouchPoint {
    let a = Autocomplete.keyCenter(for: base)!
    let b = Autocomplete.keyCenter(for: target)!
    return TouchPoint(
        x: a.x + (b.x - a.x) * fraction,
        y: a.y + (b.y - a.y) * fraction,
        keyAspectRatio: aspectRatio
    )
}

@Test func activeWordTouchesSynchronizeAcrossTypingBackspaceUndoAndContextJumps() {
    var typist = SuggestingTypist(autocomplete: Autocomplete.english)

    let pT = touchAtCenter(of: "t")
    let pI = touchAtCenter(of: "i")
    let pN = touchShifted(from: "n", toward: "m", fraction: 0.42)
    let pE = touchAtCenter(of: "e")

    func sendKey(_ key: KeyAction, touch: TouchPoint?) {
        typist.time += 1
        let edits = typist.method.handle(
            .key(key),
            context: InputContext(textBefore: typist.text, time: typist.time, touchPoint: touch)
        )
        typist.text = edits.applied(to: typist.text)
    }

    // Typing appends 1-to-1 touch coordinates (including nil for non-touch presses).
    sendKey(.character("t"), touch: pT)
    sendKey(.character("i"), touch: pI)
    sendKey(.character("n"), touch: nil)
    #expect(typist.method.activeWordTouches == [pT, pI, nil])

    // Non-editing keys and host echoes preserve active word touch history.
    sendKey(.shift, touch: nil)
    typist.send(.contextChanged)
    #expect(typist.method.activeWordTouches == [pT, pI, nil])

    // Backspace pops the last touch coordinate.
    sendKey(.backspace, touch: nil)
    #expect(typist.method.activeWordTouches == [pT, pI])

    // Continue typing with a boundary tap on 'n' near 'm' and 'e'.
    sendKey(.character("n"), touch: pN)
    sendKey(.character("e"), touch: pE)
    #expect(typist.method.activeWordTouches == [pT, pI, pN, pE])
    #expect(typist.method.state.wordSuggestions?.autocorrection?.replacement == "time")

    // Space terminates the word, applies the spatial correction, and clears touch history.
    sendKey(.space, touch: nil)
    #expect(typist.text == "time ")
    #expect(typist.method.activeWordTouches.isEmpty)

    // Immediate backspace undoes the correction and keeps touch history cleared.
    sendKey(.backspace, touch: nil)
    #expect(typist.text == "tine")
    #expect(typist.method.activeWordTouches.isEmpty)

    // External cursor jump clears touch history.
    sendKey(.space, touch: nil)
    sendKey(.character("h"), touch: touchAtCenter(of: "h"))
    sendKey(.character("i"), touch: touchAtCenter(of: "i"))
    #expect(typist.method.activeWordTouches.count == 2)
    typist.replaceHostTextSilently(with: "moved")
    typist.send(.contextChanged)
    #expect(typist.method.activeWordTouches.isEmpty)

    // Accepting a suggestion clears touch history.
    typist.replaceHostTextSilently(with: "")
    typist.send(.contextChanged)
    sendKey(.character("h"), touch: touchAtCenter(of: "h"))
    sendKey(.character("e"), touch: touchAtCenter(of: "e"))
    sendKey(.character("l"), touch: touchAtCenter(of: "l"))
    #expect(typist.method.activeWordTouches.count == 3)
    typist.send(.suggestion("hello"))
    #expect(typist.method.activeWordTouches.isEmpty)
}

@Test func spatialTouchDecodingWorksEndToEndThroughKeyboardSession() {
    let session = KeyboardSession(registry: InputModeRegistry(languages: [English()]))
    session.traits.autocapitalization = .none
    session.setAutocomplete(Autocomplete.english, forLanguage: English().id)
    session.contextDidChange("")

    var text = ""
    var time = 0.0
    func press(_ key: KeyAction, touch: TouchPoint? = nil) {
        time += 1
        text = session.press(key, contextBefore: text, at: time, touchPoint: touch).applied(to: text)
    }

    // Dead-center "tine" stays "tine".
    for ch in "tine" {
        press(.character(String(ch)), touch: touchAtCenter(of: ch, aspectRatio: 1.35))
    }
    press(.space)
    #expect(text == "tine ")

    // Boundary "tine" with 'n' tapped near 'm' becomes "time".
    press(.character("t"), touch: touchAtCenter(of: "t", aspectRatio: 1.35))
    press(.character("i"), touch: touchAtCenter(of: "i", aspectRatio: 1.35))
    press(.character("n"), touch: touchShifted(from: "n", toward: "m", fraction: 0.42, aspectRatio: 1.35))
    press(.character("e"), touch: touchAtCenter(of: "e", aspectRatio: 1.35))
    press(.space)
    #expect(text == "tine time ")

    // Boundary "on" with 'o' right next to 'i' becomes "in", while dead-center "on" stays "on".
    press(.character("o"), touch: touchShifted(from: "o", toward: "i", fraction: 0.48, aspectRatio: 1.35))
    press(.character("n"), touch: touchAtCenter(of: "n", aspectRatio: 1.35))
    press(.space)
    #expect(text == "tine time in ")

    press(.character("o"), touch: touchAtCenter(of: "o", aspectRatio: 1.35))
    press(.character("n"), touch: touchAtCenter(of: "n", aspectRatio: 1.35))
    press(.space)
    #expect(text == "tine time in on ")

    // Non-touch (nil) fallback preserves Phase 1 behavior ("jt " -> "it ").
    press(.character("j"), touch: nil)
    press(.character("t"), touch: nil)
    press(.space)
    #expect(text == "tine time in on it ")

    // After typing "i", state.characterWeights expands 't', 's', 'n' (and not 'y');
    // even if 'j' was tapped near 'i', 't'/'s'/'n' still receive hit-target boost.
    press(.character("i"), touch: touchAtCenter(of: "i", aspectRatio: 1.35))
    #expect((session.state.characterWeights["t"] ?? 0) > 0.15)
    #expect((session.state.characterWeights["s"] ?? 0) > 0.14)
    #expect((session.state.characterWeights["n"] ?? 0) > 0.35)
    #expect(session.state.characterWeights["y"] == nil)
    press(.space)

    press(.character("j"), touch: touchShifted(from: "j", toward: "i", fraction: 0.45, aspectRatio: 1.35))
    #expect((session.state.characterWeights["t"] ?? 0) > 0.08)
    #expect((session.state.characterWeights["s"] ?? 0) > 0.07)
    #expect((session.state.characterWeights["n"] ?? 0) > 0.15)
}

@Test func trybagainMapsToTryAgainEndToEndWithSpaceWeightAndUndo() {
    let session = KeyboardSession(registry: InputModeRegistry(languages: [English()]))
    session.traits.autocapitalization = .none
    session.setAutocomplete(Autocomplete.english, forLanguage: English().id)
    session.contextDidChange("")

    var text = ""
    var time = 0.0
    func press(_ key: KeyAction, touch: TouchPoint? = nil) {
        time += 1
        text = session.press(key, contextBefore: text, at: time, touchPoint: touch).applied(to: text)
    }

    // Typing "try" exposes strong spaceWeight on letters page, zero on numbers page.
    for ch in "try" {
        press(.character(String(ch)), touch: touchAtCenter(of: ch, aspectRatio: 1.35))
    }
    #expect(session.state.spaceWeight > 0.45)
    press(.page(.numbers))
    #expect(session.state.spaceWeight == 0)
    press(.page(.letters))
    #expect(session.state.spaceWeight > 0.45)

    // Slipping onto the lower half of 'b' instead of space, then typing "again" -> "try again ".
    let bCenter = Autocomplete.keyCenter(for: "b")!
    press(.character("b"), touch: TouchPoint(x: bCenter.x, y: 2.85, keyAspectRatio: 1.35))
    for ch in "again" {
        press(.character(String(ch)), touch: touchAtCenter(of: ch, aspectRatio: 1.35))
    }
    #expect(session.state.wordSuggestions?.autocorrection?.replacement == "try again")
    press(.space)
    #expect(text == "try again ")

    // Immediate backspace reverts to "trybagain".
    press(.backspace)
    #expect(text == "trybagain")
}

@Test func commonSpaceBarFlowsWorkEndToEnd() {
    let session = KeyboardSession(registry: InputModeRegistry(languages: [English()]))
    session.traits.autocapitalization = .sentences
    session.setAutocomplete(Autocomplete.english, forLanguage: English().id)
    session.contextDidChange("")

    var text = ""
    var time = 0.0
    func press(_ key: KeyAction, touch: TouchPoint? = nil, dt: Double = 1.0) {
        time += dt
        text = session.press(key, contextBefore: text, at: time, touchPoint: touch).applied(to: text)
    }
    func typeWord(_ word: String, slipIndex: Int? = nil) {
        for (idx, ch) in word.enumerated() {
            let touch: TouchPoint?
            if idx == slipIndex, let center = Autocomplete.keyCenter(for: ch) {
                touch = TouchPoint(x: center.x, y: 2.85, keyAspectRatio: 1.35)
            } else {
                touch = touchAtCenter(of: ch, aspectRatio: 1.35)
            }
            press(.character(String(ch)), touch: touch)
        }
    }

    // Sentence-start space-slip with capitalization + double-space period.
    typeWord("trybagain", slipIndex: 3)
    press(.space)
    #expect(text == "Try again ")
    #expect(session.state.spaceWeight == 0)
    press(.space, dt: 0.1)
    #expect(text == "Try again. ")

    // Contraction + single-letter + common phrase space slips in sequence.
    typeWord("ibthink", slipIndex: 1)
    press(.space)
    #expect(text == "Try again. I think ")

    typeWord("dontbknow", slipIndex: 4)
    press(.space)
    #expect(text == "Try again. I think don't know ")

    typeWord("nobproblem", slipIndex: 2)
    press(.space)
    #expect(text == "Try again. I think don't know no problem ")

    // Immediate backspace undoes the last split cleanly and re-committing keeps typed text.
    press(.backspace)
    #expect(text == "Try again. I think don't know nobproblem")
    press(.space)
    #expect(text == "Try again. I think don't know nobproblem ")

    // Disabling autocorrection (e.g. URL/password fields) disables spaceWeight.
    session.traits.allowsAutocorrection = false
    typeWord("try")
    #expect(session.state.spaceWeight == 0)
}
