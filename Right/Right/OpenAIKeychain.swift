import Foundation
import Security

/// Stores the OpenAI API key in the login keychain.
///
/// A sandboxed app gets its own keychain partition automatically; no
/// `keychain-access-groups` entitlement is required, and no extra entitlement
/// beyond `com.apple.security.app-sandbox` is needed to read its own items.
nonisolated enum OpenAIKeychain {
    static let service = "com.kumarsomesh.Right.openai"
    static let account = "api-key"
    /// Bearer token for the owner's personal-notes MCP server. Same service, separate item.
    static let memoryAccount = "memory-mcp-token"

    enum Failure: Error, CustomStringConvertible {
        case status(OSStatus)
        case malformed

        var description: String {
            switch self {
            case .status(let s):
                let msg = (SecCopyErrorMessageString(s, nil) as String?) ?? "unknown"
                return "Keychain error \(s): \(msg)"
            case .malformed:
                return "Keychain item was not valid UTF-8"
            }
        }
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Writes the key, replacing any existing one. Idempotent.
    static func save(_ key: String, account: String = account) throws {
        let data = Data(key.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(baseQuery(account) as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw Failure.status(updateStatus) }

        var add = baseQuery(account)
        add[kSecValueData as String] = data
        // The overlay must reconnect after a reboot without the user unlocking
        // anything; `AfterFirstUnlock` is the weakest class that allows that.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw Failure.status(addStatus) }
    }

    /// Returns the stored key, or `nil` when none has been saved yet.
    static func read(account: String = account) throws -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.status(status) }
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8) else {
            throw Failure.malformed
        }
        return key
    }

    /// Removes the key. Succeeds when there was nothing to remove.
    static func delete(account: String = account) throws {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.status(status)
        }
    }
}
