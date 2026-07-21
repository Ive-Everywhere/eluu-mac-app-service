import SwiftUI

struct MainWindowView: View {
    var viewModel: AppViewModel
    var authManager: AuthManager
    var syncManager: SyncManager

    // On-prem deployment
    @State private var showOnPremField = false
    @State private var onPremToken = AppEnvironment.onPremToken ?? ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image("Logo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Eluu Companion")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.eluuCream)

                    Text("Claude Code credential sync")
                        .font(.system(size: 12))
                        .foregroundColor(.eluuCreamDim)
                }

                Spacer()
            }
            .padding(24)

            Divider()
                .overlay(Color.eluuCream.opacity(0.1))

            // Status content
            VStack(spacing: 16) {
                switch viewModel.state {
                case .notSignedIn:
                    notSignedInView
                case .noClaudeCode:
                    statusView(
                        icon: "terminal",
                        color: .eluuYellow,
                        title: "Claude Code Not Found",
                        message: "Install Claude Code and run `claude auth login` to connect."
                    ) {
                        actionButton("Retry") {
                            Task { await syncManager.performSync(viewModel: viewModel) }
                        }
                    }
                case .syncing:
                    HStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.eluuCream)
                        Text("Syncing credentials...")
                            .font(.system(size: 14))
                            .foregroundColor(.eluuCream)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .connected(let email, let subscription, _, let lastSynced):
                    connectedView(email: email, subscription: subscription, lastSynced: lastSynced)
                case .tokenExpired:
                    statusView(
                        icon: "clock.badge.exclamationmark",
                        color: .eluuYellow,
                        title: "Token Expired",
                        message: "Run `claude auth login` in your terminal to refresh."
                    ) {
                        actionButton("Retry") {
                            Task { await syncManager.performSync(viewModel: viewModel) }
                        }
                    }
                case .authError:
                    statusView(
                        icon: "xmark.circle",
                        color: .eluuRed,
                        title: "Session Expired",
                        message: "Please sign in again."
                    ) {
                        signInSection
                    }
                case .networkError(let count):
                    statusView(
                        icon: "wifi.exclamationmark",
                        color: .eluuOrange,
                        title: "Connection Issue",
                        message: "\(count) failed attempt\(count == 1 ? "" : "s"). Retrying automatically..."
                    ) {
                        actionButton("Retry Now") {
                            Task { await syncManager.performSync(viewModel: viewModel) }
                        }
                    }
                case .serverManaged(let email):
                    serverManagedView(email: email)
                case .serverNeedsRecovery(let email):
                    statusView(
                        icon: "exclamationmark.triangle",
                        color: .eluuOrange,
                        title: "Connection Lost",
                        message: "Your Claude Code connection expired after multiple retry attempts."
                    ) {
                        VStack(spacing: 8) {
                            if let email = email {
                                infoRow(icon: "person.circle", text: email)
                            }
                            actionButton("Reconnect") {
                                Task { await syncManager.performSync(viewModel: viewModel) }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 480, height: 600)
        .background(Color.eluuDark)
    }

    // MARK: - Not Signed In

    private var notSignedInView: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 48))
                .foregroundColor(.eluuCream.opacity(0.5))

            Text("Sign in to sync your Claude credentials")
                .font(.system(size: 14))
                .foregroundColor(.eluuCreamDim)
                .multilineTextAlignment(.center)

            signInSection
                .frame(maxWidth: 240)
            Spacer()
        }
    }

    // MARK: - Sign In (shared by signed-out and auth-error views)

    private var trimmedOnPremToken: String {
        onPremToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var signInSection: some View {
        VStack(spacing: 10) {
            if showOnPremField {
                onPremTokenField
            }

            brandButton("Sign in to Eluu") {
                startSignIn()
            }

            Button {
                showOnPremField.toggle()
            } label: {
                Text(showOnPremField ? "Use eluu.ai instead" : "Using an on-premise deployment?")
                    .font(.system(size: 12))
                    .foregroundColor(.eluuCreamDim)
                    .underline()
            }
            .buttonStyle(.plain)
        }
    }

    private var onPremTokenField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("On-prem token (e.g. testmu)", text: $onPremToken)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(.eluuCream)
                .padding(10)
                .background(Color.eluuDarker)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            if !trimmedOnPremToken.isEmpty {
                if AppEnvironment.isValidOnPremToken(trimmedOnPremToken) {
                    Text("Signs in via \(trimmedOnPremToken)-app.eluu.ai")
                        .font(.system(size: 11))
                        .foregroundColor(.eluuCreamDim)
                } else {
                    Text("Lowercase letters, numbers, hyphens only")
                        .font(.system(size: 11))
                        .foregroundColor(.eluuOrange)
                }
            }
        }
    }

    private func startSignIn() {
        // Route auth to the on-prem deployment when a token is entered;
        // otherwise make sure we're not still pinned to one.
        if showOnPremField, !trimmedOnPremToken.isEmpty {
            guard AppEnvironment.isValidOnPremToken(trimmedOnPremToken) else { return }
            EnvironmentManager.shared.activateOnPrem(token: trimmedOnPremToken)
        } else {
            EnvironmentManager.shared.resetIfOnPrem()
        }

        Task {
            _ = try? await authManager.startAuth()
            syncManager.startSyncing(viewModel: viewModel)
        }
    }

    // MARK: - Connected

    private func connectedView(email: String?, subscription: String?, lastSynced: Date) -> some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundColor(.eluuGreen)

            Text("Connected")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.eluuGreen)

            VStack(spacing: 10) {
                if let email = email {
                    infoRow(icon: "person.circle", text: email)
                }
                if let sub = subscription {
                    infoRow(icon: "creditcard", text: sub.capitalized)
                }
                infoRow(icon: "arrow.clockwise", text: "Synced \(lastSynced.formatted(.relative(presentation: .named)))")
            }
            .padding(16)
            .background(Color.eluuDarker)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 12) {
                actionButton("Sync Now") {
                    syncManager.lastDepositedExpiresAt = nil
                    Task { await syncManager.performSync(viewModel: viewModel) }
                }
                actionButton("Sign Out", destructive: true) {
                    syncManager.stopSyncing()
                    syncManager.lastDepositedExpiresAt = nil
                    syncManager.consecutiveFailures = 0
                    authManager.signOut()
                    viewModel.state = .notSignedIn
                }
            }
            .frame(maxWidth: 300)

            Spacer()
        }
    }

    // MARK: - Server Managed

    private func serverManagedView(email: String?) -> some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundColor(.eluuGreen)

            Text("Managed by Server")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.eluuGreen)

            VStack(spacing: 10) {
                if let email = email {
                    infoRow(icon: "person.circle", text: email)
                }

                HStack(spacing: 6) {
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.eluuGreen)
                    Text("Server-side refresh active")
                        .font(.system(size: 13))
                        .foregroundColor(.eluuGreen.opacity(0.9))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.eluuGreen.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                Text("Your token is being refreshed automatically.")
                    .font(.system(size: 12))
                    .foregroundColor(.eluuCreamDim)
            }
            .padding(16)
            .background(Color.eluuDarker)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            actionButton("Sign Out", destructive: true) {
                syncManager.stopSyncing()
                syncManager.lastDepositedExpiresAt = nil
                syncManager.consecutiveFailures = 0
                authManager.signOut()
                viewModel.state = .notSignedIn
            }
            .frame(maxWidth: 200)

            Spacer()
        }
    }

    // MARK: - Generic Status View

    private func statusView<Actions: View>(
        icon: String,
        color: Color,
        title: String,
        message: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 48))
                .foregroundColor(color)

            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(color)

            Text(message)
                .font(.system(size: 13))
                .foregroundColor(.eluuCreamDim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            actions()
                .frame(maxWidth: 240)

            Spacer()
        }
    }

    // MARK: - Reusable Components

    private func infoRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(.eluuCreamDim)
                .frame(width: 16)
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.eluuCreamDim)
            Spacer()
        }
    }

    private func brandButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.eluuDark)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.eluuCream)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func actionButton(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(destructive ? .eluuRed : .eluuCream)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.eluuCream.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}
