import Foundation

/// Suggests words that complete the one being typed, most common first.
///
/// It works from a ranked word list and the words the user has added, and
/// nothing else: it does not correct spelling, predict the next word or learn
/// from what is typed.
public struct Autocomplete: Sendable {
    /// What the user can do with a word they have just finished typing.
    public enum UserWordAction: Equatable, Sendable {
        case add(String)
        case remove(String)
    }

    private struct Entry: Sendable {
        /// The word lowercased, which is what typed text is matched against.
        var key: String
        var word: String
        /// Position in the word list. Lower is more common.
        var rank: Int
    }

    /// Sorted by `key`, so that the words sharing a prefix sit together.
    private let entries: [Entry]

    /// Words the user added, oldest first. They are suggested ahead of the
    /// built-in list, newest first.
    public var userWords: [String]

    /// - Parameter words: The vocabulary, most common first. A word keeps the
    ///   capitals it is listed with, such as "I" or "Monday".
    public init(words: [String], userWords: [String] = []) {
        entries = words.enumerated()
            .map { Entry(key: Self.key(for: $0.element), word: $0.element, rank: $0.offset) }
            .sorted { $0.key < $1.key }
        self.userWords = userWords
    }

    /// Words that complete the one the cursor is at the end of, best first.
    /// The word as typed is left out, since it needs no completing.
    public func suggestions(for contextBefore: String, limit: Int = 3) -> [String] {
        let typed = Self.partialWord(in: contextBefore)
        guard !typed.isEmpty, limit > 0 else { return [] }
        let prefix = Self.key(for: typed)

        var suggestions: [String] = []
        func offer(_ match: String) {
            let word = Self.matchingCase(of: typed, match)
            if word != typed, !suggestions.contains(word) {
                suggestions.append(word)
            }
        }

        for userWord in userWords.reversed() where Self.key(for: userWord).hasPrefix(prefix) {
            offer(userWord)
        }

        // The entries starting with the prefix sit together. A single letter
        // can match thousands of them, so rather than sort them all, take the
        // most common one that is left until there are enough.
        let matches = entries[firstIndex(notBefore: prefix)..<firstIndex(after: prefix)]
        var lastRank = -1
        while suggestions.count < limit,
              let next = matches.lazy.filter({ $0.rank > lastRank }).min(by: { $0.rank < $1.rank }) {
            offer(next.word)
            lastRank = next.rank
        }
        return Array(suggestions.prefix(limit))
    }

    /// Whether the word is in the built-in list or the user's words, whatever
    /// its capitals.
    public func contains(_ word: String) -> Bool {
        let key = Self.key(for: word)
        let index = firstIndex(notBefore: key)
        return (index < entries.count && entries[index].key == key) || userWord(matching: key) != nil
    }

    /// Adds a word to the user's words, unless it is already known.
    public mutating func addUserWord(_ word: String) {
        guard !contains(word) else { return }
        userWords.append(word)
    }

    public mutating func removeUserWord(_ word: String) {
        let key = Self.key(for: word)
        userWords.removeAll { Self.key(for: $0) == key }
    }

    /// What the user can do with the word they have just finished typing: add
    /// it if it is not known, or remove it if they added it earlier. There is
    /// nothing to do while a word is still being typed, or for a word from the
    /// built-in list.
    public func userWordAction(for contextBefore: String) -> UserWordAction? {
        guard let last = contextBefore.last, !Self.isWordCharacter(last),
              let token = contextBefore.split(whereSeparator: \.isWhitespace).last
        else { return nil }
        // Punctuation around the word, such as quotes or a full stop, is not
        // part of it. Anything left that is not a plain word, such as
        // "mp3" or "e.g", is not offered, and neither is a single letter.
        let isLetterOrNumber = { (character: Character) in character.isLetter || character.isNumber }
        guard let start = token.firstIndex(where: isLetterOrNumber),
              let end = token.lastIndex(where: isLetterOrNumber)
        else { return nil }
        let word = String(token[start...end])
        guard word.count > 1, word.allSatisfy(Self.isWordCharacter) else { return nil }
        if let userWord = userWord(matching: Self.key(for: word)) {
            return .remove(userWord)
        }
        return contains(word) ? nil : .add(word)
    }

    /// The word the cursor is at the end of, which is empty when the text
    /// before the cursor does not end in a word.
    public static func partialWord(in contextBefore: String) -> Substring {
        let wordStart = contextBefore.lastIndex { !isWordCharacter($0) }
            .map(contextBefore.index(after:)) ?? contextBefore.startIndex
        // A leading apostrophe is an opening quote, not part of the word.
        return contextBefore[wordStart...].drop(while: { apostrophes.contains($0) })
    }

    private func userWord(matching key: String) -> String? {
        userWords.first { Self.key(for: $0) == key }
    }

    /// The index of the first entry whose key is not before `key`. Entries
    /// starting with `key` begin there.
    private func firstIndex(notBefore key: String) -> Int {
        firstIndex { !($0.key < key) }
    }

    /// The index just past the entries starting with `prefix`.
    private func firstIndex(after prefix: String) -> Int {
        firstIndex { !($0.key < prefix || $0.key.hasPrefix(prefix)) }
    }

    /// Binary search for the first entry that passes a test which every entry
    /// after it passes too.
    private func firstIndex(where passes: (Entry) -> Bool) -> Int {
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if passes(entries[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }

    /// The form words are compared in: lowercase, with a straight apostrophe.
    private static func key(for word: some StringProtocol) -> String {
        let lowercased = word.lowercased()
        // Nearly every word has no curly apostrophe to replace, and checking
        // first is much cheaper than replacing.
        return lowercased.contains("’") ? lowercased.replacingOccurrences(of: "’", with: "'") : lowercased
    }

    /// Makes a word follow how it is being typed: "Th" gives "The" and "TH"
    /// gives "THE".
    private static func matchingCase(of typed: Substring, _ word: String) -> String {
        guard let first = typed.first, first.isUppercase else { return word }
        let letters = typed.filter(\.isLetter)
        if letters.count > 1, letters.allSatisfy(\.isUppercase) {
            return word.uppercased()
        }
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || apostrophes.contains(character)
    }

    private static let apostrophes: Set<Character> = ["'", "’"]
}

extension Autocomplete {
    /// The 50,000 most common English words, in American spelling, read from
    /// `Resources/en.txt`. That file has its own license: see
    /// `Resources/en-LICENSE.md`.
    ///
    /// The first use reads and sorts the list, which takes tens of
    /// milliseconds, so make it off the main thread.
    public static let english: Autocomplete = {
        guard let url = Bundle.module.url(forResource: "en", withExtension: "txt"),
              let list = try? String(contentsOf: url, encoding: .utf8)
        else {
            // A keyboard that cannot suggest is better than one that crashes.
            return Autocomplete(words: [])
        }
        return Autocomplete(words: list.split(whereSeparator: \.isNewline).map(String.init))
    }()
}
