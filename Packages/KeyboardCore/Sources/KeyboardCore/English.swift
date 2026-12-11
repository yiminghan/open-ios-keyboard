public struct English: Language {
    public let id = "en"
    public let name = "English"
    public let shortLabel = "EN"

    public init() {}

    public var keyboardTypes: [KeyboardType] {
        [
            KeyboardType(id: "qwerty", name: "QWERTY") {
                LatinInputMethod(layout: .englishQWERTY)
            },
        ]
    }
}

extension LatinLayout {
    private static let modifierKeyWidth = KeySlot.Width.units(1.3)
    private static let modifierGutter = 0.2

    public static let englishQWERTY = LatinLayout(pages: [
        .letters: [
            characters("qwertyuiop"),
            characters("asdfghjkl"),
            [KeySlot(.shift, width: modifierKeyWidth, trailingGap: modifierGutter)]
                + characters("zxcvbnm")
                + [KeySlot(.backspace, width: modifierKeyWidth, leadingGap: modifierGutter)],
        ],
        .numbers: [
            characters("1234567890"),
            characters("-/:;()$&@\""),
            [KeySlot(.page(.symbols), width: modifierKeyWidth, trailingGap: modifierGutter)]
                + characters(".,?!'", width: .flexible)
                + [KeySlot(.backspace, width: modifierKeyWidth, leadingGap: modifierGutter)],
        ],
        .symbols: [
            characters("[]{}#%^*+="),
            characters("_\\|~<>€£¥•"),
            [KeySlot(.page(.numbers), width: modifierKeyWidth, trailingGap: modifierGutter)]
                + characters(".,?!'", width: .flexible)
                + [KeySlot(.backspace, width: modifierKeyWidth, leadingGap: modifierGutter)],
        ],
    ])
}
