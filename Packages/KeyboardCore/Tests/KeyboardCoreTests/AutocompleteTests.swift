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
    ("trybagain", "try again"), ("tryvagain", "try again"), ("trynagain", "try again"),
    ("thankbyou", "thank you"), ("thanknyou", "thank you"),
    ("goodbmorning", "good morning"), ("goodbnight", "good night"), ("goodvnight", "good night"),
    ("seebyou", "see you"), ("seevyou", "see you"), ("lovebyou", "love you"), ("missbyou", "miss you"),
    ("nobproblem", "no problem"), ("ofbcourse", "of course"), ("forbsure", "for sure"), ("notbsure", "not sure"),
    ("mybbad", "my bad"), ("allbgood", "all good"), ("soundsbgood", "sounds good"), ("prettybgood", "pretty good"),
    ("rightbnow", "right now"), ("justbnow", "just now"), ("makebsure", "make sure"), ("takebcare", "take care"),
    ("letbme", "let me"), ("tellbme", "tell me"), ("callbme", "call me"),
    ("textbme", "text me"), ("sendbme", "send me"), ("givebme", "give me"),
    ("arebyou", "are you"), ("canbyou", "can you"), ("willbyou", "will you"),
    ("howbare", "how are"), ("whatbare", "what are"),
    ("onbthe", "on the"), ("atbthe", "at the"), ("forbthe", "for the"), ("withbthe", "with the"),
    ("atbhome", "at home"), ("atbwork", "at work"), ("gobhome", "go home"), ("gobback", "go back"),
    ("getbback", "get back"), ("holdbon", "hold on"), ("checkbout", "check out"),
    ("needbhelp", "need help"), ("pleasebhelp", "please help"),
    ("nextbweek", "next week"), ("lastbnight", "last night"), ("talkbsoon", "talk soon"),
    ("sorrybabout", "sorry about"), ("neverbmind", "never mind"),
    ("ibthink", "I think"), ("ibwant", "I want"), ("ibknow", "I know"),
    ("ibneed", "I need"), ("ibcan", "I can"), ("ibam", "I am"),
    ("ablot", "a lot"), ("ablittle", "a little"), ("abgood", "a good"),
    ("inba", "in a"), ("haveba", "have a"), ("canbi", "can I"),
    ("dontbknow", "don't know"), ("cantbwait", "can't wait"),
    ("imbgood", "I'm good"), ("imbsorry", "I'm sorry"),
    ("didntbsee", "didn't see"), ("thatsbgood", "that's good"),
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
    #expect(Autocomplete.english.autocorrection(for: "Canbi") == "Can I")
    #expect(Autocomplete.english.autocorrection(for: "Dontbknow") == "Don't know")
    #expect(Autocomplete.english.autocorrection(for: "Ibthink") == "I think")
    #expect(Autocomplete.english.autocorrection(for: "comebback") == "comeback")
    #expect(Autocomplete.english.autocorrection(for: "goodnnight") == "goodnight")

    for compound in [
        "frontend", "venmo", "hedgehogs", "jayden", "prolly", "worktree", "subagent", "tomor",
        "airbnb", "codebase", "keycap", "icloud", "imessage", "facetime", "backspace", "spacebar",
    ] {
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

@Test func noNextLetterOutsideAWordStartOrDeadEndPrefix() {
    #expect(autocomplete.nextCharacterWeights(for: "th1").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "user_").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "https://").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "xyz").isEmpty)
    #expect(autocomplete.nextCharacterWeights(for: "Monday").isEmpty)
    #expect(Autocomplete(words: []).nextCharacterWeights(for: "").isEmpty)
}

@Test func wordStartNextCharacterWeightsAreConservativelyScaled() throws {
    let scale = Autocomplete.wordStartWeightScale
    for context in ["", "the ", "hello\n", "say \"", "("] {
        let weights = Autocomplete.english.nextCharacterWeights(for: context)
        let total = weights.values.reduce(0, +)
        #expect(abs(total - scale) < 1e-9)
        #expect(weights.values.allSatisfy { $0 > 0 && $0 < 0.2 })
        // Frequent English starters substantially outrank rare word-initial letters.
        let t = try #require(weights["t"])
        let a = try #require(weights["a"])
        let s = try #require(weights["s"])
        let i = try #require(weights["i"])
        let w = try #require(weights["w"])
        let o = try #require(weights["o"])
        let j = try #require(weights["j"])
        let z = try #require(weights["z"])
        let q = try #require(weights["q"])
        let x = try #require(weights["x"])
        for common in [t, a, s, i, w, o] {
            for rare in [j, z, q, x] {
                #expect(common > rare * 2)
            }
        }
    }

    // User words also contribute to word-start weights.
    let withUser = Autocomplete(words: ["the"], userWords: ["Zebra"])
    let startWeights = withUser.nextCharacterWeights(for: "")
    #expect(startWeights["t"] != nil)
    #expect(startWeights["z"] != nil)
    #expect(abs(startWeights.values.reduce(0, +) - scale) < 1e-9)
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

// MARK: - Phase 2: Bivariate Gaussian Spatial Decoding & Compact Trie Beam Search

private func centerTouches(for word: String, aspectRatio: Double = 1.0) -> [TouchPoint?] {
    word.map { character in
        guard var center = Autocomplete.keyCenter(for: character) else { return nil }
        center.keyAspectRatio = aspectRatio
        return center
    }
}

private func shiftedTouch(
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

@Test func gaussianSpatialCostDistinguishesBoundaryVsDeadCenterAndAspectRatio() {
    let jIdx = SpatialKeyModel.letterIndex(for: UInt8(ascii: "j"))!
    let iIdx = SpatialKeyModel.letterIndex(for: UInt8(ascii: "i"))!

    let deadCenterJ = Autocomplete.keyCenter(for: "j")!
    let boundaryJNearI = shiftedTouch(from: "j", toward: "i", fraction: 0.45)

    let centerTable = SpatialKeyModel.WordCostTable(typed: Array("jt".utf8), touches: [deadCenterJ, Autocomplete.keyCenter(for: "t")])
    let boundaryTable = SpatialKeyModel.WordCostTable(typed: Array("jt".utf8), touches: [boundaryJNearI, Autocomplete.keyCenter(for: "t")])

    // Tapping near the j|i boundary incurs a much smaller spatial cost for 'i' than tapping dead-center on 'j'.
    #expect(boundaryTable.pureDelta(at: 0, forLetterIndex: iIdx) < centerTable.pureDelta(at: 0, forLetterIndex: iIdx) * 0.25)
    #expect(boundaryTable.beamCost(at: 0, forLetterIndex: iIdx) < centerTable.beamCost(at: 0, forLetterIndex: iIdx) * 0.4)
    #expect(centerTable.pureDelta(at: 0, forLetterIndex: jIdx) == 0)

    // Anisotropic aspect ratio: in portrait (tall keys, r = 1.35), horizontal 0.5u offset costs less than vertical 0.5u;
    // in landscape (wide keys, r = 0.525), vertical 0.5u offset costs less than horizontal 0.5u.
    let gCenter = Autocomplete.keyCenter(for: "g")!
    let gIdx = SpatialKeyModel.letterIndex(for: UInt8(ascii: "g"))!
    let portraitH = SpatialKeyModel.gaussianNLL(touch: TouchPoint(x: gCenter.x + 0.5, y: gCenter.y, keyAspectRatio: 1.35), letterIndex: gIdx)
    let portraitV = SpatialKeyModel.gaussianNLL(touch: TouchPoint(x: gCenter.x, y: gCenter.y + 0.5, keyAspectRatio: 1.35), letterIndex: gIdx)
    #expect(portraitH < portraitV)

    let landscapeH = SpatialKeyModel.gaussianNLL(touch: TouchPoint(x: gCenter.x + 0.5, y: gCenter.y, keyAspectRatio: 0.525), letterIndex: gIdx)
    let landscapeV = SpatialKeyModel.gaussianNLL(touch: TouchPoint(x: gCenter.x, y: gCenter.y + 0.5, keyAspectRatio: 0.525), letterIndex: gIdx)
    #expect(landscapeV < landscapeH)
}

@Test func realWordBoundaryDisambiguationRespectsDeadCenterVsEdgeTaps() {
    for aspect in [1.0, 1.35, 0.525] {
        // Dead-center "tine" resists unwanted real-word rewriting across square, portrait, and landscape.
        let deadCenterTine = centerTouches(for: "tine", aspectRatio: aspect)
        #expect(Autocomplete.english.autocorrection(for: "tine", touchPoints: deadCenterTine) == nil)

        // Tapping 'n' near the 'm' boundary flips "tine" -> "time".
        var boundaryTine = deadCenterTine
        boundaryTine[2] = shiftedTouch(from: "n", toward: "m", fraction: 0.42, aspectRatio: aspect)
        #expect(Autocomplete.english.autocorrection(for: "tine", touchPoints: boundaryTine) == "time")

        // Dead-center "on" stays "on".
        let deadCenterOn = centerTouches(for: "on", aspectRatio: aspect)
        #expect(Autocomplete.english.autocorrection(for: "on", touchPoints: deadCenterOn) == nil)

        // Tapping 'o' right next to the 'i' boundary flips "on" -> "in", while "in" near 'o' stays "in".
        // Landscape keys are ~2x wider horizontally, so the same physical edge distance is a tighter fraction.
        let onEdgeFraction = aspect < 0.75 ? 0.49 : 0.48
        var boundaryOn = deadCenterOn
        boundaryOn[0] = shiftedTouch(from: "o", toward: "i", fraction: onEdgeFraction, aspectRatio: aspect)
        #expect(Autocomplete.english.autocorrection(for: "on", touchPoints: boundaryOn) == "in")

        var boundaryIn = centerTouches(for: "in", aspectRatio: aspect)
        boundaryIn[0] = shiftedTouch(from: "i", toward: "o", fraction: onEdgeFraction, aspectRatio: aspect)
        #expect(Autocomplete.english.autocorrection(for: "in", touchPoints: boundaryIn) == nil)
    }

    // "hum" dead-center stays "hum", while 'u' tapped near 'i' becomes "him".
    let deadCenterHum = centerTouches(for: "hum")
    #expect(Autocomplete.english.autocorrection(for: "hum", touchPoints: deadCenterHum) == nil)
    var boundaryHum = deadCenterHum
    boundaryHum[1] = shiftedTouch(from: "u", toward: "i", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "hum", touchPoints: boundaryHum) == "him")

    // "jt" -> "it" works both at the j|i boundary and dead-center (unknown word).
    var boundaryJt = centerTouches(for: "jt")
    boundaryJt[0] = shiftedTouch(from: "j", toward: "i", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "jt", touchPoints: boundaryJt) == "it")
    #expect(Autocomplete.english.autocorrection(for: "jt", touchPoints: centerTouches(for: "jt")) == "it")

    // Respects user words, all-caps, and deliberate mid-sentence capitals.
    var boundaryTine = centerTouches(for: "tine")
    boundaryTine[2] = shiftedTouch(from: "n", toward: "m", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "TINE", touchPoints: boundaryTine) == nil)
    #expect(Autocomplete.english.autocorrection(for: "I saw Tine", touchPoints: boundaryTine) == nil)
    var custom = Autocomplete.english
    custom.userWords = ["tine"]
    #expect(custom.autocorrection(for: "tine", touchPoints: boundaryTine) == nil)
}

@Test func spatialTouchLocationDisambiguatesCompetingNeighbors() {
    // "sone" has competing single-edit neighbors "done" (s->d) and "some" (n->m).
    var sNearD = centerTouches(for: "sone")
    sNearD[0] = shiftedTouch(from: "s", toward: "d", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "sone", touchPoints: sNearD) == "done")

    var nNearM = centerTouches(for: "sone")
    nNearM[2] = shiftedTouch(from: "n", toward: "m", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "sone", touchPoints: nNearM) == "some")
}

@Test func diagonalRowTwoToRowOneNeighborsDecodeContinuously() {
    // Diagonal neighbors sit at 1.414u (beyond Phase 1's 1.2u hard cutoff) and decode cleanly with spatial touches.
    var bNearG = centerTouches(for: "bood")
    bNearG[0] = shiftedTouch(from: "b", toward: "g", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "bood", touchPoints: bNearG) == "good")

    var zNearA = centerTouches(for: "znd")
    zNearA[0] = shiftedTouch(from: "z", toward: "a", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "znd", touchPoints: zNearA) == "and")

    var nNearH = centerTouches(for: "nello")
    nNearH[0] = shiftedTouch(from: "n", toward: "h", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "nello", touchPoints: nNearH) == "hello")

    var mNearL = centerTouches(for: "mook")
    mNearL[0] = shiftedTouch(from: "m", toward: "l", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "mook", touchPoints: mNearL) == "look")

    var cNearD = centerTouches(for: "cown")
    cNearD[0] = shiftedTouch(from: "c", toward: "d", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "cown", touchPoints: cNearD) == "down")

    var fNearV = centerTouches(for: "fery")
    fNearV[0] = shiftedTouch(from: "f", toward: "v", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "fery", touchPoints: fNearV) == "very")
}

@Test func trieBeamSearchRecoversMultiErrorCombinations() {
    // Transposition + spatial slip (missed by Phase 1's flat 1-2 edit enumeration).
    #expect(Autocomplete.english.autocorrection(for: "tahr") == "that")
    #expect(Autocomplete.english.autocorrection(for: "freinf") == "friend")
    #expect(Autocomplete.english.autocorrection(for: "thakms") == "thanks")
    #expect(Autocomplete.english.autocorrection(for: "becuasr") == "because")

    // Transposition + boundary spatial slip beats a 1-edit alternative ("wahy" -> "what" over "way").
    var wahyNearT = centerTouches(for: "wahy")
    wahyNearT[3] = shiftedTouch(from: "y", toward: "t", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "wahy", touchPoints: wahyNearT) == "what")

    // Omission + spatial slip.
    #expect(Autocomplete.english.autocorrection(for: "tomoroe") == "tomorrow")
    var thnkaNearS = centerTouches(for: "thnka")
    thnkaNearS[4] = shiftedTouch(from: "a", toward: "s", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "thnka", touchPoints: thnkaNearS) == "thanks")

    // Spatial boundary evidence can unlock a 2-edit candidate over a weaker 1-edit candidate.
    var fuldNearC = centerTouches(for: "fuld")
    fuldNearC[0] = shiftedTouch(from: "f", toward: "c", fraction: 0.48)
    #expect(Autocomplete.english.autocorrection(for: "fuld") == "fold")
    #expect(Autocomplete.english.autocorrection(for: "fuld", touchPoints: fuldNearC) == "could")
}

@Test func compactTrieFootprintStaysWithinExtensionMemoryBudget() {
    #expect(Autocomplete.english.trieNodeCount > 50_000)
    #expect(Autocomplete.english.trieMemoryFootprintBytes < 8_000_000)
}

@Test func spatialNextCharacterWeightsBlendPlausibleNeighborPrefix() throws {
    // Dead-center 'j' only expands letters continuing "j..." (u, o, a, e), not 't' or 'n'.
    let deadCenterJ = Autocomplete.english.nextCharacterWeights(
        for: "j",
        touchPoints: [Autocomplete.keyCenter(for: "j")]
    )
    #expect(deadCenterJ["t"] == nil)
    #expect(deadCenterJ["n"] == nil)

    // When 'j' was tapped near the 'i' boundary, likely continuations of "i" ('t', 'n', 's')
    // are also boosted so the second tap still gets expanded targets for "it" / "in" / "is".
    let jNearI = shiftedTouch(from: "j", toward: "i", fraction: 0.45)
    let blended = Autocomplete.english.nextCharacterWeights(for: "j", touchPoints: [jNearI])
    #expect(try #require(blended["t"]) > 0.08)
    #expect(try #require(blended["n"]) > 0.15)
    #expect(try #require(blended["s"]) > 0.07)
    #expect(blended["y"] == nil)
}

@Test func spatialSpaceSlipChecksProximityToSpacebar() {
    let bCenter = Autocomplete.keyCenter(for: "b")!
    let bottomOfB = TouchPoint(x: bCenter.x, y: 2.90, keyAspectRatio: 1.35)
    let centerOfB = TouchPoint(x: bCenter.x, y: 2.50, keyAspectRatio: 1.35)
    let topOfB = TouchPoint(x: bCenter.x, y: 2.05, keyAspectRatio: 1.35)

    // Lower taps on 'b' (near row 3 spacebar) incur much lower space-slip cost than center or top taps.
    let bottomCost = SpatialKeyModel.spaceSlipCost(forLetterByte: UInt8(ascii: "b"), touch: bottomOfB)
    let centerCost = SpatialKeyModel.spaceSlipCost(forLetterByte: UInt8(ascii: "b"), touch: centerOfB)
    let topCost = SpatialKeyModel.spaceSlipCost(forLetterByte: UInt8(ascii: "b"), touch: topOfB)
    #expect(bottomCost < centerCost * 0.5)
    #expect(centerCost < topCost)

    // "trybagain" maps to "try again" when 'b' is tapped near spacebar or dead-center,
    // and resists space-slip splitting when 'b' was tapped at the top edge near 'g'/'h'.
    var nearSpaceTouches = centerTouches(for: "trybagain", aspectRatio: 1.35)
    nearSpaceTouches[3] = bottomOfB
    #expect(Autocomplete.english.autocorrection(for: "trybagain", touchPoints: nearSpaceTouches) == "try again")
    #expect(Autocomplete.english.autocorrection(for: "Trybagain", touchPoints: nearSpaceTouches) == "Try again")
    #expect(Autocomplete.english.autocorrection(for: "TRYBAGAIN", touchPoints: nearSpaceTouches) == "TRY AGAIN")
    #expect(Autocomplete.english.autocorrection(for: "I saw Trybagain", touchPoints: nearSpaceTouches) == nil)

    let deadCenterTouches = centerTouches(for: "trybagain", aspectRatio: 1.35)
    #expect(Autocomplete.english.autocorrection(for: "trybagain", touchPoints: deadCenterTouches) == "try again")

    var topEdgeTouches = centerTouches(for: "trybagain", aspectRatio: 1.35)
    topEdgeTouches[3] = topOfB
    #expect(Autocomplete.english.autocorrection(for: "trybagain", touchPoints: topEdgeTouches) == nil)
}

@Test func spaceWeightReflectsCompleteWordLikelihood() {
    #expect(Autocomplete.english.spaceWeight(for: "") == 0)
    #expect(Autocomplete.english.spaceWeight(for: "try ") == 0)
    #expect(Autocomplete.english.spaceWeight(for: "hel") == 0)
    #expect(Autocomplete.english.spaceWeight(for: "tomor") == 0)
    #expect(Autocomplete.english.spaceWeight(for: "blorp") == 0)
    #expect(Autocomplete.english.spaceWeight(for: "user_try") == 0)

    #expect(Autocomplete.english.spaceWeight(for: "try") > 0.45)
    #expect(Autocomplete.english.spaceWeight(for: "hello") == 1.0)
    #expect(Autocomplete.english.spaceWeight(for: "dont") == 1.0)
    #expect(Autocomplete.english.spaceWeight(for: "ca") < 0.02)

    var custom = Autocomplete.english
    custom.addUserWord("blorp")
    #expect(custom.spaceWeight(for: "blorp") == 1.0)
}
