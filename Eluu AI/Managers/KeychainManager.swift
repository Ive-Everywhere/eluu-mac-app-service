import Foundation
import Security

enum KeychainError: LocalizedError {
    case itemNotFound
    case accessDenied
    case unexpectedData
    case osError(OSStatus)

    var errorDescription: String? {
        switch self {
        case .itemNotFound: return "Keychain item not found"
        case .accessDenied: return "Keychain access denied by user"
        case .unexpectedData: return "Unexpected keychain data format"
        case .osError(let status): return "Keychain error: \(status)"
        }
    }
}

final class KeychainManager {
    static let shared = KeychainManager()
    private init() {}

    /// Read Claude Code OAuth credentials from macOS Keychain.
    /// Service name: "Claude Code-credentials"
    func readClaudeCodeCredentials() throws -> ClaudeOAuthData {
        let data = try readKeychainData(service: "Claude Code-credentials")
        let decoded = try JSONDecoder().decode(ClaudeCodeKeychainData.self, from: data)
        guard let oauth = decoded.claudeAiOauth else {
            throw KeychainError.unexpectedData
        }
        return oauth
    }

    /// Read raw data from Keychain by service name.
    func readKeychainData(service: String) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status != errSecItemNotFound else {
            throw KeychainError.itemNotFound
        }
        if status == errSecAuthFailed || status == errSecUserCanceled || status == errSecInteractionNotAllowed {
            throw KeychainError.accessDenied
        }
        guard status == errSecSuccess else {
            throw KeychainError.osError(status)
        }
        guard let data = result as? Data else {
            throw KeychainError.unexpectedData
        }
        return data
    }

    /// Write data to Keychain. Creates or updates.
    func writeKeychainData(service: String, data: Data) throws {
        // Try to update first
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if status == errSecItemNotFound {
            // Item doesn't exist, create it
            var newItem = query
            newItem[kSecValueData as String] = data
            status = SecItemAdd(newItem as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            throw KeychainError.osError(status)
        }
    }

    /// Delete a Keychain entry by service name.
    func deleteKeychainData(service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }
}
