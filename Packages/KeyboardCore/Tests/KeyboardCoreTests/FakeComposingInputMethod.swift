@testable import KeyboardCore

/// A toy pinyin method, standing in for a real composing input method. Letter
/// keys build up a buffer shown as marked text; the candidates are the words
/// whose reading the buffer starts with, longest first. Picking one commits it
/// and keeps composing whatever it did not cover. Space picks the first
/// candidate, return commits the raw buffer, and backspace edits the buffer
/// before it touches the host's text.
struct FakeComposingInputMethod: InputMethod {
    static let dictionary: [(reading: String, word: String)] = [
        ("nihao", "你好"), ("ni", "你"), ("ni", "尼"), ("hao", "好"), ("hao", "号"),
    ]

    var traits = HostTraits()
    var presentation = Composition.Presentation.inline
    private(set) var buffer = ""

    private var matches: [(reading: String, word: String)] {
        Self.dictionary.filter { buffer.hasPrefix($0.reading) }
    }

    var state: InputMethodState {
        let rows = [
            LatinLayout.characters("nihao"),
            KeySlot.bottomRow(pageSwitch: .numbers, traits: traits) + [KeySlot(.backspace)],
        ]
        return InputMethodState(
            layout: KeyboardLayout(rows: rows),
            composition: buffer.isEmpty ? nil : Composition(text: buffer, presentation: presentation),
            candidates: matches.enumerated().map { Candidate(id: $0.offset, text: $0.element.word) },
            // What a 9-key method would offer as readings of its digits.
            alternatives: buffer.isEmpty ? [] : [Candidate(id: 0, text: String(buffer.prefix(2)))],
            reservesCandidateBar: true
        )
    }

    mutating func handle(_ event: InputEvent, context: InputContext) -> [TextEdit] {
        switch event {
        case .key(.character(let character)):
            buffer += character
            return []
        case .key(.backspace):
            guard !buffer.isEmpty else { return [.deleteBackward] }
            buffer.removeLast()
            return []
        case .key(.space):
            guard let first = matches.first else { return [.insert(" ")] }
            return commit(first)
        case .candidate(let candidate):
            guard matches.indices.contains(candidate.id) else { return [] }
            return commit(matches[candidate.id])
        case .key(.return):
            guard !buffer.isEmpty else { return [.insert("\n")] }
            fallthrough
        case .endComposition:
            defer { buffer = "" }
            return buffer.isEmpty ? [] : [.insert(buffer)]
        case .alternative(let alternative):
            buffer = alternative.text
            return []
        case .key, .contextChanged, .suggestion, .keepTypedWord:
            return []
        }
    }

    private mutating func commit(_ match: (reading: String, word: String)) -> [TextEdit] {
        buffer.removeFirst(match.reading.count)
        return [.insert(match.word)]
    }
}

/// A language with one keyboard type, backed by the fake method.
struct FakeChinese: Language {
    let id = "zh-Hans"
    let name = "简体中文"
    let shortLabel = "中"
    var keyboardTypes: [KeyboardType] {
        [KeyboardType(id: "fake-pinyin", name: "Fake Pinyin") { FakeComposingInputMethod() }]
    }
}

/// Stands in for the host app's text field: applies edits the way
/// `UITextDocumentProxy` does.
struct FakeHost {
    var text = ""
    var markedText = ""

    /// What the user sees before the cursor.
    var displayed: String { text + markedText }

    mutating func apply(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .insert(let inserted):
                markedText = ""
                text += inserted
            case .deleteBackward:
                if !markedText.isEmpty {
                    markedText.removeLast()
                } else if !text.isEmpty {
                    text.removeLast()
                }
            case .setMarkedText(let marked):
                markedText = marked
            }
        }
    }
}
