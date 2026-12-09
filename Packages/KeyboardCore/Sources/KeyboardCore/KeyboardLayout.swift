import CoreGraphics

/// A key and where it sits, in the layout's grid units.
public struct KeyPlacement: Hashable, Sendable {
    public var key: Key
    /// The cell the key is drawn in, before key spacing is taken off.
    public var frame: CGRect
    /// The area that counts as a press. Usually the same as `frame`; larger
    /// where a key should also catch presses in a margin next to it.
    public var touchFrame: CGRect

    public init(_ key: Key, frame: CGRect, touchFrame: CGRect? = nil) {
        self.key = key
        self.frame = frame
        self.touchFrame = touchFrame ?? frame
    }

    /// A key covering `width` by `height` grid cells from `column`, `row`.
    public init(_ key: Key, column: Double, row: Double, width: Double = 1, height: Double = 1) {
        self.init(key, frame: CGRect(x: column, y: row, width: width, height: height))
    }
}

/// The keys an input method shows, placed on a grid of `columns` by `rows`
/// units that is stretched over the keyboard. Keys can sit anywhere on the
/// grid and span several cells, which covers both rows of letter keys and
/// pads with side columns and tall keys.
public struct KeyboardLayout: Hashable, Sendable {
    public var columns: Double
    /// Also sets the keyboard's height: each row unit is one standard key row.
    public var rows: Double
    public var keys: [KeyPlacement]
    /// Room left free of keys for the list of `InputMethodState.alternatives`,
    /// in grid units like a key's frame. `nil` if the layout has no place for
    /// them, in which case they are not shown.
    public var alternativesFrame: CGRect?

    /// A layout with every key placed by hand.
    public init(columns: Double, rows: Double, keys: [KeyPlacement]) {
        self.columns = columns
        self.rows = rows
        self.keys = keys
    }

    /// Lays rows out top to bottom, one grid row each.
    ///
    /// A row whose fixed widths add up to less than `unitsPerRow` and that has
    /// no flexible key is centered, and its outer keys' touch frames stretch to
    /// the keyboard edges.
    public init(rows: [[KeySlot]], unitsPerRow: Double = 10) {
        var keys: [KeyPlacement] = []
        for (rowIndex, row) in rows.enumerated() {
            let fixedUnits = row.reduce(0.0) { total, slot in
                if case .units(let units) = slot.width { total + units } else { total }
            }
            let flexibleCount = row.count { $0.width == .flexible }
            let spareUnits = max(0, unitsPerRow - fixedUnits)
            let flexibleUnits = flexibleCount > 0 ? spareUnits / Double(flexibleCount) : 0

            var x = flexibleCount > 0 ? 0 : spareUnits / 2
            for (index, slot) in row.enumerated() {
                let units: Double = switch slot.width {
                case .units(let units): units
                case .flexible: flexibleUnits
                }
                let frame = CGRect(x: x, y: Double(rowIndex), width: units, height: 1)
                x += units

                var touchFrame = frame
                if index == 0 {
                    touchFrame.size.width = touchFrame.maxX
                    touchFrame.origin.x = 0
                }
                if index == row.count - 1 {
                    touchFrame.size.width = unitsPerRow - touchFrame.minX
                }
                keys.append(KeyPlacement(slot.key, frame: frame, touchFrame: touchFrame))
            }
        }
        self.init(columns: unitsPerRow, rows: Double(rows.count), keys: keys)
    }

    /// Whether the other layout has the same keys in the same places, whatever
    /// they look like. The views use this to restyle keys in place, such as
    /// when shift changes, instead of rebuilding them under the user's fingers.
    public func hasSameStructure(as other: KeyboardLayout) -> Bool {
        columns == other.columns && rows == other.rows && keys.count == other.keys.count
            && alternativesFrame == other.alternativesFrame
            && zip(keys, other.keys).allSatisfy {
                $0.key.action == $1.key.action && $0.frame == $1.frame && $0.touchFrame == $1.touchFrame
            }
    }
}

extension KeySlot {
    /// The usual bottom row: page switch, the keys for switching input mode
    /// and system keyboard when the traits ask for them, space and return.
    public static func bottomRow(pageSwitch: KeyboardPage, traits: HostTraits) -> [KeySlot] {
        var leading = [Key(.page(pageSwitch))]
        if let label = traits.inputModeSwitchLabel {
            leading.append(Key(action: .nextInputMode, label: .text(label)))
        }
        if traits.showsGlobeKey {
            leading.append(Key(.globe))
        }
        // Up to two keys share the room the page switch has on its own; a
        // third takes its room from the space bar.
        let width = leading.count <= 2 ? 2.5 / Double(leading.count) : 1
        return leading.map { KeySlot($0, width: .units(width)) } + [
            KeySlot(.space, width: .flexible),
            KeySlot(.return, width: .units(2.5)),
        ]
    }
}
