import CoreGraphics

public struct KeyPlacement: Hashable, Sendable {
    public var key: Key
    /// Grid cell before visual key spacing is applied.
    public var frame: CGRect
    public var touchFrame: CGRect

    public init(_ key: Key, frame: CGRect, touchFrame: CGRect? = nil) {
        self.key = key
        self.frame = frame
        self.touchFrame = touchFrame ?? frame
    }

    public init(_ key: Key, column: Double, row: Double, width: Double = 1, height: Double = 1) {
        self.init(key, frame: CGRect(x: column, y: row, width: width, height: height))
    }
}

public struct SymbolGrid: Hashable, Sendable {
    /// Grid area occupied by the scrollable symbol pad.
    public var frame: CGRect
    public var columns: Int
    public var symbols: [String]

    public init(frame: CGRect, columns: Int, symbols: [String]) {
        self.frame = frame
        self.columns = columns
        self.symbols = symbols
    }
}

public struct KeyboardLayout: Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        /// Rounded keycaps with spacing and shadows (e.g. QWERTY).
        case standard
        /// Seamless flat grid with subtle hairline dividers (e.g. 9-key pad).
        case grid
    }

    public var columns: Double
    /// Sets the keyboard height in standard key rows.
    public var rows: Double
    public var keys: [KeyPlacement]
    public var style: Style
    /// Reserved grid space for alternatives. A missing frame hides them.
    public var alternativesFrame: CGRect?
    /// Reserved grid space for a scrollable symbol pad.
    public var symbolGrid: SymbolGrid?

    public init(columns: Double, rows: Double, keys: [KeyPlacement], style: Style = .standard) {
        self.columns = columns
        self.rows = rows
        self.keys = keys
        self.style = style
    }

    /// Underfilled fixed-width rows are centered, with edge keys receiving margin touches.
    public init(rows: [[KeySlot]], unitsPerRow: Double = 10) {
        var keys: [KeyPlacement] = []
        for (rowIndex, row) in rows.enumerated() {
            let fixedUnits = row.reduce(0.0) { total, slot in
                let keyWidth: Double = if case .units(let units) = slot.width { units } else { 0 }
                return total + keyWidth + slot.leadingGap + slot.trailingGap
            }
            let flexibleKeyCount = row.count { $0.width == .flexible }
            let unusedRowUnits = max(0, unitsPerRow - fixedUnits)
            let unitsPerFlexibleKey = flexibleKeyCount > 0 ? unusedRowUnits / Double(flexibleKeyCount) : 0

            var column = flexibleKeyCount > 0 ? 0 : unusedRowUnits / 2
            var frames: [CGRect] = []
            frames.reserveCapacity(row.count)
            for slot in row {
                let units: Double = switch slot.width {
                case .units(let units): units
                case .flexible: unitsPerFlexibleKey
                }
                column += slot.leadingGap
                frames.append(CGRect(x: column, y: Double(rowIndex), width: units, height: 1))
                column += units + slot.trailingGap
            }
            for (index, slot) in row.enumerated() {
                let frame = frames[index]
                let touchMinX = index == 0 ? 0 : (frames[index - 1].maxX + frame.minX) / 2
                let touchMaxX = index == row.count - 1 ? unitsPerRow : (frame.maxX + frames[index + 1].minX) / 2
                let touchFrame = CGRect(x: touchMinX, y: Double(rowIndex), width: max(0, touchMaxX - touchMinX), height: 1)
                keys.append(KeyPlacement(slot.key, frame: frame, touchFrame: touchFrame))
            }
        }
        self.init(columns: unitsPerRow, rows: Double(rows.count), keys: keys)
    }

    /// Lets views restyle keys in place while touches are active.
    public func hasSameStructure(as other: KeyboardLayout) -> Bool {
        columns == other.columns && rows == other.rows && style == other.style
            && keys.count == other.keys.count
            && alternativesFrame == other.alternativesFrame
            && symbolGrid == other.symbolGrid
            && zip(keys, other.keys).allSatisfy {
                $0.key.action == $1.key.action && $0.frame == $1.frame && $0.touchFrame == $1.touchFrame
            }
    }
}

extension KeySlot {
    public static func bottomRow(pageSwitch: KeyboardPage, traits: HostTraits) -> [KeySlot] {
        if traits.showsGlobeKey {
            var globe = Key(.globe)
            globe.accessibilityLabel = traits.inputModeSwitchLabel != nil ? "Next language" : nil
            return [
                KeySlot(.page(pageSwitch), width: .units(1.25)),
                KeySlot(globe, width: .units(1.15)),
                KeySlot(.emoji, width: .units(1.15)),
                KeySlot(.space, width: .flexible),
                KeySlot(.return, width: .units(2.25)),
            ]
        }
        return [
            KeySlot(.page(pageSwitch), width: .units(1.25)),
            KeySlot(.emoji, width: .units(1.25)),
            KeySlot(.space, width: .flexible),
            KeySlot(.return, width: .units(2.5)),
        ]
    }
}
