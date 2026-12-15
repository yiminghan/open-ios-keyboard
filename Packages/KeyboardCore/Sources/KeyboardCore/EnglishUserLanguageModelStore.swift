import Foundation

/// Bounded online English unigram + bigram language model learned from committed typing.
///
/// Supports in-memory storage (tests), `UserDefaults`, and dual App Group + extension-local defaults
/// (works offline without Allow Full Access, mirroring to App Group when available).
/// Writes are debounced in memory and persisted every `persistInterval` recorded commits or on `flush()` / `clear()`.
public final class EnglishUserLanguageModelStore: @unchecked Sendable {
    public static let defaultStorageKey = "english.userLanguageModel.v1"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.englishUserLanguageModelDidChange"
    public static let sentenceStartKey = "<s>"

    public static let defaultMaxUnigrams = 1_024
    public static let defaultMaxBigramContexts = 512
    public static let defaultMaxFollowersPerContext = 8
    public static let defaultHalfLifeWords: Float = 2_000.0
    public static let defaultPruneThreshold: Float = 0.15
    public static let defaultPersistInterval = 12
    public static let defaultDirichletPrior: Double = 4.0
    public static let maxUnigramBonus: Double = 0.25
    public static let unigramBonusHalfCount: Double = 8.0

    public struct UnigramEntry: Codable, Equatable, Sendable {
        public var decayedCount: Float
        public var lastRevision: UInt64
        public var displayForm: String?

        public init(decayedCount: Float, lastRevision: UInt64, displayForm: String? = nil) {
            self.decayedCount = decayedCount
            self.lastRevision = lastRevision
            self.displayForm = displayForm
        }
    }

    public struct BigramFollower: Codable, Equatable, Sendable {
        public var word: String
        public var decayedCount: Float
        public var lastRevision: UInt64

        public init(word: String, decayedCount: Float, lastRevision: UInt64) {
            self.word = word
            self.decayedCount = decayedCount
            self.lastRevision = lastRevision
        }
    }

    public struct BigramContext: Codable, Equatable, Sendable {
        public var lastRevision: UInt64
        public var followers: [BigramFollower]

        public init(lastRevision: UInt64, followers: [BigramFollower]) {
            self.lastRevision = lastRevision
            self.followers = followers
        }
    }

    /// Immutable per-context snapshot grabbed once per lookup to avoid lock contention in scoring loops.
    public struct ContextDistribution: Equatable, Sendable {
        public struct Follower: Equatable, Sendable {
            public let word: String
            public let probability: Double
            public let decayedCount: Double
            public let displayForm: String?

            public init(word: String, probability: Double, decayedCount: Double, displayForm: String?) {
                self.word = word
                self.probability = probability
                self.decayedCount = decayedCount
                self.displayForm = displayForm
            }
        }

        public static let empty = ContextDistribution(totalCount: 0, beta: 0, followers: [])

        public let totalCount: Double
        public let beta: Double
        public let followers: [Follower]

        public init(totalCount: Double, beta: Double, followers: [Follower]) {
            self.totalCount = totalCount
            self.beta = beta
            self.followers = followers
        }

        @inline(__always)
        public func probability(for wordKey: String) -> Double {
            for follower in followers where follower.word == wordKey {
                return follower.probability
            }
            return 0
        }
    }

    private enum Backend {
        case inMemory
        case userDefaults(UserDefaults, key: String)
        case syncedDefaults(shared: UserDefaults?, local: UserDefaults, key: String)
    }

    private struct Snapshot: Codable {
        var version: Int = 1
        var revision: UInt64
        var totalRecordedWords: UInt64
        var unigrams: [String: UnigramEntry]
        var bigrams: [String: BigramContext]
    }

    private let lock = NSLock()
    private let backend: Backend
    private let maxUnigrams: Int
    private let maxBigramContexts: Int
    private let maxFollowersPerContext: Int
    private let halfLifeWords: Float
    private let pruneThreshold: Float
    private let persistInterval: Int
    private let onDidPersist: (@Sendable () -> Void)?

    private var revision: UInt64 = 0
    private var totalRecordedWordsCount: UInt64 = 0
    private var unigrams: [String: UnigramEntry] = [:]
    private var bigrams: [String: BigramContext] = [:]
    private var unsavedCommits = 0
    private var isDirty = false
    private var lastSharedData: Data?

    public init(
        maxUnigrams: Int = defaultMaxUnigrams,
        maxBigramContexts: Int = defaultMaxBigramContexts,
        maxFollowersPerContext: Int = defaultMaxFollowersPerContext,
        halfLifeWords: Float = defaultHalfLifeWords,
        pruneThreshold: Float = defaultPruneThreshold,
        persistInterval: Int = defaultPersistInterval
    ) {
        self.backend = .inMemory
        self.maxUnigrams = max(1, maxUnigrams)
        self.maxBigramContexts = max(1, maxBigramContexts)
        self.maxFollowersPerContext = max(1, maxFollowersPerContext)
        self.halfLifeWords = max(1, halfLifeWords)
        self.pruneThreshold = max(0, pruneThreshold)
        self.persistInterval = max(1, persistInterval)
        self.onDidPersist = nil
    }

    public init(
        defaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        maxUnigrams: Int = defaultMaxUnigrams,
        maxBigramContexts: Int = defaultMaxBigramContexts,
        maxFollowersPerContext: Int = defaultMaxFollowersPerContext,
        halfLifeWords: Float = defaultHalfLifeWords,
        pruneThreshold: Float = defaultPruneThreshold,
        persistInterval: Int = defaultPersistInterval,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .userDefaults(defaults, key: storageKey)
        self.maxUnigrams = max(1, maxUnigrams)
        self.maxBigramContexts = max(1, maxBigramContexts)
        self.maxFollowersPerContext = max(1, maxFollowersPerContext)
        self.halfLifeWords = max(1, halfLifeWords)
        self.pruneThreshold = max(0, pruneThreshold)
        self.persistInterval = max(1, persistInterval)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    public init(
        sharedDefaults: UserDefaults?,
        localDefaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        maxUnigrams: Int = defaultMaxUnigrams,
        maxBigramContexts: Int = defaultMaxBigramContexts,
        maxFollowersPerContext: Int = defaultMaxFollowersPerContext,
        halfLifeWords: Float = defaultHalfLifeWords,
        pruneThreshold: Float = defaultPruneThreshold,
        persistInterval: Int = defaultPersistInterval,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .syncedDefaults(shared: sharedDefaults, local: localDefaults, key: storageKey)
        self.maxUnigrams = max(1, maxUnigrams)
        self.maxBigramContexts = max(1, maxBigramContexts)
        self.maxFollowersPerContext = max(1, maxFollowersPerContext)
        self.halfLifeWords = max(1, halfLifeWords)
        self.pruneThreshold = max(0, pruneThreshold)
        self.persistInterval = max(1, persistInterval)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    // MARK: - Summary Stats

    public var unigramCount: Int {
        lock.withLock { unigrams.count }
    }

    public var bigramPairCount: Int {
        lock.withLock {
            var total = 0
            for context in bigrams.values {
                total += context.followers.count
            }
            return total
        }
    }

    public var totalRecordedWords: Int {
        lock.withLock { Int(min(totalRecordedWordsCount, UInt64(Int.max))) }
    }

    public var currentRevision: UInt64 {
        lock.withLock { revision }
    }

    public var isEmpty: Bool {
        lock.withLock { unigrams.isEmpty && bigrams.isEmpty }
    }

    // MARK: - Recording & Lifecycle

    /// Records a committed clean-vocabulary word and optional preceding context (`"<s>"` or normalized word).
    public func recordWord(
        _ word: String,
        displayForm: String? = nil,
        after previousContextKey: String? = nil
    ) {
        let normalizedWord = Autocomplete.normalizedUserWordKey(word)
        guard !normalizedWord.isEmpty else { return }

        let normalizedPrev: String?
        if let previousContextKey {
            if previousContextKey == Self.sentenceStartKey {
                normalizedPrev = Self.sentenceStartKey
            } else {
                let norm = Autocomplete.normalizedUserWordKey(previousContextKey)
                normalizedPrev = norm.isEmpty ? nil : norm
            }
        } else {
            normalizedPrev = nil
        }

        let resolvedDisplayForm: String?
        if let displayForm, !displayForm.isEmpty {
            resolvedDisplayForm = displayForm
        } else if word != normalizedWord {
            resolvedDisplayForm = word
        } else {
            resolvedDisplayForm = nil
        }

        let didPersist: Bool = lock.withLock {
            revision &+= 1
            totalRecordedWordsCount &+= 1

            let existingUnigram = unigrams[normalizedWord]
            let decayedUni = existingUnigram.map {
                decayedLocked($0.decayedCount, from: $0.lastRevision)
            } ?? 0
            let nextDisplayForm = resolvedDisplayForm ?? existingUnigram?.displayForm
            unigrams[normalizedWord] = UnigramEntry(
                decayedCount: decayedUni + 1.0,
                lastRevision: revision,
                displayForm: nextDisplayForm
            )
            if unigrams.count > maxUnigrams {
                pruneAndEvictUnigramsLocked()
            }

            if let prev = normalizedPrev, prev != normalizedWord {
                var ctx = bigrams[prev] ?? BigramContext(lastRevision: revision, followers: [])
                if let idx = ctx.followers.firstIndex(where: { $0.word == normalizedWord }) {
                    let decayed = decayedLocked(ctx.followers[idx].decayedCount, from: ctx.followers[idx].lastRevision)
                    ctx.followers[idx].decayedCount = decayed + 1.0
                    ctx.followers[idx].lastRevision = revision
                } else {
                    ctx.followers.append(BigramFollower(
                        word: normalizedWord,
                        decayedCount: 1.0,
                        lastRevision: revision
                    ))
                }
                ctx.lastRevision = revision
                pruneFollowersLocked(&ctx)
                if ctx.followers.isEmpty {
                    bigrams.removeValue(forKey: prev)
                } else {
                    bigrams[prev] = ctx
                }
                if bigrams.count > maxBigramContexts {
                    pruneAndEvictBigramsLocked()
                }
            }

            unsavedCommits += 1
            isDirty = true
            if unsavedCommits >= persistInterval {
                pruneAllDecayedLocked()
                persistLocked()
                unsavedCommits = 0
                isDirty = false
                return true
            }
            return false
        }

        if didPersist {
            onDidPersist?()
        }
    }

    /// Persists any unsaved in-memory updates immediately (for example on keyboard dismissal).
    public func flush() {
        let didPersist: Bool = lock.withLock {
            guard isDirty else { return false }
            pruneAllDecayedLocked()
            persistLocked()
            unsavedCommits = 0
            isDirty = false
            return true
        }
        if didPersist {
            onDidPersist?()
        }
    }

    /// Immediately clears all learned unigrams and bigrams and persists the empty state.
    public func clear() {
        lock.withLock {
            unigrams.removeAll()
            bigrams.removeAll()
            revision = 0
            totalRecordedWordsCount = 0
            unsavedCommits = 0
            isDirty = false
            persistLocked()
        }
        onDidPersist?()
    }

    public func reload() {
        lock.withLock {
            loadLocked()
            unsavedCommits = 0
            isDirty = false
        }
    }

    /// Adopts external edits written to `sharedDefaults` (such as a reset from the host app)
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
                    applySnapshotLocked(snapshot)
                    local.set(sharedData, forKey: key)
                    unsavedCommits = 0
                    isDirty = false
                    return true
                }
                if sharedData == nil {
                    unigrams.removeAll()
                    bigrams.removeAll()
                    revision = 0
                    totalRecordedWordsCount = 0
                    unsavedCommits = 0
                    isDirty = false
                    local.removeObject(forKey: key)
                    return true
                }
                return false
            case .userDefaults:
                let prevRev = revision
                let prevUnigrams = unigrams.count
                let prevBigrams = bigrams.count
                loadLocked()
                unsavedCommits = 0
                isDirty = false
                return revision != prevRev || unigrams.count != prevUnigrams || bigrams.count != prevBigrams
            case .inMemory:
                return false
            }
        }
    }

    // MARK: - Queries

    /// Returns a Dirichlet-interpolated follower distribution snapshot for `contextKey` (`"<s>"` or normalized word).
    public func contextDistribution(
        for contextKey: String?,
        dirichletPrior: Double = defaultDirichletPrior
    ) -> ContextDistribution {
        guard let contextKey, !contextKey.isEmpty else { return .empty }
        let normalizedKey = contextKey == Self.sentenceStartKey
            ? Self.sentenceStartKey
            : Autocomplete.normalizedUserWordKey(contextKey)
        guard !normalizedKey.isEmpty else { return .empty }

        return lock.withLock {
            guard let ctx = bigrams[normalizedKey], !ctx.followers.isEmpty else {
                return .empty
            }
            var decayedItems: [(word: String, count: Double, displayForm: String?)] = []
            decayedItems.reserveCapacity(ctx.followers.count)
            var total = 0.0
            for follower in ctx.followers {
                let count = Double(decayedLocked(follower.decayedCount, from: follower.lastRevision))
                guard count >= Double(pruneThreshold) else { continue }
                let display = unigrams[follower.word]?.displayForm
                decayedItems.append((follower.word, count, display))
                total += count
            }
            guard total > 0 else { return .empty }

            let prior = max(0.0, dirichletPrior)
            let beta = total / (total + prior)
            let invTotal = 1.0 / total
            let followers = decayedItems
                .sorted { lhs, rhs in
                    if lhs.count != rhs.count { return lhs.count > rhs.count }
                    return lhs.word < rhs.word
                }
                .map { item in
                    ContextDistribution.Follower(
                        word: item.word,
                        probability: item.count * invTotal,
                        decayedCount: item.count,
                        displayForm: item.displayForm
                    )
                }
            return ContextDistribution(totalCount: total, beta: beta, followers: followers)
        }
    }

    public func decayedUnigramCount(for word: String) -> Double {
        let key = Autocomplete.normalizedUserWordKey(word)
        guard !key.isEmpty else { return 0 }
        return lock.withLock {
            guard let entry = unigrams[key] else { return 0 }
            let decayed = decayedLocked(entry.decayedCount, from: entry.lastRevision)
            return decayed >= pruneThreshold ? Double(decayed) : 0
        }
    }

    /// Bounded personal unigram cost bonus in `[-maxUnigramBonus, 0.0]`.
    public func unigramBonus(for wordKey: String) -> Double {
        guard !wordKey.isEmpty else { return 0 }
        return lock.withLock {
            unigramBonusLocked(forNormalizedKey: wordKey)
        }
    }

    /// Evaluates bounded unigram cost bonuses for a batch of normalized keys under a single lock acquisition.
    public func unigramBonuses(forNormalizedKeys keys: [String]) -> [Double] {
        guard !keys.isEmpty else { return [] }
        return lock.withLock {
            guard !unigrams.isEmpty else {
                return [Double](repeating: 0, count: keys.count)
            }
            var result = [Double](repeating: 0, count: keys.count)
            for idx in keys.indices {
                result[idx] = unigramBonusLocked(forNormalizedKey: keys[idx])
            }
            return result
        }
    }

    /// Internal test hook to simulate passage of `delta` committed words for decay verification.
    internal func advanceRevision(by delta: UInt64) {
        guard delta > 0 else { return }
        lock.withLock {
            revision &+= delta
        }
    }

    // MARK: - Private Helpers

    @inline(__always)
    private func decayedLocked(_ stored: Float, from lastRevision: UInt64) -> Float {
        guard revision > lastRevision else { return stored }
        let elapsed = Float(revision - lastRevision)
        return stored * powf(0.5, elapsed / halfLifeWords)
    }

    @inline(__always)
    private func unigramBonusLocked(forNormalizedKey key: String) -> Double {
        guard let entry = unigrams[key] else { return 0 }
        let count = Double(decayedLocked(entry.decayedCount, from: entry.lastRevision))
        guard count >= Double(pruneThreshold) else { return 0 }
        return -Self.maxUnigramBonus * (count / (count + Self.unigramBonusHalfCount))
    }

    private func pruneFollowersLocked(_ context: inout BigramContext) {
        var kept: [(follower: BigramFollower, decayed: Float)] = []
        kept.reserveCapacity(context.followers.count)
        for follower in context.followers {
            let decayed = decayedLocked(follower.decayedCount, from: follower.lastRevision)
            if decayed >= pruneThreshold {
                kept.append((follower, decayed))
            }
        }
        if kept.count > maxFollowersPerContext {
            kept.sort { lhs, rhs in
                if lhs.decayed != rhs.decayed { return lhs.decayed > rhs.decayed }
                if lhs.follower.lastRevision != rhs.follower.lastRevision {
                    return lhs.follower.lastRevision > rhs.follower.lastRevision
                }
                return lhs.follower.word < rhs.follower.word
            }
            kept.removeSubrange(maxFollowersPerContext...)
        }
        context.followers = kept.map(\.follower)
    }

    private func pruneAndEvictUnigramsLocked() {
        var expired: [String] = []
        for (key, entry) in unigrams {
            if decayedLocked(entry.decayedCount, from: entry.lastRevision) < pruneThreshold {
                expired.append(key)
            }
        }
        for key in expired {
            unigrams.removeValue(forKey: key)
        }
        guard unigrams.count > maxUnigrams else { return }
        let overflow = unigrams.count - maxUnigrams
        let oldest = unigrams
            .sorted { lhs, rhs in
                if lhs.value.lastRevision != rhs.value.lastRevision {
                    return lhs.value.lastRevision < rhs.value.lastRevision
                }
                return lhs.key < rhs.key
            }
            .prefix(overflow)
            .map(\.key)
        for key in oldest {
            unigrams.removeValue(forKey: key)
        }
    }

    private func pruneAndEvictBigramsLocked() {
        var emptyContexts: [String] = []
        for key in Array(bigrams.keys) {
            guard var ctx = bigrams[key] else { continue }
            pruneFollowersLocked(&ctx)
            if ctx.followers.isEmpty {
                emptyContexts.append(key)
            } else {
                bigrams[key] = ctx
            }
        }
        for key in emptyContexts {
            bigrams.removeValue(forKey: key)
        }
        guard bigrams.count > maxBigramContexts else { return }
        let overflow = bigrams.count - maxBigramContexts
        let oldest = bigrams
            .sorted { lhs, rhs in
                if lhs.value.lastRevision != rhs.value.lastRevision {
                    return lhs.value.lastRevision < rhs.value.lastRevision
                }
                return lhs.key < rhs.key
            }
            .prefix(overflow)
            .map(\.key)
        for key in oldest {
            bigrams.removeValue(forKey: key)
        }
    }

    private func pruneAllDecayedLocked() {
        pruneAndEvictUnigramsLocked()
        pruneAndEvictBigramsLocked()
    }

    private func applySnapshotLocked(_ snapshot: Snapshot) {
        unigrams = snapshot.unigrams
        bigrams = snapshot.bigrams
        let maxUniRev = unigrams.values.map(\.lastRevision).max() ?? 0
        let maxBiRev = bigrams.values.map(\.lastRevision).max() ?? 0
        revision = max(snapshot.revision, max(maxUniRev, maxBiRev))
        totalRecordedWordsCount = snapshot.totalRecordedWords
        pruneAllDecayedLocked()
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
                shared?.set(localData, forKey: key)
                lastSharedData = shared?.data(forKey: key)
            } else {
                data = nil
            }
        }
        guard let data, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            unigrams.removeAll()
            bigrams.removeAll()
            revision = 0
            totalRecordedWordsCount = 0
            return
        }
        applySnapshotLocked(snapshot)
    }

    private func persistLocked() {
        switch backend {
        case .inMemory:
            return
        case .userDefaults(let defaults, let key):
            let snapshot = Snapshot(
                revision: revision,
                totalRecordedWords: totalRecordedWordsCount,
                unigrams: unigrams,
                bigrams: bigrams
            )
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            defaults.set(data, forKey: key)
        case .syncedDefaults(let shared, let local, let key):
            let snapshot = Snapshot(
                revision: revision,
                totalRecordedWords: totalRecordedWordsCount,
                unigrams: unigrams,
                bigrams: bigrams
            )
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            local.set(data, forKey: key)
            shared?.set(data, forKey: key)
            lastSharedData = shared?.data(forKey: key)
        }
    }
}
