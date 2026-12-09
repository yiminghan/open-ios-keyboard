import Testing
@testable import KeyboardCore

/// Feeds key presses to the English input method and applies its edits to a
/// string, the way the keyboard extension applies them to the host app's text.
private struct Typist {
    var engine = LatinInputMethod(layout: .englishQWERTY)
    var text = ""
    var time = 0.0

    init() {
        engine.contextDidChange("")
    }

    /// Presses keys one second apart, so no two count as a double tap.
    mutating func press(_ keys: KeyAction...) {
        for key in keys {
            time += 1
            apply(key)
        }
    }

    /// Presses a key right after the previous one.
    mutating func pressQuickly(_ key: KeyAction) {
        time += 0.1
        apply(key)
    }

    mutating func type(_ string: String) {
        for character in string {
            press(character == " " ? .space : .character(String(character)))
        }
    }

    private mutating func apply(_ key: KeyAction) {
        for edit in engine.press(key, contextBefore: text, at: time) {
            switch edit {
            case .insert(let inserted): text += inserted
            case .deleteBackward: if !text.isEmpty { text.removeLast() }
            case .setMarkedText: Issue.record("A typing input method has no marked text")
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
    var engine = LatinInputMethod(layout: .englishQWERTY)
    engine.traits.autocapitalization = .none
    engine.contextDidChange("")
    #expect(engine.shift == .off)
    engine.traits.autocapitalization = .sentences
    engine.contextDidChange("")
    #expect(engine.shift == .on)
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

// MARK: - What the keys look like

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
    #expect(try key(.return, in: method) == Key(action: .return, label: .text("return"), style: .modifier))
    method.traits.returnKeyType = .search
    #expect(try key(.return, in: method) == Key(action: .return, label: .text("search"), style: .prominent))
}

@Test func typingKeyboardShowsNoCandidateBar() {
    var typist = Typist()
    typist.type("hello")
    #expect(!typist.engine.state.showsCandidateBar)
    #expect(typist.engine.state.composition == nil)
}
