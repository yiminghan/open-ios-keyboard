import Testing
@testable import KeyboardCore

private let autocomplete = Autocomplete(words: [
    "the", "I", "that", "they", "I'm", "there", "then", "Monday", "money", "may", "May",
])

@Test func suggestsMostCommonFirst() {
    #expect(autocomplete.suggestions(for: "see th") == ["the", "that", "they"])
    #expect(autocomplete.suggestions(for: "see th", limit: 5) == ["the", "that", "they", "there", "then"])
}

@Test func suggestsNothingOutsideAWord() {
    #expect(autocomplete.suggestions(for: "").isEmpty)
    #expect(autocomplete.suggestions(for: "the ").isEmpty)
    #expect(autocomplete.suggestions(for: "th1").isEmpty)
    #expect(autocomplete.suggestions(for: "xyz").isEmpty)
}

@Test func leavesOutTheWordAsTyped() {
    #expect(autocomplete.suggestions(for: "the") == ["they", "there", "then"])
}

@Test func followsTypedCapitals() {
    #expect(autocomplete.suggestions(for: "Th") == ["The", "That", "They"])
    #expect(autocomplete.suggestions(for: "TH") == ["THE", "THAT", "THEY"])
    #expect(autocomplete.suggestions(for: "T") == ["The", "That", "They"])
}

@Test func keepsListedCapitals() {
    #expect(autocomplete.suggestions(for: "mon") == ["Monday", "money"])
    #expect(autocomplete.suggestions(for: "i") == ["I", "I'm"])
    #expect(autocomplete.suggestions(for: "I'") == ["I'm"])
    #expect(autocomplete.suggestions(for: "I’") == ["I'm"])
}

@Test func doesNotRepeatAWord() {
    #expect(autocomplete.suggestions(for: "Ma") == ["May"])
}

@Test(arguments: [
    ("", ""),
    ("hello", "hello"),
    ("hello wor", "wor"),
    ("hello ", ""),
    ("don't", "don't"),
    ("say 'hel", "hel"),
    ("abc1de", "de"),
    ("line\nnew", "new"),
])
func partialWord(context: String, expected: String) {
    #expect(Autocomplete.partialWord(in: context) == expected)
}

@Test func suggestsUserWordsFirstNewestFirst() {
    var autocomplete = autocomplete
    autocomplete.addUserWord("thx")
    autocomplete.addUserWord("Theo")
    #expect(autocomplete.userWords == ["thx", "Theo"])
    #expect(autocomplete.suggestions(for: "th") == ["Theo", "thx", "the"])
    #expect(autocomplete.suggestions(for: "Th") == ["Theo", "Thx", "The"])
    #expect(autocomplete.suggestions(for: "thx").isEmpty)
}

@Test func addingAKnownWordDoesNothing() {
    var autocomplete = autocomplete
    autocomplete.addUserWord("The")
    autocomplete.addUserWord("thx")
    autocomplete.addUserWord("THX")
    #expect(autocomplete.userWords == ["thx"])
}

@Test func removesUserWordWhateverItsCapitals() {
    var autocomplete = Autocomplete(words: ["the"], userWords: ["Theo", "thx"])
    autocomplete.removeUserWord("theo")
    #expect(autocomplete.userWords == ["thx"])
    #expect(!autocomplete.contains("Theo"))
    #expect(autocomplete.contains("THX"))
    #expect(autocomplete.contains("The"))
}

@Test(arguments: [
    ("see blorp ", Autocomplete.UserWordAction.add("blorp")),
    ("Blorp. ", .add("Blorp")),
    ("blorp", nil),
    ("the ", nil),
    ("The ", nil),
    ("x ", nil),
    ("blorp1 ", nil),
    ("mp3blorp ", nil),
    ("e.g. ", nil),
    ("say \"blorp\" ", .add("blorp")),
    ("blorp\n", .add("blorp")),
    ("the blorps' ", .add("blorps")),
    ("", nil),
    ("see Theo ", .remove("Theo")),
    ("see theo, ", .remove("Theo")),
    ("theo", nil),
])
func userWordAction(context: String, expected: Autocomplete.UserWordAction?) {
    let autocomplete = Autocomplete(words: ["the", "see"], userWords: ["Theo"])
    #expect(autocomplete.userWordAction(for: context) == expected)
}

@Test func englishListLoads() {
    #expect(Autocomplete.english.suggestions(for: "tomor").first == "tomorrow")
    #expect(Autocomplete.english.suggestions(for: "th") == ["the", "that", "this"])
    #expect(Autocomplete.english.suggestions(for: "i'") == ["I'm", "I've", "I'll"])
    #expect(Autocomplete.english.contains("internationalization"))
    #expect(!Autocomplete.english.contains("blorp"))
}
