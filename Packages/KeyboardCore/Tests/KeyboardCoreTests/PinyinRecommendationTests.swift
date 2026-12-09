import Foundation
import Testing
@testable import KeyboardCore

// What the 9-key pinyin keyboard recommends, measured against lists of what
// a Mandarin typist expects. There are two, in `Resources`, each with an
// "about" that describes its fields:
//
// - `NineKeyRecommendationCases.json`: the input is the digit keys pressed on
//   the pad (64426). This is what the 9-key keyboard is tested on.
// - `PinyinRecommendationCases.json`: the input is written as pinyin (ni hao)
//   and does not depend on the layout; here it is typed on the 9-key pad.
//
// Every case is typed key by key into a real `PinyinNineKeyInputMethod` with
// the dictionary the keyboard ships with, and the expected text is looked
// for in `state.candidates`.
//
//     swift test --filter Recommendation
//
// prints a summary for each file of how often the expected text came first,
// in the first three and in the first eight, and lists the known failures.

// MARK: - Cases

struct RecommendationCase: Sendable, CustomTestStringConvertible {
    enum Step: Hashable, Sendable {
        /// A key of the pad: a digit, or "1" for the syllable separator.
        case key(String)
        case backspace
        /// Pick the candidate with this text.
        case candidate(String)
        /// Pick this reading from the alternatives, written like "ni" or "lü".
        case alternative(String)
    }

    enum Requirement: Equatable, Sendable {
        /// Among the first so many candidates.
        case top(Int)
        /// Not among the candidates at all.
        case absent
    }

    /// Why a case is known to fail.
    enum Cause: String, CaseIterable, Sendable {
        /// The word is not in the dictionary.
        case missing
        /// The text is offered, but too far down, or the engine puts other
        /// words together for the input.
        case ranking
        /// Looks like a defect rather than a limit of the ranking.
        case bug

        var title: String {
            switch self {
            case .missing: "not in the dictionary"
            case .ranking: "ranking"
            case .bug: "suspected bug"
            }
        }
    }

    struct KnownFailure: Equatable, Sendable {
        var cause: Cause
        var reason: String
    }

    var group: String
    /// The input as written in the file.
    var input: String
    /// The pinyin the digits of `input` stand for, where the file gives it.
    var pinyin: String?
    /// What is typed where it is not the whole pinyin: the initials, "n h",
    /// or a mix of initials and syllables, "ni h". `pinyin` is then the
    /// reading of the expected text in full.
    var initials: String?
    var steps: [Step]
    var expected: String
    var requirement: Requirement
    var known: KnownFailure?

    var testDescription: String {
        let wanted = switch requirement {
        case .top(let count): "top \(count)"
        case .absent: "absent"
        }
        var typed = ""
        if let initials, let pinyin {
            typed = " (\(initials) for \(pinyin))"
        } else if let spelled = initials ?? pinyin {
            typed = " (\(spelled))"
        }
        return "[\(group)] \(input)\(typed) → \(expected) (\(wanted))"
    }
}

/// The JSON file as it is written: groups in the order of the summary, each
/// with its cases.
struct RecommendationCaseDocument: Decodable {
    /// How to write a case, for whoever edits the file.
    var about: [String]?
    var groups: [Group]

    struct Group: Decodable {
        var name: String
        var note: String?
        var cases: [Entry]

        init(from decoder: any Decoder) throws {
            try rejectUnknownFields(in: decoder, known: ["name", "note", "cases"])
            let container = try decoder.container(keyedBy: FieldName.self)
            name = try container.decode(String.self, forKey: FieldName("name"))
            note = try container.decodeIfPresent(String.self, forKey: FieldName("note"))
            cases = try container.decode([Entry].self, forKey: FieldName("cases"))
        }
    }

    /// One case, or what is wrong with it. A case that cannot be decoded
    /// does not stop the rest of the file from loading, so each bad case is
    /// reported by its group and input.
    enum Entry: Decodable {
        case fields(Fields)
        case malformed(input: String?, problem: String)

        init(from decoder: any Decoder) throws {
            do {
                try rejectUnknownFields(in: decoder, known: ["input", "pinyin", "initials", "expected", "rank", "known", "note"])
                self = .fields(try Fields(from: decoder))
            } catch {
                let container = try? decoder.container(keyedBy: FieldName.self)
                let input = try? container?.decode(String.self, forKey: FieldName("input"))
                self = .malformed(input: input, problem: Self.describe(error))
            }
        }

        static func describe(_ error: any Error) -> String {
            func path(_ context: DecodingError.Context, _ key: (any CodingKey)? = nil) -> String {
                // Only the part inside the case: "known.cause".
                let inside = context.codingPath.drop { $0.stringValue != "known" } + (key.map { [$0] } ?? [])
                let names = inside.map(\.stringValue)
                return names.isEmpty ? (context.codingPath.last?.stringValue ?? "the case") : names.joined(separator: ".")
            }
            switch error {
            case DecodingError.keyNotFound(let key, let context):
                return "\"\(path(context, key))\" is missing"
            case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
                return "\"\(path(context))\" has the wrong type: \(context.debugDescription)"
            case DecodingError.dataCorrupted(let context):
                return context.debugDescription
            default:
                return "\(error)"
            }
        }
    }

    struct Fields: Decodable {
        var input: String
        /// Only where the input is digits: the pinyin they stand for.
        var pinyin: String?
        /// Only where the input is digits and types less than the whole
        /// pinyin: what the digits stand for, "n h" or "ni h". The pinyin is
        /// then the reading of the expected text in full.
        var initials: String?
        var expected: String
        /// "top1", "top3", "top8" (any "topN") or "absent".
        var rank: String
        var known: Known?
        var note: String?
    }

    struct Known: Decodable {
        /// "missing", "ranking" or "bug".
        var cause: String
        var reason: String

        init(from decoder: any Decoder) throws {
            try rejectUnknownFields(in: decoder, known: ["cause", "reason"])
            let container = try decoder.container(keyedBy: FieldName.self)
            cause = try container.decode(String.self, forKey: FieldName("cause"))
            reason = try container.decode(String.self, forKey: FieldName("reason"))
        }
    }

    struct FieldName: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A misspelt field ("knwon") would otherwise be ignored without a word.
    static func rejectUnknownFields(in decoder: any Decoder, known: [String]) throws {
        let container = try decoder.container(keyedBy: FieldName.self)
        let unknown = container.allKeys.map(\.stringValue).filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else {
            let names = unknown.map { "\"\($0)\"" }.joined(separator: ", ")
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "unknown field \(names); the fields are \(known.joined(separator: ", "))"
            ))
        }
    }
}

private func rejectUnknownFields(in decoder: any Decoder, known: [String]) throws {
    try RecommendationCaseDocument.rejectUnknownFields(in: decoder, known: known)
}

private typealias FieldName = RecommendationCaseDocument.FieldName

struct RecommendationCaseFile: Sendable {
    /// How a file writes what the user types.
    enum Style: Sendable {
        /// As pinyin, "ni hao", turned into keys by the key coding. Digits
        /// are allowed too.
        case pinyin
        /// As the digit keys of the 9-key pad, "64426", with 1 for the
        /// separator. The pinyin can be given beside it for the reader.
        case nineKeyDigits
        /// As digit keys too, for typing by initials: every case says in
        /// "initials" what the digits stand for ("n h") and in "pinyin" how
        /// the expected text is read in full.
        case nineKeyInitials

        var resourceName: String {
            switch self {
            case .pinyin: "PinyinRecommendationCases.json"
            case .nineKeyDigits: "NineKeyRecommendationCases.json"
            case .nineKeyInitials: "NineKeyInitialsCases.json"
            }
        }

        /// Whether the input is written as the digit keys.
        var writesDigits: Bool { self != .pinyin }

        /// The first line of the file's summary.
        var summaryTitle: String {
            switch self {
            case .pinyin: "9-key recommendations, cases written as pinyin (\(resourceName))"
            case .nineKeyDigits: "9-key recommendations, cases written as digit keys (\(resourceName))"
            case .nineKeyInitials: "9-key recommendations, typing by initials (\(resourceName))"
            }
        }
    }

    var style = Style.pinyin
    var cases: [RecommendationCase] = []
    var groups: [String] = []
    /// What is wrong with the file, each naming the group and the case.
    var errors: [String] = []

    /// The files in the test bundle, each read once.
    static let pinyin = bundled(.pinyin)
    static let nineKey = bundled(.nineKeyDigits)
    static let initials = bundled(.nineKeyInitials)

    private static func bundled(_ style: Style) -> RecommendationCaseFile {
        guard let url = Bundle.module.url(forResource: style.resourceName, withExtension: nil),
              let data = try? Data(contentsOf: url) else {
            return RecommendationCaseFile(style: style, errors: ["the file is not in the test bundle"])
        }
        let syllables = Set(RecommendationRun.dictionary?.syllables ?? [])
        return RecommendationCaseFile(json: data, style: style, syllables: syllables)
    }

    init(style: Style = .pinyin, cases: [RecommendationCase] = [], errors: [String] = []) {
        self.style = style
        self.cases = cases
        self.errors = errors
    }

    /// - Parameter syllables: The syllables pinyin may be written with. If it
    ///   is empty the pinyin is not checked.
    init(json: Data, style: Style = .pinyin, syllables: Set<String>) {
        self.style = style
        let document: RecommendationCaseDocument
        do {
            document = try JSONDecoder().decode(RecommendationCaseDocument.self, from: json)
        } catch let DecodingError.dataCorrupted(context) where context.underlyingError != nil {
            // Not JSON at all; the underlying error says where.
            let underlying = context.underlyingError.map { ($0 as NSError).userInfo[NSDebugDescriptionErrorKey] ?? $0 }
            errors = ["not valid JSON: \(underlying.map { "\($0)" } ?? context.debugDescription)"]
            return
        } catch let error as DecodingError {
            let path: [any CodingKey] = switch error {
            case .keyNotFound(_, let context), .typeMismatch(_, let context),
                 .valueNotFound(_, let context), .dataCorrupted(let context): context.codingPath
            @unknown default: []
            }
            let place = path.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            errors = ["at \(place.isEmpty ? "the top" : place): \(RecommendationCaseDocument.Entry.describe(error))"]
            return
        } catch {
            errors = ["\(error)"]
            return
        }

        for group in document.groups {
            if groups.contains(group.name) {
                errors.append("the group \"\(group.name)\" appears twice")
            } else {
                groups.append(group.name)
            }
            for (offset, entry) in group.cases.enumerated() {
                // JSON has no line numbers to point at, so a case is named by
                // its group, its place in it and its input.
                func place(_ input: String?) -> String {
                    "group \"\(group.name)\", case \(offset + 1)" + (input.map { " (input \"\($0)\")" } ?? "")
                }
                switch entry {
                case .malformed(let input, let problem):
                    errors.append("\(place(input)): \(problem)")
                case .fields(let fields):
                    do {
                        cases.append(try Self.makeCase(fields, group: group.name, style: style, syllables: syllables))
                    } catch {
                        errors.append("\(place(fields.input)): \(error)")
                    }
                }
            }
        }
    }

    struct ParseError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    /// Checks a decoded case and works out its key presses.
    static func makeCase(
        _ fields: RecommendationCaseDocument.Fields,
        group: String,
        style: Style = .pinyin,
        syllables: Set<String>
    ) throws -> RecommendationCase {
        let steps = try parseInput(fields.input, style: style, syllables: syllables)
        if let initials = fields.initials {
            guard style.writesDigits else {
                throw ParseError("\"initials\" is for the file of digit keys; here the input is what is typed")
            }
            // The initials are what the digits type; the pinyin beside them
            // is the reading in full, which the digits do not type.
            let spelled = try parseInput(initials, style: .pinyin, syllables: syllables)
            guard spelled == steps else {
                throw ParseError("the initials \"\(initials)\" are typed \"\(digitForm(of: spelled))\", which is not the input")
            }
            if let pinyin = fields.pinyin {
                _ = try parseInput(pinyin, style: .pinyin, syllables: syllables)
            }
        } else if style == .nineKeyInitials {
            throw ParseError("\"initials\" is missing")
        } else if let pinyin = fields.pinyin {
            guard style.writesDigits else {
                throw ParseError("\"pinyin\" is for the file of digit keys; here the input is the pinyin")
            }
            // The pinyin is for the reader, so it must say what the digits do.
            let spelled = try parseInput(pinyin, style: .pinyin, syllables: syllables)
            guard spelled == steps else {
                throw ParseError("the pinyin \"\(pinyin)\" is typed \"\(digitForm(of: spelled))\", which is not the input")
            }
        }
        guard !fields.expected.isEmpty else { throw ParseError("no expected text") }
        if style == .nineKeyInitials {
            // The reading in full: a whole syllable for each character.
            guard let pinyin = fields.pinyin else { throw ParseError("\"pinyin\" is missing") }
            let read = pinyin.split { $0 == " " || $0 == "'" }.map { $0.replacingOccurrences(of: "ü", with: "v") }
            for syllable in read where !syllables.isEmpty {
                guard syllables.contains(syllable) || syllables.contains(syllable.replacingOccurrences(of: "ve", with: "ue")) else {
                    throw ParseError("\"\(syllable)\" in the pinyin is not a whole syllable")
                }
            }
            guard read.count == fields.expected.count else {
                throw ParseError("the pinyin \"\(pinyin)\" has \(read.count) syllables for the \(fields.expected.count) characters of \(fields.expected)")
            }
        }

        let requirement: RecommendationCase.Requirement
        if fields.rank == "absent" {
            requirement = .absent
        } else if fields.rank.hasPrefix("top"), let count = Int(fields.rank.dropFirst(3)), count > 0 {
            requirement = .top(count)
        } else {
            throw ParseError("the rank \"\(fields.rank)\" is not top1, top3, top8 (any topN) or absent")
        }

        var known: RecommendationCase.KnownFailure?
        if let marker = fields.known {
            guard let cause = RecommendationCase.Cause(rawValue: marker.cause) else {
                throw ParseError("the known cause \"\(marker.cause)\" is not one of missing, ranking, bug")
            }
            guard !marker.reason.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ParseError("a known failure needs a reason")
            }
            known = .init(cause: cause, reason: marker.reason)
        }
        return RecommendationCase(
            group: group,
            input: fields.input,
            pinyin: fields.pinyin,
            initials: fields.initials,
            steps: steps,
            expected: fields.expected,
            requirement: requirement,
            known: known
        )
    }

    /// Turns the input field into key presses and picks. Letters become
    /// digits through the coding the input method itself uses.
    static func parseInput(
        _ input: String,
        style: Style = .pinyin,
        syllables: Set<String>
    ) throws -> [RecommendationCase.Step] {
        var steps: [RecommendationCase.Step] = []
        var letters = ""

        func flushLetters() throws {
            guard !letters.isEmpty else { return }
            defer { letters = "" }
            guard style == .pinyin else {
                throw ParseError("\"\(letters)\" is pinyin; write the digit keys, and the pinyin in \"pinyin\"")
            }
            // "lve" is how lüe comes out of the ü above; the word list spells it "lue".
            let spelling = letters.replacingOccurrences(of: "ve", with: "ue")
            let isKnown = syllables.isEmpty || syllables.contains { $0.hasPrefix(spelling) }
            guard isKnown else {
                throw ParseError("\"\(letters)\" is not a pinyin syllable or the start of one (put spaces between syllables)")
            }
            for letter in letters.utf8 {
                let code = PinyinKeyCoding.nineKey.code(forLetter: letter)
                steps.append(.key(String(decoding: [code], as: UTF8.self)))
            }
        }

        var rest = Substring(input)
        while let character = rest.first {
            rest = rest.dropFirst()
            switch character {
            case "a"..."z":
                letters.append(character)
                continue
            case "ü":
                letters.append("v")
                continue
            default:
                try flushLetters()
            }
            switch character {
            case " ":
                break
            case "2"..."9":
                steps.append(.key(String(character)))
            case "1" where style.writesDigits:
                steps.append(.key("1"))
            case "'" where style == .pinyin:
                steps.append(.key("1"))
            case "'":
                throw ParseError("the separator is the 1 key; write 1")
            case "<":
                steps.append(.backspace)
            case "[", "(":
                let close: Character = character == "[" ? "]" : ")"
                guard let end = rest.firstIndex(of: close) else { throw ParseError("\"\(character)\" is not closed") }
                let text = rest[..<end].trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { throw ParseError("nothing between \(character) and \(close)") }
                steps.append(character == "[" ? .candidate(text) : .alternative(text))
                rest = rest[rest.index(after: end)...]
            default:
                throw ParseError("\"\(character)\" is not understood in the input")
            }
        }
        try flushLetters()
        guard !steps.isEmpty else { throw ParseError("no input") }
        return steps
    }

    /// Steps as the file of digit keys writes them: "64426 [你好] 62".
    static func digitForm(of steps: [RecommendationCase.Step]) -> String {
        var text = ""
        var lastWasKey = false
        for step in steps {
            let (piece, isKey): (String, Bool) = switch step {
            case .key(let key): (key, true)
            case .backspace: ("<", false)
            case .candidate(let candidate): ("[\(candidate)]", false)
            case .alternative(let reading): ("(\(reading))", false)
            }
            if !text.isEmpty, !(isKey && lastWasKey) { text += " " }
            text += piece
            lastWasKey = isKey
        }
        return text
    }
}

// MARK: - Running

/// What the keyboard showed for one case.
struct RecommendationOutcome: Sendable {
    var testCase: RecommendationCase
    /// Where the expected text came among the candidates, from 1.
    var rank: Int?
    /// The first candidates offered at the end.
    var leading: [String]
    var composition: String
    /// Set if a pick in the input could not be made.
    var stepFailure: String?

    init(testCase: RecommendationCase, observation: RecommendationRun.Observation) {
        self.testCase = testCase
        rank = observation.candidates.firstIndex(of: testCase.expected).map { $0 + 1 }
        leading = Array(observation.candidates.prefix(RecommendationRun.visibleCandidates))
        composition = observation.composition
        stepFailure = observation.stepFailure
    }

    var passes: Bool {
        guard stepFailure == nil else { return false }
        switch testCase.requirement {
        case .top(let count): return rank.map { $0 <= count } ?? false
        case .absent: return rank == nil
        }
    }

    /// What happened, for a failure message or the summary.
    var found: String {
        if let stepFailure { return stepFailure }
        let shown = leading.isEmpty ? "no candidates" : "bar: " + leading.joined(separator: " ")
        let place = rank.map { "at #\($0)" } ?? "not offered"
        return "\(place); \(composition.isEmpty ? "" : "read as \(composition); ")\(shown)"
    }
}

enum RecommendationRun {
    static let dictionary = try? PinyinDictionary.bundled()

    /// How many candidates fit in the bar without scrolling, roughly.
    static let visibleCandidates = 8

    /// What the keyboard showed after some steps.
    struct Observation: Sendable {
        var candidates: [String]
        var composition: String
        var stepFailure: String?
    }

    static let pinyinOutcomes = outcomes(of: RecommendationCaseFile.pinyin)
    static let nineKeyOutcomes = outcomes(of: RecommendationCaseFile.nineKey)
    static let initialsOutcomes = outcomes(of: RecommendationCaseFile.initials)

    /// Every case's outcome, in the file's order.
    static func outcomes(of file: RecommendationCaseFile) -> [RecommendationOutcome] {
        file.cases.compactMap { testCase in
            observations[testCase.steps].map { RecommendationOutcome(testCase: testCase, observation: $0) }
        }
    }

    /// What the keyboard shows for each distinct sequence of steps in the two
    /// files, worked out once. The files share most of their sequences (the
    /// same typing, written as pinyin in one and as digits in the other), and
    /// several cases look for different texts after the same typing.
    static let observations: [[RecommendationCase.Step]: Observation] = {
        let files = [RecommendationCaseFile.pinyin, .nineKey, .initials]
        let all = files.flatMap(\.cases).map(\.steps)
        let sequences = Array(Set(all))
        // One after the other they take about ten seconds in a debug build,
        // so they run side by side. Each gets its own mapping of the
        // dictionary file and its own copy of the key coding: when threads
        // share those, they spend their time contending for the reference
        // counts and finish later than a single thread would.
        //
        // The threads are this function's own because the tests that wait for
        // this value hold the threads of the shared pools while they wait.
        let work = Work(count: sequences.count)
        let threads = (0..<max(1, ProcessInfo.processInfo.activeProcessorCount)).map { _ in
            Thread {
                while let position = work.next() {
                    let observation = observe(
                        sequences[position],
                        dictionary: try? PinyinDictionary.bundled(),
                        coding: copyOfNineKeyCoding()
                    )
                    work.finish(position, with: observation)
                }
                work.threadDone()
            }
        }
        threads.forEach { $0.start() }
        return Dictionary(uniqueKeysWithValues: zip(sequences, work.wait(forThreads: threads.count)))
    }()

    /// Hands out the cases to the threads and collects what they find.
    private final class Work: @unchecked Sendable {
        private let condition = NSCondition()
        private var outcomes: [Observation?]
        private var nextPosition = 0
        private var threadsDone = 0

        init(count: Int) { outcomes = Array(repeating: nil, count: count) }

        func next() -> Int? {
            condition.withLock {
                guard nextPosition < outcomes.count else { return nil }
                nextPosition += 1
                return nextPosition - 1
            }
        }

        func finish(_ position: Int, with outcome: Observation) {
            condition.withLock { outcomes[position] = outcome }
        }

        func threadDone() {
            condition.withLock {
                threadsDone += 1
                condition.broadcast()
            }
        }

        func wait(forThreads count: Int) -> [Observation] {
            condition.withLock {
                while threadsDone < count { condition.wait() }
                return outcomes.compactMap { $0 }
            }
        }
    }

    /// The 9-key coding, letter for letter, in storage of its own.
    static func copyOfNineKeyCoding() -> PinyinKeyCoding {
        let nineKey = PinyinKeyCoding.nineKey
        return PinyinKeyCoding(indexTag: nineKey.indexTag, initialsIndexTag: nineKey.initialsIndexTag) { letter in
            Character(UnicodeScalar(nineKey.code(forLetter: letter.asciiValue ?? 0)))
        }
    }

    /// Types one case with the shared dictionary.
    static func run(_ testCase: RecommendationCase) -> RecommendationOutcome {
        RecommendationOutcome(testCase: testCase, observation: observe(testCase.steps))
    }

    static func observe(
        _ steps: [RecommendationCase.Step],
        dictionary: PinyinDictionary? = dictionary,
        coding: PinyinKeyCoding = .nineKey
    ) -> Observation {
        var method = PinyinNineKeyInputMethod(dictionary: dictionary, coding: coding)
        var text = ""
        var time = 0.0
        func send(_ event: InputEvent) {
            time += 1
            text = method.handle(event, context: InputContext(textBefore: text, time: time)).applied(to: text)
        }

        var stepFailure: String?
        steps: for step in steps {
            switch step {
            case .key(let key):
                send(.key(.character(key)))
            case .backspace:
                send(.key(.backspace))
            case .candidate(let wanted):
                guard let candidate = method.state.candidates.first(where: { $0.text == wanted }) else {
                    let offered = method.state.candidates.prefix(visibleCandidates).map(\.text).joined(separator: " ")
                    stepFailure = "could not pick [\(wanted)]: not offered; bar: \(offered)"
                    break steps
                }
                send(.candidate(candidate))
            case .alternative(let wanted):
                // Shown with ü, whichever way the case spells it.
                let shown = PinyinEngine.displayForm(ofSyllable: wanted)
                guard let alternative = method.state.alternatives.first(where: { $0.text == wanted || $0.text == shown })
                else {
                    let offered = method.state.alternatives.map(\.text).joined(separator: " ")
                    stepFailure = "could not pick (\(wanted)): not among the readings \(offered)"
                    break steps
                }
                send(.alternative(alternative))
            }
        }

        let state = method.state
        return Observation(
            candidates: state.candidates.map(\.text),
            composition: state.composition?.text ?? "",
            stepFailure: stepFailure
        )
    }

    // MARK: Summary

    static func summary(of outcomes: [RecommendationOutcome], in file: RecommendationCaseFile) -> String {
        let groups = file.groups
        func percent(_ part: Int, _ whole: Int) -> String {
            whole == 0 ? "-" : String(format: "%3.0f%%", 100 * Double(part) / Double(whole))
        }
        func pad(_ text: String, _ width: Int) -> String {
            // Good enough for the mostly ASCII group names.
            text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
        }
        func row(_ name: String, _ outcomes: [RecommendationOutcome]) -> String {
            // The ranking columns leave out the cases that want a text absent.
            let ranked = outcomes.filter { $0.testCase.requirement != .absent }
            func within(_ count: Int) -> Int {
                ranked.filter { $0.stepFailure == nil && ($0.rank ?? .max) <= count }.count
            }
            let passing = outcomes.filter(\.passes).count
            let known = outcomes.filter { $0.testCase.known != nil }.count
            let columns = [1, 3, visibleCandidates].map { count in
                let hits = within(count)
                return String(format: "%4d ", hits) + percent(hits, ranked.count)
            }
            return pad(name, 34) + String(format: "%5d  ", outcomes.count) + columns.joined(separator: "  ")
                + String(format: "  %4d ", passing) + percent(passing, outcomes.count)
                + String(format: "  %5d", known)
        }

        var lines = [
            "",
            file.style.summaryTitle,
            "where the expected text came among the candidates",
            "(top 1, top 3 and top \(visibleCandidates) count every case with a rank, whatever rank it asks for;",
            " \"as wanted\" counts the cases that got the rank they ask for, or the absence)",
            "",
            pad("group", 34) + "cases      top 1      top 3      top \(visibleCandidates)  as wanted  known failures",
        ]
        for group in groups {
            lines.append(row(group, outcomes.filter { $0.testCase.group == group }))
        }
        lines.append(row("ALL", outcomes))

        for cause in RecommendationCase.Cause.allCases {
            let failures = outcomes.filter { $0.testCase.known?.cause == cause }
            guard !failures.isEmpty else { continue }
            lines += ["", "Known failures, \(cause.title) (\(failures.count)):"]
            for outcome in failures {
                let testCase = outcome.testCase
                lines.append("  \(testCase.testDescription): \(testCase.known?.reason ?? "")")
                lines.append("      \(outcome.passes ? "NOW PASSES, remove the marker; " : "")\(outcome.found)")
            }
        }

        let unexpected = outcomes.filter { !$0.passes && $0.testCase.known == nil }
        if !unexpected.isEmpty {
            lines += ["", "Failures not marked as known (\(unexpected.count)):"]
            for outcome in unexpected {
                lines.append("  \(outcome.testCase.testDescription)")
                lines.append("      \(outcome.found)")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Tests

/// The checks both files go through.
enum RecommendationChecks {
    static func wellFormed(_ file: RecommendationCaseFile) {
        let name = file.style.resourceName
        #expect(RecommendationRun.dictionary != nil)
        for error in file.errors {
            Issue.record("\(name): \(error)")
        }
        #expect(file.cases.count >= 150)
        for group in file.groups {
            #expect(file.cases.contains { $0.group == group }, "the group \"\(group)\" has no cases")
        }
        // The same case twice would count twice in the summary.
        var seen: [String: RecommendationCase] = [:]
        for testCase in file.cases {
            let key = "\(testCase.steps)|\(testCase.expected)"
            if let first = seen[key] {
                Issue.record("""
                    \(name): \(testCase.testDescription) repeats \
                    \(first.testDescription); they press the same keys for the same text
                    """)
            } else {
                seen[key] = testCase
            }
        }
    }

    static func recommendation(_ outcome: RecommendationOutcome, in file: RecommendationCaseFile) {
        let testCase = outcome.testCase
        if let known = testCase.known {
            if outcome.passes {
                Issue.record("""
                    \(testCase.testDescription) is marked as a known failure but passes now (\(outcome.found)). \
                    Remove "known" from that case in \(file.style.resourceName).
                    """)
            } else {
                withKnownIssue("\(known.cause.title): \(known.reason)") {
                    Issue.record("\(testCase.testDescription): \(outcome.found)")
                }
            }
        } else if !outcome.passes {
            Issue.record("\(testCase.testDescription): \(outcome.found)")
        }
    }

    /// Prints the summary once the tests are over.
    ///
    /// Not while they run: `swift test` drops a piece of the output that it
    /// reads up to the middle of a character, which happens when it gets
    /// more at once than it reads in one go. So the summaries are written a
    /// line at a time with a pause, which among the lines of the running
    /// tests would leave them cut up. They are written unbuffered, since
    /// through `print`, into a pipe, the end can be left behind at the exit.
    static func printSummary(of outcomes: [RecommendationOutcome], in file: RecommendationCaseFile) {
        let summary = RecommendationRun.summary(of: outcomes, in: file)
        summaryLock.lock()
        defer { summaryLock.unlock() }
        if summaries.isEmpty {
            atexit {
                for line in RecommendationChecks.summaries.sorted().joined(separator: "\n").split(
                    separator: "\n", omittingEmptySubsequences: false
                ) {
                    FileHandle.standardOutput.write(Data((line + "\n").utf8))
                    usleep(500)
                }
            }
        }
        summaries.append(summary)
    }

    nonisolated(unsafe) private static var summaries: [String] = []
    private static let summaryLock = NSLock()
}

/// The cases for typing by initials: the digit keys pressed, with what they
/// stand for and how the expected text is read in full.
@Suite struct NineKeyInitialsRecommendationTests {
    @Test func caseFileIsWellFormed() {
        RecommendationChecks.wellFormed(RecommendationCaseFile.initials)
    }

    @Test(arguments: RecommendationCaseFile.initials.cases.indices)
    func recommends(_ position: Int) {
        RecommendationChecks.recommendation(RecommendationRun.initialsOutcomes[position], in: .initials)
    }

    /// Always passes; it is here to print the numbers.
    @Test func summary() {
        RecommendationChecks.printSummary(of: RecommendationRun.initialsOutcomes, in: .initials)
    }

    @Test func everyCaseSaysWhatItsDigitsStandFor() {
        let syllables = Set(RecommendationRun.dictionary?.syllables ?? [])
        func problems(_ entry: String) -> [String] {
            let json = #"{"groups": [{"name": "g", "cases": [\#(entry)]}]}"#
            return RecommendationCaseFile(json: Data(json.utf8), style: .nineKeyInitials, syllables: syllables).errors
        }
        #expect(problems(#"{"input": "64", "initials": "n h", "pinyin": "ni hao", "expected": "你好", "rank": "top8"}"#).isEmpty)
        #expect(problems(#"{"input": "64 [你] 4", "initials": "n h [你] h", "pinyin": "hao", "expected": "好", "rank": "top8"}"#).isEmpty)
        #expect(problems(#"{"input": "68", "initials": "nv", "pinyin": "nv", "expected": "女", "rank": "top8"}"#).isEmpty)
        #expect(problems(#"{"input": "64", "pinyin": "ni hao", "expected": "你好", "rank": "top8"}"#)
            == [#"group "g", case 1 (input "64"): "initials" is missing"#])
        #expect(problems(#"{"input": "64", "initials": "n h", "expected": "你好", "rank": "top8"}"#)
            == [#"group "g", case 1 (input "64"): "pinyin" is missing"#])
        #expect(problems(#"{"input": "64", "initials": "n h", "pinyin": "ni h", "expected": "你好", "rank": "top8"}"#)
            == [#"group "g", case 1 (input "64"): "h" in the pinyin is not a whole syllable"#])
        #expect(problems(#"{"input": "64", "initials": "n h", "pinyin": "ni", "expected": "你好", "rank": "top8"}"#)
            == [#"group "g", case 1 (input "64"): the pinyin "ni" has 1 syllables for the 2 characters of 你好"#])
    }
}

/// The cases whose input is the digit keys pressed on the 9-key pad.
@Suite struct NineKeyRecommendationTests {
    @Test func caseFileIsWellFormed() {
        RecommendationChecks.wellFormed(RecommendationCaseFile.nineKey)
    }

    @Test(arguments: RecommendationCaseFile.nineKey.cases.indices)
    func recommends(_ position: Int) {
        RecommendationChecks.recommendation(RecommendationRun.nineKeyOutcomes[position], in: .nineKey)
    }

    /// Always passes; it is here to print the numbers.
    @Test func summary() {
        RecommendationChecks.printSummary(of: RecommendationRun.nineKeyOutcomes, in: .nineKey)
    }

    @Test func digitInputsAreKeysAsWritten() throws {
        typealias Step = RecommendationCase.Step
        func keys(_ digits: String) -> [Step] { digits.map { .key(String($0)) } }
        let syllables = Set(try #require(RecommendationRun.dictionary).syllables)
        func parse(_ input: String) throws -> [Step] {
            try RecommendationCaseFile.parseInput(input, style: .nineKeyDigits, syllables: syllables)
        }
        #expect(try parse("64426") == keys("64426"))
        // 1 is the separator key.
        #expect(try parse("94126") == keys("94126"))
        #expect(try parse("64426744543 [你好]") == keys("64426744543") + [.candidate("你好")])
        #expect(try parse("64 (mi) 62") == keys("64") + [.alternative("mi")] + keys("62"))
        #expect(try parse("64426 < <") == keys("64426") + [.backspace, .backspace])
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("ni hao") }
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("94'26") }
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("640") }

        // Written back the same way.
        for input in ["64426", "94126", "64426744543 [你好]", "64 (mi) 62", "64426 < <", "94664 (zhong) [中] 486"] {
            #expect(try RecommendationCaseFile.digitForm(of: parse(input)) == input)
        }

        // The pinyin beside the digits has to be what the digits type.
        func load(_ entry: String) -> RecommendationCaseFile {
            let json = #"{"groups": [{"name": "g", "cases": [\#(entry)]}]}"#
            return RecommendationCaseFile(json: Data(json.utf8), style: .nineKeyDigits, syllables: syllables)
        }
        let good = load(#"{"input": "94126", "pinyin": "xi'an", "expected": "西安", "rank": "top1"}"#)
        #expect(good.errors.isEmpty)
        #expect(good.cases.first?.pinyin == "xi'an")
        #expect(good.cases.first?.steps == keys("94126"))
        #expect(load(#"{"input": "64426", "expected": "你好", "rank": "top1"}"#).errors.isEmpty)
        #expect(load(#"{"input": "6442", "pinyin": "ni hao", "expected": "你好", "rank": "top1"}"#).errors
            == [#"group "g", case 1 (input "6442"): the pinyin "ni hao" is typed "64426", which is not the input"#])
        #expect(load(#"{"input": "64426", "pinyin": "ni hoa", "expected": "你好", "rank": "top1"}"#).errors.count == 1)
        #expect(load(#"{"input": "ni hao", "expected": "你好", "rank": "top1"}"#).errors.count == 1)

        // Where less than the pinyin is typed, "initials" says what the
        // digits type and the pinyin is the reading in full.
        let short = load(#"{"input": "64", "initials": "n h", "pinyin": "ni hao", "expected": "你好", "rank": "top8"}"#)
        #expect(short.errors.isEmpty)
        #expect(short.cases.first?.initials == "n h")
        #expect(short.cases.first?.pinyin == "ni hao")
        #expect(short.cases.first?.steps == keys("64"))
        #expect(short.cases.first?.testDescription == "[g] 64 (n h for ni hao) → 你好 (top 8)")
        #expect(load(#"{"input": "644", "initials": "ni h", "pinyin": "ni hao", "expected": "你好", "rank": "top8"}"#).errors.isEmpty)
        #expect(load(#"{"input": "944", "initials": "zh g", "expected": "中国", "rank": "top8"}"#).errors.isEmpty)
        #expect(load(#"{"input": "6414", "initials": "n'h", "expected": "你好", "rank": "top8"}"#).errors
            == [#"group "g", case 1 (input "6414"): the initials "n'h" are typed "614", which is not the input"#])
        #expect(load(#"{"input": "64", "initials": "n g", "pinyin": "ni hao", "expected": "你好", "rank": "top8"}"#).errors.isEmpty)
        #expect(load(#"{"input": "65", "initials": "n h", "pinyin": "ni hao", "expected": "你好", "rank": "top8"}"#).errors
            == [#"group "g", case 1 (input "65"): the initials "n h" are typed "64", which is not the input"#])
        #expect(load(#"{"input": "64", "initials": "n h", "pinyin": "ni hoa", "expected": "你好", "rank": "top8"}"#).errors.count == 1)
    }
}

/// The cases whose input is written as pinyin, typed here on the 9-key pad.
@Suite struct PinyinRecommendationTests {
    @Test func caseFileIsWellFormed() {
        RecommendationChecks.wellFormed(RecommendationCaseFile.pinyin)
    }

    @Test(arguments: RecommendationCaseFile.pinyin.cases.indices)
    func recommends(_ position: Int) {
        RecommendationChecks.recommendation(RecommendationRun.pinyinOutcomes[position], in: .pinyin)
    }

    /// Always passes; it is here to print the numbers.
    @Test func summary() {
        RecommendationChecks.printSummary(of: RecommendationRun.pinyinOutcomes, in: .pinyin)
    }

    // MARK: The file format

    @Test func inputsBecomeKeysThroughTheNineKeyCoding() throws {
        typealias Step = RecommendationCase.Step
        func keys(_ digits: String) -> [Step] { digits.map { .key(String($0)) } }
        let syllables = Set(try #require(RecommendationRun.dictionary).syllables)
        func parse(_ input: String) throws -> [Step] {
            try RecommendationCaseFile.parseInput(input, syllables: syllables)
        }

        #expect(try parse("ni hao") == keys("64426"))
        #expect(try parse("zhong guo") == keys("94664486"))
        #expect(try parse("64426") == keys("64426"))
        #expect(try parse("xi'an") == keys("94126"))
        #expect(try parse("lü") == keys("58"))
        #expect(try parse("ce lüe") == keys("23583"))
        #expect(try parse("lue") == keys("583"))
        #expect(try parse("nv") == keys("68"))
        #expect(try parse("zhong g") == keys("946644"))
        #expect(try parse("ni hao <") == keys("64426") + [.backspace])
        #expect(try parse("ni hao shi jie [你好]") == keys("64426744543") + [.candidate("你好")])
        #expect(try parse("64 (mi) ma") == keys("64") + [.alternative("mi")] + keys("62"))

        // Typos are caught rather than typed.
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("zhogn guo") }
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("nihao") }
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("ni [你") }
        #expect(throws: RecommendationCaseFile.ParseError.self) { try parse("ni 1") }
    }

    @Test func caseEntriesAreDecoded() throws {
        func load(_ cases: String) -> RecommendationCaseFile {
            let json = #"{"groups": [{"name": "g", "cases": [\#(cases)]}]}"#
            return RecommendationCaseFile(json: Data(json.utf8), syllables: ["ni", "hao", "xi", "an", "xie"])
        }
        func parse(_ entry: String) throws -> RecommendationCase {
            let file = load(entry)
            #expect(file.errors.isEmpty)
            return try #require(file.cases.first)
        }
        func problem(_ entry: String) -> String {
            let file = load(entry)
            #expect(file.cases.isEmpty)
            #expect(file.errors.count == 1)
            return file.errors.first ?? ""
        }

        let plain = try parse(#"{"input": "ni hao", "expected": "你好", "rank": "top1"}"#)
        #expect(plain.group == "g")
        #expect(plain.expected == "你好")
        #expect(plain.requirement == .top(1))
        #expect(plain.known == nil)
        #expect(try parse(#"{"input": "xi'an", "expected": "先", "rank": "absent", "note": "n"}"#).requirement == .absent)

        let known = try parse(
            #"{"input": "xie xie ni", "expected": "谢谢你", "rank": "top3", "known": {"cause": "ranking", "reason": "这些你 comes first"}}"#
        )
        #expect(known.requirement == .top(3))
        #expect(known.known == .init(cause: .ranking, reason: "这些你 comes first"))

        // What is wrong is said with the group, the place and the input.
        #expect(problem(#"{"input": "ni hao", "expected": "你好"}"#)
            == #"group "g", case 1 (input "ni hao"): "rank" is missing"#)
        #expect(problem(#"{"expected": "你好", "rank": "top1"}"#) == #"group "g", case 1: "input" is missing"#)
        #expect(problem(#"{"input": "ni hao", "expected": "你好", "rank": 1}"#).contains(#""rank" has the wrong type"#))
        #expect(problem(#"{"input": "ni hao", "expected": "你好", "rank": "first"}"#).contains(#"the rank "first""#))
        #expect(problem(#"{"input": "ni hao", "expected": "", "rank": "top1"}"#).contains("no expected text"))
        #expect(problem(#"{"input": "ni hoa", "expected": "你好", "rank": "top1"}"#).contains(#""hoa" is not a pinyin syllable"#))
        #expect(problem(#"{"input": "ni hao", "expected": "你好", "rank": "top1", "knwon": {}}"#)
            .contains(#"unknown field "knwon""#))
        #expect(problem(#"{"input": "ni hao", "pinyin": "ni hao", "expected": "你好", "rank": "top1"}"#)
            .contains(#""pinyin" is for the file of digit keys"#))
        #expect(problem(#"{"input": "ni hao", "expected": "你好", "rank": "top1", "known": {"cause": "slow", "reason": "x"}}"#)
            .contains(#"the known cause "slow""#))
        #expect(problem(#"{"input": "ni hao", "expected": "你好", "rank": "top1", "known": {"cause": "bug"}}"#)
            .contains(#""known.reason" is missing"#))
        #expect(problem(#"{"input": "ni hao", "expected": "你好", "rank": "top1", "known": {"cause": "bug", "reason": " "}}"#)
            .contains("needs a reason"))

        // A bad case leaves the others in place, and groups keep their order.
        let json = #"""
            {"about": ["x"], "groups": [
              {"name": "b", "note": "n", "cases": [{"input": "ni", "expected": "你", "rank": "top1"}, {"input": "ni"}]},
              {"name": "a", "cases": [{"input": "hao", "expected": "好", "rank": "top3"}]}
            ]}
            """#
        let file = RecommendationCaseFile(json: Data(json.utf8), syllables: [])
        #expect(file.groups == ["b", "a"])
        #expect(file.cases.map(\.input) == ["ni", "hao"])
        #expect(file.errors == [#"group "b", case 2 (input "ni"): "expected" is missing"#])

        // Text that is not JSON, or not this shape, is one error and no cases.
        let broken = RecommendationCaseFile(json: Data(#"{"groups": [{"name": "g", "cases": [}"#.utf8), syllables: [])
        #expect(broken.cases.isEmpty)
        #expect(broken.errors.count == 1)
        #expect(broken.errors.first?.hasPrefix("not valid JSON") == true)
        let shapeless = RecommendationCaseFile(json: Data(#"{"groups": [{"cases": []}]}"#.utf8), syllables: [])
        #expect(shapeless.errors == [#"at .groups[0]: "name" is missing"#])
    }

    @Test func aKnownFailureThatFailsAndAPassAreToldApart() throws {
        func make(_ input: String, _ expected: String, _ rank: String) throws -> RecommendationCase {
            let json = try JSONSerialization.data(withJSONObject: ["input": input, "expected": expected, "rank": rank])
            let fields = try JSONDecoder().decode(RecommendationCaseDocument.Fields.self, from: json)
            return try RecommendationCaseFile.makeCase(fields, group: "g", syllables: [])
        }
        // The runner itself: one case that holds, one that cannot.
        let outcome = RecommendationRun.run(try make("ni hao", "你好", "top1"))
        #expect(outcome.passes)
        #expect(outcome.rank == 1)
        #expect(outcome.composition == "ni'hao")

        #expect(!RecommendationRun.run(try make("ni hao", "再见", "top8")).passes)
        #expect(RecommendationRun.run(try make("ni hao", "再见", "absent")).passes)
        let noPick = RecommendationRun.run(try make("ni hao [再见]", "你", "top8"))
        #expect(noPick.stepFailure != nil)
        #expect(!noPick.passes)
    }
}
