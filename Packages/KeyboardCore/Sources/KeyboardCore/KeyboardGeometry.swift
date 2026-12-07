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
}
