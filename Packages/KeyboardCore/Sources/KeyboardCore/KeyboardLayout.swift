/// The keys on each page, row by row. The bottom row (page switch, globe,
/// space, return) is the same shape on every page, so it is built here rather
/// than repeated in each layout.
public struct KeyboardLayout: Sendable {
    public static let unitsPerRow: Double = 10

    private var pages: [KeyboardPage: [[KeySlot]]]

    public init(pages: [KeyboardPage: [[KeySlot]]]) {
        self.pages = pages
    }

    public func rows(for page: KeyboardPage, showsGlobe: Bool) -> [[KeySlot]] {
        (pages[page] ?? []) + [bottomRow(for: page, showsGlobe: showsGlobe)]
    }

    private func bottomRow(for page: KeyboardPage, showsGlobe: Bool) -> [KeySlot] {
        let pageSwitch = Key.page(page == .letters ? .numbers : .letters)
        var row: [KeySlot] = []
        if showsGlobe {
            row.append(KeySlot(pageSwitch, width: .units(1.25)))
            row.append(KeySlot(.globe, width: .units(1.25)))
        } else {
            row.append(KeySlot(pageSwitch, width: .units(2.5)))
        }
        row.append(KeySlot(.space, width: .flexible))
        row.append(KeySlot(.return, width: .units(2.5)))
        return row
    }
}

extension KeyboardLayout {
    /// US English QWERTY.
    public static let english = KeyboardLayout(pages: [
        .letters: [
            characters("qwertyuiop"),
            characters("asdfghjkl"),
            [KeySlot(.shift, width: .units(1.5))]
                + characters("zxcvbnm")
                + [KeySlot(.backspace, width: .units(1.5))],
        ],
        .numbers: [
            characters("1234567890"),
            characters("-/:;()$&@\""),
            [KeySlot(.page(.symbols), width: .units(1.5))]
                + characters(".,?!'", width: .flexible)
                + [KeySlot(.backspace, width: .units(1.5))],
        ],
        .symbols: [
            characters("[]{}#%^*+="),
            characters("_\\|~<>€£¥•"),
            [KeySlot(.page(.numbers), width: .units(1.5))]
                + characters(".,?!'", width: .flexible)
                + [KeySlot(.backspace, width: .units(1.5))],
        ],
    ])

    private static func characters(_ string: String, width: KeySlot.Width = .units(1)) -> [KeySlot] {
        string.map { KeySlot(.character(String($0)), width: width) }
    }
}
