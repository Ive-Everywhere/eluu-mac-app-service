import Foundation
import Network
import AppKit
import Observation

@MainActor
@Observable
final class AuthManager {
    var isAuthenticating = false

    private var listener: NWListener?

    private var webBaseURL: String {
        EnvironmentManager.shared.webBaseURL
    }

    /// Fixed port for the localhost callback server.
    /// Frontend sends tokens to http://localhost:57927/callback after auth.
    nonisolated static let callbackPort: UInt16 = 57927

    /// Start auth flow: open browser, listen for callback.
    func startAuth() async throws -> EluuCredentials {
        isAuthenticating = true
        defer { isAuthenticating = false }

        let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Self.callbackPort)!)
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            nonisolated(unsafe) var hasResumed = false
            let webBase = self.webBaseURL

            listener.newConnectionHandler = { connection in
                Self.handleConnection(connection) { result in
                    guard !hasResumed else { return }
                    hasResumed = true
                    Task { @MainActor in
                        self.stopListener()
                    }
                    continuation.resume(with: result)
                }
            }

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let urlString = "\(webBase)/auth/desktop?port=\(AuthManager.callbackPort)"
                    if let url = URL(string: urlString) {
                        NSWorkspace.shared.open(url)
                    }
                case .failed(let error):
                    if !hasResumed {
                        hasResumed = true
                        Task { @MainActor in
                            self?.stopListener()
                        }
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }

            listener.start(queue: .global(qos: .userInitiated))
        }
    }

    /// Handle an incoming HTTP connection on the localhost callback server.
    private nonisolated static func handleConnection(_ connection: NWConnection, completion: @escaping @Sendable (Result<EluuCredentials, Error>) -> Void) {
        connection.start(queue: .global(qos: .userInitiated))

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
            if let error = error {
                connection.cancel()
                completion(.failure(error))
                return
            }

            guard let data = data,
                  let requestString = String(data: data, encoding: .utf8) else {
                connection.cancel()
                completion(.failure(KeychainError.unexpectedData))
                return
            }

            // CORS headers for cross-origin fetch from https:// staging/prod to http://localhost
            let cors = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, OPTIONS\r\nAccess-Control-Allow-Headers: *"

            // Parse "GET /callback?token=...&email=... HTTP/1.1"
            let parts = requestString.split(separator: " ")
            guard parts.count >= 2 else {
                let errorResponse = "HTTP/1.1 400 Bad Request\r\n\(cors)\r\nContent-Type: text/html\r\n\r\n<html><body><h1>Error</h1><p>Invalid request.</p></body></html>"
                connection.send(content: errorResponse.data(using: .utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                completion(.failure(KeychainError.unexpectedData))
                return
            }

            // Handle CORS preflight
            let method = String(parts[0])
            if method == "OPTIONS" {
                let preflightResponse = "HTTP/1.1 204 No Content\r\n\(cors)\r\n\r\n"
                connection.send(content: preflightResponse.data(using: .utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }

            let path = String(parts[1])
            guard let components = URLComponents(string: path),
                  let token = components.queryItems?.first(where: { $0.name == "token" })?.value else {
                let errorResponse = "HTTP/1.1 400 Bad Request\r\n\(cors)\r\nContent-Type: text/html\r\n\r\n<html><body><h1>Error</h1><p>Missing token parameter.</p></body></html>"
                connection.send(content: errorResponse.data(using: .utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                completion(.failure(KeychainError.unexpectedData))
                return
            }

            let email = components.queryItems?.first(where: { $0.name == "email" })?.value

            // Send success response
            let successResponse = "HTTP/1.1 200 OK\r\n\(cors)\r\nContent-Type: text/html\r\n\r\n<html><body><h1>Success!</h1><p>You can close this tab and return to the Eluu Companion app.</p></body></html>"
            connection.send(content: successResponse.data(using: .utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })

            // Exchange Firebase token for session token (new auth).
            // Falls back gracefully if endpoint doesn't exist (old env).
            Task {
                let sessionToken = await APIClient.shared.login(firebaseToken: token)
                let credentials = EluuCredentials(
                    firebaseToken: token,
                    email: email,
                    sessionToken: sessionToken
                )

                do {
                    try await KeychainManager.shared.writeEluuCredentials(credentials)
                    completion(.success(credentials))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    func stopListener() {
        listener?.cancel()
        listener = nil
    }

    /// Sign out: clear stored credentials.
    func signOut() {
        KeychainManager.shared.deleteEluuCredentials()
    }
}
