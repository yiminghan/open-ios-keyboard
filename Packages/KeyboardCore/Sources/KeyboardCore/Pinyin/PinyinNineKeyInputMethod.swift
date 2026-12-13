import CoreGraphics
import Foundation

/// Pinyin on a 9-key pad (九宫格). A candidate covering only the leading digits
/// leaves the rest composing; `alternatives` fill the left column while composing
/// to pin the next syllable's reading; "1" separates syllables while composing
/// ("xi'an") and offers punctuation otherwise.
public struct PinyinNineKeyInputMethod: InputMethod, Sendable {
    private struct Pin: Sendable {
        var letters: [UInt8]
        /// `false` for the start of a syllable, such as "zh".
        var isComplete: Bool
    }

    public var traits = HostTraits()
    public private(set) var page: KeyboardPage = .letters

    /// `nil` without a dictionary: keys still work, with no candidates.
    private let engine: PinyinEngine?
    private let preferences: PinyinNineKeyPreferenceStore

    /// ASCII "2" to "9".
    private var codes: [UInt8] = []
    /// Each separator sits before the code at its position.
    private var separators: Set<Int> = []
    /// Only the last pin can be incomplete.
    private var pins: [Pin] = []
    private var analysis = PinyinAnalysis()
    private var readings: [PinyinReading] = []
    private var isPickingPunctuation = false

    private var textBeforeComposition: String?
    /// Recent states we produced; host context reports can lag behind edits.
    private var expectedContexts: [String] = []

    static let maximumCodes = 40
    private static let maximumExpectedContexts = 8
    private static let separatorCode = UInt8(ascii: "1")
    private static let digitCodes = UInt8(ascii: "1")...UInt8(ascii: "9")
    static let clearKey = "重输"
    static let punctuationKey = "，。？"
    static let punctuation = ["，", "。", "？", "！", "、", "：", "；", "……", "～", "“", "”", "（", "）", "《", "》", "@"]
    static let symbols = [
        "$", "&", "@",
        "+", "*", "!",
        "/", "-", ":",
        "，", "？", "。",
        "！", "、", "；",
        "……", "—", "·",
        "“", "”", "‘",
        "’", "（", "）",
        "《", "》", "【",
        "】", "#", "¥",
        "%", "～", "=",
        "(", ")", "[",
        "]", "_", "\\",
    ]

    public init(preferences: PinyinNineKeyPreferenceStore = PinyinNineKeyPreferenceStore()) {
        self.init(dictionary: try? PinyinDictionary.bundled(), preferences: preferences)
    }

    public init(
        dictionary: PinyinDictionary?,
        preferences: PinyinNineKeyPreferenceStore = PinyinNineKeyPreferenceStore()
    ) {
        self.init(dictionary: dictionary, coding: .nineKey, preferences: preferences)
    }

    /// Lets parallel tests give each method its own coding copy.
    init(
        dictionary: PinyinDictionary?,
        coding: PinyinKeyCoding,
        preferences: PinyinNineKeyPreferenceStore = PinyinNineKeyPreferenceStore()
    ) {
        engine = dictionary?.index(for: coding).map(PinyinEngine.init)
        self.preferences = preferences
    }

    public var hasDictionary: Bool { engine != nil }

    private var isComposing: Bool { !codes.isEmpty }

    private var compositionText: String {
        guard !analysis.reading.isEmpty else { return String(decoding: codes, as: UTF8.self) }
        let text = analysis.reading.map(PinyinEngine.displayForm(ofSyllable:)).joined(separator: "'")
        return separators.contains(codes.count) ? text + "'" : text
    }

    private var compositionLetters: String {
        analysis.reading.isEmpty ? String(decoding: codes, as: UTF8.self) : analysis.reading.joined()
    }

    public var state: InputMethodState {
        var candidates: [Candidate] = []
        if isComposing {
            candidates = analysis.candidates.enumerated().map { Candidate(id: $0.offset, text: $0.element.text) }
        } else if isPickingPunctuation {
            candidates = Self.punctuation.enumerated().map { Candidate(id: $0.offset, text: $0.element) }
        }
        let alternatives: [Candidate] = if page == .letters, isComposing {
            readings.enumerated().map {
                Candidate(id: $0.offset, text: PinyinEngine.displayForm(ofSyllable: $0.element.letters))
            }
        } else {
            []
        }
        return InputMethodState(
            layout: layout,
            composition: isComposing ? Composition(text: compositionText, presentation: .inline) : nil,
            candidates: candidates,
            alternatives: alternatives,
            // Otherwise the keyboard would change height with every word.
            reservesCandidateBar: true
        )
    }

    public mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] {
        if event == .contextChanged {
            contextDidChange(context.textBefore)
            return []
        }
        let before = textBeforeComposition(in: context.textBefore)
        let edits = respond(to: event)
        let after = edits.applied(to: before)
        textBeforeComposition = after
        expect(after)
        if isComposing { expect(after + compositionText) }
        return edits
    }

    private mutating func respond(to event: InputEvent) -> [TextEdit] {
        switch event {
        case .key(let key):
            return page == .letters ? pressOnPad(key) : pressOnSymbolPage(key)

        case .candidate(let candidate):
            if isComposing {
                guard analysis.candidates.indices.contains(candidate.id),
                      analysis.candidates[candidate.id].text == candidate.text else { return [] }
                return commitCandidate(at: candidate.id, recordPreference: true)
            }
            guard isPickingPunctuation, Self.punctuation.indices.contains(candidate.id) else { return [] }
            isPickingPunctuation = false
            return [.insert(Self.punctuation[candidate.id])]

        case .alternative(let alternative):
            guard isComposing, readings.indices.contains(alternative.id) else { return [] }
            let reading = readings[alternative.id]
            if pins.last?.isComplete == false { pins.removeLast() }
            pins.append(Pin(letters: Array(reading.letters.utf8), isComplete: reading.isComplete))
            refresh()
            return []

        case .endComposition:
            isPickingPunctuation = false
            return commitLetters()

        case .contextChanged, .suggestion, .keepTypedWord:
            return []
        }
    }

    private mutating func pressOnPad(_ key: KeyAction) -> [TextEdit] {
        let wasPickingPunctuation = isPickingPunctuation
        isPickingPunctuation = false

        switch key {
        case .character(let character):
            guard let code = character.utf8.first, character.utf8.count == 1, Self.digitCodes.contains(code) else {
                return commitEverything() + [.insert(character)]
            }
            if code == Self.separatorCode {
                if isComposing {
                    separators.insert(codes.count)
                    refresh()
                } else {
                    isPickingPunctuation = !wasPickingPunctuation
                }
            } else if codes.count < Self.maximumCodes {
                codes.append(code)
                refresh()
            }
            return []

        case .backspace:
            guard isComposing else { return wasPickingPunctuation ? [] : [.deleteBackward] }
            if separators.remove(codes.count) == nil {
                codes.removeLast()
                separators = separators.filter { $0 <= codes.count }
                while pins.reduce(0, { $0 + $1.letters.count }) > codes.count {
                    pins.removeLast()
                }
            }
            refresh()
            return []

        case .space:
            guard isComposing else { return [.insert(" ")] }
            guard let first = analysis.candidates.first else { return commitLetters() }
            let matchedKey = preferenceKey(forLeadingCodeCount: min(first.codeCount, codes.count))
            let shouldRecord = !pins.isEmpty || preferences.preference(forKey: matchedKey) != nil
            return commitCandidate(at: 0, recordPreference: shouldRecord)

        case .return:
            return isComposing ? commitLetters() : [.insert("\n")]

        case .custom(Self.clearKey):
            clearComposition()
            return []

        case .custom(Self.punctuationKey):
            if isComposing {
                let edits = commitEverything()
                isPickingPunctuation = true
                return edits
            }
            if wasPickingPunctuation {
                return [.insert("，")]
            }
            isPickingPunctuation = true
            return []

        case .page(let newPage):
            let edits = commitEverything()
            page = newPage
            return edits

        case .shift, .globe, .emoji, .custom:
            return []
        }
    }

    private mutating func pressOnSymbolPage(_ key: KeyAction) -> [TextEdit] {
        switch key {
        case .character(let character): return [.insert(character)]
        case .backspace: return [.deleteBackward]
        case .space: return [.insert(" ")]
        case .return: return [.insert("\n")]
        case .page(let newPage):
            page = newPage
            return []
        case .shift, .globe, .emoji, .custom:
            return []
        }
    }

    private mutating func refresh() {
        guard let engine, isComposing else {
            analysis = PinyinAnalysis()
            readings = []
            return
        }
        var boundaries = separators
        var pinnedLetters: [UInt8] = []
        var nextReadingStart = 0
        for pin in pins {
            pinnedLetters += pin.letters
            if pin.isComplete {
                nextReadingStart = pinnedLetters.count
                boundaries.insert(nextReadingStart)
            }
        }
        let start = nextReadingStart
        analysis = engine.analyze(PinyinInput(codes: codes, boundaries: boundaries, pinnedLetters: pinnedLetters))

        let nextSeparator = separators.filter { $0 > start }.min()
        readings = engine.readings(
            of: codes[start...],
            maximumLength: (nextSeparator ?? Int.max) - start,
            startingWith: pins.last.flatMap { $0.isComplete ? nil : $0.letters } ?? [],
            allowsIncomplete: nextSeparator == nil,
            // One code before a trailing separator is a whole syllable ("o"), not an initial.
            allowsInitials: !(nextSeparator == codes.count && codes.count - start == 1)
        )

        applyPreferences(using: engine, boundaries: boundaries, pinnedLetters: pinnedLetters)
    }

    private mutating func applyPreferences(
        using engine: PinyinEngine,
        boundaries: Set<Int>,
        pinnedLetters: [UInt8]
    ) {
        let key = PinyinNineKeyPreferenceStore.key(for: codes[...], separators: separators)
        guard let preference = preferences.preference(forKey: key) else { return }

        let compatibleCandidates = preference.candidates.filter { choice in
            if choice.reading.isEmpty {
                return analysis.candidates.contains { $0.text == choice.text && $0.codeCount == codes.count }
            }
            return Self.isReadingCompatible(
                choice.reading,
                isComplete: choice.readingIsComplete,
                with: codes,
                boundaries: boundaries,
                pinnedLetters: pinnedLetters,
                coding: engine.index.coding
            )
        }

        let compatibleReading: (syllables: [String], isComplete: Bool)? = {
            guard let syllables = preference.preferredReading,
                  Self.isReadingCompatible(
                      syllables,
                      isComplete: preference.preferredReadingIsComplete,
                      with: codes,
                      boundaries: boundaries,
                      pinnedLetters: pinnedLetters,
                      coding: engine.index.coding
                  ) else { return nil }
            return (syllables, preference.preferredReadingIsComplete)
        }()

        let topCandidateRevision = compatibleCandidates.first?.revision ?? 0
        let readingPreferenceLeads = compatibleReading != nil
            && preference.preferredReadingRevision > topCandidateRevision

        var promotedCandidates: [PinyinMatch] = []
        var promotedReadings: [PinyinAnalysis.CandidateReading] = []
        var seen: Set<String> = []
        var appliedReading: [String]?

        func appendUnique(_ match: PinyinMatch, reading: PinyinAnalysis.CandidateReading) {
            guard seen.insert(match.text).inserted else { return }
            promotedCandidates.append(match)
            promotedReadings.append(reading)
        }

        if readingPreferenceLeads, let compatibleReading {
            var readingBoundaries = boundaries
            var offset = 0
            for (index, syllable) in compatibleReading.syllables.enumerated() {
                offset += syllable.utf8.count
                let isLast = index == compatibleReading.syllables.count - 1
                if !isLast || compatibleReading.isComplete {
                    readingBoundaries.insert(offset)
                }
            }
            let readingPinned = compatibleReading.syllables.flatMap { Array($0.utf8) }
            let readingAnalysis = engine.analyze(
                PinyinInput(codes: codes, boundaries: readingBoundaries, pinnedLetters: readingPinned)
            )
            for (index, match) in readingAnalysis.candidates.enumerated() where match.codeCount == codes.count {
                let candidateReading = readingAnalysis.candidateReadings.indices.contains(index)
                    ? readingAnalysis.candidateReadings[index]
                    : PinyinAnalysis.CandidateReading(
                        syllables: compatibleReading.syllables,
                        isComplete: compatibleReading.isComplete
                    )
                appendUnique(match, reading: candidateReading)
            }
            appliedReading = compatibleReading.syllables
        }

        for choice in compatibleCandidates {
            let match = PinyinMatch(text: choice.text, codeCount: codes.count)
            let reading: PinyinAnalysis.CandidateReading
            if !choice.reading.isEmpty {
                reading = PinyinAnalysis.CandidateReading(
                    syllables: choice.reading,
                    isComplete: choice.readingIsComplete
                )
            } else if let existingIndex = analysis.candidates.firstIndex(where: {
                $0.text == choice.text && $0.codeCount == codes.count
            }), analysis.candidateReadings.indices.contains(existingIndex) {
                reading = analysis.candidateReadings[existingIndex]
            } else {
                reading = PinyinAnalysis.CandidateReading(syllables: [], isComplete: true)
            }
            appendUnique(match, reading: reading)
            if appliedReading == nil, !reading.syllables.isEmpty {
                appliedReading = reading.syllables
            }
        }

        guard !promotedCandidates.isEmpty || appliedReading != nil else { return }

        for (index, match) in analysis.candidates.enumerated() {
            let candidateReading = analysis.candidateReadings.indices.contains(index)
                ? analysis.candidateReadings[index]
                : PinyinAnalysis.CandidateReading(syllables: [], isComplete: true)
            appendUnique(match, reading: candidateReading)
        }

        let limit = max(engine.candidateLimit, compatibleCandidates.count)
        if promotedCandidates.count > limit {
            promotedCandidates.removeLast(promotedCandidates.count - limit)
            promotedReadings.removeLast(promotedReadings.count - limit)
        }

        analysis.candidates = promotedCandidates
        analysis.candidateReadings = promotedReadings
        if let appliedReading, !appliedReading.isEmpty {
            analysis.reading = appliedReading
            if pins.isEmpty,
               let firstSyllable = appliedReading.first,
               let index = readings.firstIndex(where: { $0.letters == firstSyllable }),
               index > 0 {
                let preferred = readings.remove(at: index)
                readings.insert(preferred, at: 0)
            }
        }
    }

    private static func isReadingCompatible(
        _ syllables: [String],
        isComplete: Bool,
        with codes: [UInt8],
        boundaries: Set<Int>,
        pinnedLetters: [UInt8],
        coding: PinyinKeyCoding
    ) -> Bool {
        guard !syllables.isEmpty else { return false }
        var letters: [UInt8] = []
        letters.reserveCapacity(codes.count)
        var syllableEnds: Set<Int> = []
        for syllable in syllables {
            guard !syllable.isEmpty else { return false }
            letters.append(contentsOf: syllable.utf8)
            syllableEnds.insert(letters.count)
        }
        guard letters.count == codes.count else { return false }
        for position in 0..<codes.count {
            if coding.code(forLetter: letters[position]) != codes[position] { return false }
            if position < pinnedLetters.count, pinnedLetters[position] != letters[position] { return false }
        }
        for boundary in boundaries where boundary > 0 && boundary < codes.count {
            if !syllableEnds.contains(boundary) { return false }
        }
        if boundaries.contains(codes.count), !isComplete { return false }
        return true
    }

    private func preferenceKey(forLeadingCodeCount covered: Int) -> String {
        guard covered > 0, covered <= codes.count else { return "" }
        var matchedSeparators = separators.filter { $0 > 0 && $0 < covered }
        if covered == codes.count, separators.contains(covered) {
            matchedSeparators.insert(covered)
        }
        return PinyinNineKeyPreferenceStore.key(for: codes.prefix(covered), separators: matchedSeparators)
    }

    private mutating func clearComposition() {
        codes = []
        separators = []
        pins = []
        refresh()
    }

    private mutating func commitCandidate(at index: Int, recordPreference: Bool) -> [TextEdit] {
        guard analysis.candidates.indices.contains(index) else { return [] }
        let match = analysis.candidates[index]
        let covered = min(match.codeCount, codes.count)
        if recordPreference, covered > 0 {
            let key = preferenceKey(forLeadingCodeCount: covered)
            let candidateReading = analysis.candidateReadings.indices.contains(index)
                ? analysis.candidateReadings[index]
                : nil
            preferences.recordCandidate(
                match.text,
                reading: candidateReading?.syllables ?? [],
                readingIsComplete: candidateReading?.isComplete ?? true,
                forKey: key
            )
        }
        return commit(match)
    }

    private mutating func commit(_ match: PinyinMatch) -> [TextEdit] {
        var covered = min(match.codeCount, codes.count)
        codes.removeFirst(covered)
        separators = Set(separators.compactMap { $0 > covered ? $0 - covered : nil })
        while covered > 0, let pin = pins.first {
            if pin.letters.count <= covered {
                pins.removeFirst()
            } else {
                pins[0].letters.removeFirst(covered)
            }
            covered -= min(covered, pin.letters.count)
        }
        if codes.isEmpty {
            clearComposition()
        } else {
            refresh()
        }
        return [.insert(match.text)]
    }

    private mutating func commitLetters() -> [TextEdit] {
        guard isComposing else { return [] }
        if !pins.isEmpty, !analysis.reading.isEmpty {
            let key = preferenceKey(forLeadingCodeCount: codes.count)
            let isComplete = pins.reduce(0, { $0 + $1.letters.count }) == codes.count
                ? (pins.last?.isComplete ?? true)
                : (analysis.candidateReadings.first?.isComplete ?? true)
            preferences.recordReading(analysis.reading, isComplete: isComplete, forKey: key)
        }
        let letters = compositionLetters
        clearComposition()
        return [.insert(letters)]
    }

    /// For when the user moves on without choosing.
    private mutating func commitEverything() -> [TextEdit] {
        var text = ""
        while isComposing {
            guard let first = analysis.candidates.first, first.codeCount > 0 else {
                text += compositionLetters
                clearComposition()
                break
            }
            text += first.text
            _ = commitCandidate(at: 0, recordPreference: !pins.isEmpty)
        }
        return text.isEmpty ? [] : [.insert(text)]
    }

    /// The host's report may or may not include the marked text.
    private func textBeforeComposition(in context: String) -> String {
        guard isComposing else { return context }
        let marked = compositionText
        if let known = textBeforeComposition {
            if context == known { return context }
            if context == known + marked { return known }
        }
        return context.hasSuffix(marked) ? String(context.dropLast(marked.count)) : context
    }

    private mutating func expect(_ context: String) {
        expectedContexts.append(context)
        if expectedContexts.count > Self.maximumExpectedContexts { expectedContexts.removeFirst() }
    }

    /// On an outside change the host has already committed the marked text, so
    /// the composition is dropped rather than committed later in the wrong place.
    private mutating func contextDidChange(_ context: String) {
        let isExpected = expectedContexts.contains { expected in
            // Some hosts report only the end of the text.
            context == expected
                || (!context.isEmpty && !expected.isEmpty
                    && (context.hasSuffix(expected) || expected.hasSuffix(context)))
        }
        guard !isExpected else { return }
        if isComposing {
            clearComposition()
        }
        isPickingPunctuation = false
        textBeforeComposition = context
        expectedContexts = [context]
    }

    private static let columns = 5.0
    private static let rightColumn = 4.0

    private var layout: KeyboardLayout {
        switch page {
        case .letters: padLayout
        case .numbers: numberLayout
        default: symbolLayout
        }
    }

    private var returnKey: Key {
        var key = Key(.return)
        if isComposing {
            key.label = .text("确认")
            key.accessibilityLabel = "确认"
        } else if traits.returnKeyType == .default {
            key.label = .symbol("return.left")
            key.accessibilityLabel = "换行"
            key.style = .modifier
        } else {
            key.label = .text(traits.returnKeyType.chineseTitle)
            key.accessibilityLabel = traits.returnKeyType.chineseTitle
            key.style = .prominent
        }
        return key
    }

    private static func textKey(_ text: String, size: Key.LabelSize = .medium, style: Key.Style = .modifier) -> Key {
        Key(action: .character(text), label: .text(text), labelSize: size, style: style)
    }

    private static func labeled(_ action: KeyAction, _ label: String, style: Key.Style? = nil) -> Key {
        Key(action: action, label: .text(label), style: style ?? (action == .space ? .character : .modifier))
    }

    private static func pad(_ keys: [Key]) -> [KeyPlacement] {
        keys.enumerated().map { index, key in
            KeyPlacement(key, column: 1 + Double(index % 3), row: Double(index / 3), width: 1)
        }
    }

    private func leftNavigationKeys(activePage: KeyboardPage) -> [KeyPlacement] {
        let bottomLeft: Key = if traits.showsGlobeKey {
            Key(
                action: .globe,
                label: .symbol("globe"),
                accessibilityLabel: traits.inputModeSwitchLabel.map { $0 == "EN" ? "切换到英文" : "切换输入法" }
            )
        } else {
            Self.textKey("、", size: .medium)
        }
        return [
            KeyPlacement(
                Key(
                    action: .page(.numbers),
                    label: .text("123"),
                    labelSize: .small,
                    accessibilityLabel: "数字",
                    style: activePage == .numbers ? .active : .modifier
                ),
                column: 0, row: 0
            ),
            KeyPlacement(
                Key(
                    action: .page(.letters),
                    label: .text("拼音"),
                    labelSize: .small,
                    accessibilityLabel: "拼音",
                    style: activePage == .letters ? .active : .modifier
                ),
                column: 0, row: 1
            ),
            KeyPlacement(
                Key(
                    action: .page(.symbols),
                    label: .text("符号"),
                    labelSize: .small,
                    accessibilityLabel: "符号",
                    style: activePage == .symbols ? .active : .modifier
                ),
                column: 0, row: 2
            ),
            KeyPlacement(bottomLeft, column: 0, row: 3),
        ]
    }

    private var rightColumnKeys: [KeyPlacement] {
        let middleKey: Key = if isComposing {
            Key(action: .custom(Self.clearKey), label: .text(Self.clearKey), labelSize: .small, accessibilityLabel: Self.clearKey, style: .modifier)
        } else if traits.showsGlobeKey {
            // The globe key takes the corner that otherwise holds “、”.
            Self.textKey("、", size: .medium)
        } else {
            Self.textKey("；", size: .medium)
        }
        let deleteKey = Key(action: .backspace, label: .symbol("delete.left"), accessibilityLabel: "删除", style: .modifier)
        return [
            KeyPlacement(deleteKey, column: Self.rightColumn, row: 0),
            KeyPlacement(middleKey, column: Self.rightColumn, row: 1),
            KeyPlacement(returnKey, column: Self.rightColumn, row: 2, height: 2),
        ]
    }

    private var padLayout: KeyboardLayout {
        let letters = ["abc", "def", "ghi", "jkl", "mno", "pqrs", "tuv", "wxyz"]
        var padKeys = [Key(
            action: .character("1"),
            label: .text(isComposing ? "分词" : "标点"),
            labelSize: .small,
            accessibilityLabel: isComposing ? "分词" : "常用标点",
            style: .character
        )]
        padKeys += letters.enumerated().map { index, letters in
            Key(
                action: .character(String(index + 2)),
                label: .text(letters),
                labelSize: .medium,
                style: .character
            )
        }

        var keys = Self.pad(padKeys)
        if !isComposing {
            keys += leftNavigationKeys(activePage: .letters)
        }
        keys += [
            KeyPlacement(
                Key(
                    action: .custom(Self.punctuationKey),
                    label: .text("，。？"),
                    labelSize: .small,
                    accessibilityLabel: "常用标点",
                    style: isPickingPunctuation ? .active : .character
                ),
                column: 1, row: 3
            ),
            KeyPlacement(
                Key(
                    action: .space,
                    label: .text("空格"),
                    labelSize: .small,
                    accessibilityLabel: isComposing ? "确认首选候选词" : "空格",
                    style: .character
                ),
                column: 2, row: 3
            ),
            KeyPlacement(
                Key(
                    action: .emoji,
                    label: .symbol("face.smiling"),
                    labelSize: .medium,
                    accessibilityLabel: "表情",
                    style: .character
                ),
                column: 3, row: 3
            ),
        ]
        keys += rightColumnKeys

        var layout = KeyboardLayout(columns: Self.columns, rows: 4, keys: keys, style: .grid)
        if isComposing {
            layout.alternativesFrame = CGRect(x: 0, y: 0, width: 1, height: 4)
        }
        return layout
    }

    private var numberLayout: KeyboardLayout {
        var keys = leftNavigationKeys(activePage: .numbers)
        keys += Self.pad((1...9).map { Self.textKey(String($0), size: .large, style: .character) })
        keys += [
            KeyPlacement(Self.textKey(".", size: .large, style: .character), column: 1, row: 3),
            KeyPlacement(Self.textKey("0", size: .large, style: .character), column: 2, row: 3),
            KeyPlacement(
                Key(action: .space, label: .text("空格"), labelSize: .small, accessibilityLabel: "空格", style: .character),
                column: 3, row: 3
            ),
        ]
        keys += rightColumnKeys
        return KeyboardLayout(columns: Self.columns, rows: 4, keys: keys, style: .grid)
    }

    private var symbolLayout: KeyboardLayout {
        let keys = leftNavigationKeys(activePage: .symbols) + rightColumnKeys
        var layout = KeyboardLayout(columns: Self.columns, rows: 4, keys: keys, style: .grid)
        layout.symbolGrid = SymbolGrid(frame: CGRect(x: 1, y: 0, width: 3, height: 4), columns: 3, symbols: Self.symbols)
        return layout
    }
}

extension ReturnKeyType {
    public var chineseTitle: String {
        switch self {
        case .default: "换行"
        case .go: "前往"
        case .search: "搜索"
        case .join: "加入"
        case .next: "下一项"
        case .route: "路线"
        case .send: "发送"
        case .done: "完成"
        case .continue: "继续"
        case .emergencyCall: "紧急"
        }
    }
}
