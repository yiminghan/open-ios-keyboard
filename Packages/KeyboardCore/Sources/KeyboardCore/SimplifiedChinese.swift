public struct SimplifiedChinese: Language {
    public let id = "zh-Hans"
    public let name = "简体中文"
    public let shortLabel = "中"
    private let preferences: PinyinNineKeyPreferenceStore?

    public init(preferences: PinyinNineKeyPreferenceStore? = nil) {
        self.preferences = preferences
    }

    public var keyboardTypes: [KeyboardType] {
        let preferences = self.preferences
        return [
            // Reopening the dictionary on each switch is free: it is only memory-mapped.
            KeyboardType(id: "pinyin-9key", name: "拼音九宫格") {
                PinyinNineKeyInputMethod(preferences: preferences ?? PinyinNineKeyPreferenceStore())
            },
            // QWERTY pinyin: a `PinyinEngine` over a letter-for-letter `PinyinKeyCoding`;
            // give one of the two a `shortLabel` so the switch key can tell them apart.
        ]
    }
}
