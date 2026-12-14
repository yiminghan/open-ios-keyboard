import Foundation

public enum StickerCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case custom
    case emojiStickers

    public var id: String { rawValue }

    public func title(forLanguage languageID: String) -> String {
        if languageID.hasPrefix("zh") {
            switch self {
            case .custom: return "我的贴纸"
            case .emojiStickers: return "表情贴纸"
            }
        }
        switch self {
        case .custom: return "My Stickers"
        case .emojiStickers: return "Emoji Stickers"
        }
    }
}

public struct CustomStickerRecord: Equatable, Hashable, Codable, Sendable, Identifiable {
    public let id: String
    public let fileName: String
    public let createdAt: TimeInterval

    public init(id: String, fileName: String, createdAt: TimeInterval = Date().timeIntervalSince1970) {
        self.id = id
        self.fileName = fileName
        self.createdAt = createdAt
    }
}

public enum StickerItem: Equatable, Hashable, Sendable, Identifiable {
    case custom(CustomStickerRecord)
    case emojiDieCut(id: String, emoji: String, accessibilityName: String)

    public var id: String {
        switch self {
        case .custom(let record): return "custom.\(record.id)"
        case .emojiDieCut(let id, _, _): return id
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .custom: return "Custom sticker"
        case .emojiDieCut(_, _, let name): return "\(name) sticker"
        }
    }
}

public enum BuiltInStickers {
    /// Large iOS-style die-cut glossy Apple Color Emoji stickers.
    public static let emojiStickers: [StickerItem] = [
        .emojiDieCut(id: "emoji.joy", emoji: "😂", accessibilityName: "Laughing"),
        .emojiDieCut(id: "emoji.heart", emoji: "❤️", accessibilityName: "Red Heart"),
        .emojiDieCut(id: "emoji.fire", emoji: "🔥", accessibilityName: "Fire"),
        .emojiDieCut(id: "emoji.thumbsup", emoji: "👍", accessibilityName: "Thumbs Up"),
        .emojiDieCut(id: "emoji.distorted", emoji: "🫪", accessibilityName: "Distorted Face"),
        .emojiDieCut(id: "emoji.fightcloud", emoji: "🫯", accessibilityName: "Fight Cloud"),
        .emojiDieCut(id: "emoji.holdingtears", emoji: "🥹", accessibilityName: "Holding Back Tears"),
        .emojiDieCut(id: "emoji.mindblown", emoji: "🤯", accessibilityName: "Mind Blown"),
        .emojiDieCut(id: "emoji.party", emoji: "🥳", accessibilityName: "Partying"),
        .emojiDieCut(id: "emoji.skull", emoji: "💀", accessibilityName: "Skull"),
        .emojiDieCut(id: "emoji.heartHands", emoji: "🫶", accessibilityName: "Heart Hands"),
        .emojiDieCut(id: "emoji.melting", emoji: "🫠", accessibilityName: "Melting"),
        .emojiDieCut(id: "emoji.salute", emoji: "🫡", accessibilityName: "Saluting"),
        .emojiDieCut(id: "emoji.eyes", emoji: "👀", accessibilityName: "Eyes"),
        .emojiDieCut(id: "emoji.pray", emoji: "🙏", accessibilityName: "Thank You"),
        .emojiDieCut(id: "emoji.hundred", emoji: "💯", accessibilityName: "100"),
    ]
}

/// Shared App Group file store for user-created iOS photo stickers.
public struct StickerStore: Sendable {
    public static let stickersFolderName = "Stickers"
    private static let indexFileName = "index.json"

    private let directoryURL: URL?

    public init(directoryURL: URL?) {
        self.directoryURL = directoryURL
    }

    public static func shared(
        appGroupIdentifier: String = KeyboardSettings.appGroupIdentifier(forBundleIdentifier: Bundle.main.bundleIdentifier)
    ) -> StickerStore {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        return StickerStore(directoryURL: base?.appendingPathComponent(stickersFolderName, isDirectory: true))
    }

    public var isAvailable: Bool {
        directoryURL != nil
    }

    public func list() -> [CustomStickerRecord] {
        guard let directoryURL else { return [] }
        let indexURL = directoryURL.appendingPathComponent(Self.indexFileName)
        guard let data = try? Data(contentsOf: indexURL),
              let records = try? JSONDecoder().decode([CustomStickerRecord].self, from: data)
        else {
            return []
        }
        return records.filter {
            FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent($0.fileName).path)
        }
    }

    public func pngData(for record: CustomStickerRecord) -> Data? {
        guard let directoryURL else { return nil }
        return try? Data(contentsOf: directoryURL.appendingPathComponent(record.fileName))
    }

    @discardableResult
    public func save(pngData: Data, id: String = UUID().uuidString) throws -> CustomStickerRecord {
        guard let directoryURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fileName = "\(id).png"
        let fileURL = directoryURL.appendingPathComponent(fileName)
        try pngData.write(to: fileURL, options: .atomic)

        var records = list()
        records.removeAll { $0.id == id }
        let record = CustomStickerRecord(id: id, fileName: fileName)
        records.insert(record, at: 0)
        try writeIndex(records, to: directoryURL)
        return record
    }

    public func delete(id: String) {
        guard let directoryURL else { return }
        var records = list()
        if let existing = records.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: directoryURL.appendingPathComponent(existing.fileName))
        }
        records.removeAll { $0.id == id }
        try? writeIndex(records, to: directoryURL)
    }

    private func writeIndex(_ records: [CustomStickerRecord], to directoryURL: URL) throws {
        let data = try JSONEncoder().encode(records)
        try data.write(to: directoryURL.appendingPathComponent(Self.indexFileName), options: .atomic)
    }
}
