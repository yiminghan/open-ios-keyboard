import CoreGraphics
import Foundation

/// Bivariate Gaussian spatial key model on English QWERTY layout key-grid coordinates.
/// Supports anisotropic horizontal/vertical spread driven by key aspect ratio (portrait vs. landscape)
/// and falls back seamlessly to key-center distances when touch coordinates are absent.
enum SpatialKeyModel {
    static let letterCount = 26
    static let asciiLowerA = UInt8(ascii: "a")
    static let asciiLowerZ = UInt8(ascii: "z")
    static let plainLetters = asciiLowerA...asciiLowerZ

    /// Base standard deviation in 1×1 key-grid units (~0.53u).
    /// Calibrated so dead-center taps on valid words strongly resist overwriting while boundary taps
    /// incur minimal spatial cost relative to language-model rarity differences.
    static let baseSigma: Double = 0.53
    /// Soft-saturation scale applied to Gaussian delta inside beam search for unknown-word decoding,
    /// aligning dead-center single-key misses with Phase 1's `0.70` neighbor cost while keeping
    /// boundary taps ~6× cheaper and naturally admitting diagonal row-2↔row-1 neighbors.
    static let beamGaussianScale: Double = 0.65
    /// Maximum normalized distance (in key-grid units) from a touch to a neighbor key center for
    /// real-word boundary disambiguation. Dead-center taps sit ≥ 1.0u away and are excluded.
    static let realWordBoundaryMaxDistance: Double = 0.85

    static let wrongLetterPerKey: Double = 0.7
    static let wrongLetterMax: Double = 1.8
    static let wrongVowelMax: Double = 1.05
    /// Threshold for adjacent-key extra-letter deletion classification when no touch point is given.
    static let adjacentKeyMaxDistance: Double = 1.45

    /// Horizontal span `[minX, maxX]` and center `y` of the spacebar in 1×1 key-grid units
    /// across QWERTY bottom-row layouts (without globe: `2.50...7.50`; with globe: `3.55...7.75`).
    static let spaceMinX: Double = 2.50
    static let spaceMaxX: Double = 7.75
    static let spaceCenterY: Double = 3.50
    /// Minimum spatial prior cost when a bottom-row tap sits right on the spacebar boundary (`y = 3.0`).
    static let spaceSlipBasePrior: Double = 0.15
    /// Fallback cost when no touch coordinate is available for a bottom-row space-slip candidate.
    static let fallbackSpaceSlipCost: Double = 0.85

    private static let vowelFlags: [Bool] = (0..<letterCount).map { index in
        let byte = asciiLowerA + UInt8(index)
        return byte == UInt8(ascii: "a")
            || byte == UInt8(ascii: "e")
            || byte == UInt8(ascii: "i")
            || byte == UInt8(ascii: "o")
            || byte == UInt8(ascii: "u")
    }

    /// Precomputed visual centers `(x, y)` in 1×1 key-grid units for `a...z` on English QWERTY.
    static let letterCenters: [(x: Double, y: Double)] = {
        let layout = KeyboardLayout(rows: LatinLayout.englishQWERTY.pages[.letters] ?? [])
        let frames = KeyboardGeometry.frames(
            for: layout,
            in: CGSize(width: layout.columns, height: layout.rows),
            keySpacing: .zero
        )
        var centers = [(x: Double, y: Double)](repeating: (.nan, .nan), count: letterCount)
        for frame in frames {
            guard case .character(let text) = frame.key.action,
                  text.utf8.count == 1,
                  let letter = text.utf8.first,
                  plainLetters.contains(letter)
            else { continue }
            centers[Int(letter - asciiLowerA)] = (Double(frame.visualFrame.midX), Double(frame.visualFrame.midY))
        }
        return centers
    }()

    /// Row-major 26×26 Euclidean center distances on English QWERTY with 1×1 keys.
    static let keyDistances: [Double] = {
        var distances = [Double](repeating: .infinity, count: letterCount * letterCount)
        for first in 0..<letterCount {
            let c1 = letterCenters[first]
            for second in 0..<letterCount {
                let c2 = letterCenters[second]
                if c1.x.isFinite && c2.x.isFinite {
                    distances[first * letterCount + second] = hypot(c1.x - c2.x, c1.y - c2.y)
                }
            }
        }
        return distances
    }()

    /// Precomputed fallback substitution costs (26×26) when no touch point is provided.
    static let fallbackSubstitutionCosts: [Double] = {
        var costs = [Double](repeating: wrongLetterMax, count: letterCount * letterCount)
        for first in 0..<letterCount {
            for second in 0..<letterCount {
                if first == second {
                    costs[first * letterCount + second] = 0
                } else {
                    let cap = (vowelFlags[first] && vowelFlags[second]) ? wrongVowelMax : wrongLetterMax
                    costs[first * letterCount + second] = min(
                        wrongLetterPerKey * keyDistances[first * letterCount + second],
                        cap
                    )
                }
            }
        }
        return costs
    }()

    @inline(__always)
    static func letterIndex(for byte: UInt8) -> Int? {
        guard byte >= asciiLowerA && byte <= asciiLowerZ else { return nil }
        return Int(byte - asciiLowerA)
    }

    static func keyCenter(for character: Character) -> TouchPoint? {
        let lower = character.lowercased()
        guard lower.utf8.count == 1,
              let byte = lower.utf8.first,
              let index = letterIndex(for: byte)
        else { return nil }
        let center = letterCenters[index]
        guard center.x.isFinite && center.y.isFinite else { return nil }
        return TouchPoint(x: center.x, y: center.y)
    }

    @inline(__always)
    static func keyDistance(from first: UInt8, to second: UInt8) -> Double {
        guard let i = letterIndex(for: first), let j = letterIndex(for: second) else { return .infinity }
        return keyDistances[i * letterCount + j]
    }

    @inline(__always)
    static func areAdjacent(_ first: UInt8, _ second: UInt8) -> Bool {
        guard let i = letterIndex(for: first), let j = letterIndex(for: second) else { return false }
        return keyDistances[i * letterCount + j] < adjacentKeyMaxDistance
    }

    /// Returns `(1 / (2 * sigmaX^2), 1 / (2 * sigmaY^2))` for the given `keyAspectRatio` (`unitHeight / unitWidth`).
    @inline(__always)
    static func inverseTwoSigmaSquared(forAspectRatio aspectRatio: Double) -> (invX: Double, invY: Double) {
        let clamped = min(max(aspectRatio.isFinite ? aspectRatio : 1.0, 0.45), 2.0)
        // Geometric-mean-preserving anisotropy: portrait keys (tall, r > 1) are narrower horizontally
        // than vertically; landscape keys (wide, r < 1) are shorter vertically than horizontally.
        let scale = pow(clamped, 0.25)
        let sigmaX = baseSigma * scale
        let sigmaY = baseSigma / scale
        return (0.5 / (sigmaX * sigmaX), 0.5 / (sigmaY * sigmaY))
    }

    /// Pure 2D Gaussian negative log-likelihood (up to additive constant) of `touch` given `letterIndex`.
    @inline(__always)
    static func gaussianNLL(
        touch: TouchPoint,
        letterIndex: Int,
        offsets: SpatialKeyOffsets = .zero
    ) -> Double {
        let base = letterCenters[letterIndex]
        let centerX: Double
        let centerY: Double
        if offsets.isZero {
            centerX = base.x
            centerY = base.y
        } else {
            let off = offsets.offset(forLetterIndex: letterIndex)
            centerX = base.x + off.dx
            centerY = base.y + off.dy
        }
        let (invX, invY) = inverseTwoSigmaSquared(forAspectRatio: touch.keyAspectRatio)
        let dx = touch.x - centerX
        let dy = touch.y - centerY
        return dx * dx * invX + dy * dy * invY
    }

    /// Normalized Mahalanobis-scaled Euclidean distance from `touch` to `letterIndex` (in isotropic key units).
    @inline(__always)
    static func normalizedDistance(
        touch: TouchPoint,
        letterIndex: Int,
        offsets: SpatialKeyOffsets = .zero
    ) -> Double {
        let base = letterCenters[letterIndex]
        let centerX: Double
        let centerY: Double
        if offsets.isZero {
            centerX = base.x
            centerY = base.y
        } else {
            let off = offsets.offset(forLetterIndex: letterIndex)
            centerX = base.x + off.dx
            centerY = base.y + off.dy
        }
        let clamped = min(max(touch.keyAspectRatio.isFinite ? touch.keyAspectRatio : 1.0, 0.45), 2.0)
        let scale = pow(clamped, 0.25)
        let dx = (touch.x - centerX) / scale
        let dy = (touch.y - centerY) * scale
        return hypot(dx, dy)
    }

    @inline(__always)
    static func softCap(_ value: Double, cap: Double) -> Double {
        value > 0 ? (value * cap) / (value + cap) : 0
    }

    /// Spatial cost of interpreting a tap on bottom-row letter `letterByte` as an intended spacebar press.
    /// Taps near the bottom edge of `c`/`v`/`b`/`n`/`m` (close to `y = 3.0` over the spacebar) receive a low cost,
    /// dead-center taps align with `fallbackSpaceSlipCost` (`0.85`), and high taps near row 1 are penalized.
    static func spaceSlipCost(
        forLetterByte letterByte: UInt8,
        touch: TouchPoint?,
        offsets: SpatialKeyOffsets = .zero
    ) -> Double {
        guard let touch, let letterIndex = letterIndex(for: letterByte) else {
            return fallbackSpaceSlipCost
        }
        let letterNLL = gaussianNLL(touch: touch, letterIndex: letterIndex, offsets: offsets)
        let (invX, invY) = inverseTwoSigmaSquared(forAspectRatio: touch.keyAspectRatio)
        let clampedSpaceX = min(max(touch.x, spaceMinX), spaceMaxX)
        let dxSpace = touch.x - clampedSpaceX
        let dySpace = touch.y - spaceCenterY
        let spaceNLL = dxSpace * dxSpace * invX + dySpace * dySpace * invY
        let delta = max(0, spaceNLL - letterNLL)
        return spaceSlipBasePrior + softCap(delta * beamGaussianScale, cap: wrongLetterMax)
    }

    /// Precomputed per-position spatial cost tables for a word of length `L`, enabling O(1) array-indexed
    /// spatial lookups inside the inner beam-search loop with zero trig/division overhead per edge.
    struct WordCostTable {
        let length: Int
        /// `length * 26`: soft-capped Gaussian substitution costs for unknown-word beam search.
        let beamCosts: [Double]
        /// `length * 26`: pure Gaussian delta `g(p_i, c) - min_k g(p_i, k)` for real-word comparison.
        let pureDeltas: [Double]
        /// Whether any position has a real (non-nil) touch point.
        let hasTouchPoints: Bool

        init(typed: [UInt8], touches: [TouchPoint?], offsets: SpatialKeyOffsets = .zero) {
            let count = typed.count
            self.length = count
            var beam = [Double](repeating: wrongLetterMax, count: count * letterCount)
            var pure = [Double](repeating: 0, count: count * letterCount)
            var anyTouch = false
            let useOffsets = !offsets.isZero

            for pos in 0..<count {
                let rowOffset = pos * letterCount
                let typedByte = typed[pos]
                let typedIdx = SpatialKeyModel.letterIndex(for: typedByte)
                let touch = pos < touches.count ? touches[pos] : nil

                if let touch, let typedIdx {
                    anyTouch = true
                    let (invX, invY) = SpatialKeyModel.inverseTwoSigmaSquared(forAspectRatio: touch.keyAspectRatio)
                    var minNLL = Double.infinity
                    if useOffsets {
                        for c in 0..<letterCount {
                            let base = letterCenters[c]
                            let off = offsets.offset(forLetterIndex: c)
                            let dx = touch.x - (base.x + off.dx)
                            let dy = touch.y - (base.y + off.dy)
                            let nll = dx * dx * invX + dy * dy * invY
                            pure[rowOffset + c] = nll
                            if nll < minNLL { minNLL = nll }
                        }
                    } else {
                        for c in 0..<letterCount {
                            let center = letterCenters[c]
                            let dx = touch.x - center.x
                            let dy = touch.y - center.y
                            let nll = dx * dx * invX + dy * dy * invY
                            pure[rowOffset + c] = nll
                            if nll < minNLL { minNLL = nll }
                        }
                    }
                    let typedIsVowel = vowelFlags[typedIdx]
                    for c in 0..<letterCount {
                        let delta = max(0, pure[rowOffset + c] - minNLL)
                        pure[rowOffset + c] = delta
                        if c == typedIdx {
                            beam[rowOffset + c] = softCap(delta * beamGaussianScale, cap: wrongLetterMax)
                        } else {
                            let cap = (typedIsVowel && vowelFlags[c]) ? wrongVowelMax : wrongLetterMax
                            beam[rowOffset + c] = softCap(delta * beamGaussianScale, cap: cap)
                        }
                    }
                } else if let typedIdx {
                    let typedRow = typedIdx * letterCount
                    let (invX, invY) = SpatialKeyModel.inverseTwoSigmaSquared(forAspectRatio: 1.0)
                    let centerOfTyped = letterCenters[typedIdx]
                    for c in 0..<letterCount {
                        beam[rowOffset + c] = fallbackSubstitutionCosts[typedRow + c]
                        let center = letterCenters[c]
                        let dx = centerOfTyped.x - center.x
                        let dy = centerOfTyped.y - center.y
                        pure[rowOffset + c] = dx * dx * invX + dy * dy * invY
                    }
                }
            }

            self.beamCosts = beam
            self.pureDeltas = pure
            self.hasTouchPoints = anyTouch
        }

        @inline(__always)
        func beamCost(at position: Int, forLetterIndex letterIndex: Int) -> Double {
            beamCosts[position * letterCount + letterIndex]
        }

        @inline(__always)
        func pureDelta(at position: Int, forLetterIndex letterIndex: Int) -> Double {
            pureDeltas[position * letterCount + letterIndex]
        }
    }
}
