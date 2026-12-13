import Foundation

/// Learned 9-key Chinese preferences for one typed digit combination (for example `"6"`, `"64"`, `"94'26"`).
public struct PinyinNineKeyPreference: Codable, Equatable, Sendable {
    public struct CandidateChoice: Codable, Equatable, Sendable {
        /// Committed candidate text (for example `"哦"`, `"米"`, `"米高"`).
        public var text: String
        /// Syllable reading covering the digit combination (for example `["o"]`, `["mi"]`, `["mi", "gao"]`).
        public var reading: [String]
        /// `false` when the last syllable is an incomplete prefix (for example `["m"]` for `"6"` or `["zh"]` for `"94"`).
        public var readingIsComplete: Bool
        /// Total times this candidate was chosen for this digit combination.
        public var count: Int
        /// Monotonic revision recorded when this candidate was last chosen.
        public var revision: UInt64

        public init(
            text: String,
            reading: [String],
            readingIsComplete: Bool = true,
            count: Int = 1,
            revision: UInt64 = 0
        ) {
            self.text = text
            self.reading = reading
            self.readingIsComplete = readingIsComplete
            self.count = count
            self.revision = revision
        }
    }

    /// Preferred candidates ordered most-recently-selected first.
    public var candidates: [CandidateChoice]
    /// Most-recently-selected syllable reading for this digit combination.
    public var preferredReading: [String]?
    /// Whether the last syllable of `preferredReading` is complete.
    public var preferredReadingIsComplete: Bool
    /// Monotonic revision of the latest reading choice.
    public var preferredReadingRevision: UInt64
    /// Monotonic revision of the latest update to this entry (used for LRU eviction).
    public var revision: UInt64

    public init(
        candidates: [CandidateChoice] = [],
        preferredReading: [String]? = nil,
        preferredReadingIsComplete: Bool = true,
        preferredReadingRevision: UInt64 = 0,
        revision: UInt64 = 0
    ) {
        self.candidates = candidates
        self.preferredReading = preferredReading
        self.preferredReadingIsComplete = preferredReadingIsComplete
        self.preferredReadingRevision = preferredReadingRevision
        self.revision = revision
    }
}

/// Thread-safe local dictionary mapping 9-key digit combinations to remembered user choices.
///
/// Supports in-memory storage (default, isolated for tests), `UserDefaults` persistence
/// (writable inside the keyboard extension without Allow Full Access), and JSON file persistence.
public final class PinyinNineKeyPreferenceStore: @unchecked Sendable {
    public static let defaultStorageKey = "pinyinNineKey.preferences.v1"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.pinyinPreferencesDidChange"
    public static let defaultMaxEntries = 1024
    public static let defaultMaxCandidatesPerKey = 8

    private enum Backend {
        case inMemory
        case userDefaults(UserDefaults, key: String)
        case syncedDefaults(shared: UserDefaults?, local: UserDefaults, key: String)
        case file(URL)
    }

    private struct Snapshot: Codable {
        var version: Int = 1
        var revision: UInt64
        var entries: [String: PinyinNineKeyPreference]
    }

    private let lock = NSLock()
    private let backend: Backend
    private let maxEntries: Int
    private let maxCandidatesPerKey: Int
    private let onDidPersist: (@Sendable () -> Void)?
    private var revision: UInt64 = 0
    private var entries: [String: PinyinNineKeyPreference] = [:]
    private var lastSharedData: Data?

    /// Creates an isolated in-memory preference dictionary.
    public init(
        maxEntries: Int = defaultMaxEntries,
        maxCandidatesPerKey: Int = defaultMaxCandidatesPerKey
    ) {
        self.backend = .inMemory
        self.maxEntries = max(1, maxEntries)
        self.maxCandidatesPerKey = max(1, maxCandidatesPerKey)
        self.onDidPersist = nil
    }

    /// Creates a preference dictionary persisted as JSON inside `defaults`.
    public init(
        defaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        maxEntries: Int = defaultMaxEntries,
        maxCandidatesPerKey: Int = defaultMaxCandidatesPerKey,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .userDefaults(defaults, key: storageKey)
        self.maxEntries = max(1, maxEntries)
        self.maxCandidatesPerKey = max(1, maxCandidatesPerKey)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    /// Persists preferences across shared App Group defaults (readable by the host app)
    /// and extension-local defaults (writable even without Allow Full Access).
    public init(
        sharedDefaults: UserDefaults?,
        localDefaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        maxEntries: Int = defaultMaxEntries,
        maxCandidatesPerKey: Int = defaultMaxCandidatesPerKey,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .syncedDefaults(shared: sharedDefaults, local: localDefaults, key: storageKey)
        self.maxEntries = max(1, maxEntries)
        self.maxCandidatesPerKey = max(1, maxCandidatesPerKey)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    /// Creates a preference dictionary persisted as a local JSON file at `fileURL`.
    public init(
        fileURL: URL,
        maxEntries: Int = defaultMaxEntries,
        maxCandidatesPerKey: Int = defaultMaxCandidatesPerKey,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .file(fileURL)
        self.maxEntries = max(1, maxEntries)
        self.maxCandidatesPerKey = max(1, maxCandidatesPerKey)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    /// Encodes typed digit codes (`"2"`–`"9"`) and explicit `"1"` separator positions into a stable dictionary key.
    public static func key(for codes: ArraySlice<UInt8>, separators: Set<Int> = []) -> String {
        guard !codes.isEmpty else { return "" }
        let startIndex = codes.startIndex
        let count = codes.count
        let relevantSeparators = separators.filter { $0 > 0 && $0 <= count }
        if relevantSeparators.isEmpty {
            return String(decoding: codes, as: UTF8.self)
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count + relevantSeparators.count)
        for offset in 0..<count {
            bytes.append(codes[startIndex + offset])
            if relevantSeparators.contains(offset + 1) {
                bytes.append(UInt8(ascii: "'"))
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public func preference(forKey key: String) -> PinyinNineKeyPreference? {
        guard !key.isEmpty else { return nil }
        return lock.withLock { entries[key] }
    }

    public var allPreferences: [String: PinyinNineKeyPreference] {
        lock.withLock { entries }
    }

    /// Returns stored entries ordered most-recently-updated first.
    public func sortedEntries() -> [(key: String, preference: PinyinNineKeyPreference)] {
        lock.withLock {
            entries
                .sorted { lhs, rhs in
                    if lhs.value.revision != rhs.value.revision {
                        return lhs.value.revision > rhs.value.revision
                    }
                    return lhs.key < rhs.key
                }
                .map { (key: $0.key, preference: $0.value) }
        }
    }

    /// Reloads the in-memory cache from the backing store (for example, when the host app refreshes).
    public func reload() {
        lock.withLock {
            loadLocked()
        }
    }

    /// Adopts external edits written to `sharedDefaults` (for example, deletions made in the host app)
    /// without clobbering `localDefaults` when Allow Full Access is off.
    @discardableResult
    public func syncFromShared() -> Bool {
        lock.withLock {
            switch backend {
            case .syncedDefaults(let shared, let local, let key):
                let sharedData = shared?.data(forKey: key)
                guard sharedData != lastSharedData else { return false }
                lastSharedData = sharedData
                if let sharedData, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: sharedData) {
                    entries = snapshot.entries
                    revision = max(snapshot.revision, entries.values.map(\.revision).max() ?? 0)
                    evictIfNeededLocked()
                    local.set(sharedData, forKey: key)
                    return true
                }
                if sharedData == nil {
                    entries.removeAll()
                    revision = 0
                    local.removeObject(forKey: key)
                    return true
                }
                return false
            case .userDefaults, .file:
                let previous = entries
                loadLocked()
                return entries != previous
            case .inMemory:
                return false
            }
        }
    }

    public func recordCandidate(
        _ text: String,
        reading: [String],
        readingIsComplete: Bool = true,
        forKey key: String
    ) {
        guard !key.isEmpty, !text.isEmpty else { return }
        lock.withLock {
            revision &+= 1
            var entry = entries[key] ?? PinyinNineKeyPreference()
            let previousCount = entry.candidates.first(where: { $0.text == text })?.count ?? 0
            entry.candidates.removeAll { $0.text == text }
            entry.candidates.insert(
                PinyinNineKeyPreference.CandidateChoice(
                    text: text,
                    reading: reading,
                    readingIsComplete: readingIsComplete,
                    count: previousCount + 1,
                    revision: revision
                ),
                at: 0
            )
            if entry.candidates.count > maxCandidatesPerKey {
                entry.candidates.removeLast(entry.candidates.count - maxCandidatesPerKey)
            }
            if !reading.isEmpty {
                entry.preferredReading = reading
                entry.preferredReadingIsComplete = readingIsComplete
                entry.preferredReadingRevision = revision
            }
            entry.revision = revision
            entries[key] = entry
            evictIfNeededLocked()
            persistLocked()
        }
        onDidPersist?()
    }

    public func recordReading(_ reading: [String], isComplete: Bool, forKey key: String) {
        guard !key.isEmpty, !reading.isEmpty else { return }
        lock.withLock {
            revision &+= 1
            var entry = entries[key] ?? PinyinNineKeyPreference()
            entry.preferredReading = reading
            entry.preferredReadingIsComplete = isComplete
            entry.preferredReadingRevision = revision
            entry.revision = revision
            entries[key] = entry
            evictIfNeededLocked()
            persistLocked()
        }
        onDidPersist?()
    }

    public func removePreference(forKey key: String) {
        guard !key.isEmpty else { return }
        let changed: Bool = lock.withLock {
            guard entries.removeValue(forKey: key) != nil else { return false }
            persistLocked()
            return true
        }
        if changed {
            onDidPersist?()
        }
    }

    public func clear() {
        lock.withLock {
            entries.removeAll()
            revision = 0
            persistLocked()
        }
        onDidPersist?()
    }

    private func evictIfNeededLocked() {
        guard entries.count > maxEntries else { return }
        let overflow = entries.count - maxEntries
        let oldestKeys = entries
            .sorted { $0.value.revision < $1.value.revision }
            .prefix(overflow)
            .map(\.key)
        for key in oldestKeys {
            entries.removeValue(forKey: key)
        }
    }

    private func loadLocked() {
        let data: Data?
        switch backend {
        case .inMemory:
            return
        case .userDefaults(let defaults, let key):
            data = defaults.data(forKey: key)
        case .syncedDefaults(let shared, let local, let key):
            let sharedData = shared?.data(forKey: key)
            lastSharedData = sharedData
            if let sharedData {
                data = sharedData
                local.set(sharedData, forKey: key)
            } else if let localData = local.data(forKey: key) {
                data = localData
                // Mirror pre-existing extension-local preferences into the App Group when available.
                shared?.set(localData, forKey: key)
                lastSharedData = shared?.data(forKey: key)
            } else {
                data = nil
            }
        case .file(let url):
            data = try? Data(contentsOf: url)
        }
        guard let data, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            entries.removeAll()
            revision = 0
            return
        }
        entries = snapshot.entries
        revision = max(snapshot.revision, entries.values.map(\.revision).max() ?? 0)
        evictIfNeededLocked()
    }

    private func persistLocked() {
        switch backend {
        case .inMemory:
            return
        case .userDefaults(let defaults, let key):
            let snapshot = Snapshot(revision: revision, entries: entries)
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            defaults.set(data, forKey: key)
        case .syncedDefaults(let shared, let local, let key):
            let snapshot = Snapshot(revision: revision, entries: entries)
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            local.set(data, forKey: key)
            shared?.set(data, forKey: key)
            lastSharedData = shared?.data(forKey: key)
        case .file(let url):
            let snapshot = Snapshot(revision: revision, entries: entries)
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            let directory = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
