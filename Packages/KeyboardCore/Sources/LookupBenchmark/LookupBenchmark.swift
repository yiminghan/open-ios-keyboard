import Foundation
import KeyboardCore

/// `swift run -c release LookupBenchmark`. Absolute times are host-specific (a phone is slower than a Mac);
/// compare cases and runs.
@main
enum LookupBenchmark {
    static func main() {
        #if DEBUG
        print("This is a debug build, which is many times slower than what ships.")
        print("Run it with: swift run -c release LookupBenchmark\n")
        #endif

        let clock = ContinuousClock()
        if let lmURL = EnglishLanguageModel.bundledURL {
            var lm: EnglishLanguageModel?
            let lmLoad = clock.measure { lm = try? EnglishLanguageModel(contentsOf: lmURL) }
            if let lm {
                let lmMB = Double(lm.byteCount) / (1024 * 1024)
                print("Loading en_lm.bin (mmap): \(format(lmLoad, unit: .milliseconds))")
                print(String(
                    format: "Language Model: %.2f MB (%d bigrams, %d trigram contexts, %d trigrams)",
                    lmMB, lm.bigramCount, lm.trigramContextCount, lm.trigramCount
                ))
            }
        }
        var english = Autocomplete(words: [])
        let loading = clock.measure { english = Autocomplete.english }
        let trieMB = Double(english.trieMemoryFootprintBytes) / (1024 * 1024)
        print("Loading the English list + Trie + LM, once: \(format(loading, unit: .milliseconds))")
        print(String(format: "Compact Trie: %d nodes, %.2f MB\n", english.trieNodeCount, trieMB))

        print(row("", "cases", "median", "95th", "slowest", ""))

        func allKeyPressLookups(_ autocomplete: Autocomplete, _ context: String) -> Int {
            let lookup = autocomplete.lookup(for: context)
            return lookup.suggestions.count + (lookup.autocorrection == nil ? 0 : 1)
                + autocomplete.nextCharacterWeights(for: context).count
                + (autocomplete.userWordAction(for: context) == nil ? 0 : 1)
        }
        func reportEach(_ keyPresses: [String]) {
            report("suggestions", keyPresses) { english.suggestions(for: $0).count }
            report("correction", keyPresses) { english.autocorrection(for: $0) == nil ? 0 : 1 }
            report("next letter weights", keyPresses) { english.nextCharacterWeights(for: $0).count }
            report("add or remove check", keyPresses) { english.userWordAction(for: $0) == nil ? 0 : 1 }
            report("all of them", keyPresses) { allKeyPressLookups(english, $0) }
        }

        print("\nTyping a passage, for each key press")
        reportEach(passage.indices.map { String(passage[...$0]) })

        print("\nTyping the passage with mistakes in it, for each key press")
        reportEach(mistypedPassage.indices.map { String(mistypedPassage[...$0]) })

        let letters = "abcdefghijklmnopqrstuvwxyz".map(String.init)
        let letterPairs = letters.flatMap { first in letters.map { first + $0 } }
        print("\nSuggestions for every short prefix")
        report("one letter", letters) { english.suggestions(for: $0).count }
        report("two letters", letterPairs) { english.suggestions(for: $0).count }
        print("\nNext letter weights for every short prefix")
        report("one letter", letters) { english.nextCharacterWeights(for: $0).count }
        report("two letters", letterPairs) { english.nextCharacterWeights(for: $0).count }

        print("\nCorrection of a whole word")
        report("mistyped", mistypedWords) { english.autocorrection(for: $0) == nil ? 0 : 1 }
        report("made up", madeUpWords(100)) { english.autocorrection(for: $0) == nil ? 0 : 1 }

        print("\nEverything for one letter, with the user's own words")
        for count in [10, 100, 1_000] {
            var withUserWords = english
            withUserWords.userWords = madeUpWords(count)
            report("\(count) words", letters) { allKeyPressLookups(withUserWords, $0) }
        }
        print("\nCorrection of a mistyped word, with the user's own words")
        for count in [10, 100, 1_000] {
            var withUserWords = english
            withUserWords.userWords = madeUpWords(count)
            report("\(count) words", mistypedWords) { withUserWords.autocorrection(for: $0) == nil ? 0 : 1 }
        }

        print("\nSpatial touch decoding (with per-keystroke coordinates)")
        let spatialMistypedCases = spatialCases(for: mistypedWords + spatialMultiErrorWords, jitter: 0.35)
        let spatialRealWordCases = spatialBoundaryRealWordCases()
        reportSpatial("mistyped + touches", spatialMistypedCases) { word, touches in
            english.autocorrection(for: word, isWordComplete: true, touchPoints: touches) == nil ? 0 : 1
        }
        reportSpatial("real-word boundary", spatialRealWordCases) { word, touches in
            english.autocorrection(for: word, isWordComplete: true, touchPoints: touches) == nil ? 0 : 1
        }
        reportSpatial("spatial full lookup", spatialMistypedCases) { word, touches in
            let lookup = english.lookup(for: word, touchPoints: touches)
            return lookup.suggestions.count + (lookup.autocorrection == nil ? 0 : 1)
                + english.nextCharacterWeights(for: word).count
        }

        print("\nContextual language model (next-word prediction & word-start weights)")
        let wordStartContexts = [""] + passage.indices
            .filter { passage[$0].isWhitespace }
            .map { String(passage[...$0]) }
        report("next-word (passage)", wordStartContexts) { english.nextWordPredictions(for: $0).count }
        report("word-start weights", wordStartContexts) { english.nextCharacterWeights(for: $0).count }

        print("\nOnline adaptation (active user LM + personal spatial offsets)")
        let userLM = EnglishUserLanguageModelStore()
        let spatialOffsets = SpatialOffsetStore()
        let passageWords = passage.split { !$0.isLetter && $0 != "'" }.map(String.init)
        var prevKey: String? = EnglishUserLanguageModelStore.sentenceStartKey
        for word in passageWords {
            userLM.recordWord(word, after: prevKey)
            prevKey = word
            let touches: [TouchPoint?] = word.map { ch in
                guard let center = Autocomplete.keyCenter(for: ch) else { return nil }
                return TouchPoint(x: center.x + 0.14, y: center.y - 0.05, keyAspectRatio: 1.35)
            }
            spatialOffsets.recordWord(word, touches: touches, alignment: .full)
        }
        var adapted = english
        adapted.userWords = ["Alice", "OpenKeyboard"]
        adapted.userLanguageModel = userLM
        adapted.spatialOffsets = spatialOffsets
        for _ in 0..<5 {
            userLM.recordWord("alice", displayForm: "Alice", after: "hey")
        }
        report("adapted full lookup", passage.indices.map { String(passage[...$0]) }) {
            allKeyPressLookups(adapted, $0)
        }
        reportSpatial("adapted spatial lookup", spatialMistypedCases) { word, touches in
            let lookup = adapted.lookup(for: word, touchPoints: touches)
            return lookup.suggestions.count + (lookup.autocorrection == nil ? 0 : 1)
                + adapted.nextCharacterWeights(for: word, touchPoints: touches).count
        }
        report("adapted next-word", wordStartContexts) { adapted.nextWordPredictions(for: $0).count }
        report("adapted word-start", wordStartContexts) { adapted.nextCharacterWeights(for: $0).count }
    }

    static let passage = """
        Hey, are you still coming over tomorrow? I'm thinking we could get dinner at that new \
        place near the station, then maybe watch something. Let me know what time works for you. \
        I've got a meeting until five, but I should be home by six. Don't worry about bringing \
        anything. It's been a busy week and I haven't had time to cook, so I'll probably just \
        order something. Thanks again for helping with the move last weekend!
        """

    static let mistypedPassage = """
        Hey, are yuo stil comign over tomorow? Im thinkign we coudl get diner at thay new \
        plsce near teh statoin, then mabye wathc somethign. Let me knwo waht time worls for you. \
        Ive got a meetign untill five, but I shoudl be hoem by six. Dont wory abotu bringign \
        anythign. Its been a busy wekk and I havent had tiem to cook, so Ill probabyl jsut \
        order somethign. Thakns agian for helpign wiht the move last wekend!
        """

    static let mistypedWords = [
        "teh", "abd", "yhe", "tht", "thay", "helo", "thsy", "gppd", "thays", "thsys", "thnks", "wierd",
        "thayss", "thakns", "freind", "recieve", "becuase", "tomorow", "seperate", "tommorow", "definately",
        "accomodate", "neccessary", "enviroment", "embarassing", "independant", "responsability",
        "internationalizatoin",
    ]

    static let spatialMultiErrorWords = [
        "jt", "tahr", "wahy", "thakms", "becuasr", "tomoroe", "thnka", "bood", "znd", "nello", "mook", "sone",
    ]

    static func spatialCases(for words: [String], jitter: Double) -> [(String, [TouchPoint?])] {
        var state = deterministicSeed
        func nextUnit() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((state >> 33) & 0xFFFF) / Double(0xFFFF) - 0.5
        }
        return words.map { word in
            let touches: [TouchPoint?] = word.map { ch in
                guard let center = Autocomplete.keyCenter(for: ch) else { return nil }
                return TouchPoint(
                    x: center.x + nextUnit() * jitter,
                    y: center.y + nextUnit() * jitter,
                    keyAspectRatio: 1.35
                )
            }
            return (word, touches)
        }
    }

    static func spatialBoundaryRealWordCases() -> [(String, [TouchPoint?])] {
        func boundary(_ word: String, pos: Int, from base: Character, toward target: Character) -> (String, [TouchPoint?]) {
            var touches: [TouchPoint?] = word.map { ch in
                guard var c = Autocomplete.keyCenter(for: ch) else { return nil }
                c.keyAspectRatio = 1.35
                return c
            }
            if let a = Autocomplete.keyCenter(for: base), let b = Autocomplete.keyCenter(for: target) {
                touches[pos] = TouchPoint(
                    x: a.x + (b.x - a.x) * 0.44,
                    y: a.y + (b.y - a.y) * 0.44,
                    keyAspectRatio: 1.35
                )
            }
            return (word, touches)
        }
        return [
            boundary("tine", pos: 2, from: "n", toward: "m"),
            boundary("on", pos: 0, from: "o", toward: "i"),
            boundary("hum", pos: 1, from: "u", toward: "i"),
            boundary("tome", pos: 1, from: "o", toward: "i"),
            boundary("goof", pos: 3, from: "f", toward: "d"),
            boundary("ans", pos: 2, from: "s", toward: "d"),
            boundary("fir", pos: 1, from: "i", toward: "o"),
            ("time", "time".map { Autocomplete.keyCenter(for: $0) }),
            ("tine", "tine".map { Autocomplete.keyCenter(for: $0) }),
            ("on", "on".map { Autocomplete.keyCenter(for: $0) }),
        ]
    }

    static func reportSpatial(
        _ label: String,
        _ cases: [(String, [TouchPoint?])],
        _ lookup: (String, [TouchPoint?]) -> Int
    ) {
        let clock = ContinuousClock()
        var found = 0
        var times: [(context: String, time: Duration)] = cases.map { item in
            let fastestRound = (0..<rounds).map { _ in
                clock.measure {
                    for _ in 0..<callsPerRound { found &+= lookup(item.0, item.1) }
                }
            }.min()!
            return (item.0, fastestRound / callsPerRound)
        }
        precondition(found >= 0)

        times.sort { $0.time < $1.time }
        let slowest = times[times.count - 1]
        let ending = slowest.context.count > 12 ? "…" + slowest.context.suffix(12) : slowest.context
        print(row(
            "  " + label,
            String(times.count),
            format(times[times.count / 2].time),
            format(times[(times.count - 1) * 95 / 100].time),
            format(slowest.time),
            "after \"\(ending)\""
        ))
    }

    static func report(_ label: String, _ contexts: [String], _ lookup: (String) -> Int) {
        let clock = ContinuousClock()
        var found = 0
        var times: [(context: String, time: Duration)] = contexts.map { context in
            // One call is too short to time, and any round can be interrupted: keep the fastest round.
            let fastestRound = (0..<rounds).map { _ in
                clock.measure {
                    for _ in 0..<callsPerRound { found &+= lookup(context) }
                }
            }.min()!
            return (context, fastestRound / callsPerRound)
        }
        // Consuming the results keeps the calls from being optimized away.
        precondition(found >= 0)

        times.sort { $0.time < $1.time }
        let slowest = times[times.count - 1]
        let ending = slowest.context.count > 12 ? "…" + slowest.context.suffix(12) : slowest.context
        print(row(
            "  " + label,
            String(times.count),
            format(times[times.count / 2].time),
            format(times[(times.count - 1) * 95 / 100].time),
            format(slowest.time),
            "after \"\(ending)\""
        ))
    }

    static let rounds = 5
    static let callsPerRound = 20
    static let deterministicSeed: UInt64 = 42

    static func madeUpWords(_ count: Int) -> [String] {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        var state = deterministicSeed
        func next(below limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(limit))
        }
        return (0..<count).map { _ in
            String((0..<(4 + next(below: 7))).map { _ in letters[next(below: letters.count)] })
        }
    }

    enum Unit {
        case microseconds, milliseconds
    }

    static func format(_ duration: Duration, unit: Unit = .microseconds) -> String {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        let (value, name) = switch unit {
        case .microseconds: (seconds * 1e6, "µs")
        case .milliseconds: (seconds * 1e3, "ms")
        }
        let tenths = Int((value * 10).rounded())
        return "\(tenths / 10).\(tenths % 10) \(name)"
    }

    static func row(
        _ label: String, _ cases: String, _ median: String, _ high: String, _ slowest: String, _ note: String
    ) -> String {
        func padded(_ text: String, to width: Int, leading: Bool = true) -> String {
            let padding = String(repeating: " ", count: max(0, width - text.count))
            return leading ? padding + text : text + padding
        }
        return padded(label, to: 24, leading: false) + padded(cases, to: 6) + padded(median, to: 12)
            + padded(high, to: 12) + padded(slowest, to: 12) + (note.isEmpty ? "" : "  " + note)
    }
}
