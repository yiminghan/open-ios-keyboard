import Foundation

/// Checks and describes a T3 webhook address. The address lets anyone who has it start a thread, so it is a secret.
public enum T3Webhook {
    public static func validatedURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 2048, let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let host = components.host, !host.isEmpty else { return nil }
        let parts = components.path.split(separator: "/")
        guard let hooks = parts.firstIndex(of: "hooks"), parts.count - hooks == 4 else { return nil }
        return components.url
    }

    public static func request(for delivery: T3Delivery, url: URL) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        request.httpBody = try encoder.encode([
            "id": delivery.id,
            "idea": delivery.idea,
            "project": delivery.projectName,
            "sentAt": Date(timeIntervalSince1970: delivery.createdAt).formatted(.iso8601),
            "source": "OpenKeyboard",
        ])
        return request
    }

    public enum Outcome: Equatable, Sendable {
        case accepted
        /// Worth sending again later.
        case retry
        case rejected(String)
    }

    public static func outcome(forStatus status: Int) -> Outcome {
        switch status {
        case 200...299: .accepted
        case 408, 425, 429, 500...599: .retry
        case 401, 404: .rejected("T3 no longer knows this link. Link the project again.")
        case 403: .rejected("T3 blocked this link. Check it in T3 Code.")
        case 409: .rejected("This link is turned off in T3 Code.")
        case 413: .rejected("That idea is too long to send.")
        default: .rejected("T3 couldn’t take that (\(status)).")
        }
    }
}

public struct T3Delivery: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var projectID: String
    public var projectName: String
    public var idea: String
    public var createdAt: TimeInterval

    public init(
        id: String,
        projectID: String,
        projectName: String,
        idea: String,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.projectID = projectID
        self.projectName = projectName
        self.idea = idea
        self.createdAt = createdAt
    }
}

/// Ideas that have not reached T3 yet. Holds no addresses.
public enum T3Outbox {
    /// T3 recognizes a repeated ID for seven days. Stop well before that so a retry can never start a second thread.
    static let lifetime: TimeInterval = 5 * 24 * 60 * 60
    static let capacity = 20

    public static func load(from defaults: UserDefaults?, now: TimeInterval = Date().timeIntervalSince1970) -> [T3Delivery] {
        guard let data = defaults?.data(forKey: QuickActionStore.Key.outbox),
              let deliveries = try? JSONDecoder().decode([T3Delivery].self, from: data) else { return [] }
        return deliveries.filter { now - $0.createdAt < lifetime }
    }

    @discardableResult
    public static func add(_ delivery: T3Delivery, to defaults: UserDefaults?) -> Bool {
        var deliveries = load(from: defaults)
        guard !deliveries.contains(where: { $0.id == delivery.id }) else { return true }
        guard deliveries.count < capacity else { return false }
        deliveries.append(delivery)
        return store(deliveries, in: defaults)
    }

    public static func remove(id: String, from defaults: UserDefaults?) {
        store(load(from: defaults).filter { $0.id != id }, in: defaults)
    }

    @discardableResult
    private static func store(_ deliveries: [T3Delivery], in defaults: UserDefaults?) -> Bool {
        guard let defaults, let data = try? JSONEncoder().encode(deliveries) else { return false }
        defaults.set(data, forKey: QuickActionStore.Key.outbox)
        return true
    }
}

public enum QuickActionDeepLink: Equatable, Sendable {
    /// Finish an action the user already confirmed on the keyboard.
    case run(id: String)
    /// Offer to add a project. Must be confirmed in the app, since any app or web page can open this link.
    case linkT3(name: String, webhook: String)
    case settings

    public static let runHost = "run-action"
    public static let linkHost = "link-t3"
    public static let settingsHost = "quick-actions"

    public var url: URL? {
        var components = URLComponents()
        components.scheme = DictationDeepLink.scheme
        switch self {
        case .run(let id):
            components.host = Self.runHost
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        case .linkT3(let name, let webhook):
            components.host = Self.linkHost
            components.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "url", value: webhook)]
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
        case Self.linkHost:
            let name = value("name").filter { !$0.isNewline }
            guard !name.isEmpty, name.count <= 60, T3Webhook.validatedURL(value("url")) != nil else { return nil }
            self = .linkT3(name: name, webhook: value("url"))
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
