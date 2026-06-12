import Foundation
import Security

/// Minimal Keychain wrapper for storing secrets keyed by string.
enum Keychain {
    private static let service = "com.yousefh.notionagent"

    static func set(_ value: String?, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)

        guard let value, let data = value.data(using: .utf8) else { return }
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    enum Key {
        static let anthropicAPIKey = "anthropic_api_key"
        static let notionClientId = "notion_client_id"
        static let notionClientSecret = "notion_client_secret"
        static let notionAccessToken = "notion_access_token"
        static let notionWorkspaceName = "notion_workspace_name"
        static let notionBotId = "notion_bot_id"
        static let vendoAPIKey = "vendo_api_key"
        static let vendoNotionToken = "vendo_notion_token"
        static let vendoAnthropicKey = "vendo_anthropic_key"
        static let vendoWorkspaceName = "vendo_workspace_name"
    }
}
