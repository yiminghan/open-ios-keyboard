import CoreGraphics
import Foundation

/// Pinyin on a 9-key pad (九宫格): each of the keys 2 to 9 stands for three
/// or four letters, the digits typed are read as pinyin with the help of the
/// dictionary, and the user picks the text from the candidates.
///
/// - The composition is shown as the likeliest pinyin for the digits, such as
///   "ni'hao" for 64426.
/// - Picking a candidate commits it. If it stands for only the first digits,
///   the rest stay in the composition.
/// - Space picks the first candidate, return commits the pinyin letters, and
///   backspace takes back the last digit.
/// - `alternatives` lists the ways to read the next syllable. Picking one
///   holds the candidates to that reading.
/// - The "1" key separates syllables while composing ("xi'an"), and offers
///   punctuation otherwise.
public struct PinyinNineKeyInputMethod: InputMethod, Sendable {
    /// A reading the user picked for some digits.
    private struct Pin: Sendable {
        var letters: [UInt8]
        /// A whole syllable, rather than the start of one such as "zh".
        var isComplete: Bool
    }

    public var traits = HostTraits()
    public private(set) var page: KeyboardPage = .letters

    /// `nil` if the dictionary could not be loaded. The keys still work then,
    /// but there are no candidates.
    private let engine: PinyinEngine?

    /// The digits being composed, as ASCII "2" to "9".
    private var codes: [UInt8] = []
    /// Where the user put a syllable separator: before the code at each position.
    private var separators: Set<Int> = []
    /// Readings picked for the leading codes, in order. Only the last one can
    /// be incomplete.
    private var pins: [Pin] = []
    private var analysis = PinyinAnalysis()
    private var readings: [PinyinReading] = []
    private var isPickingPunctuation = false

    /// The text before the composition, as last worked out.
    private var textBeforeComposition: String?
    /// What the host may report as the text before the cursor if nothing but
    /// this keyboard has changed it: the last few states, since reports can
    /// lag behind the edits.
    private var expectedContexts: [String] = []

    static let maximumCodes = 40
    static let clearKey = "重输"
    static let punctuation = ["，", "。", "？", "！", "、", "：", "；", "…", "～", "“", "”", "（", "）", "《", "》", "@"]

    /// Creates the method with the dictionary that ships with the keyboard.
    public init() {
        self.init(dictionary: try? PinyinDictionary.bundled())
    }

    public init(dictionary: PinyinDictionary?) {
        self.init(dictionary: dictionary, coding: .nineKey)
    }

    /// For tests that run many methods side by side, which pass each its own
    /// copy of the coding so the threads do not share one.
    init(dictionary: PinyinDictionary?, coding: PinyinKeyCoding) {
        engine = dictionary?.index(for: coding).map(PinyinEngine.init)
    }

    /// Whether the dictionary was found and could be read.
    public var hasDictionary: Bool { engine != nil }

    // MARK: - State

    private var isComposing: Bool { !codes.isEmpty }

    /// The pinyin shown for the digits, such as "ni'hao".
    private var compositionText: String {
        guard !analysis.reading.isEmpty else { return String(decoding: codes, as: UTF8.self) }
        let text = analysis.reading.map(PinyinEngine.displayForm(ofSyllable:)).joined(separator: "'")
        return separators.contains(codes.count) ? text + "'" : text
    }

    /// The pinyin as plain letters, for committing as it is.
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
        return InputMethodState(
            layout: layout,
            composition: isComposing ? Composition(text: compositionText, presentation: .inline) : nil,
            candidates: candidates,
            alternatives: readings.enumerated().map {
                Candidate(id: $0.offset, text: PinyinEngine.displayForm(ofSyllable: $0.element.letters))
            },
            // Otherwise the keyboard would change height with every word.
            reservesCandidateBar: true
        )
    }

    // MARK: - Events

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
                return commit(analysis.candidates[candidate.id])
            }
            guard isPickingPunctuation, Self.punctuation.indices.contains(candidate.id) else { return [] }
            isPickingPunctuation = false
            return [.insert(Self.punctuation[candidate.id])]

        case .alternative(let alternative):
            guard readings.indices.contains(alternative.id) else { return [] }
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
            guard let code = character.utf8.first, character.utf8.count == 1, (49...57).contains(code) else {
                // A punctuation key: finish the composition, then type it.
                return commitEverything() + [.insert(character)]
            }
            if code == 49 {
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
            return commit(first)

        case .return:
            return isComposing ? commitLetters() : [.insert("\n")]

        case .custom(Self.clearKey):
            clearComposition()
            return []

        case .page(let newPage):
            let edits = commitEverything()
            page = newPage
            return edits

        case .shift, .globe, .nextInputMode, .custom:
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
        case .shift, .globe, .nextInputMode, .custom:
            return []
        }
    }

    // MARK: - Composition

    private mutating func refresh() {
        guard let engine, isComposing else {
            analysis = PinyinAnalysis()
            readings = []
            return
        }
        var boundaries = separators
        var pinnedLetters: [UInt8] = []
        // Where the next syllable to choose a reading for starts.
        var start = 0
        for pin in pins {
            pinnedLetters += pin.letters
            if pin.isComplete {
                start = pinnedLetters.count
                boundaries.insert(start)
            }
        }
        analysis = engine.analyze(PinyinInput(codes: codes, boundaries: boundaries, pinnedLetters: pinnedLetters))

        let nextSeparator = separators.filter { $0 > start }.min()
        readings = engine.readings(
            of: codes[start...],
            maximumLength: (nextSeparator ?? Int.max) - start,
            startingWith: pins.last.flatMap { $0.isComplete ? nil : $0.letters } ?? [],
            allowsIncomplete: nextSeparator == nil,
            // One code before a separator at the end is a whole syllable
            // ("o"), not a character's initial.
            allowsInitials: !(nextSeparator == codes.count && codes.count - start == 1)
        )
    }

    private mutating func clearComposition() {
        codes = []
        separators = []
        pins = []
        refresh()
    }

    /// Commits a candidate and keeps composing the codes it did not cover.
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

    /// Commits the pinyin as letters.
    private mutating func commitLetters() -> [TextEdit] {
        guard isComposing else { return [] }
        let letters = compositionLetters
        clearComposition()
        return [.insert(letters)]
    }

    /// Commits the best candidates for the whole composition, one after the
    /// other, for when the user moves on without choosing.
    private mutating func commitEverything() -> [TextEdit] {
        var text = ""
        while isComposing {
            guard let first = analysis.candidates.first, first.codeCount > 0 else {
                text += compositionLetters
                clearComposition()
                break
            }
            text += first.text
            _ = commit(first)
        }
        return text.isEmpty ? [] : [.insert(text)]
    }

    // MARK: - Changes from outside

    /// Works out the text before the composition from what the host reports
    /// before the cursor, which may or may not include the marked text.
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
        if expectedContexts.count > 8 { expectedContexts.removeFirst() }
    }

    /// The host says the text or cursor changed. If that is not the result of
    /// this method's own edits, the user moved the cursor or the text was
    /// changed under the keyboard. The host has dealt with the marked text by
    /// then (text fields commit it as it is), so the composition is dropped
    /// rather than committed later somewhere it was not typed.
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

    // MARK: - Layout

    // The pad's grid: a column on each side of three columns of wide keys.
    private static let columns = 60.0
    private static let sideWidth = 9.0
    private static let padWidth = 14.0
    private static let rightColumn = sideWidth + 3 * padWidth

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
        } else {
            key.label = .text(traits.returnKeyType.chineseTitle)
            key.style = traits.returnKeyType == .default ? .modifier : .prominent
        }
        return key
    }

    private static func textKey(_ text: String, size: Key.LabelSize = .medium, style: Key.Style = .modifier) -> Key {
        Key(action: .character(text), label: .text(text), labelSize: size, style: style)
    }

    private static func labeled(_ action: KeyAction, _ label: String) -> Key {
        Key(action: action, label: .text(label), style: action == .space ? .character : .modifier)
    }

    /// Four keys down the left column, over the top three rows.
    private static func leftColumn(_ texts: [String]) -> [KeyPlacement] {
        let height = 3 / Double(texts.count)
        return texts.enumerated().map { index, text in
            KeyPlacement(textKey(text), column: 0, row: Double(index) * height, width: sideWidth, height: height)
        }
    }

    /// The three by three block of wide keys.
    private static func pad(_ keys: [Key]) -> [KeyPlacement] {
        keys.enumerated().map { index, key in
            KeyPlacement(
                key,
                column: sideWidth + Double(index % 3) * padWidth,
                row: Double(index / 3),
                width: padWidth
            )
        }
    }

    private var padLayout: KeyboardLayout {
        let letters = ["ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]
        var padKeys = [Key(
            action: .character("1"),
            label: .text(isComposing ? "分词" : "，。？！"),
            labelSize: .small,
            secondaryLabel: "1",
            style: .character
        )]
        padKeys += letters.enumerated().map { index, letters in
            Key(
                action: .character(String(index + 2)),
                label: .text(letters),
                labelSize: .medium,
                secondaryLabel: String(index + 2),
                style: .character
            )
        }

        var keys = Self.pad(padKeys)
        keys += [
            KeyPlacement(Key(.backspace), column: Self.rightColumn, row: 0, width: Self.sideWidth),
            KeyPlacement(
                isComposing ? Self.labeled(.custom(Self.clearKey), Self.clearKey) : Self.textKey("、"),
                column: Self.rightColumn, row: 1, width: Self.sideWidth
            ),
            KeyPlacement(returnKey, column: Self.rightColumn, row: 2, width: Self.sideWidth, height: 2),
        ]

        // The bottom row, up to the return key: page switches, the keys the
        // host asks for, and space with whatever room is left.
        var leading = [Self.labeled(.page(.symbols), "符"), Key(.page(.numbers))]
        if let label = traits.inputModeSwitchLabel {
            leading.append(Self.labeled(.nextInputMode, label))
        }
        if traits.showsGlobeKey {
            leading.append(Key(.globe))
        }
        let widths: [Double] = switch leading.count {
        case 2: [9, 9]
        case 3: [9, 8, 8]
        default: [8, 8, 7.5, 7.5]
        }
        var column = 0.0
        for (key, width) in zip(leading, widths) {
            keys.append(KeyPlacement(key, column: column, row: 3, width: width))
            column += width
        }
        keys.append(KeyPlacement(Self.labeled(.space, "空格"), column: column, row: 3, width: Self.rightColumn - column))

        var layout = KeyboardLayout(columns: Self.columns, rows: 4, keys: keys)
        let leftColumn = CGRect(x: 0, y: 0, width: Self.sideWidth, height: 3)
        if isComposing {
            // The readings of the next syllable take the punctuation's place.
            layout.alternativesFrame = leftColumn
        } else {
            layout.keys += Self.leftColumn(["，", "。", "？", "！"])
        }
        return layout
    }

    private var numberLayout: KeyboardLayout {
        var keys = Self.leftColumn(["+", "-", "*", "/"])
        keys += Self.pad((1...9).map { Self.textKey(String($0), size: .large, style: .character) })
        keys += [
            KeyPlacement(Key(.backspace), column: Self.rightColumn, row: 0, width: Self.sideWidth),
            KeyPlacement(Self.textKey("."), column: Self.rightColumn, row: 1, width: Self.sideWidth),
            KeyPlacement(returnKey, column: Self.rightColumn, row: 2, width: Self.sideWidth, height: 2),
            KeyPlacement(Self.labeled(.page(.letters), "返回"), column: 0, row: 3, width: Self.sideWidth),
            KeyPlacement(Self.labeled(.page(.symbols), "符"), column: Self.sideWidth, row: 3, width: Self.padWidth),
            KeyPlacement(
                Self.textKey("0", size: .large, style: .character),
                column: Self.sideWidth + Self.padWidth, row: 3, width: Self.padWidth
            ),
            KeyPlacement(
                Self.labeled(.space, "空格"),
                column: Self.sideWidth + 2 * Self.padWidth, row: 3, width: Self.padWidth
            ),
        ]
        return KeyboardLayout(columns: Self.columns, rows: 4, keys: keys)
    }

    private var symbolLayout: KeyboardLayout {
        func row(_ symbols: String) -> [KeySlot] {
            symbols.map { KeySlot(Self.textKey(String($0), style: .character)) }
        }
        return KeyboardLayout(rows: [
            row("，。？！、；：…—·"),
            row("“”‘’（）《》【】"),
            row("@#¥%*+-/") + [KeySlot(.backspace, width: .units(2))],
            [
                KeySlot(Self.labeled(.page(.letters), "返回"), width: .units(2)),
                KeySlot(.page(.numbers), width: .units(1.5)),
                KeySlot(Self.labeled(.space, "空格"), width: .flexible),
                KeySlot(returnKey, width: .units(2.5)),
            ],
        ])
    }
}

extension ReturnKeyType {
    /// The return key's label on a Chinese keyboard.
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
