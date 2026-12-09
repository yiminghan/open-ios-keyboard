public struct SimplifiedChinese: Language {
    public let id = "zh-Hans"
    public let name = "简体中文"
    public let shortLabel = "中"

    public init() {}

    public var keyboardTypes: [KeyboardType] {
        [
            // Opens the dictionary each time it is switched to, which costs
            // nothing until it is used: the file is only mapped into memory.
            KeyboardType(id: "pinyin-9key", name: "拼音九宫格") {
                PinyinNineKeyInputMethod()
            },
            // Pinyin on QWERTY goes here: a method that feeds letters to a
            // `PinyinEngine` over an index built for a letter-for-letter
            // `PinyinKeyCoding`. Give one of the two a `shortLabel` then, so
            // the switch key can tell them apart.
        ]
    }
}
