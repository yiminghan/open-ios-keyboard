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

// MARK: - Corrections

@Test func suggestsCorrectionFirst() {
    #expect(autocomplete.suggestions(for: "teh") == ["the", "they"])
    #expect(autocomplete.suggestions(for: "Teh").first == "The")
    #expect(autocomplete.suggestions(for: "im") == ["I'm"])
    #expect(Autocomplete.english.suggestions(for: "thays").first == "that's")
    #expect(Autocomplete.english.suggestions(for: "thats") == ["that's"])
    #expect(Autocomplete.english.suggestions(for: "teh").first == "the")
}

@Test func fillsSpareRoomWithCorrections() {
    // The likeliest correction brings its most common completion with it.
    #expect(Autocomplete.english.suggestions(for: "thay").prefix(2) == ["that", "that's"])
    // Words that complete what is typed still come before words that correct it.
    #expect(Autocomplete.english.suggestions(for: "tomor").first == "tomorrow")
    #expect(Autocomplete.english.suggestions(for: "blorp").isEmpty)
}

@Test func correctsNothingOutsideAWord() {
    #expect(Autocomplete.english.autocorrection(for: "") == nil)
    #expect(Autocomplete.english.autocorrection(for: "thays ") == nil)
    #expect(Autocomplete.english.autocorrection(for: "thays1") == nil)
}

@Test(arguments: [
    ("thats", "that's"), ("dont", "don't"), ("im", "I'm"), ("youre", "you're"), ("didnt", "didn't"),
    ("doesnt", "doesn't"), ("theyre", "they're"), ("isnt", "isn't"), ("wasnt", "wasn't"), ("havent", "haven't"),
])
func addsMissingApostrophe(typed: String, expected: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
}

/// A word that is in the list, but is far more often typed as the contraction
/// it spells without its apostrophe.
@Test(arguments: [("cant", "can't"), ("wont", "won't")])
func prefersFarMoreCommonContraction(typed: String, expected: String) {
    #expect(Autocomplete.english.contains(typed))
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
}

@Test(arguments: [
    // Two letters the wrong way round.
    ("teh", "the"), ("waht", "what"), ("taht", "that"), ("recieve", "receive"), ("becuase", "because"),
    ("thakns", "thanks"),
    // A wrong letter, likelier the nearer its key is to the right one.
    ("thays", "that's"), ("thay", "that"), ("yhe", "the"), ("abd", "and"), ("definately", "definitely"),
    // A missing letter.
    ("helo", "hello"), ("tomorow", "tomorrow"), ("tht", "that"), ("thnks", "thanks"),
    // A letter too many.
    ("helllo", "hello"), ("untill", "until"),
    // Two mistakes.
    ("thsys", "that's"), ("gppd", "good"), ("thayss", "that's"),
])
func correctsMistyping(typed: String, expected: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == expected)
}

@Test(arguments: [
    // Words in the list, some of which spell a contraction without its apostrophe.
    "the", "that", "its", "were", "well", "ill", "id", "lets", "hell", "may", "May", "I", "don't",
    // Not near enough to any word, so that it can be added as the user's own.
    "blorp", "thx", "idk", "qwerty",
    // Legitimate words outside the 50k list, casual slang, and lowercase tokens
    // that should not silently turn into acronyms, proper nouns or unrelated words.
    "https", "das", "brrr", "aaaaa", "soooo", "heh", "ofc", "yall",
    "refactor", "frontend", "backend", "venmo", "learnt", "dreamt",
    "hedgehogs", "defused", "wags", "definatly", "jayden", "prolly",
    // Likelier the start of a word than a mistake.
    "th", "mon", "tomor", "hel", "becaus",
])
func leavesWordAsTyped(typed: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == nil)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == nil)
}

@Test func doesNotRewriteTailOfNonWordToken() {
    #expect(Autocomplete.english.autocorrection(for: "5mins") == nil)
    #expect(Autocomplete.english.autocorrection(for: "@jsmith") == nil)
    #expect(Autocomplete.english.autocorrection(for: "user_naem") == nil)
    #expect(Autocomplete.english.autocorrection(for: "i.e") == nil)
    #expect(Autocomplete.english.autocorrection(for: "https://thays") == nil)
    // Opening quotes and brackets still introduce a standalone word.
    #expect(Autocomplete.english.autocorrection(for: "\"thays") == "that's")
    #expect(Autocomplete.english.autocorrection(for: "(teh") == "the")
    #expect(Autocomplete.english.autocorrection(for: "\"Teh") == "The")
    #expect(Autocomplete.english.autocorrection(for: "Ok. \"Teh") == "The")
}

@Test func lookupMatchesIndividualCalls() {
    for context in ["", "see th", "thays", "I met Bjorn", "teh", "blorp"] {
        let result = Autocomplete.english.lookup(for: context)
        #expect(result.suggestions == Autocomplete.english.suggestions(for: context))
        #expect(result.autocorrection == Autocomplete.english.autocorrection(for: context))
    }
}

@Test func longGibberishAndElongatedWordsStayFast() {
    let longGibberish = String(repeating: "qxzwjk", count: 8)
    let elongated = "no" + String(repeating: "o", count: 40)
    #expect(Autocomplete.english.autocorrection(for: longGibberish) == nil)
    #expect(Autocomplete.english.autocorrection(for: elongated) == nil)
}

@Test func correctsRareStartOfWord() {
    // "teh" starts "Tehran", but is far likelier to be "the".
    #expect(Autocomplete.english.contains("Tehran"))
    #expect(Autocomplete.english.autocorrection(for: "teh") == "the")
}

@Test func correctionFollowsTypedCapitals() {
    #expect(Autocomplete.english.autocorrection(for: "Thays") == "That's")
    #expect(Autocomplete.english.autocorrection(for: "THAYS") == "THAT'S")
    #expect(Autocomplete.english.autocorrection(for: "Ok. Teh") == "The")
    #expect(Autocomplete.english.autocorrection(for: "Im") == "I'm")
}

@Test func givesWordItsListedCapitals() {
    #expect(autocomplete.autocorrection(for: "i") == "I")
    #expect(autocomplete.autocorrection(for: "i'm") == "I'm")
    #expect(autocomplete.autocorrection(for: "monday") == "Monday")
    // "may" is listed both ways, so either is right.
    #expect(autocomplete.autocorrection(for: "may") == nil)
    #expect(autocomplete.autocorrection(for: "May") == nil)
    #expect(autocomplete.autocorrection(for: "MONDAY") == nil)
    #expect(Autocomplete.english.autocorrection(for: "i") == "I")
    #expect(Autocomplete.english.autocorrection(for: "iphone") == "iPhone")
    #expect(Autocomplete.english.autocorrection(for: "Iphone") == "iPhone")
}

@Test func skipsWordAutoCapitalizationWhenDisabled() {
    var small = autocomplete
    small.autoCapitalizesWords = false
    #expect(small.autocorrection(for: "i") == nil)
    #expect(small.autocorrection(for: "i'm") == nil)
    #expect(small.autocorrection(for: "monday") == nil)
    #expect(small.autocorrection(for: "im") == "i'm")
    #expect(small.autocorrection(for: "Im") == "I'm")
    #expect(small.suggestions(for: "mon") == ["monday", "money"])
    #expect(small.suggestions(for: "Mon") == ["Monday", "Money"])
    #expect(small.suggestions(for: "i") == ["i'm"])

    var english = Autocomplete.english
    english.autoCapitalizesWords = false
    #expect(english.autocorrection(for: "i") == nil)
    #expect(english.autocorrection(for: "i'm") == nil)
    #expect(english.autocorrection(for: "monday") == nil)
    #expect(english.autocorrection(for: "iphone") == nil)
    #expect(english.autocorrection(for: "im") == "i'm")
    #expect(english.autocorrection(for: "ive") == "i've")
    #expect(english.autocorrection(for: "dont") == "don't")
    #expect(english.autocorrection(for: "cant") == "can't")
    #expect(english.autocorrection(for: "teh") == "the")
    #expect(english.autocorrection(for: "thays") == "that's")
    #expect(english.autocorrection(for: "Im") == "I'm")
    #expect(english.autocorrection(for: "Thays") == "That's")
    #expect(english.autocorrection(for: "THAYS") == "THAT'S")
    #expect(english.suggestions(for: "i'") == ["i'm", "i've", "i'll"])
    #expect(english.suggestions(for: "I'") == ["I'm", "I've", "I'll"])
    #expect(!english.suggestions(for: "i").contains("I"))
    #expect(english.suggestions(for: "iP").first == "iPhone")

    for context in ["i", "im", "mon", "i'", "thays", "Im"] {
        let result = english.lookup(for: context)
        #expect(result.suggestions == english.suggestions(for: context))
        #expect(result.autocorrection == english.autocorrection(for: context))
    }
}

@Test func leavesDoubtfulCapitalsAsTyped() {
    // Listed all in capitals, but as often typed without them.
    #expect(Autocomplete.english.contains("OK"))
    #expect(Autocomplete.english.autocorrection(for: "ok") == nil)
    // Listed as "Np", the symbol of an element, which is too rare for two letters.
    #expect(Autocomplete.english.contains("Np"))
    #expect(Autocomplete.english.autocorrection(for: "np") == nil)
}

@Test func leavesApostropheStyleAsTyped() {
    #expect(Autocomplete.english.autocorrection(for: "don’t") == nil)
    #expect(Autocomplete.english.autocorrection(for: "I’m") == nil)
    #expect(!Autocomplete.english.suggestions(for: "don’t").contains("don't"))
    let curlyList = Autocomplete(words: ["don’t", "done", "I’ll", "in"])
    #expect(curlyList.autocorrection(for: "don't") == nil)
    #expect(curlyList.autocorrection(for: "don’t") == nil)
    #expect(!curlyList.suggestions(for: "don't").contains("don’t"))
}

@Test func leavesNameAsTyped() {
    // A capital the keyboard would not have put there marks a name.
    #expect(Autocomplete.english.autocorrection(for: "I met Bave") == nil)
    #expect(Autocomplete.english.suggestions(for: "I met Bave").contains("Have"))
    #expect(Autocomplete.english.autocorrection(for: "I met bave") == "have")
    #expect(Autocomplete.english.autocorrection(for: "I met. Bave") == "Have")
    // A missing apostrophe is not a matter of likelihood.
    #expect(Autocomplete.english.autocorrection(for: "I think Im") == "I'm")
}

@Test func neverCorrectsUserWords() {
    var autocomplete = Autocomplete.english
    #expect(autocomplete.autocorrection(for: "thays") == "that's")
    autocomplete.addUserWord("Thays")
    #expect(autocomplete.autocorrection(for: "thays") == nil)
    #expect(autocomplete.autocorrection(for: "Thays") == nil)
    #expect(!autocomplete.suggestions(for: "thays").contains("that's"))
    autocomplete.removeUserWord("thays")
    #expect(autocomplete.autocorrection(for: "thays") == "that's")
}

@Test func correctsToUserWords() {
    let autocomplete = Autocomplete(words: ["the"], userWords: ["Yiming"])
    #expect(autocomplete.autocorrection(for: "yimng") == "Yiming")
    #expect(autocomplete.autocorrection(for: "Yimign") == "Yiming")
    // It may be the start of the user's word.
    #expect(autocomplete.autocorrection(for: "yim") == nil)
}

@Test func userWordContractionMatchesWithoutApostrophe() {
    var autocomplete = Autocomplete.english
    autocomplete.addUserWord("y'all")
    #expect(autocomplete.autocorrection(for: "yall") == "y'all")
    #expect(autocomplete.autocorrection(for: "Yall") == "Y'all")
    #expect(autocomplete.nextCharacterWeights(for: "yal")["l"] != nil)
}

// MARK: - Next letter

/// Expects each letter's weight to be its share of the total of `shares`.
private func expectWeights(
    after context: String,
    in autocomplete: Autocomplete,
    shares: [Character: Double],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let weights = autocomplete.nextCharacterWeights(for: context)
    let total = shares.values.reduce(0, +)
    #expect(weights.keys.sorted() == shares.keys.sorted(), sourceLocation: sourceLocation)
    for (letter, share) in shares {
        #expect(abs((weights[letter] ?? 0) - share / total) < 1e-9, sourceLocation: sourceLocation)
    }
}

@Test func weighsNextLetterByHowCommonItsWordsAre() {
    // A word counts for one over ten more than its place in the list.
    let autocomplete = Autocomplete(words: ["tab", "tax", "Taxi", "to"])
    expectWeights(after: "ta", in: autocomplete, shares: ["b": 1 / 10, "x": 1 / 11 + 1 / 12])
    expectWeights(after: "see TA", in: autocomplete, shares: ["b": 1 / 10, "x": 1 / 11 + 1 / 12])
    expectWeights(after: "tax", in: autocomplete, shares: ["i": 1])
}

@Test func noNextLetterOutsideAWord() {
    #expect(autocomplete.nextCharacterWeights(for: "").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "the ").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "xyz").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "Monday").isEmpty)
}

@Test func nextLetterSkipsMissingApostrophe() {
    let autocomplete = Autocomplete(words: ["don't", "done", "I'll", "in"])
    // The apostrophe is still ahead, so "don't" counts once, by its "n".
    expectWeights(after: "do", in: autocomplete, shares: ["n": 1])
    expectWeights(after: "don", in: autocomplete, shares: ["t": 1 / 10, "e": 1 / 11])
    expectWeights(after: "i", in: autocomplete, shares: ["l": 1 / 12, "n": 1 / 13])
    expectWeights(after: "il", in: autocomplete, shares: ["l": 1])
    // With the apostrophe typed, only the words that have it there count.
    expectWeights(after: "I'", in: autocomplete, shares: ["l": 1])
    expectWeights(after: "don’", in: autocomplete, shares: ["t": 1])

    // Word lists using curly apostrophes behave the same way.
    let curlyList = Autocomplete(words: ["don’t", "done", "I’ll", "in"])
    expectWeights(after: "don", in: curlyList, shares: ["t": 1 / 10, "e": 1 / 11])
    expectWeights(after: "il", in: curlyList, shares: ["l": 1])
}

@Test func nextLetterCountsUserWords() {
    let autocomplete = Autocomplete(words: ["the"], userWords: ["Thx"])
    // A user's word counts as a common one does.
    expectWeights(after: "th", in: autocomplete, shares: ["e": 1 / 10, "x": 1 / 60])
}

@Test func nextLetterInEnglish() throws {
    let afterTha = Autocomplete.english.nextCharacterWeights(for: "tha")
    #expect(abs(afterTha.values.reduce(0, +) - 1) < 1e-9)
    #expect(afterTha.values.allSatisfy { $0 > 0 && $0 <= 1 })
    #expect(try #require(afterTha["t"]) > 0.5)
    #expect(afterTha["y"] == nil)
    #expect(Autocomplete.english.nextCharacterWeights(for: "that").max { $0.value < $1.value }?.key == "s")
    #expect(Autocomplete.english.nextCharacterWeights(for: "don").max { $0.value < $1.value }?.key == "t")
    #expect(Autocomplete.english.nextCharacterWeights(for: "q").max { $0.value < $1.value }?.key == "u")
}
