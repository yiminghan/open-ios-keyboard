import Foundation

public enum QuickActionDeepLink: Equatable, Sendable {
    /// Finish an action the user already confirmed on the keyboard.
    case run(id: String)
    case settings

    public static let runHost = "run-action"
    public static let settingsHost = "quick-actions"

    public var url: URL? {
        var components = URLComponents()
        components.scheme = DictationDeepLink.scheme
        switch self {
        case .run(let id):
            components.host = Self.runHost
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        case .settings:
            components.host = Self.settingsHost
        }
        return components.url
    }

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == DictationDeepLink.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        func value(_ name: String) -> String {
            components.queryItems?.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        switch components.host?.lowercased() {
        case Self.runHost:
            guard !value("id").isEmpty else { return nil }
            self = .run(id: value("id"))
        case Self.settingsHost:
            self = .settings
        default:
            return nil
        }
    }
}

/// Hands a confirmed action to the app. Taking it removes it, so a link can run it only once.
public enum QuickActionHandoff {
    static let lifetime: TimeInterval = 120

    private struct Pending: Codable {
        var draft: QuickActionDraft
        var createdAt: TimeInterval
    }

    @discardableResult
    public static func put(
        _ draft: QuickActionDraft,
        in defaults: UserDefaults?,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
        guard let defaults, let data = try? JSONEncoder().encode(Pending(draft: draft, createdAt: now)) else { return false }
        defaults.set(data, forKey: QuickActionStore.Key.pendingRun)
        return true
    }

    public static func take(
        id: String,
        from defaults: UserDefaults?,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> QuickActionDraft? {
        guard let data = defaults?.data(forKey: QuickActionStore.Key.pendingRun),
              let pending = try? JSONDecoder().decode(Pending.self, from: data),
              pending.draft.id == id else { return nil }
        defaults?.removeObject(forKey: QuickActionStore.Key.pendingRun)
        return now - pending.createdAt < lifetime ? pending.draft : nil
    }
}
