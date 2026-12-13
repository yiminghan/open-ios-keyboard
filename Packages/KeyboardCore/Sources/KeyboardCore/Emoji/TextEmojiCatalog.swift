import Foundation

public enum TextEmojiCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case recents
    case classic
    case happy
    case love
    case surprised
    case sad
    case angry
    case shy
    case animals
    case cool

    public var id: String { rawValue }

    public static let catalogCategories: [TextEmojiCategory] = [
        .classic,
        .happy,
        .love,
        .surprised,
        .sad,
        .angry,
        .shy,
        .animals,
        .cool,
    ]

    /// Label shown in the horizontal category pill bar (emoticon preview for each mood, like iOS/Gboard).
    public func tabLabel(forLanguage languageID: String) -> String {
        switch self {
        case .recents:
            return languageID.hasPrefix("zh") ? "常用" : "RECENTLY USED"
        case .classic: return "( ͡° ͜ʖ ͡°)"
        case .happy: return "!(^O^)!"
        case .love: return "(♥ω♥*)"
        case .surprised: return "\\(◎o◎)/"
        case .sad: return "(｡ŏ﹏ŏ)"
        case .angry: return "(-_-ﾒ)"
        case .shy: return "(^_^;)"
        case .animals: return "ʕ•ᴥ•ʔ"
        case .cool: return "(⌐■_■)"
        }
    }

    public func accessibilityTitle(forLanguage languageID: String) -> String {
        if languageID.hasPrefix("zh") {
            switch self {
            case .recents: return "常用颜文字"
            case .classic: return "经典"
            case .happy: return "开心"
            case .love: return "爱意"
            case .surprised: return "惊讶"
            case .sad: return "难过"
            case .angry: return "生气与掀桌"
            case .shy: return "害羞"
            case .animals: return "动物"
            case .cool: return "酷"
            }
        }
        switch self {
        case .recents: return "Recently Used"
        case .classic: return "Classic"
        case .happy: return "Happy"
        case .love: return "Love"
        case .surprised: return "Surprised"
        case .sad: return "Sad"
        case .angry: return "Angry & Flip"
        case .shy: return "Shy"
        case .animals: return "Animals"
        case .cool: return "Cool"
        }
    }
}

public struct TextEmojiCatalog: Sendable {
    public struct Section: Equatable, Sendable {
        public let category: TextEmojiCategory
        public let items: [String]

        public init(category: TextEmojiCategory, items: [String]) {
            self.category = category
            self.items = items
        }
    }

    public static let defaultRecents: [String] = [
        "(◕‿◕✿)",
        "( ͡° ͜ʖ ͡°)",
        "ಠ_ಠ",
        "¯\\_(ツ)_/¯",
        "(╯°□°）╯︵ ┻━┻",
        "(ﾉಠ益ಠ)ﾉ彡┻━┻",
        "(づ｡◕‿‿◕｡)づ",
        "(≧▽≦)",
        "(T_T)",
        "(⌐■_■)",
        "ʕ•ᴥ•ʔ",
        "(^_^;)",
    ]

    public static let shared = TextEmojiCatalog()

    public let sections: [Section]

    public init() {
        self.sections = [
            Section(category: .classic, items: [
                "(◕‿◕✿)",
                "( ͡° ͜ʖ ͡°)",
                "ಠ_ಠ",
                "¯\\_(ツ)_/¯",
                "(¬‿¬)",
                "(☞ﾟヮﾟ)☞",
                "☜(ﾟヮﾟ☜)",
                "(ง •̀_•́)ง",
                "(づ｡◕‿‿◕｡)づ",
                "(•_•)",
                "( •_•)>⌐■-■",
                "(⌐■_■)",
                "¯\\_( ͡° ͜ʖ ͡°)_/¯",
                "(ಠ_ಠ)",
                "(￣ー￣)",
                "(´･_･`)",
            ]),
            Section(category: .happy, items: [
                "!(^O^)!",
                "(≧▽≦)",
                "(✿◠‿◠)",
                "ヽ(・∀・)ﾉ",
                "(*^▽^*)",
                "(ﾉ◕ヮ◕)ﾉ*:･ﾟ✧",
                "\\(^o^)/",
                "(●'◡'●)",
                "(◠‿◠)",
                "o(*￣▽￣*)ブ",
                "(☆▽☆)",
                "٩(◕‿◕｡)۶",
                "ヾ(≧▽≦*)o",
                "(*^▽^*)",
                "(^▽^)",
                "＼(＾▽＾)／",
            ]),
            Section(category: .love, items: [
                "(♥ω♥*)",
                "(´▽`ʃ♡ƪ)",
                "(♡°▽°♡)",
                "(づ￣ ³￣)づ",
                "(｡♥‿♥｡)",
                "(っ˘з(˘⌣˘ )",
                "(◍•ᴗ•◍)❤",
                "(˘▾˘)~♥",
                "( ˘ ³˘)♥",
                "(´ε｀ )♡",
                "♥╣[-_-]╠♥",
                "(♡˙︶˙♡)",
                "(灬º‿º灬)♡",
                "(*˘︶˘*).｡.:*♡",
                "(๑′ᴗ‵๑)Ｉ Lᵒᵛᵉᵧₒᵤ❤",
                "(´,,•ω•,,)♡",
            ]),
            Section(category: .surprised, items: [
                "\\(◎o◎)/",
                "(⊙_⊙;)",
                "(°o°)",
                "(ﾟДﾟ;)",
                "Σ(°△°|||)",
                "(O_O;)",
                "(⊙o⊙)",
                "w(ﾟДﾟ)w",
                "(ﾟдﾟ)!",
                "ヽ(°〇°)ﾉ",
                "(◎_◎;)",
                "(°ロ°) !",
                "Σ(゜゜)",
                "(⊙_☉)",
                "(((o(*ﾟ▽ﾟ*)o)))",
                "(@_@)",
            ]),
            Section(category: .sad, items: [
                "(｡ŏ﹏ŏ)",
                "(T_T)",
                "(ಥ﹏ಥ)",
                "(;´༎ຶД༎ຶ`)",
                "(╥_╥)",
                "(｡•́︿•̀｡)",
                "(╯︵╰,)",
                "(´;︵;`)",
                "(っ˘̩╭╮˘̩)っ",
                "(｡╯︵╰｡)",
                "o(╥﹏╥)o",
                "(个_个)",
                "( ；∀；)",
                "(´；ω；`)",
                "(-_-;)",
                "(ノ_<。)",
            ]),
            Section(category: .angry, items: [
                "(╯°□°）╯︵ ┻━┻",
                "(ﾉಠ益ಠ)ﾉ彡┻━┻",
                "┻━┻ ︵ヽ(`Д´)ﾉ︵ ┻━┻",
                "┬─┬ノ( º _ ºノ)",
                "(-_-ﾒ)",
                "(╬ಠ益ಠ)",
                "(ง'̀-'́)ง",
                "(`へ´*)ノ",
                "(눈_눈)",
                "(￣^￣)ゞ",
                "(ノ｀Д´)ノ",
                "(╯°Д°)╯︵ /(.□ . \\)",
                "(#`Д´)ﾉ",
                "(＃°Д°)",
                "凸(｀0´)凸",
                "(｀へ´)",
            ]),
            Section(category: .shy, items: [
                "(^_^;)",
                "(⁄ ⁄•⁄ω⁄•⁄ ⁄)",
                "(*/ω＼*)",
                "(〃∀〃)",
                "(ง ื▿ ื)ว",
                "(´///ω///`)",
                "( ˶ˆ꒳ˆ˵ )",
                "(๑•́ ₃ •̀๑)",
                "(๑˃̵ᴗ˂̵)و",
                "(*ﾉ∀`*)",
                "(*/_＼)",
                "(｡ﾉω＼｡)",
                "(〃ﾟ3ﾟ〃)",
                "(*^_^*)",
                "(>_<)",
                "(⌒_⌒;)",
            ]),
            Section(category: .animals, items: [
                "ʕ•ᴥ•ʔ",
                "(=^・ω・^=)",
                "(=｀ω´=)",
                "U・ᴥ・U",
                "▼・ᴥ・▼",
                "₍˄·͈༝·͈˄₎",
                "(^・x・^)",
                "Ꮚ˘ ꈊ ˘ Ꮚ",
                "(・⊝・)",
                "ʕ •ᴥ•ʔ",
                "(=^･ｪ･^=)",
                "ฅ^•ﻌ•^ฅ",
                "(ᵔᴥᵔ)",
                "(●´ω｀●)",
                "ଘ(੭ˊᵕˋ)੭* ੈ✩‧₊˚",
                "くコ:彡",
            ]),
            Section(category: .cool, items: [
                "(⌐■_■)",
                "(▀̿Ĺ̯▀̿ ̿)",
                "( •_•)>⌐■-■",
                "(☞ ͡° ͜ʖ ͡°)☞",
                "(￣ー￣)ｂ",
                "(｀・ω・´)",
                "✧(≖ ◡ ≖✿)",
                "(•̀ᴗ•́)و ̑̑",
                "d(^o^)b",
                "(~‾▿‾)~",
                "┌( ಠ_ಠ)┘",
                "♪┏(・o･)┛♪",
                "(☞ﾟ∀ﾟ)☞",
                "(￣▽￣)ノ",
                "(b ᵔ▽ᵔ)b",
                "(*•̀ᴗ•́*)و ̑̑",
            ]),
        ]
    }
}

public struct TextEmojiRecentsStore {
    public static let storageKey = "textEmoji.recents"
    public static let defaultMaxCount = 24

    private let defaults: UserDefaults
    private let maxCount: Int

    public init(defaults: UserDefaults = .standard, maxCount: Int = defaultMaxCount) {
        self.defaults = defaults
        self.maxCount = max(1, maxCount)
    }

    public func load() -> [String] {
        defaults.stringArray(forKey: Self.storageKey) ?? []
    }

    @discardableResult
    public func record(_ item: String) -> [String] {
        var recents = load()
        recents.removeAll { $0 == item }
        recents.insert(item, at: 0)
        if recents.count > maxCount {
            recents.removeLast(recents.count - maxCount)
        }
        defaults.set(recents, forKey: Self.storageKey)
        return recents
    }
}
