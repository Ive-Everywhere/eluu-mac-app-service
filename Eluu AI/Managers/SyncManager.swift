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

    /// Perform a single sync: read Keychain -> deposit to API.
    func performSync(viewModel: AppViewModel) async {
        logger.info("Starting sync cycle")

        // 1. Read Firebase token
        let eluuCreds: EluuCredentials
        do {
            eluuCreds = try KeychainManager.shared.readEluuCredentials()
        } catch {
            logger.warning("No Eluu credentials found: \(error.localizedDescription)")
            viewModel.state = .notSignedIn
            stopSyncing()
            return
        }

        // 2. Read Claude Code credentials
        let claudeCreds: ClaudeOAuthData
        do {
            claudeCreds = try KeychainManager.shared.readClaudeCodeCredentials()
        } catch KeychainError.accessDenied {
            logger.warning("Keychain access denied for Claude Code credentials")
            viewModel.state = .keychainDenied
            return
        } catch {
            logger.warning("No Claude Code credentials found: \(error.localizedDescription)")
            viewModel.state = .noClaudeCode
            return
        }

        // 3. Check if token is expired
        if claudeCreds.isExpired {
            logger.info("Claude token expired at \(claudeCreds.expiresAtDate)")
            viewModel.state = .tokenExpired
            return
        }

        // 4. Skip deposit if expiresAt hasn't changed
        if claudeCreds.expiresAt == lastDepositedExpiresAt {
            logger.debug("Token unchanged, skipping deposit")
            viewModel.state = .connected(
                email: eluuCreds.email,
                expiresAt: claudeCreds.expiresAtDate,
                lastSynced: lastSyncedAt ?? Date()
            )
            return
        }

        // 5. Deposit
        logger.info("Depositing credentials to API")
        viewModel.state = .syncing

        do {
            try await APIClient.shared.deposit(
                accessToken: claudeCreds.accessToken,
                refreshToken: claudeCreds.refreshToken,
                expiresAt: claudeCreds.expiresAt,
                email: eluuCreds.email,
                firebaseToken: eluuCreds.firebaseToken
            )

            logger.info("Deposit successful")
            lastDepositedExpiresAt = claudeCreds.expiresAt
            lastSyncedAt = Date()
            consecutiveFailures = 0

            viewModel.state = .connected(
                email: eluuCreds.email,
                expiresAt: claudeCreds.expiresAtDate,
                lastSynced: Date()
            )

            // Fetch status to check if server refresh is enabled
            if let status = try? await APIClient.shared.getStatus(firebaseToken: eluuCreds.firebaseToken) {
                viewModel.serverRefreshEnabled = status.serverRefreshEnabled ?? false
            }
        } catch let error as APIError {
            logger.error("API error during deposit: \(error.localizedDescription)")
            switch error {
            case .unauthorized:
                logger.warning("Firebase token unauthorized, clearing credentials")
                KeychainManager.shared.deleteEluuCredentials()
                viewModel.state = .authError
                stopSyncing()
            case .rateLimited:
                // Restore previous connected state if we had a successful sync before,
                // otherwise show network error so UI isn't stuck on "Syncing..."
                if let lastSynced = lastSyncedAt {
                    let email = try? KeychainManager.shared.readEluuCredentials().email
                    viewModel.state = .connected(
                        email: email,
                        expiresAt: claudeCreds.expiresAtDate,
                        lastSynced: lastSynced
                    )
                } else {
                    viewModel.state = .networkError(failureCount: 1)
                }
            default:
                consecutiveFailures += 1
                logger.warning("Deposit failed (\(self.consecutiveFailures) consecutive): \(error.localizedDescription)")
                viewModel.state = .networkError(failureCount: consecutiveFailures)
            }
        } catch {
            consecutiveFailures += 1
            logger.error("Unexpected error during deposit (\(self.consecutiveFailures) consecutive): \(error.localizedDescription)")
            viewModel.state = .networkError(failureCount: consecutiveFailures)
        }
    }
}
