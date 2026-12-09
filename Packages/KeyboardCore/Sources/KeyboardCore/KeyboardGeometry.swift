import CoreGraphics

/// Where a key sits in the keyboard, in points.
public struct KeyFrame: Equatable, Sendable {
    public var key: Key
    /// The area that counts as a press.
    public var touchFrame: CGRect
    /// The area the key is drawn in.
    public var visualFrame: CGRect
}

public enum KeyboardGeometry {
    /// Stretches a layout's grid over `size`. The result has one frame per
    /// key, in the layout's order.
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

    /// Where the list of alternatives goes, drawn like a key in the room the
    /// layout leaves for it. `nil` if the layout leaves none.
    public static func alternativesFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize
    ) -> CGRect? {
        guard let frame = layout.alternativesFrame, let scale = scale(for: layout, in: size) else { return nil }
        return frame.applying(scale).insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
    }

    private static func scale(for layout: KeyboardLayout, in size: CGSize) -> CGAffineTransform? {
        guard layout.columns > 0, layout.rows > 0, size.width > 0, size.height > 0 else { return nil }
        return CGAffineTransform(
            scaleX: size.width / CGFloat(layout.columns),
            y: size.height / CGFloat(layout.rows)
        )
    }

    /// The index of the key a touch at `point` presses, or nil if it is
    /// outside every key.
    ///
    /// With no weights that is the key whose touch frame the point is in.
    /// Weights say how likely each letter is to be typed next, from 0 to 1,
    /// and a likely letter takes a touch that lands just outside it: after
    /// "tha", a touch on the near edge of "y" presses "t". No frame moves, so
    /// the keys look the same, and the middle of every key still presses it.
    /// Only character keys give and take touches this way. A touch on any
    /// other key, such as shift or space, always presses that key.
    public static func keyIndex(
        at point: CGPoint,
        in frames: [KeyFrame],
        characterWeights: [Character: Double] = [:]
    ) -> Int? {
        guard let baseIndex = frames.firstIndex(where: { $0.touchFrame.contains(point) }) else { return nil }
        guard !characterWeights.isEmpty, frames[baseIndex].key.isCharacter else { return baseIndex }

        // Distances are in keys, so that a letter reaches as far into the row
        // below as into the key beside it. The outer keys of a row have wider
        // touch frames, so the narrowest is the width of one key.
        let cellWidth = frames.lazy.filter(\.key.isCharacter).map(\.touchFrame.width).min() ?? 0
        let cellHeight = frames[baseIndex].touchFrame.height
        guard cellWidth > 0, cellHeight > 0 else { return baseIndex }

        var best = (index: baseIndex, score: CGFloat.infinity)
        for (index, frame) in frames.enumerated() {
            guard case .character(let text) = frame.key.action else { continue }
            let touchFrame = frame.touchFrame
            let distance = hypot(
                max(touchFrame.minX - point.x, 0, point.x - touchFrame.maxX) / cellWidth,
                max(touchFrame.minY - point.y, 0, point.y - touchFrame.maxY) / cellHeight
            )
            let rawWeight = text.count == 1 ? characterWeights[Character(text)] ?? 0 : 0
            let weight = rawWeight.isNaN ? 0 : min(max(rawWeight, 0), 1)
            // The square root keeps a fairly likely letter from being lost
            // beside a very likely one.
            let score = distance - maxExpansion * CGFloat(weight).squareRoot()
            if score < best.score || (score == best.score && index == baseIndex) {
                best = (index, score)
            }
        }
        return best.index
    }

    /// How far a letter that is certain to come next reaches into the keys
    /// around it, in keys. Well under half a key, so that the middle of every
    /// key stays its own.
    private static let maxExpansion: CGFloat = 0.28
}

private extension Key {
    var isCharacter: Bool {
        if case .character = action { true } else { false }
    }
}
