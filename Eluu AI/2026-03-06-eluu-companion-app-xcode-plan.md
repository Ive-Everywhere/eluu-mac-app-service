# Eluu Companion App — Xcode Implementation Plan

> **For Claude:** Read the companion CLAUDE.md at `docs/plans/2026-03-06-eluu-companion-app-claude-md.md` FIRST. It contains all data formats, API contracts, architecture, and Keychain details you need.

**Goal:** Build a macOS menubar app (SwiftUI) that reads Claude Code OAuth tokens from the macOS Keychain and deposits them to the Eluu API every 5 minutes.

**Architecture:** MenuBarExtra app with 4 managers (Auth, Sync, Keychain, API). No dock icon. No external dependencies. All Apple-native frameworks.

**Tech Stack:** Swift 6, SwiftUI, macOS 13+, Security framework, Network framework

---

## Task 1: Xcode Project Setup + No-Dock Menubar Shell

**Goal:** Create the Xcode project with a menubar-only app that shows a static icon in the menu bar with a placeholder popover.

**Files:**
- Create: Xcode project `EluuCompanion` (macOS App, SwiftUI lifecycle)
- Modify: `Info.plist` — add `LSUIElement = YES`
- Create: `EluuCompanionApp.swift`

**Step 1: Create Xcode project**

File > New > Project > macOS > App
- Product Name: `EluuCompanion`
- Team: (your dev team)
- Organization Identifier: `com.eluu`
- Interface: SwiftUI
- Language: Swift
- Uncheck: Include Tests (we'll add manually later)

**Step 2: Set LSUIElement to hide dock icon**

In the project target > Info tab, add:
- Key: `Application is agent (UIElement)` = `YES`

Or in Info.plist:
```xml
<key>LSUIElement</key>
<true/>
```

**Step 3: Replace EluuCompanionApp.swift with MenuBarExtra**

```swift
import SwiftUI

@main
struct EluuCompanionApp: App {
    var body: some Scene {
        MenuBarExtra("Eluu Companion", systemImage: "arrow.triangle.2.circlepath") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Eluu Companion")
                    .font(.headline)
                Divider()
                Text("Loading...")
                    .foregroundColor(.secondary)
                Divider()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding()
            .frame(width: 280)
        }
    }
}
```

**Step 4: Build and run**

Run: Cmd+R
Expected: App appears as icon in menu bar. Clicking shows popover with "Eluu Companion" title and "Quit" button. No dock icon.

**Step 5: Commit**

```bash
git init
git add -A
git commit -m "feat: initial menubar app shell with LSUIElement"
```

---

## Task 2: Keychain Manager — Read Claude Code Credentials

**Goal:** Read Claude Code's OAuth tokens from the macOS Keychain using the Security framework.

**Files:**
- Create: `EluuCompanion/Models/ClaudeCredentials.swift`
- Create: `EluuCompanion/Managers/KeychainManager.swift`

**Step 1: Create the ClaudeCredentials model**

Create file `Models/ClaudeCredentials.swift`:

```swift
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

    var expiresAtDate: Date {
        Date(timeIntervalSince1970: Double(expiresAt) / 1000.0)
    }

    var isExpired: Bool {
        expiresAtDate < Date()
    }
}
```

**Step 2: Create KeychainManager**

Create file `Managers/KeychainManager.swift`:

```swift
import Foundation
import Security

enum KeychainError: LocalizedError {
    case itemNotFound
    case unexpectedData
    case osError(OSStatus)

    var errorDescription: String? {
        switch self {
        case .itemNotFound: return "Keychain item not found"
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
```

**Step 3: Quick manual test**

Add a temporary `onAppear` to the MenuBarExtra view to verify Keychain reads work:

```swift
.onAppear {
    do {
        let creds = try KeychainManager.shared.readClaudeCodeCredentials()
        print("Claude token expires: \(creds.expiresAtDate)")
    } catch {
        print("No Claude Code creds: \(error)")
    }
}
```

Run: Cmd+R
Expected: Console prints either the expiry date or "No Claude Code creds: Keychain item not found"

**Important:** Keychain access from a sandboxed app requires the "Keychain Sharing" capability, or you must disable App Sandbox. Since Claude Code stores credentials in the default Keychain (not an app-specific group), **you must disable App Sandbox** in Signing & Capabilities for this to work. This is acceptable for a menubar utility distributed outside the Mac App Store.

**Step 4: Remove the temporary onAppear, commit**

```bash
git add -A
git commit -m "feat: keychain manager reads Claude Code credentials"
```

---

## Task 3: Eluu Credentials Model + Keychain Storage

**Goal:** Define the model for our own credentials (Firebase token) and add read/write helpers.

**Files:**
- Create: `EluuCompanion/Models/EluuCredentials.swift`

**Step 1: Create EluuCredentials model**

```swift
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
```

**Step 2: Commit**

```bash
git add -A
git commit -m "feat: eluu credentials model + keychain read/write"
```

---

## Task 4: API Client — Deposit + Status

**Goal:** HTTP client that calls the Eluu API deposit and status endpoints.

**Files:**
- Create: `EluuCompanion/Services/APIClient.swift`

**Step 1: Create APIClient**

```swift
import Foundation

enum APIError: LocalizedError {
    case unauthorized       // 401 — Firebase token expired
    case rateLimited        // 429
    case validationFailed(String)  // 422
    case serverError(Int)   // 5xx
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Authentication expired. Please sign in again."
        case .rateLimited: return "Too many requests. Will retry shortly."
        case .validationFailed(let msg): return "Validation error: \(msg)"
        case .serverError(let code): return "Server error (\(code))"
        case .networkError(let err): return "Network error: \(err.localizedDescription)"
        }
    }

    var isTransient: Bool {
        switch self {
        case .rateLimited, .serverError, .networkError: return true
        case .unauthorized, .validationFailed: return false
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
}

struct ConnectionStatus: Decodable {
    let connected: Bool
    let claudeEmail: String?
    let sharedWithTeam: Bool?
    let serverRefreshEnabled: Bool?
    let tokenExpiresAt: String?  // ISO date string
    let lastRefreshedAt: String?
}

final class APIClient {
    static let shared = APIClient()

    #if DEBUG
    private let baseURL = "http://localhost:3001"
    #else
    private let baseURL = "https://api.keepacheque.com"
    #endif

    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: config)
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    /// Deposit Claude Code tokens to the API.
    func deposit(
        accessToken: String,
        refreshToken: String,
        expiresAt: Int64,
        email: String?,
        firebaseToken: String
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
        request.setValue("Bearer \(firebaseToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try encoder.encode(body)

        let (data, response) = try await performRequest(request)
        let httpResponse = response as! HTTPURLResponse

        switch httpResponse.statusCode {
        case 200...299:
            return // Success
        case 401:
            throw APIError.unauthorized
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
    func getStatus(firebaseToken: String) async throws -> ConnectionStatus {
        var request = URLRequest(url: URL(string: "\(baseURL)/api/users/me/claude-oauth/status")!)
        request.setValue("Bearer \(firebaseToken)", forHTTPHeaderField: "Authorization")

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

    private func performRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw APIError.networkError(error)
        }
    }
}
```

**Step 2: Commit**

```bash
git add -A
git commit -m "feat: API client for deposit and status endpoints"
```

---

## Task 5: AppState Enum + Observable ViewModel

**Goal:** Define all UI states and create the main view model that drives the app.

**Files:**
- Create: `EluuCompanion/Models/AppState.swift`

**Step 1: Create AppState and the main view model**

```swift
import SwiftUI

enum AppState: Equatable {
    case notSignedIn
    case noClaudeCode
    case syncing
    case connected(email: String?, expiresAt: Date, lastSynced: Date)
    case tokenExpired
    case authError
    case networkError(failureCount: Int)

    static func == (lhs: AppState, rhs: AppState) -> Bool {
        switch (lhs, rhs) {
        case (.notSignedIn, .notSignedIn),
             (.noClaudeCode, .noClaudeCode),
             (.syncing, .syncing),
             (.tokenExpired, .tokenExpired),
             (.authError, .authError):
            return true
        case (.connected(let e1, let d1, let s1), .connected(let e2, let d2, let s2)):
            return e1 == e2 && d1 == d2 && s1 == s2
        case (.networkError(let c1), .networkError(let c2)):
            return c1 == c2
        default:
            return false
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var state: AppState = .notSignedIn

    /// The menu bar icon name based on current state
    var menuBarIcon: String {
        switch state {
        case .connected: return "checkmark.circle.fill"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .tokenExpired, .networkError: return "exclamationmark.triangle.fill"
        case .authError: return "xmark.circle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }
}
```

**Step 2: Commit**

```bash
git add -A
git commit -m "feat: app state enum + observable view model"
```

---

## Task 6: Auth Manager — Firebase Auth via Browser

**Goal:** Implement browser-based Firebase authentication using a localhost HTTP server to receive the callback.

**Files:**
- Create: `EluuCompanion/Managers/AuthManager.swift`

**Step 1: Create AuthManager with localhost server**

```swift
import Foundation
import Network

@MainActor
final class AuthManager: ObservableObject {
    @Published var isAuthenticating = false

    private var listener: NWListener?

    #if DEBUG
    private let webBaseURL = "http://localhost:3000"
    #else
    private let webBaseURL = "https://app.keepacheque.com"
    #endif

    /// Start auth flow: open browser, listen for callback.
    func startAuth() async throws -> EluuCredentials {
        isAuthenticating = true
        defer { isAuthenticating = false }

        // Find a random available port
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            var hasResumed = false

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection) { result in
                    guard !hasResumed else { return }
                    hasResumed = true
                    self?.stopListener()
                    continuation.resume(with: result)
                }
            }

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let port = self?.listener?.port?.rawValue else { return }
                    let urlString = "\(self?.webBaseURL ?? "")/auth/desktop?port=\(port)"
                    if let url = URL(string: urlString) {
                        NSWorkspace.shared.open(url)
                    }
                case .failed(let error):
                    if !hasResumed {
                        hasResumed = true
                        self?.stopListener()
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }

            listener.start(queue: .main)
        }
    }

    private func handleConnection(_ connection: NWConnection, completion: @escaping (Result<EluuCredentials, Error>) -> Void) {
        connection.start(queue: .main)

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
            defer { connection.cancel() }

            if let error = error {
                completion(.failure(error))
                return
            }

            guard let data = data,
                  let requestString = String(data: data, encoding: .utf8) else {
                completion(.failure(KeychainError.unexpectedData))
                return
            }

            // Parse "GET /callback?token=...&email=... HTTP/1.1"
            guard let urlPart = requestString.split(separator: " ").dropFirst(0).first(where: { _ in true }),
                  let secondPart = requestString.split(separator: " ").dropFirst().first,
                  let components = URLComponents(string: String(secondPart)),
                  let token = components.queryItems?.first(where: { $0.name == "token" })?.value else {
                // Send error response
                let errorResponse = "HTTP/1.1 400 Bad Request\r\nContent-Type: text/html\r\n\r\n<html><body><h1>Error</h1><p>Missing token parameter.</p></body></html>"
                connection.send(content: errorResponse.data(using: .utf8), completion: .idempotent)
                completion(.failure(KeychainError.unexpectedData))
                return
            }

            let email = components.queryItems?.first(where: { $0.name == "email" })?.value

            // Send success response
            let successResponse = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<html><body><h1>Success!</h1><p>You can close this tab and return to the Eluu Companion app.</p></body></html>"
            connection.send(content: successResponse.data(using: .utf8), completion: .idempotent)

            let credentials = EluuCredentials(firebaseToken: token, email: email)

            // Store in Keychain
            do {
                try KeychainManager.shared.writeEluuCredentials(credentials)
                completion(.success(credentials))
            } catch {
                completion(.failure(error))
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
```

**Note on HTTP parsing:** The above parses the raw HTTP request line. The `requestString` looks like `GET /callback?token=abc&email=user@example.com HTTP/1.1\r\nHost: ...`. We split on spaces and take the second element (the path+query), then use `URLComponents` to extract query parameters. Fix the parsing to be:

```swift
let parts = requestString.split(separator: " ")
guard parts.count >= 2 else { /* error */ }
let path = String(parts[1])
guard let components = URLComponents(string: path),
      let token = components.queryItems?.first(where: { $0.name == "token" })?.value
```

**Step 2: Commit**

```bash
git add -A
git commit -m "feat: auth manager with localhost HTTP callback server"
```

---

## Task 7: Sync Manager — Polling + Deposit Logic

**Goal:** Implement the core sync loop that reads Keychain credentials and deposits them to the API every 5 minutes.

**Files:**
- Create: `EluuCompanion/Managers/SyncManager.swift`

**Step 1: Create SyncManager**

```swift
import Foundation

@MainActor
final class SyncManager: ObservableObject {
    @Published var lastSyncedAt: Date?
    @Published var consecutiveFailures = 0

    private var syncTask: Task<Void, Never>?
    private var lastDepositedExpiresAt: Int64?

    private let pollInterval: TimeInterval = 300 // 5 minutes

    /// Start the sync loop.
    func startSyncing(viewModel: AppViewModel) {
        stopSyncing()

        syncTask = Task { [weak self] in
            // Initial sync immediately
            await self?.performSync(viewModel: viewModel)

            // Then poll every 5 minutes
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(self?.pollInterval ?? 300) * 1_000_000_000)
                guard !Task.isCancelled else { break }
                await self?.performSync(viewModel: viewModel)
            }
        }
    }

    /// Stop the sync loop.
    func stopSyncing() {
        syncTask?.cancel()
        syncTask = nil
    }

    /// Perform a single sync: read Keychain → deposit to API.
    func performSync(viewModel: AppViewModel) async {
        // 1. Read Firebase token
        let eluuCreds: EluuCredentials
        do {
            eluuCreds = try KeychainManager.shared.readEluuCredentials()
        } catch {
            viewModel.state = .notSignedIn
            stopSyncing()
            return
        }

        // 2. Read Claude Code credentials
        let claudeCreds: ClaudeOAuthData
        do {
            claudeCreds = try KeychainManager.shared.readClaudeCodeCredentials()
        } catch {
            viewModel.state = .noClaudeCode
            return
        }

        // 3. Check if token is expired
        if claudeCreds.isExpired {
            viewModel.state = .tokenExpired
            return
        }

        // 4. Skip deposit if expiresAt hasn't changed (token hasn't been refreshed)
        if claudeCreds.expiresAt == lastDepositedExpiresAt {
            // Token unchanged, just update state with current info
            viewModel.state = .connected(
                email: eluuCreds.email,
                expiresAt: claudeCreds.expiresAtDate,
                lastSynced: lastSyncedAt ?? Date()
            )
            return
        }

        // 5. Deposit
        viewModel.state = .syncing

        do {
            try await APIClient.shared.deposit(
                accessToken: claudeCreds.accessToken,
                refreshToken: claudeCreds.refreshToken,
                expiresAt: claudeCreds.expiresAt,
                email: eluuCreds.email,
                firebaseToken: eluuCreds.firebaseToken
            )

            lastDepositedExpiresAt = claudeCreds.expiresAt
            lastSyncedAt = Date()
            consecutiveFailures = 0

            viewModel.state = .connected(
                email: eluuCreds.email,
                expiresAt: claudeCreds.expiresAtDate,
                lastSynced: Date()
            )
        } catch let error as APIError {
            switch error {
            case .unauthorized:
                // Firebase token expired — need to re-authenticate
                KeychainManager.shared.deleteEluuCredentials()
                viewModel.state = .authError
                stopSyncing()
            case .rateLimited:
                // Skip silently, retry next cycle
                break
            default:
                consecutiveFailures += 1
                if consecutiveFailures >= 3 {
                    viewModel.state = .networkError(failureCount: consecutiveFailures)
                }
            }
        } catch {
            consecutiveFailures += 1
            if consecutiveFailures >= 3 {
                viewModel.state = .networkError(failureCount: consecutiveFailures)
            }
        }
    }
}
```

**Step 2: Commit**

```bash
git add -A
git commit -m "feat: sync manager with polling and deposit logic"
```

---

## Task 8: SwiftUI Views — All App States

**Goal:** Build the UI views for every app state: sign-in, no Claude Code, connected, expired, error.

**Files:**
- Create: `EluuCompanion/Views/MenuBarView.swift`
- Modify: `EluuCompanionApp.swift` — wire up view model and managers

**Step 1: Create MenuBarView**

```swift
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var authManager: AuthManager
    @ObservedObject var syncManager: SyncManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack {
                Text("Eluu Companion")
                    .font(.headline)
                Spacer()
            }

            Divider()

            // State-specific content
            switch viewModel.state {
            case .notSignedIn:
                notSignedInView
            case .noClaudeCode:
                noClaudeCodeView
            case .syncing:
                syncingView
            case .connected(let email, let expiresAt, let lastSynced):
                connectedView(email: email, expiresAt: expiresAt, lastSynced: lastSynced)
            case .tokenExpired:
                tokenExpiredView
            case .authError:
                authErrorView
            case .networkError(let count):
                networkErrorView(failureCount: count)
            }

            Divider()

            // Always show Quit
            Button("Quit Eluu Companion") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding()
        .frame(width: 300)
    }

    // MARK: - State Views

    private var notSignedInView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sign in to connect your Claude subscription.")
                .font(.subheadline)
                .foregroundColor(.secondary)

            Button("Sign in to Eluu") {
                Task {
                    do {
                        _ = try await authManager.startAuth()
                        syncManager.startSyncing(viewModel: viewModel)
                    } catch {
                        print("Auth failed: \(error)")
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var noClaudeCodeView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.yellow)
                Text("Claude Code Not Found")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            Text("Install Claude Code and run `claude /login` to connect your Claude subscription.")
                .font(.caption)
                .foregroundColor(.secondary)

            Button("Retry") {
                Task {
                    await syncManager.performSync(viewModel: viewModel)
                }
            }
        }
    }

    private var syncingView: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Syncing credentials...")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }

    private func connectedView(email: String?, expiresAt: Date, lastSynced: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(.green)
                    .frame(width: 8, height: 8)
                Text("Connected")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }

            if let email = email {
                Label(email, systemImage: "person.circle")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Label("Token expires \(expiresAt, style: .relative)", systemImage: "clock")
                .font(.caption)
                .foregroundColor(.secondary)

            Label("Last synced \(lastSynced, style: .relative)", systemImage: "arrow.clockwise")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack {
                Button("Sync Now") {
                    syncManager.lastDepositedExpiresAt = nil  // Force re-deposit
                    Task {
                        await syncManager.performSync(viewModel: viewModel)
                    }
                }
                .font(.caption)

                Spacer()

                Button("Sign Out") {
                    syncManager.stopSyncing()
                    authManager.signOut()
                    viewModel.state = .notSignedIn
                }
                .font(.caption)
                .foregroundColor(.red)
            }
        }
    }

    private var tokenExpiredView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.yellow)
                Text("Token Expired")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            Text("Run `claude /login` in your terminal to refresh your Claude Code credentials.")
                .font(.caption)
                .foregroundColor(.secondary)

            Button("Retry") {
                Task {
                    await syncManager.performSync(viewModel: viewModel)
                }
            }
        }
    }

    private var authErrorView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.red)
                Text("Authentication Error")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            Text("Your Eluu session has expired. Please sign in again.")
                .font(.caption)
                .foregroundColor(.secondary)

            Button("Sign in to Eluu") {
                Task {
                    do {
                        _ = try await authManager.startAuth()
                        syncManager.startSyncing(viewModel: viewModel)
                    } catch {
                        print("Auth failed: \(error)")
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func networkErrorView(failureCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundColor(.orange)
                Text("Connection Issue")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            Text("Failed to reach the Eluu server (\(failureCount) attempts). Will keep retrying.")
                .font(.caption)
                .foregroundColor(.secondary)

            Button("Retry Now") {
                Task {
                    await syncManager.performSync(viewModel: viewModel)
                }
            }
        }
    }
}
```

**Step 2: Update `lastDepositedExpiresAt` to be accessible for "Sync Now"**

In `SyncManager.swift`, change:
```swift
private var lastDepositedExpiresAt: Int64?
```
to:
```swift
var lastDepositedExpiresAt: Int64?
```

**Step 3: Update EluuCompanionApp.swift to wire everything together**

```swift
import SwiftUI

@main
struct EluuCompanionApp: App {
    @StateObject private var viewModel = AppViewModel()
    @StateObject private var authManager = AuthManager()
    @StateObject private var syncManager = SyncManager()

    var body: some Scene {
        MenuBarExtra("Eluu Companion", systemImage: viewModel.menuBarIcon) {
            MenuBarView(
                viewModel: viewModel,
                authManager: authManager,
                syncManager: syncManager
            )
        }
        .onChange(of: viewModel.state) { _, _ in }
        .onAppear {
            // Check if we already have credentials on launch
            if let _ = try? KeychainManager.shared.readEluuCredentials() {
                syncManager.startSyncing(viewModel: viewModel)
            }
        }
    }
}
```

**Note:** `MenuBarExtra` doesn't support `onAppear` directly. Move the initial check into the `AppViewModel` init or the `MenuBarView.onAppear`:

Add to MenuBarView:
```swift
.onAppear {
    if let _ = try? KeychainManager.shared.readEluuCredentials() {
        syncManager.startSyncing(viewModel: viewModel)
    }
}
```

**Step 4: Build and run**

Run: Cmd+R
Expected: App shows in menu bar. If no Eluu credentials, shows "Sign in to Eluu". If Eluu credentials exist but no Claude Code, shows "Claude Code Not Found".

**Step 5: Commit**

```bash
git add -A
git commit -m "feat: all SwiftUI views + wire up app entry point"
```

---

## Task 9: Integration Testing + Polish

**Goal:** End-to-end manual test of the complete flow, fix any issues, add finishing touches.

**Step 1: Test the full flow manually**

Prerequisites:
- API running locally on port 3001 (`npm run dev` in `agentic-ops-api` repo)
- Web app running on port 3000 (`npm run dev` in `agentic-ops-web` repo)
- Claude Code installed and logged in (`claude /login` has been run)

Test sequence:
1. Launch EluuCompanion — should show "Sign in to Eluu"
2. Click sign in — browser opens, authenticate
3. After callback — should show "Syncing..." then "Connected"
4. Wait 5 minutes — should auto-sync (check API logs for deposit)
5. Click "Sync Now" — should force a deposit
6. Click "Sign Out" — should return to sign-in state
7. Kill Claude Code / remove Keychain entry — should show "Claude Code Not Found"

**Step 2: Verify API receives correct data**

Check the API logs for:
```
POST /api/users/me/claude-oauth/deposit → 201
```

Or query the database:
```sql
SELECT "userId", "claudeEmail", "isActive", "tokenExpiresAt", "lastRefreshedAt"
FROM "UserClaudeOAuth"
WHERE "userId" = '<your-user-id>';
```

**Step 3: Add launch-at-login (optional, nice to have)**

In `EluuCompanionApp.swift`, add to the app struct:
```swift
import ServiceManagement

// In init or onAppear:
if #available(macOS 13.0, *) {
    try? SMAppService.mainApp.register()
}
```

This registers the app to launch at login. Users can disable it in System Settings > General > Login Items.

**Step 4: Final commit**

```bash
git add -A
git commit -m "feat: integration testing complete, launch at login support"
```

---

## Verification Checklist

After all tasks are complete, verify:

- [ ] App shows in menu bar, NOT in dock
- [ ] Clicking menu bar icon shows popover
- [ ] "Sign in" opens browser to correct URL with port parameter
- [ ] Browser callback successfully stores Firebase token in Keychain
- [ ] Claude Code credentials are read from Keychain correctly
- [ ] First deposit happens immediately after auth
- [ ] Subsequent deposits happen every 5 minutes
- [ ] Deposits are skipped when `expiresAt` hasn't changed
- [ ] 401 from API clears Firebase token and shows sign-in
- [ ] "Token Expired" state shown when Claude Code token is past expiry
- [ ] "No Claude Code" state shown when Keychain entry is missing
- [ ] Network errors show warning after 3 failures
- [ ] "Sync Now" forces immediate deposit
- [ ] "Sign Out" clears credentials and stops sync
- [ ] "Quit" terminates the app
- [ ] App works with both `http://localhost:3001` (dev) and `https://api.keepacheque.com` (prod)

## Web App Changes Needed (Separate Repo: agentic-ops-web)

After the companion app is built, the frontend billing page needs updates:

1. Replace the OAuth popup button with a "Download for Mac" link
2. Show `claudeEmail` and `lastRefreshedAt` from the status endpoint
3. Add a server-refresh toggle (`PUT /api/users/me/claude-oauth/server-refresh`)
4. Handle `connected: false` state with "Download companion app" prompt
5. Handle token expired state with "Open companion app or run `claude /login`" message
