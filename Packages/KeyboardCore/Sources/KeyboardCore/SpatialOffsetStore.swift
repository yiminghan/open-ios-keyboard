import Foundation

/// Hand / orientation posture bucket for personal touch-offset calibration.
public enum SpatialPosture: String, Codable, CaseIterable, Hashable, Sendable {
    case portraitFull
    case landscapeFull
    case oneHandedLeft
    case oneHandedRight

    public static let portraitAspectRatioThreshold: Double = 0.9

    public static func resolve(alignment: KeyboardAlignment, keyAspectRatio: Double) -> SpatialPosture {
        switch alignment {
        case .left:
            return .oneHandedLeft
        case .right:
            return .oneHandedRight
        case .full:
            let ratio = keyAspectRatio.isFinite ? keyAspectRatio : 1.0
            return ratio >= portraitAspectRatioThreshold ? .portraitFull : .landscapeFull
        }
    }
}

/// Immutable per-letter spatial center offset snapshot (26 `(dx, dy)` pairs in key-grid units)
/// grabbed once per lookup with zero lock contention inside Trie beam search.
public struct SpatialKeyOffsets: Equatable, Sendable {
    public static let letterCount = 26
    public static let zero = SpatialKeyOffsets()

    private let dxValues: [Double]
    private let dyValues: [Double]
    public let isZero: Bool

    public init() {
        self.dxValues = [Double](repeating: 0, count: Self.letterCount)
        self.dyValues = [Double](repeating: 0, count: Self.letterCount)
        self.isZero = true
    }

    public init(dx: [Double], dy: [Double]) {
        var dxs = [Double](repeating: 0, count: Self.letterCount)
        var dys = [Double](repeating: 0, count: Self.letterCount)
        var allZero = true
        let count = min(Self.letterCount, min(dx.count, dy.count))
        for idx in 0..<count {
            let x = dx[idx].isFinite ? dx[idx] : 0
            let y = dy[idx].isFinite ? dy[idx] : 0
            dxs[idx] = x
            dys[idx] = y
            if x != 0 || y != 0 {
                allZero = false
            }
        }
        self.dxValues = dxs
        self.dyValues = dys
        self.isZero = allZero
    }

    @inline(__always)
    public func offset(forLetterIndex index: Int) -> (dx: Double, dy: Double) {
        guard index >= 0 && index < Self.letterCount else { return (0, 0) }
        return (dxValues[index], dyValues[index])
    }

    public func offset(for character: Character) -> (dx: Double, dy: Double) {
        let lower = character.lowercased()
        guard lower.utf8.count == 1,
              let byte = lower.utf8.first,
              byte >= SpatialKeyModel.asciiLowerA,
              byte <= SpatialKeyModel.asciiLowerZ
        else { return (0, 0) }
        return offset(forLetterIndex: Int(byte - SpatialKeyModel.asciiLowerA))
    }
}

/// Thread-safe store tracking per-posture, per-letter (`a...z`) personal thumb/finger landing offsets
/// via exponentially decayed running sums with Bayesian shrinkage and hard clamping.
public final class SpatialOffsetStore: @unchecked Sendable {
    public static let defaultStorageKey = "english.spatialOffsets.v1"
    public static let didChangeNotificationName = "org.openkeyboard.OpenKeyboard.spatialOffsetsDidChange"

    /// Per-tap EMA forgetting factor (~125-tap effective window per key).
    public static let forgettingFactor: Float = 0.992
    public static let maxEffectiveCount: Float = 200.0
    /// Bayesian shrinkage prior strength `N0` so one-off slips have negligible effect.
    public static let shrinkagePriorCount: Float = 15.0
    /// Hard clamp on learned offsets in key-grid units (`±22%` of a key width/height).
    public static let maxOffsetMagnitude: Double = 0.22
    /// Maximum accepted residual relative to a letter's base visual center (`±65%` of a key).
    public static let maxSampleResidual: Double = 0.65
    public static let defaultPersistInterval = 12

    public struct LetterStat: Codable, Equatable, Sendable {
        public var sumDx: Float
        public var sumDy: Float
        public var count: Float

        public init(sumDx: Float = 0, sumDy: Float = 0, count: Float = 0) {
            self.sumDx = sumDx
            self.sumDy = sumDy
            self.count = count
        }
    }

    private enum Backend {
        case inMemory
        case userDefaults(UserDefaults, key: String)
        case syncedDefaults(shared: UserDefaults?, local: UserDefaults, key: String)
    }

    private struct Snapshot: Codable {
        var version: Int = 1
        var totalSampleCount: Int
        var postures: [String: [String: LetterStat]]
    }

    private let lock = NSLock()
    private let backend: Backend
    private let persistInterval: Int
    private let onDidPersist: (@Sendable () -> Void)?

    private var statsByPosture: [SpatialPosture: [LetterStat]] = [:]
    private var cachedOffsetsByPosture: [SpatialPosture: SpatialKeyOffsets] = [:]
    private var totalAcceptedSamples = 0
    private var unsavedCommits = 0
    private var isDirty = false
    private var lastSharedData: Data?

    public init(persistInterval: Int = defaultPersistInterval) {
        self.backend = .inMemory
        self.persistInterval = max(1, persistInterval)
        self.onDidPersist = nil
    }

    public init(
        defaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        persistInterval: Int = defaultPersistInterval,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .userDefaults(defaults, key: storageKey)
        self.persistInterval = max(1, persistInterval)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    public init(
        sharedDefaults: UserDefaults?,
        localDefaults: UserDefaults,
        storageKey: String = defaultStorageKey,
        persistInterval: Int = defaultPersistInterval,
        onDidPersist: (@Sendable () -> Void)? = nil
    ) {
        self.backend = .syncedDefaults(shared: sharedDefaults, local: localDefaults, key: storageKey)
        self.persistInterval = max(1, persistInterval)
        self.onDidPersist = onDidPersist
        loadLocked()
    }

    // MARK: - Summary Stats

    public var totalSampleCount: Int {
        lock.withLock { totalAcceptedSamples }
    }

    public var activePostures: Set<SpatialPosture> {
        lock.withLock {
            var active: Set<SpatialPosture> = []
            for (posture, stats) in statsByPosture where stats.contains(where: { $0.count > 0 }) {
                active.insert(posture)
            }
            return active
        }
    }

    public func stat(for character: Character, posture: SpatialPosture) -> LetterStat? {
        let lower = character.lowercased()
        guard lower.utf8.count == 1,
              let byte = lower.utf8.first,
              let index = SpatialKeyModel.letterIndex(for: byte)
        else { return nil }
        return lock.withLock {
            statsByPosture[posture]?[index]
        }
    }

    // MARK: - Snapshot Queries

    public func snapshot(for posture: SpatialPosture) -> SpatialKeyOffsets {
        lock.withLock {
            cachedOffsetsByPosture[posture] ?? .zero
        }
    }

    public func snapshot(alignment: KeyboardAlignment, touches: [TouchPoint?]) -> SpatialKeyOffsets {
        let aspectRatio = touches.lazy.compactMap { $0?.keyAspectRatio }.first ?? 1.0
        let posture = SpatialPosture.resolve(alignment: alignment, keyAspectRatio: aspectRatio)
        return snapshot(for: posture)
    }

    // MARK: - Recording & Lifecycle

    /// Records aligned touch residuals for a committed word, resolving posture from `alignment` and each touch's aspect ratio.
    /// Only words with exact 1-to-1 length alignment (`committedWord.count == touches.count`) are eligible.
    /// Returns the number of accepted letter tap samples.
    @discardableResult
    public func recordWord(
        _ committedWord: String,
        touches: [TouchPoint?],
        alignment: KeyboardAlignment
    ) -> Int {
        guard !committedWord.isEmpty, committedWord.count == touches.count else { return 0 }
        let aspectRatio = touches.lazy.compactMap { $0?.keyAspectRatio }.first ?? 1.0
        let posture = SpatialPosture.resolve(alignment: alignment, keyAspectRatio: aspectRatio)
        return recordWord(committedWord, touches: touches, posture: posture)
    }

    /// Records aligned touch residuals for a committed word under an explicit `posture`.
    /// Skips length-mismatched words and any individual tap whose residual exceeds `±maxSampleResidual` (`0.65u`).
    /// Returns the number of accepted letter tap samples.
    @discardableResult
    public func recordWord(
        _ committedWord: String,
        touches: [TouchPoint?],
        posture: SpatialPosture
    ) -> Int {
        guard !committedWord.isEmpty, committedWord.count == touches.count else { return 0 }

        var samples: [(letterIndex: Int, dx: Double, dy: Double)] = []
        samples.reserveCapacity(touches.count)

        for (char, touchOpt) in zip(committedWord, touches) {
            guard let touch = touchOpt else { continue }
            let lower = char.lowercased()
            guard lower.utf8.count == 1,
                  let byte = lower.utf8.first,
                  let letterIndex = SpatialKeyModel.letterIndex(for: byte)
            else { continue }
            let baseCenter = SpatialKeyModel.letterCenters[letterIndex]
            guard baseCenter.x.isFinite && baseCenter.y.isFinite else { continue }
            let dx = touch.x - baseCenter.x
            let dy = touch.y - baseCenter.y
            guard dx.isFinite && dy.isFinite,
                  abs(dx) <= Self.maxSampleResidual,
                  abs(dy) <= Self.maxSampleResidual
            else { continue }
            samples.append((letterIndex, dx, dy))
        }

        guard !samples.isEmpty else { return 0 }

        let didPersist: Bool = lock.withLock {
            var stats = statsByPosture[posture]
                ?? [LetterStat](repeating: LetterStat(), count: SpatialKeyOffsets.letterCount)
            let gamma = Self.forgettingFactor
            let maxCount = Self.maxEffectiveCount
            for sample in samples {
                var s = stats[sample.letterIndex]
                s.sumDx = s.sumDx * gamma + Float(sample.dx)
                s.sumDy = s.sumDy * gamma + Float(sample.dy)
                s.count = s.count * gamma + 1.0
                if s.count > maxCount {
                    let scale = maxCount / s.count
                    s.sumDx *= scale
                    s.sumDy *= scale
                    s.count = maxCount
                }
                stats[sample.letterIndex] = s
            }
            statsByPosture[posture] = stats
            cachedOffsetsByPosture[posture] = Self.computeOffsets(from: stats)
            totalAcceptedSamples += samples.count
            unsavedCommits += 1
            isDirty = true
            if unsavedCommits >= persistInterval {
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
        return samples.count
    }

    public func flush() {
        let didPersist: Bool = lock.withLock {
            guard isDirty else { return false }
            persistLocked()
            unsavedCommits = 0
            isDirty = false
            return true
        }
        if didPersist {
            onDidPersist?()
        }
    }

    public func clear() {
        lock.withLock {
            statsByPosture.removeAll()
            cachedOffsetsByPosture.removeAll()
            totalAcceptedSamples = 0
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
                    statsByPosture.removeAll()
                    cachedOffsetsByPosture.removeAll()
                    totalAcceptedSamples = 0
                    unsavedCommits = 0
                    isDirty = false
                    local.removeObject(forKey: key)
                    return true
                }
                return false
            case .userDefaults:
                let prevSamples = totalAcceptedSamples
                let prevPostures = statsByPosture
                loadLocked()
                unsavedCommits = 0
                isDirty = false
                return totalAcceptedSamples != prevSamples || statsByPosture != prevPostures
            case .inMemory:
                return false
            }
        }
    }

    // MARK: - Private Helpers

    private static func computeOffsets(from stats: [LetterStat]) -> SpatialKeyOffsets {
        var dxs = [Double](repeating: 0, count: SpatialKeyOffsets.letterCount)
        var dys = [Double](repeating: 0, count: SpatialKeyOffsets.letterCount)
        let prior = Double(shrinkagePriorCount)
        let clampLimit = maxOffsetMagnitude
        for idx in 0..<min(stats.count, SpatialKeyOffsets.letterCount) {
            let s = stats[idx]
            guard s.count > 0 else { continue }
            let denom = Double(s.count) + prior
            let rawDx = Double(s.sumDx) / denom
            let rawDy = Double(s.sumDy) / denom
            dxs[idx] = min(max(rawDx, -clampLimit), clampLimit)
            dys[idx] = min(max(rawDy, -clampLimit), clampLimit)
        }
        return SpatialKeyOffsets(dx: dxs, dy: dys)
    }

    private func makeSnapshotLocked() -> Snapshot {
        var encodedPostures: [String: [String: LetterStat]] = [:]
        for (posture, stats) in statsByPosture {
            var letters: [String: LetterStat] = [:]
            for idx in 0..<min(stats.count, SpatialKeyOffsets.letterCount) {
                let s = stats[idx]
                guard s.count > 0 else { continue }
                let letter = String(UnicodeScalar(SpatialKeyModel.asciiLowerA + UInt8(idx)))
                letters[letter] = s
            }
            if !letters.isEmpty {
                encodedPostures[posture.rawValue] = letters
            }
        }
        return Snapshot(totalSampleCount: totalAcceptedSamples, postures: encodedPostures)
    }

    private func applySnapshotLocked(_ snapshot: Snapshot) {
        statsByPosture.removeAll()
        cachedOffsetsByPosture.removeAll()
        for (rawPosture, letters) in snapshot.postures {
            guard let posture = SpatialPosture(rawValue: rawPosture) else { continue }
            var stats = [LetterStat](repeating: LetterStat(), count: SpatialKeyOffsets.letterCount)
            var hasAny = false
            for (letterStr, stat) in letters {
                guard letterStr.utf8.count == 1,
                      let byte = letterStr.utf8.first,
                      let idx = SpatialKeyModel.letterIndex(for: byte),
                      stat.count > 0, stat.sumDx.isFinite, stat.sumDy.isFinite, stat.count.isFinite
                else { continue }
                let clampedCount = min(stat.count, Self.maxEffectiveCount)
                let scale = stat.count > clampedCount ? (clampedCount / stat.count) : 1.0
                stats[idx] = LetterStat(
                    sumDx: stat.sumDx * scale,
                    sumDy: stat.sumDy * scale,
                    count: clampedCount
                )
                hasAny = true
            }
            if hasAny {
                statsByPosture[posture] = stats
                cachedOffsetsByPosture[posture] = Self.computeOffsets(from: stats)
            }
        }
        totalAcceptedSamples = max(0, snapshot.totalSampleCount)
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
            statsByPosture.removeAll()
            cachedOffsetsByPosture.removeAll()
            totalAcceptedSamples = 0
            return
        }
        applySnapshotLocked(snapshot)
    }

    private func persistLocked() {
        switch backend {
        case .inMemory:
            return
        case .userDefaults(let defaults, let key):
            let snapshot = makeSnapshotLocked()
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            defaults.set(data, forKey: key)
        case .syncedDefaults(let shared, let local, let key):
            let snapshot = makeSnapshotLocked()
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            local.set(data, forKey: key)
            shared?.set(data, forKey: key)
            lastSharedData = shared?.data(forKey: key)
        }
    }
}
