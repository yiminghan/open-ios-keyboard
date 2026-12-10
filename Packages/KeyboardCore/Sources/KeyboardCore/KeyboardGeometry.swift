import CoreGraphics

public struct KeyFrame: Equatable, Sendable {
    public var key: Key
    public var touchFrame: CGRect
    public var visualFrame: CGRect
}

public enum KeyboardGeometry {
    /// Returns frames in layout order, in points.
    public static func frames(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize
    ) -> [KeyFrame] {
        guard let scale = scale(for: layout, in: size) else { return [] }
        return layout.keys.map { placement in
            KeyFrame(
                key: placement.key,
                touchFrame: placement.touchFrame.applying(scale),
                visualFrame: placement.frame.applying(scale)
                    .insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
            )
        }
    }

    public static func alternativesFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize
    ) -> CGRect? {
        guard let frame = layout.alternativesFrame, let scale = scale(for: layout, in: size) else { return nil }
        return frame.applying(scale).insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
    }

    public static func symbolGridFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize
    ) -> CGRect? {
        guard let frame = layout.symbolGrid?.frame, let scale = scale(for: layout, in: size) else { return nil }
        return frame.applying(scale).insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
    }

    private static func scale(for layout: KeyboardLayout, in size: CGSize) -> CGAffineTransform? {
        guard layout.columns > 0, layout.rows > 0, size.width > 0, size.height > 0 else { return nil }
        return CGAffineTransform(
            scaleX: size.width / CGFloat(layout.columns),
            y: size.height / CGFloat(layout.rows)
        )
    }

    /// Weights in 0...1 bias character hits near edges. Key centers and modifier hits stay fixed.
    public static func keyIndex(
        at point: CGPoint,
        in frames: [KeyFrame],
        characterWeights: [Character: Double] = [:]
    ) -> Int? {
        guard let baseIndex = frames.firstIndex(where: { $0.touchFrame.contains(point) }) else { return nil }
        guard !characterWeights.isEmpty, frames[baseIndex].key.isCharacter else { return baseIndex }

        // Outer touch frames include row margins. Use the narrowest character frame as one key unit.
        let keyUnitWidth = frames.lazy.filter(\.key.isCharacter).map(\.touchFrame.width).min() ?? 0
        let keyUnitHeight = frames[baseIndex].touchFrame.height
        guard keyUnitWidth > 0, keyUnitHeight > 0 else { return baseIndex }

        var best = (index: baseIndex, score: CGFloat.infinity)
        for (index, frame) in frames.enumerated() {
            guard case .character(let text) = frame.key.action else { continue }
            let touchFrame = frame.touchFrame
            let distanceInKeyUnits = hypot(
                max(touchFrame.minX - point.x, 0, point.x - touchFrame.maxX) / keyUnitWidth,
                max(touchFrame.minY - point.y, 0, point.y - touchFrame.maxY) / keyUnitHeight
            )
            let predictedWeight = text.count == 1 ? characterWeights[Character(text)] ?? 0 : 0
            let clampedWeight = predictedWeight.isNaN ? 0 : min(max(predictedWeight, 0), 1)
            // Square root gives moderately likely letters more reach.
            let score = distanceInKeyUnits - maxExpansionInKeyUnits * CGFloat(clampedWeight).squareRoot()
            if score < best.score || (score == best.score && index == baseIndex) {
                best = (index, score)
            }
        }
        return best.index
    }

    // Keep expansion below half a key to protect its center.
    private static let maxExpansionInKeyUnits: CGFloat = 0.28
}

private extension Key {
    var isCharacter: Bool {
        if case .character = action { true } else { false }
    }
}
