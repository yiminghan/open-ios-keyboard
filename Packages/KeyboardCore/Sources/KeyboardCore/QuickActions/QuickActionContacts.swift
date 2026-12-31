import Foundation

public struct QuickActionPerson: Equatable, Sendable, Identifiable {
    public struct Phone: Equatable, Sendable {
        public var number: String
        public var label: String

        public init(number: String, label: String) {
            self.number = number
            self.label = label
        }
    }

    public var id: String
    public var fullName: String
    public var givenName: String
    public var familyName: String
    public var nickname: String
    public var phones: [Phone]

    public init(
        id: String,
        fullName: String,
        givenName: String = "",
        familyName: String = "",
        nickname: String = "",
        phones: [Phone]
    ) {
        self.id = id
        self.fullName = fullName
        self.givenName = givenName
        self.familyName = familyName
        self.nickname = nickname
        self.phones = phones
    }

    /// The number most likely to receive texts.
    public var preferredPhone: Phone? {
        phones.first { ["mobile", "iphone", "手机"].contains($0.label.lowercased()) } ?? phones.first
    }

    public var contacts: [QuickActionContact] {
        let preferred = preferredPhone
        let ordered = phones.filter { $0 == preferred } + phones.filter { $0 != preferred }
        return ordered.map { QuickActionContact(name: fullName, phone: $0.number, phoneLabel: $0.label) }
    }
}

public enum QuickActionContactMatcher {
    /// People who fit the spoken name equally well. More than one means the user has to choose.
    public static func bestMatches(for spoken: String, in people: [QuickActionPerson]) -> [QuickActionPerson] {
        let name = folded(spoken)
        guard !name.isEmpty else { return [] }
        let scored = people.filter { !$0.phones.isEmpty }.compactMap { person in
            score(name, person).map { (person, $0) }
        }
        guard let best = scored.map(\.1).max() else { return [] }
        return scored.filter { $0.1 == best }.map(\.0)
            .sorted { $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending }
    }

    private static func score(_ name: String, _ person: QuickActionPerson) -> Int? {
        let full = folded(person.fullName)
        let parts = [person.givenName, person.nickname, person.familyName].map(folded).filter { !$0.isEmpty }
        if full == name || folded(person.familyName + person.givenName) == name { return 100 }
        if parts.contains(name) { return 90 }
        let nameWords = name.split(separator: " "), fullWords = full.split(separator: " ")
        if !nameWords.isEmpty, nameWords.allSatisfy({ fullWords.contains($0) }) { return 80 }
        if nameWords.count > 1, let first = nameWords.first, fullWords.first == first,
           let last = nameWords.last, fullWords.last?.hasPrefix(last) == true { return 75 }
        if name.count >= 3, parts.contains(where: { $0.hasPrefix(name) }) { return 60 }

        // Speech recognition spells names its own way: “Allan” for “Alan”, “Li Wei” for “李伟”.
        let sound = phonetic(spokenOrWritten: name)
        guard sound.count >= 3 else { return nil }
        let sounds = ([person.fullName, person.familyName + person.givenName] + [person.givenName, person.nickname])
            .map { phonetic(spokenOrWritten: folded($0)) }.filter { !$0.isEmpty }
        if sounds.contains(sound) { return 50 }
        if sound.count >= 4, sounds.contains(where: { isOneEditApart($0, sound) }) { return 40 }
        return nil
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: #"[’'.\-]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func phonetic(spokenOrWritten text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        return latin.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter(\.isLetter)
    }

    static func isOneEditApart(_ first: String, _ second: String) -> Bool {
        let a = Array(first), b = Array(second)
        guard abs(a.count - b.count) <= 1 else { return false }
        let prefix = zip(a, b).prefix { $0 == $1 }.count
        let restA = a.dropFirst(prefix), restB = b.dropFirst(prefix)
        return restA.dropFirst().elementsEqual(restB.dropFirst())
            || restA.dropFirst().elementsEqual(restB)
            || restA.elementsEqual(restB.dropFirst())
    }
}
