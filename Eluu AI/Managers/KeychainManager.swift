import Foundation

enum KeychainError: LocalizedError {
    case itemNotFound
    case unexpectedData

    var errorDescription: String? {
        switch self {
        case .itemNotFound: return "Keychain item not found"
        case .unexpectedData: return "Unexpected keychain data format"
        }
    }
}

final class KeychainManager {
    static let shared = KeychainManager()
    private init() {}

    /// Read Claude Code OAuth credentials via the `security` CLI.
    /// Uses `security find-generic-password` to avoid ACL prompts that
    /// SecItemCopyMatching triggers for items owned by another app.
    func readClaudeCodeCredentials() throws -> ClaudeOAuthData {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()  // suppress stderr

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw KeychainError.itemNotFound
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let decoded = try JSONDecoder().decode(ClaudeCodeKeychainData.self, from: data)
        guard let oauth = decoded.claudeAiOauth else {
            throw KeychainError.unexpectedData
        }
        return oauth
    }
}
