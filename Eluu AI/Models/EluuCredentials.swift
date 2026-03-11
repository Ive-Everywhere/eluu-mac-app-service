import Foundation

/// Stored in ~/Library/Application Support/Eluu AI/credentials.json
struct EluuCredentials: Codable {
    let firebaseToken: String
    let email: String?
    let sessionToken: String?

    /// The token to use for API Authorization header.
    /// Uses sessionToken (new auth) if available, falls back to firebaseToken (old auth).
    var authToken: String {
        sessionToken ?? firebaseToken
    }
}

extension KeychainManager {
    private static var credentialsFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Eluu AI", isDirectory: true)
        return dir.appendingPathComponent("credentials.json")
    }

    func readEluuCredentials() throws -> EluuCredentials {
        let url = Self.credentialsFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw KeychainError.itemNotFound
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(EluuCredentials.self, from: data)
    }

    func writeEluuCredentials(_ credentials: EluuCredentials) throws {
        let url = Self.credentialsFileURL
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(credentials)
        try data.write(to: url, options: .atomic)
    }

    func deleteEluuCredentials() {
        try? FileManager.default.removeItem(at: Self.credentialsFileURL)
    }
}
