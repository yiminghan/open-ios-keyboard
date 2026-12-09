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
    /// US English QWERTY.
    public static let englishQWERTY = LatinLayout(pages: [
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
}
