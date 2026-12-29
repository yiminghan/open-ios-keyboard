import Foundation
import Security

/// Secrets the keyboard needs, kept in the Keychain and shared through the App Group.
public enum QuickActionKeychain {
    private static let service = "org.openkeyboard.OpenKeyboard.quickActions"
    private static let openAIAccount = "openai.apiKey"

    private static var accessGroup: String {
        KeyboardSettings.appGroupIdentifier(forBundleIdentifier: Bundle.main.bundleIdentifier)
    }

    public static func webhookURL(forProject id: String) -> URL? {
        load(webhookAccount(id)).flatMap(T3Webhook.validatedURL)
    }

    @discardableResult
    public static func saveWebhookURL(_ url: URL, forProject id: String) -> Bool {
        save(url.absoluteString, account: webhookAccount(id))
    }

    public static func removeWebhookURL(forProject id: String) {
        delete(webhookAccount(id))
    }

    /// A copy of the dictation key, so the keyboard can ask the same service what a command means.
    public static var openAIKey: String {
        get { load(openAIAccount) ?? "" }
        set {
            guard newValue != openAIKey else { return }
            if newValue.isEmpty { delete(openAIAccount) } else { save(newValue, account: openAIAccount) }
        }
    }

    private static func webhookAccount(_ projectID: String) -> String { "t3.webhook.\(projectID)" }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
        ]
    }

    private static func load(_ account: String) -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func save(_ value: String, account: String) -> Bool {
        delete(account)
        var attributes = query(account)
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
