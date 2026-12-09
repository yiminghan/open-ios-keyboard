public struct SimplifiedChinese: Language {
    public let id = "zh-Hans"
    public let name = "简体中文"
    public let shortLabel = "中"

    public init() {}

    public var keyboardTypes: [KeyboardType] {
        [
            // Reopening the dictionary on each switch is free: it is only memory-mapped.
            KeyboardType(id: "pinyin-9key", name: "拼音九宫格") {
                PinyinNineKeyInputMethod()
            },
            // QWERTY pinyin: a `PinyinEngine` over a letter-for-letter `PinyinKeyCoding`;
            // give one of the two a `shortLabel` so the switch key can tell them apart.
        ]
    }
}
