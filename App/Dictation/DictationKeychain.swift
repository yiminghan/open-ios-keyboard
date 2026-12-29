import Foundation
import Security

enum DictationKeychain {
    enum Account: String {
        case openAIAPIKey = "dictation.openai.apiKey"
        // TODO: Re-add dashScopeAPIKey and cloudCleanupAPIKey if adding other cloud providers later.

        fileprivate var infoPlistKey: String {
            switch self {
            case .openAIAPIKey: "OpenKeyboardLocalOpenAIKey"
            }
        }

        fileprivate var rememberedAccount: String { "\(rawValue).bundled" }
    }

    private static let service = "org.openkeyboard.OpenKeyboard.dictation"

    /// Returns the Keychain value if set, otherwise falls back to the local gitignored `.env` key injected at build time.
    static func load(_ account: Account) -> String {
        let keychainValue = loadKeychainOnly(account)
        if !keychainValue.isEmpty {
            return keychainValue
        }
        return localEnvFallback(for: account)
    }

    static func loadKeychainOnly(_ account: Account) -> String {
        read(account.rawValue)
    }

    /// Keeps the key a local build came with, so a later build made without the `.env` file still has it.
    static func rememberBundledKeys() {
        let account = Account.openAIAPIKey
        let bundled = bundledKey(for: account)
        guard !bundled.isEmpty, bundled != read(account.rememberedAccount) else { return }
        write(bundled, to: account.rememberedAccount)
    }

    private static func read(_ account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return ""
        }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func hasLocalEnvFallback(_ account: Account) -> Bool {
        !localEnvFallback(for: account).isEmpty
    }

    private static func localEnvFallback(for account: Account) -> String {
        let bundled = bundledKey(for: account)
        return bundled.isEmpty ? read(account.rememberedAccount) : bundled
    }

    private static func bundledKey(for account: Account) -> String {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: account.infoPlistKey) as? String else {
            return ""
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || (trimmed.hasPrefix("$(") && trimmed.hasSuffix(")")) {
            return ""
        }
        return trimmed
    }

    static func save(_ value: String, for account: Account) {
        write(value, to: account.rawValue)
    }

    private static func write(_ value: String, to account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }

        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }
}
