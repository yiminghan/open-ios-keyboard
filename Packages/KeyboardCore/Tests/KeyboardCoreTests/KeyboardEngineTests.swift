import Testing
@testable import KeyboardCore

/// Feeds key presses to an engine and applies its edits to a string, the way
/// the keyboard extension applies them to the host app's text.
private struct Typist {
    var engine = KeyboardEngine()
    var text = ""
    var time = 0.0
    /// What to offer the engine as the correction of each word, as typed.
    var corrections: [String: String] = [:]

    init(autocapitalization: KeyboardEngine.Autocapitalization = .sentences) {
        engine.autocapitalization = autocapitalization
        engine.contextDidChange("")
    }

    /// Presses keys one second apart, so no two count as a double tap.
    mutating func press(_ keys: Key...) {
        for key in keys {
            time += 1
            apply(key)
        }
    }

    /// Presses a key right after the previous one.
    mutating func pressQuickly(_ key: Key) {
        time += 0.1
        apply(key)
    }

    mutating func type(_ string: String) {
        for character in string {
            press(character == " " ? .space : .character(String(character)))
        }
    }

    mutating func accept(_ suggestion: String) {
        time += 1
        apply(engine.accept(suggestion: suggestion, contextBefore: text))
    }

    mutating func keepTypedWord() {
        time += 1
        apply(engine.keepTypedWord(contextBefore: text))
    }

    private mutating func apply(_ key: Key) {
        // The correction is offered on every press. It is for the engine to
        // decide when to make it.
        let autocorrection = corrections[String(Autocomplete.partialWord(in: text))]
        apply(engine.press(key, contextBefore: text, at: time, autocorrection: autocorrection))
    }

    private mutating func apply(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .insert(let inserted): text += inserted
            case .deleteBackward: if !text.isEmpty { text.removeLast() }
            }
        }
    }
}

@Test func doesNotAutoCapitalizeByDefault() {
    var engine = KeyboardEngine()
    engine.contextDidChange("")
    #expect(engine.autocapitalization == .none)
    #expect(engine.shift == .off)

    var typist = Typist(autocapitalization: KeyboardEngine().autocapitalization)
    typist.type("hi. there")
    typist.press(.return)
    typist.type("again")
    #expect(typist.text == "hi. there\nagain")
    #expect(typist.engine.shift == .off)

    // Manual shift still capitalizes one letter.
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
    var engine = KeyboardEngine()
    engine.autocapitalization = .none
    engine.contextDidChange("")
    #expect(engine.shift == .off)
    engine.autocapitalization = .sentences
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
    #expect(KeyboardEngine.shouldCapitalize(after: context, mode: .sentences) == expected)
}

// MARK: - Autocorrection

private func correctingTypist() -> Typist {
    var typist = Typist()
    typist.corrections = ["thays": "that's", "Thays": "That's", "teh": "the", "helo": "hello", "i": "I"]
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
    var engine = KeyboardEngine()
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

@Test func otherKeysDoNotCorrect() {
    var typist = correctingTypist()
    typist.type("so teh")
    // More of the word, an apostrophe and symbols that do not end a word.
    typist.press(.shift, .shift, .page(.numbers), .character("'"))
    #expect(typist.text == "So teh'")
    typist.press(.backspace, .page(.numbers), .character("-"))
    #expect(typist.text == "So teh-")
    typist.press(.backspace)
    typist.type("m")
    #expect(typist.text == "So tehm")
}

@Test func correctsOnlyTheWordBeforeTheCursor() {
    var engine = KeyboardEngine()
    // No word is being typed, so there is nothing to replace.
    #expect(engine.press(.space, contextBefore: "thays ", at: 1, autocorrection: "that's") == [.insert(" ")])
    #expect(engine.press(.return, contextBefore: "", at: 2, autocorrection: "that's") == [.insert("\n")])
    #expect(engine.press(.space, contextBefore: "the", at: 3, autocorrection: "the") == [.insert(" ")])
    #expect(engine.press(.space, contextBefore: "thays", at: 4) == [.insert(" ")])
}

@Test func backspaceUndoesCorrection() {
    var typist = correctingTypist()
    typist.type("so thays ")
    #expect(typist.text == "So that's ")
    var engine = typist.engine
    #expect(engine.press(.backspace, contextBefore: typist.text, at: 100)
        == [.deleteBackward, .deleteBackward, .deleteBackward, .deleteBackward, .insert("ys")])

    typist.press(.backspace)
    #expect(typist.text == "So thays")
    #expect(typist.engine.isAutocorrectionSuppressed(for: typist.text))
    // The word is kept as typed this time.
    typist.press(.space)
    #expect(typist.text == "So thays ")
    #expect(!typist.engine.isAutocorrectionSuppressed(for: typist.text))
    // That was for the one word. The next is corrected as usual.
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

    // Moving the cursor away and back also leaves the correction in place.
    typist = correctingTypist()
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
    // The space was not typed, so punctuation joins the word, as it does
    // after a suggestion.
    typist.press(.page(.numbers), .character("."))
    #expect(typist.text == "So thays.")
}

@Test func backspaceAfterKeepingTypedWordDeletes() {
    var typist = correctingTypist()
    typist.type("so thays ")
    typist.press(.backspace)
    typist.keepTypedWord()
    #expect(typist.text == "So thays ")
    #expect(!typist.engine.isAutocorrectionSuppressed(for: typist.text))
    typist.press(.backspace)
    #expect(typist.text == "So thays")
    // Nothing was undone, so the word is open to correction again.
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
    // The engine and the word list together, as the keyboard uses them.
    var typist = Typist()
    func correction() -> String? {
        guard !typist.engine.isAutocorrectionSuppressed(for: typist.text) else { return nil }
        return Autocomplete.english.autocorrection(for: typist.text)
    }
    for character in "i think thays" {
        typist.corrections = [:]
        if let correction = correction() {
            typist.corrections[String(Autocomplete.partialWord(in: typist.text))] = correction
        }
        typist.press(character == " " ? .space : .character(String(character)))
    }
    #expect(correction() == "that's")
    typist.corrections = ["thays": "that's"]
    typist.press(.space)
    #expect(typist.text == "I think that's ")
    typist.press(.backspace)
    #expect(typist.text == "I think thays")
    #expect(correction() == nil)
    typist.press(.space)
    #expect(typist.text == "I think thays ")
    #expect(Autocomplete.english.userWordAction(for: typist.text) == .add("thays"))
}
