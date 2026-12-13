import Foundation

/// Thread-safe store for English custom user words persisted across shared App Group defaults
/// (editable in the host app) and extension-local defaults (writable without Allow Full Access).
///
/// Words are stored oldest-first to match `Autocomplete.userWords` (which suggests newest first).
public final class EnglishUserWordsStore: @unchecked Sendable {
    public static let defaultStorageKey = "userWords"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.englishUserWordsDidChange"

    public enum AddResult: Equatable, Sendable {
        case added(String)
        case updatedCase(String)
        case duplicate
        case invalid
    }

    private enum Backend {
        case inMemory
        case userDefaults(UserDefaults, key: String)
        case syncedDefaults(shared: UserDefaults?, local: UserDefaults, key: String)
    }

    private let lock = NSLock()
    private let backend: Backend
    private let onDidPersist: (@Sendable () -> Void)?
    private var words: [String] = []
    private var lastSharedWords: [String]?

    public init(words: [String] = []) {
        self.backend = .inMemory
        self.onDidPersist = nil
        self.words = Self.sanitized(words)
    }

    public init(
        defaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .userDefaults(defaults, key: storageKey)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    public init(
        sharedDefaults: UserDefaults?,
        localDefaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .syncedDefaults(shared: sharedDefaults, local: localDefaults, key: storageKey)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    /// Stored oldest-first, ready to assign to `Autocomplete.userWords`.
    public var allWords: [String] {
        lock.withLock { words }
    }

    /// Returns words newest-first for display in the app.
    public var displayWords: [String] {
        lock.withLock { Array(words.reversed()) }
    }

    public func reload() {
        lock.withLock {
            loadLocked()
        }
    }

    /// Adopts external edits written to `sharedDefaults` (e.g. from the host app)
    /// without clobbering `localDefaults` when Allow Full Access is off.
    @discardableResult
    public func syncFromShared() -> Bool {
        lock.withLock {
            switch backend {
            case .syncedDefaults(let shared, let local, let key):
                let sharedWords = shared?.stringArray(forKey: key)
                guard sharedWords != lastSharedWords else { return false }
                lastSharedWords = sharedWords
                let updated = Self.sanitized(sharedWords ?? [])
                words = updated
                local.set(updated, forKey: key)
                return true
            case .userDefaults:
                let previous = words
                loadLocked()
                return words != previous
            case .inMemory:
                return false
            }
        }
    }

    /// Replaces the entire list (for example, when `KeyboardSession` reports an updated list).
    public func replaceAll(_ newWords: [String]) {
        let sanitized = Self.sanitized(newWords)
        let changed: Bool = lock.withLock {
            guard sanitized != words else { return false }
            words = sanitized
            persistLocked()
            return true
        }
        if changed {
            onDidPersist?()
        }
    }

    @discardableResult
    public func add(_ rawWord: String) -> AddResult {
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Autocomplete.isValidUserWord(trimmed) else { return .invalid }
        let normalizedKey = Autocomplete.normalizedUserWordKey(trimmed)
        let result: AddResult = lock.withLock {
            if let existingIndex = words.firstIndex(where: { Autocomplete.normalizedUserWordKey($0) == normalizedKey }) {
                if words[existingIndex] == trimmed {
                    return .duplicate
                }
                words.remove(at: existingIndex)
                words.append(trimmed)
                persistLocked()
                return .updatedCase(trimmed)
            }
            words.append(trimmed)
            persistLocked()
            return .added(trimmed)
        }
        switch result {
        case .added, .updatedCase:
            onDidPersist?()
        case .duplicate, .invalid:
            break
        }
        return result
    }

    public func remove(_ word: String) {
        let normalizedKey = Autocomplete.normalizedUserWordKey(word)
        let changed: Bool = lock.withLock {
            let countBefore = words.count
            words.removeAll { Autocomplete.normalizedUserWordKey($0) == normalizedKey }
            guard words.count != countBefore else { return false }
            persistLocked()
            return true
        }
        if changed {
            onDidPersist?()
        }
    }

    public func clear() {
        let changed: Bool = lock.withLock {
            guard !words.isEmpty else { return false }
            words.removeAll()
            persistLocked()
            return true
        }
        if changed {
            onDidPersist?()
        }
    }

    private static func sanitized(_ rawWords: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        result.reserveCapacity(rawWords.count)
        for word in rawWords {
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Autocomplete.isValidUserWord(trimmed) else { continue }
            let key = Autocomplete.normalizedUserWordKey(trimmed)
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private func loadLocked() {
        switch backend {
        case .inMemory:
            return
        case .userDefaults(let defaults, let key):
            words = Self.sanitized(defaults.stringArray(forKey: key) ?? [])
        case .syncedDefaults(let shared, let local, let key):
            let sharedWords = shared?.stringArray(forKey: key)
            lastSharedWords = sharedWords
            if let sharedWords {
                let sanitized = Self.sanitized(sharedWords)
                words = sanitized
                local.set(sanitized, forKey: key)
            } else if let localWords = local.stringArray(forKey: key), !localWords.isEmpty {
                let sanitized = Self.sanitized(localWords)
                words = sanitized
                shared?.set(sanitized, forKey: key)
                lastSharedWords = shared?.stringArray(forKey: key)
            } else {
                words = []
            }
        }
    }

    private func persistLocked() {
        switch backend {
        case .inMemory:
            return
        case .userDefaults(let defaults, let key):
            defaults.set(words, forKey: key)
        case .syncedDefaults(let shared, let local, let key):
            local.set(words, forKey: key)
            shared?.set(words, forKey: key)
            lastSharedWords = shared?.stringArray(forKey: key)
        }
    }
}
