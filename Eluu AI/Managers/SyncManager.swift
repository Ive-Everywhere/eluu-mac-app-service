import Foundation
import Observation
import os

private let logger = Logger(subsystem: "ai.eluu.companion", category: "SyncManager")

@MainActor
@Observable
final class SyncManager {
    var lastSyncedAt: Date?
    var consecutiveFailures = 0
    var lastDepositedExpiresAt: Int64?

    private var syncTask: Task<Void, Never>?
    private let pollInterval: TimeInterval = 300 // 5 minutes

    /// Start the sync loop.
    func startSyncing(viewModel: AppViewModel) {
        stopSyncing()

        syncTask = Task { [weak self] in
            await self?.performSync(viewModel: viewModel)

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.pollInterval ?? 300))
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

    /// Perform a single sync using a status-first flow.
    func performSync(viewModel: AppViewModel) async {
        logger.info("Starting sync cycle")

        // 1. Read Eluu credentials (Firebase token)
        var eluuCreds: EluuCredentials
        do {
            eluuCreds = try KeychainManager.shared.readEluuCredentials()
        } catch {
            logger.warning("No Eluu credentials found: \(error.localizedDescription)")
            viewModel.state = .notSignedIn
            stopSyncing()
            return
        }

        // 2. GET /status to determine server state
        let status: ConnectionStatus?
        do {
            status = try await APIClient.shared.getStatus(authToken: eluuCreds.authToken)
        } catch let error as APIError {
            switch error {
            case .unauthorized:
                // Try to re-login with Firebase token to get a new session.
                // Firebase tokens expire after 1 hour, so this only works shortly after sign-in.
                if let newSessionToken = await APIClient.shared.login(firebaseToken: eluuCreds.firebaseToken) {
                    logger.info("Session expired, obtained new session token")
                    let refreshed = EluuCredentials(
                        firebaseToken: eluuCreds.firebaseToken,
                        email: eluuCreds.email,
                        sessionToken: newSessionToken
                    )
                    try? KeychainManager.shared.writeEluuCredentials(refreshed)
                    eluuCreds = refreshed  // Use refreshed token for rest of sync cycle
                    // Retry with new credentials
                    status = try? await APIClient.shared.getStatus(authToken: refreshed.authToken)
                } else {
                    // Firebase token expired — don't clear credentials (session token may still work on retry).
                    // Show auth error so user can re-authenticate via browser if needed.
                    logger.warning("Session re-login failed (Firebase token likely expired), showing auth error")
                    viewModel.state = .authError
                    return
                }
            default:
                logger.warning("Status check failed: \(error.localizedDescription), proceeding with normal flow")
                status = nil
            }
        } catch {
            logger.warning("Status check failed: \(error.localizedDescription), proceeding with normal flow")
            status = nil
        }

        // 3. Branch based on status
        if let status = status, status.serverRefreshEnabled == true, status.isActive == true {
            // Server is actively managing tokens — no deposit or keychain read needed
            logger.info("Server is managing tokens, no local action needed")
            consecutiveFailures = 0
            viewModel.state = .serverManaged(email: status.claudeEmail)
            return
        }

        if let status = status, status.needsRecovery == true {
            // RECOVERY flow
            await performRecoveryFlow(viewModel: viewModel, eluuCreds: eluuCreds, status: status)
            return
        }

        // NORMAL flow
        await performNormalFlow(viewModel: viewModel, eluuCreds: eluuCreds, status: status)
    }

    // MARK: - Normal Flow

    private func performNormalFlow(viewModel: AppViewModel, eluuCreds: EluuCredentials, status: ConnectionStatus?) async {
        // Read Claude Code credentials from Keychain
        let claudeCreds: ClaudeOAuthData
        do {
            claudeCreds = try KeychainManager.shared.readClaudeCodeCredentials()
        } catch KeychainError.incompleteCredentials {
            // Creds exist but are partial (e.g. empty refreshToken) — user is not
            // fully logged in. Prompt re-login instead of depositing a token the
            // server will reject with 400.
            logger.warning("Claude Code credentials incomplete — prompting login")
            viewModel.state = .tokenExpired
            return
        } catch {
            logger.warning("No Claude Code credentials found: \(error.localizedDescription)")
            viewModel.state = .noClaudeCode
            return
        }

        // Check if token is expired
        if claudeCreds.isExpired {
            logger.info("Claude token expired at \(claudeCreds.expiresAtDate)")
            viewModel.state = .tokenExpired
            return
        }

        // Skip deposit if expiresAt hasn't changed (optimization)
        if claudeCreds.expiresAt == lastDepositedExpiresAt {
            logger.debug("Token unchanged, skipping deposit")
            viewModel.state = .connected(
                email: status?.claudeEmail ?? eluuCreds.email,
                subscription: claudeCreds.subscriptionType,
                expiresAt: claudeCreds.expiresAtDate,
                lastSynced: lastSyncedAt ?? Date()
            )
            return
        }

        // Deposit credentials to API
        logger.info("Depositing credentials to API")
        viewModel.state = .syncing

        do {
            try await APIClient.shared.deposit(
                accessToken: claudeCreds.accessToken,
                refreshToken: claudeCreds.refreshToken,
                expiresAt: claudeCreds.expiresAt,
                email: eluuCreds.email,
                authToken: eluuCreds.authToken
            )

            logger.info("Deposit successful")
            lastDepositedExpiresAt = claudeCreds.expiresAt
            lastSyncedAt = Date()
            consecutiveFailures = 0

            viewModel.state = .connected(
                email: status?.claudeEmail ?? eluuCreds.email,
                subscription: claudeCreds.subscriptionType,
                expiresAt: claudeCreds.expiresAtDate,
                lastSynced: Date()
            )
        } catch APIError.serverRefreshActive {
            // Server took over between status check and deposit
            logger.info("Server refresh became active during deposit, switching to managed state")
            viewModel.state = .serverManaged(email: nil)
        } catch APIError.badRequest(let msg) {
            // Permanent: server rejected the payload (e.g. incomplete/expired token).
            // Do NOT retry — surface re-login so we don't spin forever.
            logger.error("Deposit rejected (400), not retrying: \(msg)")
            viewModel.state = .tokenExpired
        } catch APIError.unauthorized {
            // Try to re-login with Firebase token to get a new session
            if let newSessionToken = await APIClient.shared.login(firebaseToken: eluuCreds.firebaseToken) {
                logger.info("Session expired during deposit, obtained new session token")
                let refreshed = EluuCredentials(
                    firebaseToken: eluuCreds.firebaseToken,
                    email: eluuCreds.email,
                    sessionToken: newSessionToken
                )
                try? KeychainManager.shared.writeEluuCredentials(refreshed)
                // Retry deposit with new token
                try? await APIClient.shared.deposit(
                    accessToken: claudeCreds.accessToken,
                    refreshToken: claudeCreds.refreshToken,
                    expiresAt: claudeCreds.expiresAt,
                    email: eluuCreds.email,
                    authToken: refreshed.authToken
                )
                lastDepositedExpiresAt = claudeCreds.expiresAt
                lastSyncedAt = Date()
                consecutiveFailures = 0
                viewModel.state = .connected(
                    email: status?.claudeEmail ?? eluuCreds.email,
                    subscription: claudeCreds.subscriptionType,
                    expiresAt: claudeCreds.expiresAtDate,
                    lastSynced: Date()
                )
            } else {
                logger.warning("Session re-login failed during deposit (Firebase token likely expired)")
                viewModel.state = .authError
            }
        } catch APIError.rateLimited {
            // Restore previous connected state if we had a successful sync before
            if let lastSynced = lastSyncedAt {
                viewModel.state = .connected(
                    email: status?.claudeEmail ?? eluuCreds.email,
                    subscription: claudeCreds.subscriptionType,
                    expiresAt: claudeCreds.expiresAtDate,
                    lastSynced: lastSynced
                )
            } else {
                viewModel.state = .networkError(failureCount: 1)
            }
        } catch {
            consecutiveFailures += 1
            logger.error("Deposit failed (\(self.consecutiveFailures) consecutive): \(error.localizedDescription)")
            viewModel.state = .networkError(failureCount: consecutiveFailures)
        }
    }

    // MARK: - Recovery Flow

    private func performRecoveryFlow(viewModel: AppViewModel, eluuCreds: EluuCredentials, status: ConnectionStatus) async {
        logger.info("Server needs recovery, attempting to deposit fresh credentials")

        // Read Claude Code credentials from Keychain
        let claudeCreds: ClaudeOAuthData
        do {
            claudeCreds = try KeychainManager.shared.readClaudeCodeCredentials()
        } catch {
            // Includes .incompleteCredentials — a partial token can't recover the server.
            logger.warning("No usable Claude Code credentials for recovery: \(error.localizedDescription)")
            viewModel.state = .serverNeedsRecovery(email: status.claudeEmail)
            return
        }

        // Guard: never deposit an expired token. The server requires a future
        // expiresAt and rejects stale tokens with 400; depositing one here was the
        // original cause of the endless "retrying" loop. The user must use Claude
        // Code locally (which refreshes the token) before we can recover.
        if claudeCreds.isExpired {
            logger.info("Recovery: local Claude token expired, cannot deposit — prompting login")
            viewModel.state = .tokenExpired
            return
        }

        // Deposit for recovery (credentials are complete and unexpired)
        viewModel.state = .syncing

        do {
            try await APIClient.shared.deposit(
                accessToken: claudeCreds.accessToken,
                refreshToken: claudeCreds.refreshToken,
                expiresAt: claudeCreds.expiresAt,
                email: eluuCreds.email,
                authToken: eluuCreds.authToken
            )

            logger.info("Recovery deposit successful")
            consecutiveFailures = 0
            lastSyncedAt = Date()

            // After recovery deposit, check status again to see if server recovered
            if let updatedStatus = try? await APIClient.shared.getStatus(authToken: eluuCreds.authToken),
               updatedStatus.serverRefreshEnabled == true, updatedStatus.isActive == true {
                viewModel.state = .serverManaged(email: updatedStatus.claudeEmail)
            } else {
                // Server didn't fully recover yet
                viewModel.state = .serverNeedsRecovery(email: status.claudeEmail)
            }
        } catch APIError.serverRefreshActive {
            // Server took over between status check and deposit
            logger.info("Server refresh became active during recovery deposit")
            viewModel.state = .serverManaged(email: nil)
        } catch APIError.badRequest(let msg) {
            // Permanent: server rejected the payload. Don't retry — prompt re-login.
            logger.error("Recovery deposit rejected (400), not retrying: \(msg)")
            viewModel.state = .tokenExpired
        } catch APIError.unauthorized {
            if let newSessionToken = await APIClient.shared.login(firebaseToken: eluuCreds.firebaseToken) {
                logger.info("Session expired during recovery, obtained new session token — will retry next cycle")
                let refreshed = EluuCredentials(
                    firebaseToken: eluuCreds.firebaseToken,
                    email: eluuCreds.email,
                    sessionToken: newSessionToken
                )
                try? KeychainManager.shared.writeEluuCredentials(refreshed)
                viewModel.state = .serverNeedsRecovery(email: status.claudeEmail)
            } else {
                logger.warning("Session re-login failed during recovery (Firebase token likely expired)")
                viewModel.state = .authError
            }
        } catch {
            consecutiveFailures += 1
            logger.error("Recovery deposit failed (\(self.consecutiveFailures) consecutive): \(error.localizedDescription)")
            viewModel.state = .networkError(failureCount: consecutiveFailures)
        }
    }
}
