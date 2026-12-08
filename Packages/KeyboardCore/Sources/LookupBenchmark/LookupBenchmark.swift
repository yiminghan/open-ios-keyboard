import KeyboardCore

/// Times the word lookups the keyboard makes on every key press.
///
///     swift run -c release LookupBenchmark
///
/// The times are for the machine it runs on. A phone is slower than a Mac, so
/// read them for how the cases compare and for changes between runs.
@main
enum LookupBenchmark {
    static func main() {
        #if DEBUG
        print("This is a debug build, which is many times slower than what ships.")
        print("Run it with: swift run -c release LookupBenchmark\n")
        #endif

        let clock = ContinuousClock()
        var english = Autocomplete(words: [])
        let loading = clock.measure { english = Autocomplete.english }
        print("Loading the English list, once: \(format(loading, unit: .milliseconds))\n")

        print(row("", "cases", "median", "95th", "slowest", ""))

        // What the keyboard does after each key press: look for suggestions
        // and a correction, weigh the letters that could come next, then
        // check whether the last word can be added or removed.
        func everything(_ autocomplete: Autocomplete, _ context: String) -> Int {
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
            report("all of them", keyPresses) { everything(english, $0) }
        }

        print("\nTyping a passage, for each key press")
        reportEach(passage.indices.map { String(passage[...$0]) })

        // A word that is not known and starts nothing known is the most work,
        // since every word a mistake or two away from it is looked up.
        print("\nTyping the passage with mistakes in it, for each key press")
        reportEach(mistypedPassage.indices.map { String(mistypedPassage[...$0]) })

        // Short prefixes match the most words, so they are the slowest lookups.
        let letters = "abcdefghijklmnopqrstuvwxyz".map(String.init)
        let letterPairs = letters.flatMap { first in letters.map { first + $0 } }
        print("\nSuggestions for every short prefix")
        report("one letter", letters) { english.suggestions(for: $0).count }
        report("two letters", letterPairs) { english.suggestions(for: $0).count }
        print("\nNext letter weights for every short prefix")
        report("one letter", letters) { english.nextCharacterWeights(for: $0).count }
        report("two letters", letterPairs) { english.nextCharacterWeights(for: $0).count }

        // Words of each length that are a mistake or two away from a known
        // one, and made-up ones that are near nothing.
        print("\nCorrection of a whole word")
        report("mistyped", mistypedWords) { english.autocorrection(for: $0) == nil ? 0 : 1 }
        report("made up", madeUpWords(100)) { english.autocorrection(for: $0) == nil ? 0 : 1 }

        // The user's own words are checked one by one on each lookup.
        print("\nEverything for one letter, with the user's own words")
        for count in [10, 100, 1_000] {
            var withUserWords = english
            withUserWords.userWords = madeUpWords(count)
            report("\(count) words", letters) { everything(withUserWords, $0) }
        }
        print("\nCorrection of a mistyped word, with the user's own words")
        for count in [10, 100, 1_000] {
            var withUserWords = english
            withUserWords.userWords = madeUpWords(count)
            report("\(count) words", mistypedWords) { withUserWords.autocorrection(for: $0) == nil ? 0 : 1 }
        }
    }

    /// Everyday text with capitals, contractions and punctuation in it.
    static let passage = """
        Hey, are you still coming over tomorrow? I'm thinking we could get dinner at that new \
        place near the station, then maybe watch something. Let me know what time works for you. \
        I've got a meeting until five, but I should be home by six. Don't worry about bringing \
        anything. It's been a busy week and I haven't had time to cook, so I'll probably just \
        order something. Thanks again for helping with the move last weekend!
        """

    /// The same text typed carelessly: letters swapped, missed, doubled and
    /// hit on the key next door, and apostrophes left out.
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

    /// Times `lookup` for each context and prints one row about them.
    static func report(_ label: String, _ contexts: [String], _ lookup: (String) -> Int) {
        let clock = ContinuousClock()
        var found = 0
        var times: [(context: String, time: Duration)] = contexts.map { context in
            // A single call is too short to time well, and any round can be
            // interrupted, so time rounds of calls and keep the fastest.
            let fastestRound = (0..<5).map { _ in
                clock.measure {
                    for _ in 0..<callsPerRound { found &+= lookup(context) }
                }
            }.min()!
            return (context, fastestRound / callsPerRound)
        }
        // Using the results keeps the calls from being optimised away.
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

    static let callsPerRound = 20

    /// The same made-up words on every run, so that runs can be compared.
    static func madeUpWords(_ count: Int) -> [String] {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        var state: UInt64 = 42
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
        // One decimal place, without needing Foundation to format it.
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
