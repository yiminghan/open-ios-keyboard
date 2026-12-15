import Foundation
import Testing
@testable import KeyboardCore

// MARK: - Helpers

private func biasedTouches(
    for word: String,
    dx: Double = 0,
    dy: Double = 0,
    aspectRatio: Double = 1.35
) -> [TouchPoint?] {
    word.map { ch in
        guard let center = Autocomplete.keyCenter(for: ch) else { return nil }
        return TouchPoint(x: center.x + dx, y: center.y + dy, keyAspectRatio: aspectRatio)
    }
}

private struct AdaptationSessionDriver {
    let session: KeyboardSession
    var text = ""
    var time = 0.0

    init(
        autocomplete: Autocomplete,
        traits: HostTraits = HostTraits(autocapitalization: .none)
    ) {
        self.session = KeyboardSession(
            registry: InputModeRegistry(languages: [English()]),
            traits: traits
        )
        self.session.setAutocomplete(autocomplete, forLanguage: "en")
        _ = self.session.contextDidChange("")
    }

    mutating func press(_ key: KeyAction, touchPoint: TouchPoint? = nil) {
        time += 1.0
        let edits = session.press(key, contextBefore: text, at: time, touchPoint: touchPoint)
        text = edits.applied(to: text)
    }

    mutating func type(_ string: String, dx: Double = 0, dy: Double = 0, aspectRatio: Double = 1.35) {
        for ch in string {
            if ch == " " {
                press(.space)
            } else {
                let touch = Autocomplete.keyCenter(for: ch).map {
                    TouchPoint(x: $0.x + dx, y: $0.y + dy, keyAspectRatio: aspectRatio)
                }
                press(.character(String(ch)), touchPoint: touch)
            }
        }
    }

    mutating func selectSuggestion(_ word: String) {
        time += 1.0
        let edits = session.selectSuggestion(word, contextBefore: text, at: time)
        text = edits.applied(to: text)
    }

    mutating func keepTypedWord() {
        time += 1.0
        let edits = session.keepTypedWord(contextBefore: text, at: time)
        text = edits.applied(to: text)
    }

    mutating func endComposition() {
        let edits = session.endComposition(contextBefore: text)
        text = edits.applied(to: text)
    }

    mutating func echoContext() {
        _ = session.contextDidChange(text)
    }
}

// MARK: - EnglishUserLanguageModelStore Tests

@Test func userLanguageModelLearnsDirichletBigramAndSurfacesCustomUserWord() {
    let store = EnglishUserLanguageModelStore()
    var autocomplete = Autocomplete.english
    autocomplete.userWords = ["Alice"]
    autocomplete.userLanguageModel = store

    // Baseline: "Alice" is not in static next-word predictions after "hey ".
    let beforePredictions = autocomplete.nextWordPredictions(for: "hey ", limit: 3)
    #expect(!beforePredictions.contains("Alice"))

    // Record 3 commits of "hey Alice" (with some competing "hey" followers first).
    store.recordWord("there", after: "hey")
    store.recordWord("guys", after: "hey")
    for _ in 0..<3 {
        store.recordWord("hey", after: EnglishUserLanguageModelStore.sentenceStartKey)
        store.recordWord("alice", displayForm: "Alice", after: "hey")
    }

    #expect(store.unigramCount >= 4)
    #expect(store.bigramPairCount >= 4)
    #expect(store.totalRecordedWords == 8)

    let dist = store.contextDistribution(for: "hey")
    #expect(dist.totalCount > 4.5)
    #expect(dist.beta > 0.5)
    #expect(dist.followers.first?.word == "alice")

    // Dirichlet mixture surfaces "Alice" in top-3 next-word predictions after "hey ".
    let afterPredictions = autocomplete.nextWordPredictions(for: "hey ", limit: 3)
    #expect(afterPredictions.contains("Alice"))
    #expect(afterPredictions.first == "Alice")

    // Contextual word-start hit-target weights after "hey " boost 'a' over baseline.
    let baselineAutocomplete = Autocomplete.english
    let baseAWeight = baselineAutocomplete.nextCharacterWeights(for: "hey ")["a"] ?? 0
    let adaptedAWeight = autocomplete.nextCharacterWeights(for: "hey ")["a"] ?? 0
    #expect(adaptedAWeight > baseAWeight)

    // Mid-word completion after "hey a" also surfaces "Alice".
    let completions = autocomplete.suggestions(for: "hey a", limit: 3)
    #expect(completions.first == "Alice")

    // Removing a truly custom user word immediately stops ghost predictions.
    autocomplete.userWords = ["Zylphia"]
    for _ in 0..<4 {
        store.recordWord("zylphia", displayForm: "Zylphia", after: "meet")
    }
    #expect(autocomplete.nextWordPredictions(for: "meet ", limit: 3).contains("Zylphia"))
    autocomplete.userWords = []
    #expect(!autocomplete.nextWordPredictions(for: "meet ", limit: 3).contains("Zylphia"))
}

@Test func userLanguageModelExponentialDecayAndPruning() {
    let store = EnglishUserLanguageModelStore(
        halfLifeWords: 2_000.0,
        pruneThreshold: 0.15
    )
    store.recordWord("coffee", after: "morning")
    #expect(abs(store.decayedUnigramCount(for: "coffee") - 1.0) < 1e-4)

    // After 2,000 words (one half-life), count decays to ~0.5.
    store.advanceRevision(by: 2_000)
    #expect(abs(store.decayedUnigramCount(for: "coffee") - 0.5) < 0.01)

    // After another 4,000 words (total 6,000 = 3 half-lives -> 0.125 < 0.15), entry is below prune threshold.
    store.advanceRevision(by: 4_000)
    #expect(store.decayedUnigramCount(for: "coffee") == 0)
    #expect(store.contextDistribution(for: "morning") == .empty)

    // Flush prunes expired entries from storage tables.
    store.recordWord("tea", after: "afternoon")
    store.flush()
    #expect(store.unigramCount == 1)
    #expect(store.bigramPairCount == 1)
}

@Test func userLanguageModelEnforcesBoundedLRULimits() {
    let store = EnglishUserLanguageModelStore(
        maxUnigrams: 4,
        maxBigramContexts: 2,
        maxFollowersPerContext: 3
    )

    // Exceed unigram capacity (4): oldest unigram ("w0") should be evicted.
    for i in 0..<6 {
        store.recordWord("w\(i)")
    }
    #expect(store.unigramCount == 4)
    #expect(store.decayedUnigramCount(for: "w0") == 0)
    #expect(store.decayedUnigramCount(for: "w5") > 0)

    // Exceed followers per context (3): top-3 followers retained.
    store.recordWord("f1", after: "ctxa")
    store.recordWord("f1", after: "ctxa")
    store.recordWord("f2", after: "ctxa")
    store.recordWord("f2", after: "ctxa")
    store.recordWord("f3", after: "ctxa")
    store.recordWord("f4", after: "ctxa")
    store.recordWord("f4", after: "ctxa")
    let ctxDist = store.contextDistribution(for: "ctxa")
    #expect(ctxDist.followers.count == 3)
    #expect(ctxDist.followers.map(\.word).contains("f1"))
    #expect(ctxDist.followers.map(\.word).contains("f2"))
    #expect(ctxDist.followers.map(\.word).contains("f4"))

    // Exceed bigram contexts (2): oldest context evicted.
    store.recordWord("x", after: "ctxb")
    store.recordWord("y", after: "ctxc")
    #expect(store.contextDistribution(for: "ctxa") == .empty)
    #expect(store.contextDistribution(for: "ctxb").followers.count == 1)
    #expect(store.contextDistribution(for: "ctxc").followers.count == 1)
}

@Test func userLanguageModelDebouncedPersistenceAndSyncedDefaults() throws {
    let sharedSuite = "OnlineAdaptationTests.lm.shared.\(UUID().uuidString)"
    let localSuite = "OnlineAdaptationTests.lm.local.\(UUID().uuidString)"
    let shared = try #require(UserDefaults(suiteName: sharedSuite))
    let local = try #require(UserDefaults(suiteName: localSuite))
    defer {
        shared.removePersistentDomain(forName: sharedSuite)
        local.removePersistentDomain(forName: localSuite)
    }

    final class PersistCounter: @unchecked Sendable {
        var count = 0
    }
    let persistCounter = PersistCounter()
    let keyboardStore = EnglishUserLanguageModelStore(
        sharedDefaults: shared,
        localDefaults: local,
        persistInterval: 4,
        onDidPersist: { persistCounter.count += 1 }
    )

    // First 3 commits stay in memory only (zero disk I/O).
    keyboardStore.recordWord("alpha", after: "start")
    keyboardStore.recordWord("beta", after: "alpha")
    keyboardStore.recordWord("gamma", after: "beta")
    #expect(persistCounter.count == 0)
    #expect(shared.data(forKey: EnglishUserLanguageModelStore.defaultStorageKey) == nil)

    // 4th commit triggers debounced persist.
    keyboardStore.recordWord("delta", after: "gamma")
    #expect(persistCounter.count == 1)
    #expect(shared.data(forKey: EnglishUserLanguageModelStore.defaultStorageKey) != nil)

    // 5th commit is dirty until explicit flush().
    keyboardStore.recordWord("epsilon", after: "delta")
    #expect(persistCounter.count == 1)
    keyboardStore.flush()
    #expect(persistCounter.count == 2)

    // Companion app reads shared store, sees all 5 words, then clears.
    let appStore = EnglishUserLanguageModelStore(defaults: shared)
    #expect(appStore.unigramCount == 5)
    #expect(appStore.bigramPairCount == 5)
    appStore.clear()
    #expect(appStore.unigramCount == 0)

    // Keyboard adopts companion app's clear via syncFromShared().
    #expect(keyboardStore.syncFromShared())
    #expect(keyboardStore.unigramCount == 0)
    #expect(keyboardStore.bigramPairCount == 0)
    #expect(EnglishUserLanguageModelStore(defaults: local).unigramCount == 0)

    // Offline fallback without Allow Full Access (sharedDefaults == nil).
    let offlineStore = EnglishUserLanguageModelStore(sharedDefaults: nil, localDefaults: local, persistInterval: 12)
    offlineStore.recordWord("offline", after: "mode")
    offlineStore.flush()
    #expect(!offlineStore.syncFromShared())
    let reopenedOffline = EnglishUserLanguageModelStore(sharedDefaults: nil, localDefaults: local)
    #expect(reopenedOffline.unigramCount == 1)
    #expect(reopenedOffline.bigramPairCount == 1)
}

@Test func userLanguageModelUnigramBonusIsBoundedAndReranksCompletions() {
    let store = EnglishUserLanguageModelStore()
    for _ in 0..<500 {
        store.recordWord("apple")
    }
    let bonus = store.unigramBonus(for: "apple")
    #expect(bonus < 0)
    #expect(bonus >= -EnglishUserLanguageModelStore.maxUnigramBonus)

    // Personal unigram frequency elevates a user's frequent word in prefix suggestions.
    var autocomplete = Autocomplete(
        words: ["apply", "apple", "application", "appoint"],
        userLanguageModel: store
    )
    let withoutLM = Autocomplete(words: ["apply", "apple", "application", "appoint"])
    #expect(withoutLM.suggestions(for: "app", limit: 3).first == "apply")
    #expect(autocomplete.suggestions(for: "app", limit: 3).first == "apple")
    autocomplete.userLanguageModel = nil
    #expect(autocomplete.suggestions(for: "app", limit: 3).first == "apply")
}

// MARK: - SpatialOffsetStore & SpatialKeyModel Tests

@Test func spatialOffsetAdaptationRecoversSystematicallyBiasedBoundaryWords() {
    let spatialStore = SpatialOffsetStore()
    var autocomplete = Autocomplete.english
    autocomplete.spatialOffsets = spatialStore

    // Simulate a user whose thumb systematically lands +0.18u right of visual key centers.
    // On a boundary tap where intended 'i' (x=7.5) lands at x=8.03 (just across the 8.0 visual
    // boundary onto 'o' at x=8.5), the raw key is 'o' ("on") instead of "in".
    let iCenter = Autocomplete.keyCenter(for: "i")!
    let nCenter = Autocomplete.keyCenter(for: "n")!
    let boundaryTouchesForIn: [TouchPoint?] = [
        TouchPoint(x: iCenter.x + 0.53, y: iCenter.y, keyAspectRatio: 1.35), // hits 'o' (8.03 vs 8.5)
        TouchPoint(x: nCenter.x + 0.18, y: nCenter.y, keyAspectRatio: 1.35), // hits 'n'
    ]

    // Before calibration, x=8.03 is closer to 'o' (0.47u) than 'i' (0.53u), so "on" stays mis-decoded.
    #expect(
        autocomplete.autocorrection(
            for: "on",
            isWordComplete: true,
            touchPoints: boundaryTouchesForIn,
            alignment: .full
        ) == nil
    )

    // Calibrate over 35 clean taps with +0.18u rightward thumb bias in portrait.
    for _ in 0..<35 {
        spatialStore.recordWord(
            "in",
            touches: biasedTouches(for: "in", dx: 0.18, dy: 0.0, aspectRatio: 1.35),
            alignment: .full
        )
        spatialStore.recordWord(
            "on",
            touches: biasedTouches(for: "on", dx: 0.18, dy: 0.0, aspectRatio: 1.35),
            alignment: .full
        )
    }

    let snapshot = spatialStore.snapshot(for: .portraitFull)
    #expect(!snapshot.isZero)
    let iOffset = snapshot.offset(for: "i")
    #expect(iOffset.dx > 0.10 && iOffset.dx < 0.18)

    // After ~35 taps, the learned +dx offset shifts 'i' and 'o' right, recovering "in" cleanly!
    #expect(
        autocomplete.autocorrection(
            for: "on",
            isWordComplete: true,
            touchPoints: boundaryTouchesForIn,
            alignment: .full
        ) == "in"
    )
}

@Test func spatialOffsetStoreShrinkageClampOutlierRejectionAndLengthGate() {
    let store = SpatialOffsetStore()

    // 1. Misaligned word length is rejected completely.
    let rejectedLength = store.recordWord("hello", touches: biasedTouches(for: "hell", dx: 0.2), posture: .portraitFull)
    #expect(rejectedLength == 0)
    #expect(store.totalSampleCount == 0)

    // 2. Outlier residual (> 0.65u) is rejected while valid residuals in the same word are kept.
    let tCenter = Autocomplete.keyCenter(for: "t")!
    let oCenter = Autocomplete.keyCenter(for: "o")!
    let mixedTouches: [TouchPoint?] = [
        TouchPoint(x: tCenter.x + 0.70, y: tCenter.y, keyAspectRatio: 1.35), // outlier > 0.65 -> rejected
        TouchPoint(x: oCenter.x + 0.15, y: oCenter.y, keyAspectRatio: 1.35), // valid -> accepted
    ]
    let accepted = store.recordWord("to", touches: mixedTouches, posture: .portraitFull)
    #expect(accepted == 1)
    #expect(store.snapshot(for: .portraitFull).offset(for: "t").dx == 0)

    // 3. Bayesian shrinkage (N0 = 15): a single 0.15u sample barely moves the offset (~0.15 / 16 ≈ 0.0094).
    let singleTapOffset = store.snapshot(for: .portraitFull).offset(for: "o").dx
    #expect(abs(singleTapOffset - (0.15 / 16.0)) < 0.002)

    // 4. Hard clamp at ±0.22u even after 150 extreme (+0.55u) valid samples.
    for _ in 0..<150 {
        store.recordWord("a", touches: biasedTouches(for: "a", dx: 0.55, dy: -0.55), posture: .portraitFull)
    }
    let clamped = store.snapshot(for: .portraitFull).offset(for: "a")
    #expect(abs(clamped.dx - SpatialOffsetStore.maxOffsetMagnitude) < 1e-6)
    #expect(abs(clamped.dy - (-SpatialOffsetStore.maxOffsetMagnitude)) < 1e-6)
}

@Test func spatialOffsetStoreIsolatesAllFourPosturesAndSyncsDefaults() throws {
    let sharedSuite = "OnlineAdaptationTests.spatial.shared.\(UUID().uuidString)"
    let localSuite = "OnlineAdaptationTests.spatial.local.\(UUID().uuidString)"
    let shared = try #require(UserDefaults(suiteName: sharedSuite))
    let local = try #require(UserDefaults(suiteName: localSuite))
    defer {
        shared.removePersistentDomain(forName: sharedSuite)
        local.removePersistentDomain(forName: localSuite)
    }

    let store = SpatialOffsetStore(sharedDefaults: shared, localDefaults: local, persistInterval: 20)

    for _ in 0..<30 {
        store.recordWord("a", touches: biasedTouches(for: "a", dx: 0.20, aspectRatio: 1.35), alignment: .full)
        store.recordWord("a", touches: biasedTouches(for: "a", dx: -0.20, aspectRatio: 0.52), alignment: .full)
        store.recordWord("a", touches: biasedTouches(for: "a", dy: 0.20, aspectRatio: 1.35), alignment: .left)
        store.recordWord("a", touches: biasedTouches(for: "a", dy: -0.20, aspectRatio: 1.35), alignment: .right)
    }
    store.flush()

    #expect(store.activePostures == Set(SpatialPosture.allCases))
    #expect(store.snapshot(for: .portraitFull).offset(for: "a").dx > 0.10)
    #expect(store.snapshot(for: .landscapeFull).offset(for: "a").dx < -0.10)
    #expect(store.snapshot(for: .oneHandedLeft).offset(for: "a").dy > 0.10)
    #expect(store.snapshot(for: .oneHandedRight).offset(for: "a").dy < -0.10)
    #expect(abs(store.snapshot(for: .portraitFull).offset(for: "a").dy) < 1e-6)
    #expect(abs(store.snapshot(for: .oneHandedLeft).offset(for: "a").dx) < 1e-6)

    // Persisted payload stays lightweight.
    let encoded = try #require(shared.data(forKey: SpatialOffsetStore.defaultStorageKey))
    #expect(encoded.count < 2_048)

    // Companion app clears calibration; keyboard adopts clear via syncFromShared().
    let appStore = SpatialOffsetStore(defaults: shared)
    #expect(appStore.totalSampleCount == 120)
    appStore.clear()
    #expect(store.syncFromShared())
    #expect(store.totalSampleCount == 0)
    #expect(store.snapshot(for: .portraitFull).isZero)
}

// MARK: - LatinInputMethod & KeyboardSession Integration Tests

@Test func undoSafeDeferredRecordingDiscardsRevertedCorrectionsAndCommitsConfirmedWords() {
    let lmStore = EnglishUserLanguageModelStore()
    let spatialStore = SpatialOffsetStore()
    var autocomplete = Autocomplete.english
    autocomplete.userLanguageModel = lmStore
    autocomplete.spatialOffsets = spatialStore

    var driver = AdaptationSessionDriver(autocomplete: autocomplete)

    // 1. Type "teh " -> autocorrects to "the ", staged (not yet committed to stores!).
    driver.type("teh ", dx: 0.15)
    #expect(driver.text == "the ")
    driver.echoContext() // Host echo must NOT prematurely commit.
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)

    // Immediate backspace undoes correction AND discards staged LM + spatial observation.
    driver.press(.backspace)
    #expect(driver.text == "teh")
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)

    // Even continuing after undo does not record the discarded "the".
    driver.press(.backspace)
    driver.press(.backspace)
    driver.press(.backspace)
    #expect(driver.text == "")
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)

    // 2. Shift before undo backspace ALSO keeps the discard path intact.
    driver.type("teh ", dx: 0.15)
    #expect(driver.text == "the ")
    driver.press(.shift)
    driver.press(.backspace)
    #expect(driver.text == "teh")
    driver.endComposition()
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)

    // 3. Backspacing immediately into a non-corrected word also discards its staged observation.
    var fresh = AdaptationSessionDriver(autocomplete: autocomplete)
    fresh.type("hello ", dx: 0.12)
    #expect(lmStore.totalRecordedWords == 0)
    fresh.press(.backspace)
    fresh.endComposition()
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)

    // 4. Continuing to type commits the previous word; endComposition commits the final word.
    var confirmed = AdaptationSessionDriver(autocomplete: autocomplete)
    confirmed.type("good ", dx: 0.15)
    #expect(lmStore.totalRecordedWords == 0)
    confirmed.type("morning ", dx: 0.15)
    // Starting "morning" flushed "good" into both stores.
    #expect(lmStore.decayedUnigramCount(for: "good") > 0)
    #expect(spatialStore.totalSampleCount == 4)
    // endComposition flushes "morning" too.
    confirmed.endComposition()
    #expect(lmStore.decayedUnigramCount(for: "morning") > 0)
    #expect(lmStore.contextDistribution(for: "good").followers.first?.word == "morning")
    #expect(spatialStore.totalSampleCount == 11)
}

@Test func cleanVocabularyHygieneSkipsUnknownOneOffTypos() {
    let lmStore = EnglishUserLanguageModelStore()
    let spatialStore = SpatialOffsetStore()
    var autocomplete = Autocomplete.english
    autocomplete.userLanguageModel = lmStore
    autocomplete.spatialOffsets = spatialStore

    var driver = AdaptationSessionDriver(autocomplete: autocomplete)
    driver.type("zxqjvwp ", dx: 0.10)
    driver.endComposition()

    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)
}

@Test func privacyGatesSuppressLearningWhenAutocorrectionOrPersonalizedLearningDisabled() {
    let lmStore = EnglishUserLanguageModelStore()
    let spatialStore = SpatialOffsetStore()
    var autocomplete = Autocomplete.english
    autocomplete.userLanguageModel = lmStore
    autocomplete.spatialOffsets = spatialStore

    // 1. Password / URL / email field (`allowsAutocorrection == false`): never records.
    var secureDriver = AdaptationSessionDriver(
        autocomplete: autocomplete,
        traits: HostTraits(autocapitalization: .none, allowsAutocorrection: false, allowsPersonalizedLearning: true)
    )
    secureDriver.type("secret password ", dx: 0.15)
    secureDriver.endComposition()
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)

    // 2. Personalized learning toggled off (`allowsPersonalizedLearning == false`): never records.
    var optedOutDriver = AdaptationSessionDriver(
        autocomplete: autocomplete,
        traits: HostTraits(autocapitalization: .none, allowsAutocorrection: true, allowsPersonalizedLearning: false)
    )
    optedOutDriver.type("hello world ", dx: 0.15)
    optedOutDriver.endComposition()
    #expect(lmStore.totalRecordedWords == 0)
    #expect(spatialStore.totalSampleCount == 0)
}

@Test func sessionPropagatesAlignmentPostureAndFlushesOnEndComposition() throws {
    let localSuite = "OnlineAdaptationTests.session.flush.\(UUID().uuidString)"
    let local = try #require(UserDefaults(suiteName: localSuite))
    defer { local.removePersistentDomain(forName: localSuite) }

    let lmStore = EnglishUserLanguageModelStore(defaults: local, persistInterval: 12)
    let spatialStore = SpatialOffsetStore(defaults: local, persistInterval: 12)
    var autocomplete = Autocomplete.english
    autocomplete.userLanguageModel = lmStore
    autocomplete.spatialOffsets = spatialStore

    var driver = AdaptationSessionDriver(
        autocomplete: autocomplete,
        traits: HostTraits(autocapitalization: .none, keyboardAlignment: .right)
    )
    driver.type("hello ", dx: 0.14)
    driver.endComposition()

    #expect(spatialStore.activePostures == [.oneHandedRight])
    #expect(spatialStore.snapshot(for: .portraitFull).isZero)
    #expect(!spatialStore.snapshot(for: .oneHandedRight).isZero)

    // endComposition flushed both debounced stores to UserDefaults.
    let reloadedLM = EnglishUserLanguageModelStore(defaults: local)
    let reloadedSpatial = SpatialOffsetStore(defaults: local)
    #expect(reloadedLM.unigramCount == 1)
    #expect(reloadedSpatial.totalSampleCount == 5)
    #expect(reloadedSpatial.activePostures == [.oneHandedRight])
}
