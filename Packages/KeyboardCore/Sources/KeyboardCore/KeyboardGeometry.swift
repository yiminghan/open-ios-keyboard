import CoreGraphics

public struct KeyFrame: Equatable, Sendable {
    public var key: Key
    public var touchFrame: CGRect
    public var visualFrame: CGRect
}

public enum KeyboardGeometry {
    /// Returns frames in layout order, in points.
    /// `keySpacing` is the gap between adjacent keys; `edgeInsets` is the outer margin around the grid.
    public static func frames(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> [KeyFrame] {
        guard let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets) else {
            return []
        }
        return layout.keys.map { placement in
            KeyFrame(
                key: placement.key,
                touchFrame: metrics.touchRect(for: placement.touchFrame),
                visualFrame: metrics.visualRect(for: placement.frame)
            )
        }
    }

    public static func alternativesFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> CGRect? {
        guard let frame = layout.alternativesFrame,
              let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets)
        else { return nil }
        return metrics.visualRect(for: frame)
    }

    public static func symbolGridFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> CGRect? {
        guard let frame = layout.symbolGrid?.frame,
              let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets)
        else { return nil }
        return metrics.visualRect(for: frame)
    }

    private struct GridMetrics {
        let size: CGSize
        let columns: CGFloat
        let rows: CGFloat
        let keySpacing: CGSize
        let edgeInsets: CGSize
        let unitWidth: CGFloat
        let unitHeight: CGFloat

        init?(layout: KeyboardLayout, size: CGSize, keySpacing: CGSize, edgeInsets: CGSize) {
            guard layout.columns > 0, layout.rows > 0, size.width > 0, size.height > 0 else { return nil }
            self.size = size
            self.columns = CGFloat(layout.columns)
            self.rows = CGFloat(layout.rows)
            self.keySpacing = keySpacing
            self.edgeInsets = edgeInsets
            self.unitWidth = (size.width - 2 * edgeInsets.width + keySpacing.width) / self.columns
            self.unitHeight = (size.height - 2 * edgeInsets.height + keySpacing.height) / self.rows
        }

        func visualRect(for frame: CGRect) -> CGRect {
            CGRect(
                x: edgeInsets.width + frame.minX * unitWidth,
                y: edgeInsets.height + frame.minY * unitHeight,
                width: max(0, frame.width * unitWidth - keySpacing.width),
                height: max(0, frame.height * unitHeight - keySpacing.height)
            )
        }

        func touchRect(for frame: CGRect) -> CGRect {
            let minX = touchX(for: frame.minX)
            let maxX = touchX(for: frame.maxX)
            let minY = touchY(for: frame.minY)
            let maxY = touchY(for: frame.maxY)
            return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        }

        private func touchX(for column: CGFloat) -> CGFloat {
            if column <= 0 { return 0 }
            if column >= columns { return size.width }
            return min(max(edgeInsets.width + column * unitWidth - keySpacing.width / 2, 0), size.width)
        }

        private func touchY(for row: CGFloat) -> CGFloat {
            if row <= 0 { return 0 }
            if row >= rows { return size.height }
            return min(max(edgeInsets.height + row * unitHeight - keySpacing.height / 2, 0), size.height)
        }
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
