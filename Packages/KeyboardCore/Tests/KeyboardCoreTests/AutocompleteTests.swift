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

@Test func addingAKnownOrInvalidWordDoesNothing() {
    var autocomplete = autocomplete
    let addedKnown = autocomplete.addUserWord("The")
    let addedSingleLetter = autocomplete.addUserWord("x")
    let addedAlphanumeric = autocomplete.addUserWord("a1")
    let addedNew = autocomplete.addUserWord("thx")
    let addedDuplicate = autocomplete.addUserWord("THX")
    #expect(!addedKnown)
    #expect(!addedSingleLetter)
    #expect(!addedAlphanumeric)
    #expect(addedNew)
    #expect(!addedDuplicate)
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

@Test func suggestsCorrectionFirst() {
    #expect(autocomplete.suggestions(for: "teh") == ["the", "they"])
    #expect(autocomplete.suggestions(for: "Teh").first == "The")
    #expect(autocomplete.suggestions(for: "im") == ["I'm"])
    #expect(Autocomplete.english.suggestions(for: "thays").first == "that's")
    #expect(Autocomplete.english.suggestions(for: "thats") == ["that's"])
    #expect(Autocomplete.english.suggestions(for: "teh").first == "the")
}

@Test func fillsSpareRoomWithCorrectionAndCompletion() {
    #expect(Autocomplete.english.suggestions(for: "thay").prefix(2) == ["that", "that's"])
    #expect(Autocomplete.english.suggestions(for: "blorp").isEmpty)
}

@Test func completionsRankBeforeCorrections() {
    #expect(Autocomplete.english.suggestions(for: "tomor").first == "tomorrow")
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

@Test(arguments: [("cant", "can't"), ("wont", "won't")])
func prefersFarMoreCommonContractionOverListedWord(typed: String, expected: String) {
    #expect(Autocomplete.english.contains(typed))
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
}

private let transposedLetters: [(String, String)] = [
    ("teh", "the"), ("waht", "what"), ("taht", "that"), ("recieve", "receive"), ("becuase", "because"),
    ("thakns", "thanks"), ("keybaord", "keyboard"), ("laptpo", "laptop"),
]

private let nearbyWrongLetters: [(String, String)] = [
    ("thays", "that's"), ("thay", "that"), ("yhe", "the"), ("ghe", "the"), ("uou", "you"),
    ("sre", "are"), ("dor", "for"), ("gor", "for"), ("qas", "was"), ("vut", "but"), ("abd", "and"),
    ("definately", "definitely"), ("fuld", "fold"), ("fpld", "fold"), ("responsability", "responsibility"),
]

private let twoLetterAdjacentTypos: [(String, String)] = [
    ("mu", "my"), ("bu", "by"), ("ti", "to"), ("tp", "to"), ("tk", "to"), ("tl", "to"), ("om", "on"),
    ("ia", "is"), ("js", "is"), ("os", "is"), ("ir", "it"), ("iy", "it"), ("jt", "it"),
    ("ut", "it"), ("kt", "it"), ("jn", "in"), ("kn", "in"), ("lf", "of"),
    ("wr", "we"), ("mw", "me"), ("uo", "up"),
]

private let twoLetterSlangAndAbbreviations: [String] = [
    "dm", "gg", "gn", "ui", "ux", "ts", "ik", "ok", "np", "th", "yo",
    "ew", "aw", "mg", "mt", "ab", "bs", "af", "qt",
]

private let rareShortWordOverrides: [(String, String)] = [
    ("ans", "and"), ("fir", "for"), ("nit", "not"), ("mot", "not"),
    ("tine", "time"), ("thar", "that"), ("arr", "are"), ("bur", "but"),
]

private let wordSplitCorrections: [(String, String)] = [
    ("itwas", "it was"), ("inthere", "in there"), ("andthe", "and the"),
    ("inthe", "in the"), ("ofthe", "of the"), ("tothe", "to the"), ("thankyou", "thank you"),
    ("itbis", "it is"), ("andbthe", "and the"), ("innthe", "in the"),
    ("itvis", "it is"), ("itcis", "it is"), ("inmthe", "in the"),
]

private let missingLetters: [(String, String)] = [
    ("helo", "hello"), ("tomorow", "tomorrow"), ("tht", "that"), ("thnks", "thanks"),
    ("banna", "banana"), ("potao", "potato"), ("accomodate", "accommodate"), ("embarassing", "embarrassing"),
]

private let extraLetters: [(String, String)] = [
    ("helllo", "hello"), ("untill", "until"), ("foldd", "fold"), ("fyold", "fold"),
]

private let twoMistakes: [(String, String)] = [
    ("thsys", "that's"), ("gppd", "good"), ("thayss", "that's"),
]

@Test(arguments: transposedLetters + nearbyWrongLetters + missingLetters + extraLetters + twoMistakes)
func correctsMistyping(typed: String, expected: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == expected)
}

@Test(arguments: twoLetterAdjacentTypos)
func correctsTwoLetterAdjacentTypos(typed: String, expected: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == expected)
}

@Test func twoLetterCorrectionRespectsCapitalsAndUserWords() {
    #expect(Autocomplete.english.autocorrection(for: "Mu") == "My")
    #expect(Autocomplete.english.autocorrection(for: "Hi. Mu") == "My")
    #expect(Autocomplete.english.autocorrection(for: "I saw Mu") == nil)
    #expect(Autocomplete.english.autocorrection(for: "MU") == nil)
    #expect(Autocomplete.english.autocorrection(for: "Jt") == "It")
    #expect(Autocomplete.english.autocorrection(for: "I saw Jt") == nil)
    #expect(Autocomplete.english.autocorrection(for: "JT") == nil)
    #expect(Autocomplete.english.autocorrection(for: "OS") == nil)
    #expect(Autocomplete.english.autocorrection(for: "I use Os") == nil)

    var custom = Autocomplete.english
    custom.userWords = ["mu", "jt", "os"]
    #expect(custom.autocorrection(for: "mu") == nil)
    #expect(custom.autocorrection(for: "jt") == nil)
    #expect(custom.autocorrection(for: "os") == nil)
}

@Test(arguments: twoLetterSlangAndAbbreviations)
func leavesTwoLetterSlangAndAbbreviationsAsTyped(typed: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == nil)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == nil)
    #expect(Autocomplete.english.autocorrection(for: typed, isWordComplete: true) == nil)
}

@Test func rareShortPossessivesDoNotHijackTyposOrPrefixes() {
    #expect(Autocomplete.english.autocorrection(for: "js") == "is")
    #expect(Autocomplete.english.autocorrection(for: "ts") == nil)
    #expect(Autocomplete.english.autocorrection(for: "gs") == nil)
    #expect(Autocomplete.english.autocorrection(for: "ds") == nil)
    #expect(Autocomplete.english.autocorrection(for: "als") == nil)
    #expect(Autocomplete.english.autocorrection(for: "als", isWordComplete: true) == nil)
    #expect(Autocomplete.english.suggestions(for: "als").first == "also")
    #expect(Autocomplete.english.autocorrection(for: "lis") == nil)
    #expect(Autocomplete.english.autocorrection(for: "lis", isWordComplete: true) == nil)
    #expect(Autocomplete.english.suggestions(for: "lis").first == "list")
    // Common short contractions still expand.
    #expect(Autocomplete.english.autocorrection(for: "im") == "I'm")
    #expect(Autocomplete.english.autocorrection(for: "ive") == "I've")
    #expect(Autocomplete.english.autocorrection(for: "hes") == "he's")
    #expect(Autocomplete.english.autocorrection(for: "whos") == "who's")
    #expect(Autocomplete.english.autocorrection(for: "dont") == "don't")
}

@Test(arguments: rareShortWordOverrides)
func overridesUltraRareShortDictionaryWords(typed: String, expected: String) {
    #expect(Autocomplete.english.contains(typed))
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == expected)
}

@Test func rareShortWordOverrideRespectsCapitalsUserWordsAndNormalWords() {
    #expect(Autocomplete.english.autocorrection(for: "ANS") == nil)
    #expect(Autocomplete.english.autocorrection(for: "AMD") == nil)
    #expect(Autocomplete.english.autocorrection(for: "I saw Fir") == nil)
    #expect(Autocomplete.english.autocorrection(for: "I saw Tue") == nil)
    #expect(Autocomplete.english.autocorrection(for: "Ans") == "And")

    for normalWord in ["hum", "sew", "hoe", "goof", "tome", "wags"] {
        #expect(Autocomplete.english.autocorrection(for: normalWord) == nil)
    }

    var custom = Autocomplete.english
    custom.userWords = ["ans", "tine"]
    #expect(custom.autocorrection(for: "ans") == nil)
    #expect(custom.autocorrection(for: "tine") == nil)
}

@Test func commitTimeAutocorrectionBypassesPrefixSuppressionForUnknownWords() {
    let cases: [(String, String)] = [
        ("thr", "the"),
        ("gove", "give"),
        ("eith", "with"),
        ("hou", "you"),
        ("tou", "you"),
        ("becaus", "because"),
    ]
    for (typed, expected) in cases {
        #expect(Autocomplete.english.autocorrection(for: typed) == nil)
        #expect(Autocomplete.english.autocorrection(for: typed, isWordComplete: true) == expected)
        #expect(Autocomplete.english.autocorrection(for: "I said " + typed, isWordComplete: true) == expected)
    }

    // Known words, deliberate mid-sentence capitals, and prefixes with no good single-word fix stay untouched.
    #expect(Autocomplete.english.autocorrection(for: "mon", isWordComplete: true) == nil)
    #expect(Autocomplete.english.autocorrection(for: "th", isWordComplete: true) == nil)
    #expect(Autocomplete.english.autocorrection(for: "tomor", isWordComplete: true) == nil)
    #expect(Autocomplete.english.autocorrection(for: "I met Gove", isWordComplete: true) == nil)
    #expect(Autocomplete.english.autocorrection(for: "I saw Thr", isWordComplete: true) == nil)
}

@Test(arguments: wordSplitCorrections)
func splitsMissedSpacesAndBottomRowSpaceSlips(typed: String, expected: String) {
    #expect(Autocomplete.english.autocorrection(for: typed) == expected)
    #expect(Autocomplete.english.autocorrection(for: "I said " + typed) == expected)
}

@Test func wordSplittingRespectsCaseUserWordsAndCompounds() {
    #expect(Autocomplete.english.autocorrection(for: "Itwas") == "It was")
    #expect(Autocomplete.english.autocorrection(for: "ITWAS") == "IT WAS")
    #expect(Autocomplete.english.autocorrection(for: "I saw Itwas") == nil)

    for compound in ["frontend", "venmo", "hedgehogs", "jayden", "prolly", "worktree", "subagent", "tomor"] {
        #expect(Autocomplete.english.autocorrection(for: compound) == nil)
        #expect(Autocomplete.english.autocorrection(for: compound, isWordComplete: true) == nil)
    }

    var custom = Autocomplete.english
    custom.userWords = ["itwas", "itbis"]
    #expect(custom.autocorrection(for: "itwas") == nil)
    #expect(custom.autocorrection(for: "itbis") == nil)
}

@Test func preIndexedUserWordsStayInSyncAcrossMutations() {
    var custom = Autocomplete(words: ["the", "hello"])
    custom.userWords = ["Yiming", "y'all"]
    #expect(custom.contains("yiming"))
    #expect(custom.autocorrection(for: "yimng") == "Yiming")
    #expect(custom.autocorrection(for: "yall") == "y'all")

    custom.removeUserWord("yiming")
    #expect(!custom.contains("Yiming"))
    #expect(custom.autocorrection(for: "yimng") == nil)

    custom.addUserWord("blorp")
    #expect(custom.contains("blorp"))
    #expect(custom.autocorrection(for: "blorp") == nil)
    #expect(custom.autocorrection(for: "blrop") == "blorp")
}

private let listedWordsIncludingContractionHomographs = [
    "the", "that", "its", "were", "well", "ill", "id", "lets", "hell", "may", "May", "I", "don't",
]

private let distantUnknownTokens = [
    "blorp", "thx", "idk", "qwerty",
]

private let unlistedLegitimateWordsAndSlang = [
    "https", "das", "brrr", "aaaaa", "soooo", "heh", "ofc",
    "frontend", "venmo", "learnt", "dreamt",
    "hedgehogs", "defused", "wags", "definatly", "jayden", "prolly",
]

private let likelyWordPrefixes = [
    "th", "mon", "tomor", "hel", "becaus",
]

@Test(arguments: listedWordsIncludingContractionHomographs + distantUnknownTokens + unlistedLegitimateWordsAndSlang + likelyWordPrefixes)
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
}

@Test func correctsStandaloneWordAfterOpeningQuoteOrBracket() {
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

@Test func correctsCommonTypoOverRareWordPrefix() {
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
    #expect(autocomplete.autocorrection(for: "MONDAY") == nil)
    #expect(Autocomplete.english.autocorrection(for: "i") == "I")
    #expect(Autocomplete.english.autocorrection(for: "iphone") == "iPhone")
    #expect(Autocomplete.english.autocorrection(for: "Iphone") == "iPhone")
}

@Test func leavesWordListedInBothCasesAsTyped() {
    #expect(autocomplete.autocorrection(for: "may") == nil)
    #expect(autocomplete.autocorrection(for: "May") == nil)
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

@Test func leavesAllCapsAbbreviationAsTypedWhenLowercase() {
    #expect(Autocomplete.english.contains("OK"))
    #expect(Autocomplete.english.autocorrection(for: "ok") == nil)
}

@Test func leavesRareTwoLetterSymbolAsTypedWhenLowercase() {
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

@Test func leavesMidSentenceCapitalizedNameAsTyped() {
    #expect(Autocomplete.english.autocorrection(for: "I met Bave") == nil)
    #expect(Autocomplete.english.suggestions(for: "I met Bave").contains("Have"))
    #expect(Autocomplete.english.autocorrection(for: "I met bave") == "have")
    #expect(Autocomplete.english.autocorrection(for: "I met. Bave") == "Have")
}

@Test func restoresMissingApostropheEvenWhenMidSentenceCapitalized() {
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
}

@Test func leavesPrefixOfUserWordAsTyped() {
    let autocomplete = Autocomplete(words: ["the"], userWords: ["Yiming"])
    #expect(autocomplete.autocorrection(for: "yim") == nil)
}

@Test func userWordContractionMatchesWithoutApostrophe() {
    var autocomplete = Autocomplete.english
    autocomplete.addUserWord("y'all")
    #expect(autocomplete.autocorrection(for: "yall") == "y'all")
    #expect(autocomplete.autocorrection(for: "Yall") == "Y'all")
    #expect(autocomplete.nextCharacterWeights(for: "yal")["l"] != nil)
}

private let expectedUserWordRank = 50

private func rankWeight(_ rank: Int) -> Double {
    1 / Double(rank + 10)
}

private func expectNormalizedWeights(
    after context: String,
    in autocomplete: Autocomplete,
    relativeShares: [Character: Double],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let weights = autocomplete.nextCharacterWeights(for: context)
    let total = relativeShares.values.reduce(0, +)
    #expect(weights.keys.sorted() == relativeShares.keys.sorted(), sourceLocation: sourceLocation)
    for (letter, share) in relativeShares {
        #expect(abs((weights[letter] ?? 0) - share / total) < 1e-9, sourceLocation: sourceLocation)
    }
}

@Test func weighsNextLetterByHowCommonItsWordsAre() {
    let autocomplete = Autocomplete(words: ["tab", "tax", "Taxi", "to"])
    expectNormalizedWeights(after: "ta", in: autocomplete, relativeShares: ["b": rankWeight(0), "x": rankWeight(1) + rankWeight(2)])
    expectNormalizedWeights(after: "see TA", in: autocomplete, relativeShares: ["b": rankWeight(0), "x": rankWeight(1) + rankWeight(2)])
    expectNormalizedWeights(after: "tax", in: autocomplete, relativeShares: ["i": 1])
}

@Test func noNextLetterOutsideAWord() {
    #expect(autocomplete.nextCharacterWeights(for: "").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "the ").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "xyz").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "Monday").isEmpty)
}

@Test func nextLetterCountsContractionOnceBeforeApostrophe() {
    let autocomplete = Autocomplete(words: ["don't", "done", "I'll", "in"])
    expectNormalizedWeights(after: "do", in: autocomplete, relativeShares: ["n": 1])
}

@Test func nextLetterSkipsMissingApostrophe() {
    let autocomplete = Autocomplete(words: ["don't", "done", "I'll", "in"])
    expectNormalizedWeights(after: "don", in: autocomplete, relativeShares: ["t": rankWeight(0), "e": rankWeight(1)])
    expectNormalizedWeights(after: "i", in: autocomplete, relativeShares: ["l": rankWeight(2), "n": rankWeight(3)])
    expectNormalizedWeights(after: "il", in: autocomplete, relativeShares: ["l": 1])
}

@Test func nextLetterAfterTypedApostropheRequiresApostrophe() {
    let autocomplete = Autocomplete(words: ["don't", "done", "I'll", "in"])
    expectNormalizedWeights(after: "I'", in: autocomplete, relativeShares: ["l": 1])
    expectNormalizedWeights(after: "don’", in: autocomplete, relativeShares: ["t": 1])
}

@Test func nextLetterHandlesCurlyApostrophesInWordList() {
    let curlyList = Autocomplete(words: ["don’t", "done", "I’ll", "in"])
    expectNormalizedWeights(after: "don", in: curlyList, relativeShares: ["t": rankWeight(0), "e": rankWeight(1)])
    expectNormalizedWeights(after: "il", in: curlyList, relativeShares: ["l": 1])
}

@Test func nextLetterCountsUserWords() {
    let autocomplete = Autocomplete(words: ["the"], userWords: ["Thx"])
    expectNormalizedWeights(after: "th", in: autocomplete, relativeShares: ["e": rankWeight(0), "x": rankWeight(expectedUserWordRank)])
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
