import Foundation

enum KeychainError: LocalizedError {
    case itemNotFound
    case unexpectedData
    /// Credentials were found but are incomplete (e.g. empty refreshToken) —
    /// the user is likely not fully logged in to Claude Code.
    case incompleteCredentials

    var errorDescription: String? {
        switch self {
        case .itemNotFound: return "Keychain item not found"
        case .unexpectedData: return "Unexpected keychain data format"
        case .incompleteCredentials: return "Claude Code credentials are incomplete — please log in to Claude Code"
        }
    }
}

final class KeychainManager {
    static let shared = KeychainManager()
    private init() {}

    /// Service name Claude Code uses for its Keychain credential.
    private static let claudeService = "Claude Code-credentials"

    /// Read Claude Code OAuth credentials, trying the known storage locations.
    ///
    /// Order: Keychain (`Claude Code-credentials`) → file fallback
    /// (`~/.claude/.credentials.json`). Returns the first COMPLETE credential.
    /// If only an incomplete credential exists (e.g. empty refreshToken, which
    /// happens when the user is not fully logged in), throws `.incompleteCredentials`
    /// so the caller prompts a re-login instead of depositing a token the server
    /// rejects with 400 (which previously caused an endless retry loop).
    ///
    /// IMPORTANT — Keychain ACL modal: we read ONLY via `/usr/bin/security
    /// find-generic-password` on the exact service name. We deliberately do NOT
    /// enumerate the Keychain (`SecItemCopyMatching`) to discover hash-suffixed
    /// service variants, because any broad Keychain query risks the "wants to use
    /// confidential information" prompt for items owned by Claude Code. The named
    /// CLI read is the established, prompt-free path. If a future Claude Code
    /// version stores creds ONLY under a suffixed service, this read returns
    /// itemNotFound and we fall through to the file path / re-login UI rather than
    /// ever risking a modal.
    func readClaudeCodeCredentials() throws -> ClaudeOAuthData {
        var sawIncomplete = false

        // 1. Keychain (named service only — no enumeration, no ACL modal).
        if let oauth = try? readOAuth(fromKeychainService: Self.claudeService) {
            if oauth.isComplete { return oauth }
            sawIncomplete = true
        }

        // 2. File fallback (macOS SSH / no-Keychain environments; honors CLAUDE_CONFIG_DIR).
        if let oauth = readOAuthFromCredentialsFile() {
            if oauth.isComplete { return oauth }
            sawIncomplete = true
        }

        if sawIncomplete { throw KeychainError.incompleteCredentials }
        throw KeychainError.itemNotFound
    }

    // MARK: - Keychain source

    /// Read + decode credentials from a Keychain service via the `security` CLI.
    /// Using the CLI on a named service avoids the ACL prompt that `SecItemCopyMatching`
    /// triggers for items owned by another app.
    private func readOAuth(fromKeychainService service: String) throws -> ClaudeOAuthData {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", service, "-w"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()  // suppress stderr

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw KeychainError.itemNotFound
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return try Self.decodeOAuth(from: data)
    }

    // MARK: - File source

    /// Read credentials from `~/.claude/.credentials.json` (honors `CLAUDE_CONFIG_DIR`).
    /// macOS normally uses the Keychain, but SSH / no-Keychain sessions fall back to this.
    /// Reading a file the user owns never triggers a Keychain prompt.
    private func readOAuthFromCredentialsFile() -> ClaudeOAuthData? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let configDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? "\(home)/.claude"
        let path = "\(configDir)/.credentials.json"
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? Self.decodeOAuth(from: data)
    }

    // MARK: - Decoding

    private static func decodeOAuth(from data: Data) throws -> ClaudeOAuthData {
        let decoded = try JSONDecoder().decode(ClaudeCodeKeychainData.self, from: data)
        guard let oauth = decoded.claudeAiOauth else {
            throw KeychainError.unexpectedData
        }
        return oauth
    }
}
