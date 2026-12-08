import Testing
@testable import KeyboardCore

/// Feeds key presses to an engine and applies its edits to a string, the way
/// the keyboard extension applies them to the host app's text.
private struct Typist {
    var engine = KeyboardEngine()
    var text = ""
    var time = 0.0

    init() {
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

    private mutating func apply(_ key: Key) {
        apply(engine.press(key, contextBefore: text, at: time))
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
