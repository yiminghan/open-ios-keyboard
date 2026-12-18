import Foundation

/// Layout pages omit the bottom row, which the input method supplies.
public struct LatinLayout: Sendable {
    public var pages: [KeyboardPage: [[KeySlot]]]

    public init(pages: [KeyboardPage: [[KeySlot]]]) {
        self.pages = pages
    }

    public static func characters(_ string: String, width: KeySlot.Width = .units(1)) -> [KeySlot] {
        string.map { KeySlot(.character(String($0)), width: width) }
    }
}

public struct LatinInputMethod: InputMethod, Sendable {
    public enum ShiftState: Sendable {
        case off
        case on
        case locked
    }

    public let layout: LatinLayout
    public private(set) var page: KeyboardPage = .letters
    public private(set) var shift: ShiftState = .off

    public var traits = HostTraits() {
        didSet {
            // Recompute shift on the next context update even if the host text stays the same.
            if traits.autocapitalization != oldValue.autocapitalization { lastSyncedContext = nil }
            if !traits.allowsAutocorrection || !traits.allowsPersonalizedLearning {
                pendingObservation = nil
            }
            if traits.allowsAutocorrection != oldValue.allowsAutocorrection
                || traits.showsNextWordPredictions != oldValue.showsNextWordPredictions
                || traits.keyboardAlignment != oldValue.keyboardAlignment {
                refreshSuggestions()
            }
        }
    }
    private var _autocomplete: Autocomplete?
    public var autocomplete: Autocomplete? {
        get { _autocomplete }
        set {
            _autocomplete = newValue
            tentativelySavedUndoWord = nil
            refreshSuggestions()
        }
    }
    public var doubleSpaceInsertsPeriod = true
    public var doubleTapInterval: TimeInterval = 0.3

    private var lastPress: (key: KeyAction, time: TimeInterval)?
    private var lastSyncedContext: String?
    private var hasAutoInsertedTrailingSpace = false
    private var undoableCorrection: UndoableCorrection?
    private var wordRestoredByUndo: String?
    private var tentativelySavedUndoWord: String?
    private var pendingObservation: PendingCommittedObservation?
    private var contextForSuggestions = ""
    internal private(set) var activeWordTouches: [TouchPoint?] = []
    private var suggestions: WordSuggestions?
    private var characterWeights: [Character: Double] = [:]
    private var spaceWeight: Double = 0

    private struct UndoableCorrection: Sendable {
        var typedWord: String
        var correctedWordWithTerminator: String
    }

    private struct PendingCommittedObservation: Equatable, Sendable {
        var previousContextKey: String?
        var committedText: String
        var alignedTouches: [TouchPoint?]
        var alignment: KeyboardAlignment
        var expectedContextAfterCommit: String
    }

    private var canRecordPersonalizedLearning: Bool {
        traits.allowsAutocorrection && traits.allowsPersonalizedLearning && autocomplete != nil
    }

    public init(layout: LatinLayout) {
        self.layout = layout
    }

    public var state: InputMethodState {
        let pageSwitch: KeyboardPage = page == .letters ? .numbers : .letters
        let rows = (layout.pages[page] ?? []) + [KeySlot.bottomRow(pageSwitch: pageSwitch, traits: traits)]
        return InputMethodState(
            layout: KeyboardLayout(rows: rows.map { row in
                row.map {
                    KeySlot(
                        styledForCurrentState($0.key),
                        width: $0.width,
                        leadingGap: $0.leadingGap,
                        trailingGap: $0.trailingGap
                    )
                }
            }),
            wordSuggestions: suggestions,
            characterWeights: page == .letters ? characterWeights : [:],
            spaceWeight: page == .letters ? spaceWeight : 0,
            // Reserve the bar to keep keyboard height stable when autocorrection is active.
            reservesCandidateBar: autocomplete != nil && traits.allowsAutocorrection
        )
    }

    public mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] {
        let edits: [TextEdit]
        switch event {
        case .key(let key):
            // The host may change the word without sending a context update.
            let currentTypedWord = Autocomplete.partialWord(in: context.textBefore)
            if context.textBefore != contextForSuggestions || activeWordTouches.count != currentTypedWord.count {
                activeWordTouches = []
            }
            let touchesForCurrentWord = activeWordTouches.count == currentTypedWord.count ? activeWordTouches : []
            let autocorrection = suggestions?.autocorrection.flatMap {
                $0.typed == currentTypedWord ? $0.replacement : nil
            } ?? commitAutocorrection(
                for: key,
                typedWord: currentTypedWord,
                contextBefore: context.textBefore,
                touchPoints: touchesForCurrentWord
            )
            edits = press(
                key,
                contextBefore: context.textBefore,
                at: context.time,
                autocorrection: autocorrection,
                touchPoint: context.touchPoint
            )
        case .suggestion(let word):
            edits = accept(suggestion: word, contextBefore: context.textBefore)
        case .keepTypedWord:
            edits = keepTypedWord(contextBefore: context.textBefore)
        case .contextChanged:
            let previousShift = shift
            contextDidChange(context.textBefore)
            // Host notifications also echo edits already reflected in suggestions, unless shift changed.
            guard context.textBefore != contextForSuggestions || shift != previousShift else { return [] }
            if context.textBefore != contextForSuggestions {
                activeWordTouches = []
            }
            edits = []
        case .endComposition:
            flushPendingObservation()
            autocomplete?.flushOnlineStores()
            return []
        case .candidate, .alternative:
            return []
        }
        contextForSuggestions = edits.applied(to: context.textBefore)
        refreshSuggestions()
        return edits
    }

    private mutating func refreshSuggestions() {
        guard let autocomplete, traits.allowsAutocorrection else {
            suggestions = nil
            characterWeights = [:]
            spaceWeight = 0
            return
        }
        let context = contextForSuggestions
        let partialWord = Autocomplete.partialWord(in: context)
        let touches = activeWordTouches.count == partialWord.count ? activeWordTouches : []
        let alignment = traits.keyboardAlignment
        let lookup = autocomplete.lookup(for: context, touchPoints: touches, alignment: alignment)
        let userWordAction = autocomplete.userWordAction(for: context)
        let autocorrection = isAutocorrectionSuppressed(for: context) ? nil : lookup.autocorrection.map {
            WordSuggestions.Autocorrection(typed: String(partialWord), replacement: $0)
        }
        let words: [String]
        if partialWord.isEmpty,
           userWordAction == nil,
           traits.showsNextWordPredictions,
           context.isEmpty || context.last?.isWhitespace == true {
            words = autocomplete.nextWordPredictions(for: context, limit: 3).map {
                formatNextWordPrediction($0, preservesListedCapitals: autocomplete.autoCapitalizesWords)
            }
        } else {
            words = lookup.suggestions
        }
        suggestions = WordSuggestions(
            words: words,
            autocorrection: autocorrection,
            userWordAction: userWordAction
        )
        let hitTestWeights = autocomplete.hitTestWeights(for: context, touchPoints: touches, alignment: alignment)
        characterWeights = hitTestWeights.characters
        spaceWeight = hitTestWeights.space
    }

    private func formatNextWordPrediction(_ word: String, preservesListedCapitals: Bool) -> String {
        switch shift {
        case .locked:
            return word.uppercased()
        case .on:
            // Preserve mixed-case brand words ("iPhone") when word auto-capitalization is active.
            if preservesListedCapitals, word.first?.isLowercase == true, word.contains(where: \.isUppercase) {
                return word
            }
            let tail = preservesListedCapitals ? Substring(word.dropFirst()) : Substring(word.dropFirst().lowercased())
            return word.prefix(1).uppercased() + tail
        case .off:
            return preservesListedCapitals ? word : word.lowercased()
        }
    }

    private func commitAutocorrection(
        for key: KeyAction,
        typedWord: Substring,
        contextBefore: String,
        touchPoints: [TouchPoint?]
    ) -> String? {
        guard !typedWord.isEmpty,
              isWordFinishingKey(key),
              let autocomplete,
              traits.allowsAutocorrection,
              contextBefore == contextForSuggestions,
              !isAutocorrectionSuppressed(for: contextBefore)
        else { return nil }
        return autocomplete.autocorrection(
            for: contextBefore,
            isWordComplete: true,
            touchPoints: touchPoints,
            alignment: traits.keyboardAlignment
        )
    }

    private func isWordFinishingKey(_ key: KeyAction) -> Bool {
        switch key {
        case .space, .return:
            true
        case .character(let character):
            Self.punctuationTriggeringAutocorrection.contains(character)
        default:
            false
        }
    }

    private func styledForCurrentState(_ key: Key) -> Key {
        var key = key
        switch key.action {
        case .character(let character) where shift != .off:
            key.label = .text(character.uppercased())
            key.labelSize = .medium
        case .shift:
            if shift != .off {
                key.label = .symbol(shift == .locked ? "capslock.fill" : "shift.fill")
                key.accessibilityLabel = shift == .locked ? "Caps Lock" : "Shift"
            } else {
                key.accessibilityLabel = "Shift"
            }
        case .space:
            key.label = .text("")
            key.secondaryLabel = traits.inputModeSwitchLabel != nil ? "EN" : nil
            key.accessibilityLabel = "Space"
        case .return:
            key.label = traits.returnKeyType.latinLabel
            key.accessibilityLabel = traits.returnKeyType.englishTitle
            key.style = traits.returnKeyType == .default ? .modifier : .prominent
        default:
            break
        }
        return key
    }

    /// Applies the proposed correction when this key finishes a word. Immediate backspace restores the typed word.
    public mutating func press(
        _ key: KeyAction,
        contextBefore: String,
        at time: TimeInterval,
        autocorrection: String? = nil,
        touchPoint: TouchPoint? = nil
    ) -> [TextEdit] {
        let isDoubleTap = lastPress.map { $0.key == key && time - $0.time <= doubleTapInterval } ?? false
        lastPress = (key, time)
        let wasOnLettersPage = page == .letters
        let oldPartialWord = Autocomplete.partialWord(in: contextBefore)
        let touchesBeforeEdit = activeWordTouches.count == oldPartialWord.count ? activeWordTouches : []
        var didUndoCorrection = false
        var stagedCandidate: (prevKey: String?, committedText: String, alignedTouches: [TouchPoint?])?

        switch key {
        case .backspace:
            // Backspacing immediately after a commit (whether undoing an autocorrection or editing
            // back into the word) discards the staged observation so reverted words are never learned.
            pendingObservation = nil
        case .character, .space, .return:
            flushPendingObservation()
        case .shift, .page, .globe, .emoji, .custom:
            break
        }

        var edits: [TextEdit] = []
        var correction: UndoableCorrection?
        // UIKit requires a standalone "\n" insert to submit single-line fields.
        func finishWord(with text: String, insertsTerminatorSeparately: Bool = false) {
            let typed = Autocomplete.partialWord(in: contextBefore)
            let committedText: String
            if let autocorrection, !typed.isEmpty, autocorrection != typed,
               !isAutocorrectionSuppressed(for: contextBefore) {
                let appliedCorrection = UndoableCorrection(
                    typedWord: String(typed),
                    correctedWordWithTerminator: autocorrection + text
                )
                if insertsTerminatorSeparately {
                    edits = Self.minimalEditsReplacingSuffix(typed, with: autocorrection) + [.insert(text)]
                } else {
                    edits = Self.minimalEditsReplacingSuffix(typed, with: appliedCorrection.correctedWordWithTerminator)
                }
                correction = appliedCorrection
                committedText = autocorrection
            } else {
                edits = [.insert(text)]
                committedText = String(typed)
            }
            if canRecordPersonalizedLearning,
               !typed.isEmpty,
               Autocomplete.isStandaloneWord(typed, in: contextBefore) {
                let prevKey = Self.previousUserContextKey(in: contextBefore, before: typed.startIndex)
                stagedCandidate = (prevKey, committedText, touchesBeforeEdit)
            }
        }

        switch key {
        case .character(let character):
            let isUppercase = page == .letters && shift != .off
            let text = isUppercase ? character.uppercased() : character
            if !character.isEmpty, character.allSatisfy(Autocomplete.isWordCharacter) {
                rollbackTentativelySavedUndoWord()
            }
            if hasAutoInsertedTrailingSpace, contextBefore.last == " ", Self.punctuationWithoutLeadingSpace.contains(character) {
                edits = [.deleteBackward, .insert(text)]
            } else if Self.punctuationTriggeringAutocorrection.contains(character) {
                finishWord(with: text)
            } else {
                edits = [.insert(text)]
            }
            if page != .letters, character == "'" {
                page = .letters
            }

        case .space:
            if doubleSpaceInsertsPeriod, isDoubleTap, Self.canInsertDoubleSpacePeriod(contextBefore) {
                edits = [.deleteBackward, .insert(". ")]
                // Clear the tap pair so a third space starts a new one.
                lastPress = nil
            } else {
                finishWord(with: " ")
            }
            page = .letters

        case .return:
            finishWord(with: "\n", insertsTerminatorSeparately: true)
            page = .letters

        case .backspace:
            if let undoableCorrection, contextBefore.hasSuffix(undoableCorrection.correctedWordWithTerminator) {
                edits = Self.minimalEditsReplacingSuffix(
                    undoableCorrection.correctedWordWithTerminator,
                    with: undoableCorrection.typedWord
                )
                wordRestoredByUndo = undoableCorrection.typedWord
                didUndoCorrection = true
                if _autocomplete?.addUserWord(undoableCorrection.typedWord) == true {
                    tentativelySavedUndoWord = undoableCorrection.typedWord
                }
            } else {
                rollbackTentativelySavedUndoWord()
                edits = [.deleteBackward]
            }

        case .shift:
            if isDoubleTap, shift != .locked {
                shift = .locked
            } else {
                shift = shift == .off ? .on : .off
            }

        case .page(let newPage):
            page = newPage

        case .globe, .emoji, .custom:
            break
        }

        if !edits.isEmpty {
            let newContext = edits.applied(to: contextBefore)
            let newPartialWord = Autocomplete.partialWord(in: newContext)
            updateActiveWordTouches(
                for: key,
                touchPoint: wasOnLettersPage ? touchPoint : nil,
                oldWord: oldPartialWord,
                newWord: newPartialWord,
                didUndo: didUndoCorrection
            )
            didEdit(edits, after: contextBefore)
            undoableCorrection = correction
            if let stagedCandidate {
                pendingObservation = PendingCommittedObservation(
                    previousContextKey: stagedCandidate.prevKey,
                    committedText: stagedCandidate.committedText,
                    alignedTouches: stagedCandidate.alignedTouches,
                    alignment: traits.keyboardAlignment,
                    expectedContextAfterCommit: newContext
                )
            }
        }
        return edits
    }

    private mutating func updateActiveWordTouches(
        for key: KeyAction,
        touchPoint: TouchPoint?,
        oldWord: Substring,
        newWord: Substring,
        didUndo: Bool
    ) {
        if didUndo || newWord.isEmpty {
            activeWordTouches = []
            return
        }
        if case .character = key, newWord.count == oldWord.count + 1, newWord.hasPrefix(oldWord) {
            if oldWord.isEmpty {
                activeWordTouches = [touchPoint]
            } else if activeWordTouches.count == oldWord.count {
                activeWordTouches.append(touchPoint)
            } else {
                activeWordTouches = Array(repeating: nil, count: oldWord.count) + [touchPoint]
            }
            return
        }
        if key == .backspace, !oldWord.isEmpty, newWord.count == oldWord.count - 1, oldWord.hasPrefix(newWord) {
            if activeWordTouches.count == oldWord.count {
                activeWordTouches.removeLast()
            } else {
                activeWordTouches = []
            }
            return
        }
        activeWordTouches = []
    }

    public mutating func accept(suggestion: String, contextBefore: String) -> [TextEdit] {
        flushPendingObservation()
        rollbackTentativelySavedUndoWord()
        let typed = Autocomplete.partialWord(in: contextBefore)
        let touchesBeforeEdit = activeWordTouches.count == typed.count ? activeWordTouches : []
        let prevIndex = typed.isEmpty ? contextBefore.endIndex : typed.startIndex
        let canStage = canRecordPersonalizedLearning
            && !suggestion.isEmpty
            && (typed.isEmpty || Autocomplete.isStandaloneWord(typed, in: contextBefore))
        let prevKey = canStage ? Self.previousUserContextKey(in: contextBefore, before: prevIndex) : nil

        activeWordTouches = []
        let edits = Self.minimalEditsReplacingSuffix(typed, with: suggestion + " ")
        lastPress = nil
        didEdit(edits, after: contextBefore)
        hasAutoInsertedTrailingSpace = true
        if canStage {
            pendingObservation = PendingCommittedObservation(
                previousContextKey: prevKey,
                committedText: suggestion,
                alignedTouches: touchesBeforeEdit,
                alignment: traits.keyboardAlignment,
                expectedContextAfterCommit: edits.applied(to: contextBefore)
            )
        }
        return edits
    }

    public mutating func keepTypedWord(contextBefore: String) -> [TextEdit] {
        flushPendingObservation()
        let typedSubstring = Autocomplete.partialWord(in: contextBefore)
        let typed = String(typedSubstring)
        let touchesBeforeEdit = activeWordTouches.count == typedSubstring.count ? activeWordTouches : []
        let canStage = canRecordPersonalizedLearning
            && !typedSubstring.isEmpty
            && Autocomplete.isStandaloneWord(typedSubstring, in: contextBefore)
        let prevKey = canStage ? Self.previousUserContextKey(in: contextBefore, before: typedSubstring.startIndex) : nil

        _ = _autocomplete?.addUserWord(typed)
        tentativelySavedUndoWord = nil
        activeWordTouches = []
        let edits = [TextEdit.insert(" ")]
        lastPress = nil
        didEdit(edits, after: contextBefore)
        hasAutoInsertedTrailingSpace = true
        if canStage {
            pendingObservation = PendingCommittedObservation(
                previousContextKey: prevKey,
                committedText: typed,
                alignedTouches: touchesBeforeEdit,
                alignment: traits.keyboardAlignment,
                expectedContextAfterCommit: edits.applied(to: contextBefore)
            )
        }
        return edits
    }

    public func isAutocorrectionSuppressed(for contextBefore: String) -> Bool {
        wordRestoredByUndo.map { Autocomplete.partialWord(in: contextBefore) == $0 } ?? false
    }

    /// Ignores host echoes so a manual shift change survives them.
    public mutating func contextDidChange(_ contextBefore: String) {
        guard contextBefore != lastSyncedContext else { return }
        if let pending = pendingObservation {
            let looksLikeExternalBackspace = !contextBefore.isEmpty
                && pending.expectedContextAfterCommit.hasPrefix(contextBefore)
                && pending.expectedContextAfterCommit.count - contextBefore.count <= 2
            if looksLikeExternalBackspace {
                pendingObservation = nil
            } else {
                flushPendingObservation()
            }
        }
        lastSyncedContext = contextBefore
        lastPress = nil
        activeWordTouches = []
        resetTransientState(for: contextBefore)
        updateAutomaticShift(for: contextBefore)
    }

    private mutating func flushPendingObservation() {
        guard let observation = pendingObservation else { return }
        pendingObservation = nil
        guard canRecordPersonalizedLearning, let autocomplete else { return }

        let tokens = observation.committedText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return }

        if let userLM = autocomplete.userLanguageModel {
            var prevKey = observation.previousContextKey
            for token in tokens {
                if let canonical = autocomplete.canonicalVocabularyForm(for: token) {
                    let storedDisplay: String? = canonical.displayForm == canonical.key ? nil : canonical.displayForm
                    userLM.recordWord(canonical.key, displayForm: storedDisplay, after: prevKey)
                    prevKey = canonical.key
                } else {
                    prevKey = nil
                }
            }
        }

        if let spatialOffsets = autocomplete.spatialOffsets,
           tokens.count == 1,
           let singleToken = tokens.first,
           autocomplete.canonicalVocabularyForm(for: singleToken) != nil,
           observation.alignedTouches.count == singleToken.count {
            spatialOffsets.recordWord(
                singleToken,
                touches: observation.alignedTouches,
                alignment: observation.alignment
            )
        }
    }

    private static func previousUserContextKey(in text: String, before endIndex: String.Index) -> String? {
        switch LeftContext.extractPreviousToken(in: text, before: endIndex) {
        case .sentenceStart:
            return EnglishUserLanguageModelStore.sentenceStartKey
        case .word(let word):
            return word
        case .clauseStart, .none:
            return nil
        }
    }

    private mutating func didEdit(_ edits: [TextEdit], after contextBefore: String) {
        let context = edits.applied(to: contextBefore)
        lastSyncedContext = context
        resetTransientState(for: context)
        updateAutomaticShift(for: context)
    }

    private mutating func resetTransientState(for context: String) {
        hasAutoInsertedTrailingSpace = false
        undoableCorrection = nil
        if !isAutocorrectionSuppressed(for: context) {
            wordRestoredByUndo = nil
            tentativelySavedUndoWord = nil
        }
    }

    private mutating func rollbackTentativelySavedUndoWord() {
        guard let word = tentativelySavedUndoWord else { return }
        _autocomplete?.removeUserWord(word)
        tentativelySavedUndoWord = nil
    }

    private mutating func updateAutomaticShift(for context: String) {
        guard shift != .locked else { return }
        shift = Self.shouldCapitalize(after: context, mode: traits.autocapitalization) ? .on : .off
    }

    static func shouldCapitalize(after context: String, mode: Autocapitalization) -> Bool {
        switch mode {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return context.last?.isWhitespace ?? true
        case .sentences:
            guard let last = context.last else { return true }
            guard last.isWhitespace else { return false }
            let trailingWhitespace = context.reversed().prefix(while: \.isWhitespace)
            if trailingWhitespace.contains(where: \.isNewline) { return true }
            let sentence = context.dropLast(trailingWhitespace.count)
                .reversed()
                .drop(while: { closingPunctuation.contains($0) })
            guard let end = sentence.first else { return true }
            return sentenceTerminators.contains(end)
        }
    }

    private static func canInsertDoubleSpacePeriod(_ context: String) -> Bool {
        guard context.last == " " else { return false }
        guard let previous = context.dropLast().last else { return false }
        return previous.isLetter || previous.isNumber || closingPunctuation.contains(previous)
    }

    private static func minimalEditsReplacingSuffix(_ old: some StringProtocol, with new: String) -> [TextEdit] {
        let commonPrefixLength = zip(old, new).prefix { $0 == $1 }.count
        let edits = Array(repeating: TextEdit.deleteBackward, count: old.count - commonPrefixLength)
        return commonPrefixLength < new.count ? edits + [.insert(String(new.dropFirst(commonPrefixLength)))] : edits
    }

    private static let sentenceTerminators: Set<Character> = [".", "!", "?"]
    private static let closingPunctuation: Set<Character> = ["\"", "'", ")", "]", "}", "”", "’"]
    private static let punctuationWithoutLeadingSpace: Set<String> = [".", ",", "?", "!", ":", ";"]
    private static let punctuationTriggeringAutocorrection: Set<String> = punctuationWithoutLeadingSpace.union([")", "]", "}", "\""])
}

extension ReturnKeyType {
    public var latinLabel: Key.Label {
        switch self {
        case .default: .symbol("return.left")
        case .go, .next, .continue: .symbol("arrow.right")
        case .search: .symbol("magnifyingglass")
        case .send: .symbol("arrow.up")
        case .done: .symbol("checkmark")
        case .join: .text("join")
        case .route: .text("route")
        case .emergencyCall: .text("emergency")
        }
    }

    public var englishTitle: String {
        switch self {
        case .default: "return"
        case .go: "go"
        case .search: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .continue: "continue"
        case .emergencyCall: "emergency"
        }
    }
}
