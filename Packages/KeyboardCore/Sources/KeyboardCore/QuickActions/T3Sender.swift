import Foundation

/// `UserDefaults` is thread-safe but not marked Sendable.
public struct SharedDefaults: @unchecked Sendable {
    public let value: UserDefaults?

    public init(_ value: UserDefaults?) {
        self.value = value
    }
}

/// Delivers ideas to T3 and keeps the ones that could not be sent.
public actor T3Sender {
    public static let shared = T3Sender()

    public enum Result: Equatable, Sendable {
        case sent
        case queued
        case rejected(String)
    }

    typealias Transport = @Sendable (URLRequest) async throws -> Int

    private let transport: Transport
    private let webhookURL: @Sendable (String) -> URL?
    private var inFlight: Set<String> = []

    init(
        transport: @escaping Transport = T3Sender.post,
        webhookURL: @escaping @Sendable (String) -> URL? = QuickActionKeychain.webhookURL(forProject:)
    ) {
        self.transport = transport
        self.webhookURL = webhookURL
    }

    public func send(_ delivery: T3Delivery, defaults: SharedDefaults) async -> Result {
        // Saved first, so it survives the keyboard being dismissed halfway.
        guard T3Outbox.add(delivery, to: defaults.value) else {
            return .rejected("Too many ideas are waiting to be sent.")
        }
        return await attempt(delivery, defaults: defaults)
    }

    /// Sends whatever is waiting. Stops at the first sign that T3 is still out of reach.
    @discardableResult
    public func flush(defaults: SharedDefaults) async -> Int {
        var sent = 0
        for delivery in T3Outbox.load(from: defaults.value) where !inFlight.contains(delivery.id) {
            switch await attempt(delivery, defaults: defaults, keepsRejected: true) {
            case .sent: sent += 1
            case .queued: return sent
            case .rejected: continue
            }
        }
        return sent
    }

    /// - Parameter keepsRejected: A refused idea normally goes back to the card it came from. One sent later has no
    ///   card, so it stays saved and goes out once the project is linked again.
    private func attempt(
        _ delivery: T3Delivery,
        defaults: SharedDefaults,
        keepsRejected: Bool = false
    ) async -> Result {
        guard let url = webhookURL(delivery.projectID),
              let request = try? T3Webhook.request(for: delivery, url: url) else {
            if !keepsRejected { T3Outbox.remove(id: delivery.id, from: defaults.value) }
            return .rejected("Link \(delivery.projectName) again in OpenKeyboard.")
        }
        guard inFlight.insert(delivery.id).inserted else { return .queued }
        defer { inFlight.remove(delivery.id) }
        // Errors are not logged: they can contain the webhook address.
        guard let status = try? await transport(request) else { return .queued }
        switch T3Webhook.outcome(forStatus: status) {
        case .accepted:
            T3Outbox.remove(id: delivery.id, from: defaults.value)
            return .sent
        case .retry:
            return .queued
        case .rejected(let message):
            if !keepsRejected { T3Outbox.remove(id: delivery.id, from: defaults.value) }
            return .rejected(message)
        }
    }

    private static let session = URLSession(configuration: .ephemeral)

    private static func post(_ request: URLRequest) async throws -> Int {
        let (_, response) = try await session.data(for: request, delegate: RedirectBlocker())
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            nil
        }
    }
}
