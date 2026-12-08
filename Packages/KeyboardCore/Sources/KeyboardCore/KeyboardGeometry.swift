import CoreGraphics

/// Where a key sits in the keyboard.
public struct KeyFrame: Equatable, Sendable {
    public var key: Key
    /// The area that counts as a press. Touch frames tile the whole keyboard,
    /// so a press in the gap between two keys still lands on one of them.
    public var touchFrame: CGRect
    /// The area the key is drawn in.
    public var visualFrame: CGRect
}

public enum KeyboardGeometry {
    /// Lays rows out top to bottom in equal-height bands. The result has one
    /// frame per key, in row order.
    ///
    /// A row whose fixed widths add up to less than the full row and that has
    /// no flexible key is centered, and its outer keys' touch frames stretch to
    /// the keyboard edges.
    public static func frames(
        for rows: [[KeySlot]],
        in size: CGSize,
        keySpacing: CGSize
    ) -> [KeyFrame] {
        guard !rows.isEmpty, size.width > 0, size.height > 0 else { return [] }

        let unit = size.width / KeyboardLayout.unitsPerRow
        let rowHeight = size.height / CGFloat(rows.count)
        var frames: [KeyFrame] = []

        for (rowIndex, row) in rows.enumerated() {
            let fixedUnits = row.reduce(0.0) { total, slot in
                if case .units(let units) = slot.width { total + units } else { total }
            }
            let flexibleCount = row.count { $0.width == .flexible }
            let spareUnits = max(0, KeyboardLayout.unitsPerRow - fixedUnits)
            let flexibleUnits = flexibleCount > 0 ? spareUnits / Double(flexibleCount) : 0

            var x = flexibleCount > 0 ? 0 : CGFloat(spareUnits / 2) * unit
            let y = CGFloat(rowIndex) * rowHeight

            for (index, slot) in row.enumerated() {
                let units: Double = switch slot.width {
                case .units(let units): units
                case .flexible: flexibleUnits
                }
                let slotFrame = CGRect(x: x, y: y, width: CGFloat(units) * unit, height: rowHeight)
                x = slotFrame.maxX

                var touchFrame = slotFrame
                if index == 0 {
                    touchFrame.size.width = touchFrame.maxX
                    touchFrame.origin.x = 0
                }
                if index == row.count - 1 {
                    touchFrame.size.width = size.width - touchFrame.minX
                }

                frames.append(KeyFrame(
                    key: slot.key,
                    touchFrame: touchFrame,
                    visualFrame: slotFrame.insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
                ))
            }
        }
        return frames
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
            guard case .character(let text) = frame.key else { continue }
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
        if case .character = self { true } else { false }
    }
}
