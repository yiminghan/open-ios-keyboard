import Foundation
import Testing
@testable import KeyboardCore

private func centerTouches(for word: String, aspectRatio: Double = 1.35) -> [TouchPoint?] {
    word.map { ch in
        guard var center = Autocomplete.keyCenter(for: ch) else { return nil }
        center.keyAspectRatio = aspectRatio
        return center
    }
}

private func shiftedTouch(
    from base: Character,
    toward target: Character,
    fraction: Double,
    aspectRatio: Double = 1.35
) -> TouchPoint {
    let a = Autocomplete.keyCenter(for: base)!
    let b = Autocomplete.keyCenter(for: target)!
    return TouchPoint(
        x: a.x + (b.x - a.x) * fraction,
        y: a.y + (b.y - a.y) * fraction,
        keyAspectRatio: aspectRatio
    )
}

// MARK: - Binary Round-Trip, Validation & Graceful Degradation

@Test func binaryRoundTripAndValidation() throws {
    let vocab = ["the", "to", "in", "on", "let", "me", "know", "I", "I'm", "Monday", "iPhone"]
    let hash = EnglishLanguageModel.vocabHash(forNormalizedKeys: vocab.map { $0.lowercased() })
    let bos = UInt16(vocab.count)

    let data = EnglishLanguageModel.serialize(
        vocabCount: vocab.count,
        vocabHash: hash,
        unigrams: [
            .init(wordID: 0, probability: 0.20, backoffAlpha: 0.5),
            .init(wordID: 1, probability: 0.15, backoffAlpha: 0.6),
            .init(wordID: 2, probability: 0.10, backoffAlpha: 0.7),
            .init(wordID: 3, probability: 0.08, backoffAlpha: 0.7),
            .init(wordID: 4, probability: 0.05, backoffAlpha: 0.4),
            .init(wordID: 5, probability: 0.06, backoffAlpha: 0.3),
            .init(wordID: 6, probability: 0.04, backoffAlpha: 0.8),
            .init(wordID: 7, probability: 0.12, backoffAlpha: 0.5),
            .init(wordID: 8, probability: 0.08, backoffAlpha: 0.6),
            .init(wordID: 9, probability: 0.06, backoffAlpha: 0.8),
            .init(wordID: 10, probability: 0.06, backoffAlpha: 0.8),
        ],
        bosBackoffAlpha: 0.5,
        bigrams: [
            .init(w1: bos, w2: 7, probability: 0.40),
            .init(w1: bos, w2: 0, probability: 0.25),
            .init(w1: bos, w2: 10, probability: 0.15),
            .init(w1: 4, w2: 5, probability: 0.70), // let -> me
            .init(w1: 5, w2: 1, probability: 0.35), // me -> to
            .init(w1: 5, w2: 6, probability: 0.20), // me -> know
        ],
        trigrams: [
            .init(w1: 4, w2: 5, w3: 6, probability: 0.80), // let me -> know
        ]
    )

    // File mmap round-trip
    let tmpURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("oklm-roundtrip-\(UUID().uuidString).bin")
    try data.write(to: tmpURL)
    defer { try? FileManager.default.removeItem(at: tmpURL) }

    let loaded = try EnglishLanguageModel(contentsOf: tmpURL, expectedVocabHash: hash)
    #expect(loaded.vocabCount == vocab.count)
    #expect(loaded.bosID == bos)
    #expect(loaded.vocabHash == hash)
    #expect(loaded.bigramCount == 6)
    #expect(loaded.trigramContextCount == 1)
    #expect(loaded.trigramCount == 1)

    // Exact quantized probability recovery
    #expect(abs(loaded.unigramNegLog10Prob(wordID: 0) - (-log10(0.20))) < 0.001)
    #expect(abs(loaded.bigramNegLog10Prob(w1: 4, w2: 5) - (-log10(0.70))) < 0.001)
    // Backoff bigram when absent
    let expectedBackoff = -log10(0.5) + (-log10(0.08))
    #expect(abs(loaded.bigramNegLog10Prob(w1: 0, w2: 3) - expectedBackoff) < 0.002)
    // Trigram overrides bigram and penalizes backed-off followers via alpha3
    let triKnow = loaded.conditionalNegLog10Prob(wordID: 6, w1: 4, w2: 5)
    let triTo = loaded.conditionalNegLog10Prob(wordID: 1, w1: 4, w2: 5)
    #expect(abs(triKnow - (-log10(0.80))) < 0.001)
    #expect(triKnow < triTo)

    let followers = loaded.topFollowers(w1: 4, w2: 5, limit: 3)
    #expect(followers.first?.wordID == 6)

    // Hash mismatch throws cleanly
    #expect(throws: EnglishLanguageModel.LoadError.vocabHashMismatch(expected: hash ^ 1, actual: hash)) {
        _ = try EnglishLanguageModel(data: data, expectedVocabHash: hash ^ 1)
    }

    // Corrupt magic / truncated data throws malformed
    #expect(throws: EnglishLanguageModel.LoadError.self) {
        _ = try EnglishLanguageModel(data: Data("NOPE".utf8))
    }
    #expect(throws: EnglishLanguageModel.LoadError.self) {
        _ = try EnglishLanguageModel(data: data.prefix(20))
    }

    // Mismatched vocabCount degrades cleanly to nil in Autocomplete
    let mismatchedAutocomplete = Autocomplete(words: ["only", "two"], languageModel: loaded)
    #expect(mismatchedAutocomplete.languageModel == nil)
    #expect(mismatchedAutocomplete.nextWordPredictions(for: "").isEmpty)
}

@Test func bundledEnglishLanguageModelLoadsAndFitsBudget() throws {
    let lm = try #require(Autocomplete.english.languageModel)
    #expect(lm.vocabCount == 50_000)
    #expect(lm.byteCount <= 4 * 1024 * 1024)
    #expect(lm.bigramCount > 100_000)
    #expect(lm.trigramContextCount > 10_000)
    #expect(lm.trigramCount > 50_000)
}

// MARK: - LeftContext Extraction

@Test func leftContextExtractsBoundariesContractionsAndOOV() throws {
    let vocab = ["let", "me", "know", "I", "don't", "hey", "are", "you", "say", "hi"]
    let idByKey = Dictionary(uniqueKeysWithValues: vocab.enumerated().map { ($0.element.lowercased(), UInt16($0.offset)) })
    let bos = UInt16(vocab.count)
    func lookup(_ sub: Substring) -> UInt16? {
        idByKey[sub.lowercased().replacingOccurrences(of: "’", with: "'")]
    }

    // Empty and hard sentence boundaries
    #expect(LeftContext.extract(from: "", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: bos, w1: nil, boundary: .sentenceStart))
    #expect(LeftContext.extract(from: "Hi. ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: bos, w1: nil, boundary: .sentenceStart))
    #expect(LeftContext.extract(from: "Hi! ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: bos, w1: nil, boundary: .sentenceStart))
    #expect(LeftContext.extract(from: "Hi? ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: bos, w1: nil, boundary: .sentenceStart))
    #expect(LeftContext.extract(from: "Hi\n", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: bos, w1: nil, boundary: .sentenceStart))
    #expect(LeftContext.extract(from: "Say \"hi.\" ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: bos, w1: nil, boundary: .sentenceStart))

    // Clause boundaries reset history without bridging across punctuation
    #expect(LeftContext.extract(from: "Hey, ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: nil, w1: nil, boundary: .clauseStart))
    #expect(LeftContext.extract(from: "Hey; ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: nil, w1: nil, boundary: .clauseStart))
    #expect(LeftContext.extract(from: "Hey: ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: nil, w1: nil, boundary: .clauseStart))
    #expect(LeftContext.extract(from: "Hey, are ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["are"], w1: nil, boundary: .none))

    // Straight and curly apostrophe contractions
    #expect(LeftContext.extract(from: "I don't ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["don't"], w1: idByKey["i"], boundary: .none))
    #expect(LeftContext.extract(from: "I don’t ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["don't"], w1: idByKey["i"], boundary: .none))

    // Sentence-initial first word gets w1 = BOS
    #expect(LeftContext.extract(from: "Let ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["let"], w1: bos, boundary: .none))
    #expect(LeftContext.extract(from: "Hi. Let ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["let"], w1: bos, boundary: .none))

    // Two preceding words
    #expect(LeftContext.extract(from: "Let me ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["me"], w1: idByKey["let"], boundary: .none))

    // OOV and non-word tokens
    #expect(LeftContext.extract(from: "blorp ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: nil, w1: nil, boundary: .none))
    #expect(LeftContext.extract(from: "blorp me ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["me"], w1: nil, boundary: .none))
    #expect(LeftContext.extract(from: "abc123 ", bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: nil, w1: nil, boundary: .none))

    // Before a partial word with opening quote
    let quoted = "say \"kn"
    let typed = Autocomplete.partialWord(in: quoted)
    #expect(LeftContext.extract(in: quoted, before: typed.startIndex, bosID: bos, lookupWordID: lookup)
        == LeftContext(w2: idByKey["say"], w1: bos, boundary: .none))
}

// MARK: - Contextual Tie-Breakers & Bidirectional Real-Word Fixes

@Test func contextualTieBreakersDisambiguateUnknownWords() {
    // "sone" has equal-distance single-edit neighbors "some" and "done".
    #expect(Autocomplete.english.autocorrection(for: "I want sone") == "some")
    #expect(Autocomplete.english.autocorrection(for: "get it sone") == "done")
    #expect(Autocomplete.english.autocorrection(for: "already sone") == "done")

    // "knwo" / "kniw" after "let me " -> "know"
    #expect(Autocomplete.english.autocorrection(for: "let me knwo") == "know")

    // Contextual prefix completion re-ranking
    #expect(Autocomplete.english.suggestions(for: "thank y").first == "you")
    #expect(Autocomplete.english.suggestions(for: "based o").first == "on")
    #expect(Autocomplete.english.suggestions(for: "let me k").first == "know")
}

@Test func bidirectionalBoundaryRealWordFixesWithContext() {
    // "based in" with 'i' tapped near 'o' flips to "based on", even though unigram "in" > "on"!
    var basedInNearO = centerTouches(for: "in")
    basedInNearO[0] = shiftedTouch(from: "i", toward: "o", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "based in", touchPoints: basedInNearO) == "on")

    // Dead-center "based in" MUST NEVER be rewritten!
    #expect(Autocomplete.english.autocorrection(for: "based in", touchPoints: centerTouches(for: "in")) == nil)

    // Conversely, "interested on" with 'o' near 'i' flips to "interested in", while dead-center stays untouched.
    var interestedOnNearI = centerTouches(for: "on")
    interestedOnNearI[0] = shiftedTouch(from: "o", toward: "i", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "interested on", touchPoints: interestedOnNearI) == "in")
    #expect(Autocomplete.english.autocorrection(for: "interested on", touchPoints: centerTouches(for: "on")) == nil)

    // "going go" with 'g' tapped near adjacent 't' flips to "going to", while dead-center stays untouched.
    var goingGoNearT = centerTouches(for: "go")
    goingGoNearT[0] = shiftedTouch(from: "g", toward: "t", fraction: 0.45)
    #expect(Autocomplete.english.autocorrection(for: "going go", touchPoints: goingGoNearT) == "to")
    #expect(Autocomplete.english.autocorrection(for: "going go", touchPoints: centerTouches(for: "go")) == nil)
}

// MARK: - Next-Word Prediction & Conversational Hit-Rate Evaluation

@Test func nextWordPredictionsOnEverydayPhrases() {
    #expect(Autocomplete.english.nextWordPredictions(for: "").count == 3)
    #expect(Autocomplete.english.nextWordPredictions(for: "let me ", limit: 5).contains("know"))
    #expect(Autocomplete.english.nextWordPredictions(for: "on my ").first == "way")
    #expect(Autocomplete.english.nextWordPredictions(for: "I don't ").first == "know")
    #expect(Autocomplete.english.nextWordPredictions(for: "I don’t ").first == "know")
    #expect(Autocomplete.english.nextWordPredictions(for: "going to ").first == "be")
    #expect(Autocomplete.english.nextWordPredictions(for: "a lot ").first == "of")
    #expect(Autocomplete.english.nextWordPredictions(for: "thank ").first == "you")
    #expect(Autocomplete.english.nextWordPredictions(for: "how are ").first == "you")
    #expect(Autocomplete.english.nextWordPredictions(for: "based ").first == "on")

    // No next-word predictions mid-word or directly after non-whitespace punctuation
    #expect(Autocomplete.english.nextWordPredictions(for: "let").isEmpty)
    #expect(Autocomplete.english.nextWordPredictions(for: "let.").isEmpty)
    #expect(Autocomplete.english.nextWordPredictions(for: "blorp ").isEmpty)
}

@Test func conversationalNextWordTop3HitRate() {
    let sentences = [
        "I don't know what to do",
        "Let me know when you are on my way",
        "Thank you so much for your help",
        "How are you doing today",
        "It is going to be a lot of fun",
        "See you later at the station",
        "I'm not sure if I can make it",
        "Sounds good to me",
        "Can you please send me the link",
        "I will be there in a few minutes",
        "That makes a lot of sense",
        "I have been working on this for a while",
        "Let's get together for lunch next week",
        "I think we should go home now",
        "Do you want to grab some coffee",
    ]
    var hits = 0
    var total = 0
    for sentence in sentences {
        let tokens = sentence.split(separator: " ").map(String.init)
        var prefix = ""
        for token in tokens {
            let preds = Autocomplete.english.nextWordPredictions(for: prefix, limit: 3)
                .map { $0.lowercased() }
            if !prefix.isEmpty {
                total += 1
                if preds.contains(token.lowercased()) {
                    hits += 1
                }
            }
            prefix += token + " "
        }
    }
    let hitRate = Double(hits) / Double(max(total, 1))
    // Expect strong top-3 hit rate on everyday conversational English (>= 30%).
    #expect(hitRate >= 0.30, "Top-3 conversational next-word hit rate was \(hits)/\(total) (\(hitRate))")
}

// MARK: - LatinInputMethod Integration (Shift, Punctuation, userWordAction, Predictive Text Toggle)

@Test func latinInputMethodNextWordCasingAndShiftInteraction() throws {
    let vocab = ["the", "i", "I'm", "Monday", "iPhone", "hello"]
    // Build a small synthetic LM where BOS predicts ["the", "I'm", "iPhone"] and "hello" predicts ["Monday", "the", "iPhone"].
    let normalized = ["the", "i", "i'm", "monday", "iphone", "hello"]
    let hash = EnglishLanguageModel.vocabHash(forNormalizedKeys: normalized)
    let bos = UInt16(vocab.count)
    let lm = try EnglishLanguageModel(
        vocabCount: vocab.count,
        vocabHash: hash,
        unigrams: [
            .init(wordID: 0, probability: 0.25),
            .init(wordID: 1, probability: 0.20),
            .init(wordID: 2, probability: 0.15),
            .init(wordID: 3, probability: 0.15),
            .init(wordID: 4, probability: 0.15),
            .init(wordID: 5, probability: 0.10),
        ],
        bigrams: [
            .init(w1: bos, w2: 0, probability: 0.50),
            .init(w1: bos, w2: 2, probability: 0.30),
            .init(w1: bos, w2: 4, probability: 0.20),
            .init(w1: 5, w2: 3, probability: 0.50),
            .init(w1: 5, w2: 0, probability: 0.30),
            .init(w1: 5, w2: 4, probability: 0.20),
        ]
    )
    let ac = Autocomplete(words: vocab, languageModel: lm)

    var method = LatinInputMethod(layout: .englishQWERTY)
    method.traits.autocapitalization = .sentences
    method.autocomplete = ac
    _ = method.handle(.contextChanged, context: InputContext(textBefore: "", time: 1))

    // Start of sentence: shift is .on -> "The", "I'm", "iPhone" (brand casing preserved!)
    #expect(method.shift == .on)
    #expect(method.state.wordSuggestions?.words == ["The", "I'm", "iPhone"])

    // Tap Shift to turn shift .off -> "the", "I'm", "iPhone"
    _ = method.handle(.key(.shift), context: InputContext(textBefore: "", time: 2))
    #expect(method.shift == .off)
    #expect(method.state.wordSuggestions?.words == ["the", "I'm", "iPhone"])

    // Double-tap Shift to .locked -> "THE", "I'M", "IPHONE"
    _ = method.handle(.key(.shift), context: InputContext(textBefore: "", time: 3))
    _ = method.handle(.key(.shift), context: InputContext(textBefore: "", time: 3.1))
    #expect(method.shift == .locked)
    #expect(method.state.wordSuggestions?.words == ["THE", "I'M", "IPHONE"])

    // Tap Shift off, then disable autoCapitalizesWords -> lowercase listed words when shift .off
    _ = method.handle(.key(.shift), context: InputContext(textBefore: "", time: 4))
    #expect(method.shift == .off)
    var lowerAC = ac
    lowerAC.autoCapitalizesWords = false
    method.autocomplete = lowerAC
    #expect(method.state.wordSuggestions?.words == ["the", "i'm", "iphone"])

    // Accept a next-word prediction and join trailing punctuation seamlessly
    method.autocomplete = ac
    var text = "hello "
    _ = method.handle(.contextChanged, context: InputContext(textBefore: text, time: 5))
    #expect(method.shift == .off)
    #expect(method.state.wordSuggestions?.words == ["Monday", "the", "iPhone"])

    let acceptEdits = method.handle(.suggestion("Monday"), context: InputContext(textBefore: text, time: 6))
    text = acceptEdits.applied(to: text)
    #expect(text == "hello Monday ")
    let punctEdits = method.handle(.key(.character(".")), context: InputContext(textBefore: text, time: 7))
    text = punctEdits.applied(to: text)
    #expect(text == "hello Monday.")
    // Directly after period without space: no next-word predictions
    #expect(method.state.wordSuggestions?.words.isEmpty == true)
}

@Test func userWordActionSuppressesNextWordPredictionsAndToggleGatesThem() {
    var method = LatinInputMethod(layout: .englishQWERTY)
    method.traits.autocapitalization = .sentences
    method.autocomplete = Autocomplete.english
    _ = method.handle(.contextChanged, context: InputContext(textBefore: "", time: 1))
    #expect(method.state.wordSuggestions?.words.count == 3)

    // Unknown word followed by space triggers userWordAction = .add("blorp") and suppresses next-word words!
    _ = method.handle(.contextChanged, context: InputContext(textBefore: "blorp ", time: 2))
    #expect(method.state.wordSuggestions?.userWordAction == .add("blorp"))
    #expect(method.state.wordSuggestions?.words.isEmpty == true)

    // Custom user word followed by space triggers .remove and suppresses next-word words!
    var withUser = Autocomplete.english
    withUser.addUserWord("blorp")
    method.autocomplete = withUser
    _ = method.handle(.contextChanged, context: InputContext(textBefore: "blorp ", time: 3))
    #expect(method.state.wordSuggestions?.userWordAction == .remove("blorp"))
    #expect(method.state.wordSuggestions?.words.isEmpty == true)

    // Known word after space shows 3 predictions again
    _ = method.handle(.contextChanged, context: InputContext(textBefore: "Let me ", time: 4))
    #expect(method.state.wordSuggestions?.userWordAction == nil)
    #expect(method.state.wordSuggestions?.words.count == 3)

    // Turning off Predictive Text (showsNextWordPredictions = false) hides next-word predictions
    // while preserving mid-word suggestions and autocorrection.
    method.traits.showsNextWordPredictions = false
    #expect(method.state.wordSuggestions?.words.isEmpty == true)
    _ = method.handle(.contextChanged, context: InputContext(textBefore: "Let me kno", time: 5))
    #expect(method.state.wordSuggestions?.words.first == "know")
}

// MARK: - Contextual Word-Start Weights

@Test func contextualWordStartWeightsShiftMassTowardExpectedFirstLetters() throws {
    let scale = Autocomplete.wordStartWeightScale
    let afterThank = Autocomplete.english.nextCharacterWeights(for: "thank ")
    let afterGoingTo = Autocomplete.english.nextCharacterWeights(for: "going to ")
    let atStart = Autocomplete.english.nextCharacterWeights(for: "")

    // Scale invariant strictly preserved
    #expect(abs(afterThank.values.reduce(0, +) - scale) < 1e-9)
    #expect(abs(afterGoingTo.values.reduce(0, +) - scale) < 1e-9)
    #expect(abs(atStart.values.reduce(0, +) - scale) < 1e-9)

    // After "thank ", 'y' ("you") gets a dramatic boost compared to sentence start!
    let yAfterThank = try #require(afterThank["y"])
    let yAtStart = try #require(atStart["y"])
    #expect(yAfterThank > yAtStart * 3)

    // After "going to ", 'b' ("be") gets boosted compared to sentence start.
    let bAfterGoingTo = try #require(afterGoingTo["b"])
    let bAtStart = try #require(atStart["b"])
    #expect(bAfterGoingTo > bAtStart * 1.4)
}
