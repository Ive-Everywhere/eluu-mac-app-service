import Foundation

/// Matches the JSON stored in macOS Keychain under "Claude Code-credentials"
struct ClaudeCodeKeychainData: Codable {
    let claudeAiOauth: ClaudeOAuthData?
}

struct ClaudeOAuthData: Codable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Int64  // epoch milliseconds
    let scopes: [String]?
    let subscriptionType: String?
    let rateLimitTier: String?

    var expiresAtDate: Date {
        Date(timeIntervalSince1970: Double(expiresAt) / 1000.0)
    }

    var isExpired: Bool {
        expiresAtDate < Date()
    }

    /// Whether all fields required to deposit are present.
    /// Claude Code can leave a skeleton credential (e.g. an access token with an
    /// empty `refreshToken` / zeroed `expiresAt`) when the user is not fully
    /// logged in — JSON decoding succeeds on `""`, so we must check explicitly.
    /// Depositing an incomplete credential is rejected by the server (400) and
    /// would otherwise trigger an endless retry loop.
    var isComplete: Bool {
        !accessToken.isEmpty && !refreshToken.isEmpty && expiresAt > 0
    }
}
