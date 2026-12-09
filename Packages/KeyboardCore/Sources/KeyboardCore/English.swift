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
    private static let modifierKeyWidth = KeySlot.Width.units(1.5)

    public static let englishQWERTY = LatinLayout(pages: [
        .letters: [
            characters("qwertyuiop"),
            characters("asdfghjkl"),
            [KeySlot(.shift, width: modifierKeyWidth)]
                + characters("zxcvbnm")
                + [KeySlot(.backspace, width: modifierKeyWidth)],
        ],
        .numbers: [
            characters("1234567890"),
            characters("-/:;()$&@\""),
            [KeySlot(.page(.symbols), width: modifierKeyWidth)]
                + characters(".,?!'", width: .flexible)
                + [KeySlot(.backspace, width: modifierKeyWidth)],
        ],
        .symbols: [
            characters("[]{}#%^*+="),
            characters("_\\|~<>€£¥•"),
            [KeySlot(.page(.numbers), width: modifierKeyWidth)]
                + characters(".,?!'", width: .flexible)
                + [KeySlot(.backspace, width: modifierKeyWidth)],
        ],
    ])
}
