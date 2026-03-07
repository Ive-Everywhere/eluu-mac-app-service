import Foundation

/// Stored in macOS Keychain under "eluu-ai-credentials"
struct EluuCredentials: Codable {
    let firebaseToken: String
    let email: String?
}

extension KeychainManager {
    private static let eluuService = "eluu-ai-credentials"

    func readEluuCredentials() throws -> EluuCredentials {
        let data = try readKeychainData(service: Self.eluuService)
        return try JSONDecoder().decode(EluuCredentials.self, from: data)
    }

    func writeEluuCredentials(_ credentials: EluuCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        try writeKeychainData(service: Self.eluuService, data: data)
    }

    func deleteEluuCredentials() {
        deleteKeychainData(service: Self.eluuService)
    }
}
