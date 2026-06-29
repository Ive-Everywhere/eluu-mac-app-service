import Foundation

enum APIError: LocalizedError {
    case unauthorized       // 401 — Firebase token expired
    case rateLimited        // 429
    case badRequest(String) // 400 — invalid payload (e.g. empty/expired token); permanent
    case validationFailed(String)  // 422
    case serverRefreshActive   // 409 — server is managing tokens
    case serverError(Int)   // 5xx
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Authentication expired. Please sign in again."
        case .rateLimited: return "Too many requests. Will retry shortly."
        case .badRequest(let msg): return "Invalid credentials (400): \(msg)"
        case .validationFailed(let msg): return "Validation error: \(msg)"
        case .serverRefreshActive: return "Server is managing token refresh. Deposit skipped."
        case .serverError(let code): return "Server error (\(code))"
        case .networkError(let err): return "Network error: \(err.localizedDescription)"
        }
    }

    var isTransient: Bool {
        switch self {
        case .rateLimited, .serverError, .networkError: return true
        case .unauthorized, .badRequest, .validationFailed, .serverRefreshActive: return false
        }
    }
}

struct DepositRequest: Encodable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Int64
    let email: String?
}

struct APIResponse<T: Decodable>: Decodable {
    let data: T
}

struct DepositResult: Decodable {
    let success: Bool
    let recovered: Bool?  // present on recovery deposits
}

struct LoginResponse: Decodable {
    let user: LoginUser
    let mobileSessionToken: String
}

struct LoginUser: Decodable {
    let id: String
    let email: String
    let name: String
}

struct ConnectionStatus: Decodable {
    let connected: Bool
    let claudeEmail: String?
    let sharedWithTeam: Bool?
    let serverRefreshEnabled: Bool?
    let tokenExpiresAt: String?
    let lastRefreshedAt: String?
    let tokenExpired: Bool?
    let isActive: Bool?
    let needsRecovery: Bool?
    let refreshFailCount: Int?
    let refreshFailedAt: String?
}

struct ServerRefreshRequest: Encodable {
    let enabled: Bool
}

struct ServerRefreshResult: Decodable {
    let serverRefreshEnabled: Bool
    let takenOver: Bool
}

final class APIClient {
    static let shared = APIClient()

    private var baseURL: String {
        // Read the environment's raw value from UserDefaults (thread-safe)
        // to avoid MainActor isolation issues at runtime.
        let key = "eluu_app_environment"
        let envRaw = UserDefaults.standard.string(forKey: key) ?? "production"
        let env = AppEnvironment(rawValue: envRaw) ?? .production
        return env.apiBaseURL
    }

    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        // Disable cookie storage — we use Bearer tokens exclusively.
        // Cookies from the login response (HttpOnly session cookie meant for web)
        // would otherwise override our Bearer token in the auth middleware.
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        self.session = URLSession(configuration: config)
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    /// Exchange Firebase token for a session token via POST /api/auth/login.
    /// Returns the session token on success, nil if the endpoint doesn't exist (old env).
    func login(firebaseToken: String) async -> String? {
        struct LoginRequest: Encodable {
            let firebaseToken: String
            let clientType: String
        }

        let body = LoginRequest(firebaseToken: firebaseToken, clientType: "MOBILE")

        var request = URLRequest(url: URL(string: "\(baseURL)/api/auth/login")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? encoder.encode(body)

        do {
            let (data, response) = try await performRequest(request)
            let httpResponse = response as! HTTPURLResponse

            guard (200...299).contains(httpResponse.statusCode) else {
                return nil  // endpoint doesn't exist or other error — fall back to old auth
            }

            let loginResponse = try decoder.decode(APIResponse<LoginResponse>.self, from: data)
            return loginResponse.data.mobileSessionToken
        } catch {
            return nil  // network error — fall back to old auth
        }
    }

    /// Deposit Claude Code tokens to the API.
    func deposit(
        accessToken: String,
        refreshToken: String,
        expiresAt: Int64,
        email: String?,
        authToken: String
    ) async throws {
        let body = DepositRequest(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            email: email
        )

        var request = URLRequest(url: URL(string: "\(baseURL)/api/users/me/claude-oauth/deposit")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try encoder.encode(body)

        let (data, response) = try await performRequest(request)
        let httpResponse = response as! HTTPURLResponse

        switch httpResponse.statusCode {
        case 200...299:
            return
        case 400:
            let errorMsg = String(data: data, encoding: .utf8) ?? "Unknown"
            throw APIError.badRequest(errorMsg)
        case 401:
            throw APIError.unauthorized
        case 409:
            throw APIError.serverRefreshActive
        case 422:
            let errorMsg = String(data: data, encoding: .utf8) ?? "Unknown"
            throw APIError.validationFailed(errorMsg)
        case 429:
            throw APIError.rateLimited
        default:
            throw APIError.serverError(httpResponse.statusCode)
        }
    }

    /// Get connection status from the API.
    func getStatus(authToken: String) async throws -> ConnectionStatus {
        var request = URLRequest(url: URL(string: "\(baseURL)/api/users/me/claude-oauth/status")!)
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await performRequest(request)
        let httpResponse = response as! HTTPURLResponse

        switch httpResponse.statusCode {
        case 200...299:
            let apiResponse = try decoder.decode(APIResponse<ConnectionStatus>.self, from: data)
            return apiResponse.data
        case 401:
            throw APIError.unauthorized
        default:
            throw APIError.serverError(httpResponse.statusCode)
        }
    }

    /// Enable or disable server-side token refresh (Traveller Mode).
    func enableServerRefresh(authToken: String) async throws {
        let body = ServerRefreshRequest(enabled: true)

        var request = URLRequest(url: URL(string: "\(baseURL)/api/users/me/claude-oauth/server-refresh")!)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try encoder.encode(body)

        let (data, response) = try await performRequest(request)
        let httpResponse = response as! HTTPURLResponse

        switch httpResponse.statusCode {
        case 200...299:
            return  // success
        case 401:
            throw APIError.unauthorized
        case 409:
            return  // already enabled — treat as success
        case 422:
            let errorMsg = String(data: data, encoding: .utf8) ?? "Unknown"
            throw APIError.validationFailed(errorMsg)
        case 429:
            throw APIError.rateLimited
        default:
            throw APIError.serverError(httpResponse.statusCode)
        }
    }

    private func performRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw APIError.networkError(error)
        }
    }
}
