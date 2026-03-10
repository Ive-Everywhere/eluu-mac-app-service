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
}
