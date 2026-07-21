import SwiftUI

// MARK: - Brand Colors

extension Color {
    static let eluuDark = Color(red: 60/255, green: 54/255, blue: 54/255)       // #3C3636
    static let eluuDarker = Color(red: 45/255, green: 40/255, blue: 40/255)     // #2D2828
    static let eluuCream = Color(red: 240/255, green: 232/255, blue: 216/255)   // #F0E8D8
    static let eluuCreamDim = Color(red: 240/255, green: 232/255, blue: 216/255).opacity(0.5)
    static let eluuGreen = Color(red: 130/255, green: 200/255, blue: 130/255)   // soft green
    static let eluuYellow = Color(red: 230/255, green: 190/255, blue: 90/255)   // warm yellow
    static let eluuRed = Color(red: 220/255, green: 100/255, blue: 100/255)     // soft red
    static let eluuOrange = Color(red: 230/255, green: 160/255, blue: 80/255)   // warm orange
}

// MARK: - Main View

struct MenuBarView: View {
    var viewModel: AppViewModel
    var authManager: AuthManager
    var syncManager: SyncManager

    @State private var secretTapCount = 0
    @State private var showEnvironmentPicker = false
    private let secretTapThreshold = 5

    // On-prem deployment
    @State private var showOnPremField = false
    @State private var onPremToken = AppEnvironment.onPremToken ?? ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerView

            // Content
            VStack(spacing: 12) {
                switch viewModel.state {
                case .notSignedIn:
                    notSignedInView
                case .noClaudeCode:
                    noClaudeCodeView
                case .syncing:
                    syncingView
                case .connected(let email, let subscription, let expiresAt, let lastSynced):
                    connectedView(email: email, subscription: subscription, expiresAt: expiresAt, lastSynced: lastSynced)
                case .tokenExpired:
                    tokenExpiredView
                case .authError:
                    authErrorView
                case .networkError(let count):
                    networkErrorView(failureCount: count)
                case .serverManaged(let email):
                    serverManagedView(email: email)
                case .serverNeedsRecovery(let email):
                    serverNeedsRecoveryView(email: email)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            
            // Footer
            footerView
        }
        .frame(width: 280)
        .background(Color.eluuDark)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onAppear {
            if let _ = try? KeychainManager.shared.readEluuCredentials() {
                syncManager.startSyncing(viewModel: viewModel)
            }
        }
    }

    // MARK: - Header

    private var headerView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image("Logo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .onTapGesture {
                        secretTapCount += 1
                        if secretTapCount >= secretTapThreshold {
                            showEnvironmentPicker.toggle()
                            secretTapCount = 0
                        }
                        // Reset after 3 seconds of no taps
                        Task {
                            try? await Task.sleep(for: .seconds(3))
                            secretTapCount = 0
                        }
                    }

                Text("Eluu Companion")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.eluuCream)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if showEnvironmentPicker {
                environmentPickerView
            }
        }
    }

    // MARK: - Environment Picker (Hidden)

    private var environmentPickerView: some View {
        VStack(spacing: 6) {
            Divider()
                .overlay(Color.eluuCream.opacity(0.1))

            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 10))
                    .foregroundColor(.eluuCreamDim)

                Text("Environment")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.eluuCreamDim)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            HStack(spacing: 6) {
                ForEach(AppEnvironment.allCases.filter { $0 != .onPrem || AppEnvironment.onPremToken != nil }, id: \.self) { env in
                    Button {
                        EnvironmentManager.shared.current = env
                        // Re-sync with new environment
                        syncManager.stopSyncing()
                        syncManager.lastDepositedExpiresAt = nil
                        syncManager.startSyncing(viewModel: viewModel)
                    } label: {
                        Text(env.displayName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(
                                EnvironmentManager.shared.current == env
                                    ? .eluuDark
                                    : .eluuCream
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                EnvironmentManager.shared.current == env
                                    ? Color.eluuCream
                                    : Color.eluuCream.opacity(0.08)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Footer

    private var footerView: some View {
        VStack(spacing: 0) {
            Divider()
                .overlay(Color.eluuCream.opacity(0.1))

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack {
                    Image(systemName: "power")
                        .font(.system(size: 11))
                    Text("Quit")
                        .font(.system(size: 12))
                }
                .foregroundColor(.eluuCreamDim)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Not Signed In

    private var notSignedInView: some View {
        VStack(spacing: 12) {
            statusCard {
                VStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .font(.system(size: 28))
                        .foregroundColor(.eluuCream.opacity(0.6))

                    Text("Sign in to sync your Claude credentials")
                        .font(.system(size: 12))
                        .foregroundColor(.eluuCreamDim)
                        .multilineTextAlignment(.center)
                }
            }

            signInSection
        }
    }

    // MARK: - Sign In (shared by signed-out and auth-error views)

    private var trimmedOnPremToken: String {
        onPremToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var signInSection: some View {
        VStack(spacing: 8) {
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
                    .font(.system(size: 11))
                    .foregroundColor(.eluuCreamDim)
                    .underline()
            }
            .buttonStyle(.plain)
        }
    }

    private var onPremTokenField: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("On-prem token (e.g. testmu)", text: $onPremToken)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.eluuCream)
                .padding(8)
                .background(Color.eluuDarker)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            if !trimmedOnPremToken.isEmpty {
                if AppEnvironment.isValidOnPremToken(trimmedOnPremToken) {
                    Text("Signs in via \(trimmedOnPremToken)-app.eluu.ai")
                        .font(.system(size: 10))
                        .foregroundColor(.eluuCreamDim)
                } else {
                    Text("Lowercase letters, numbers, hyphens only")
                        .font(.system(size: 10))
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
            do {
                _ = try await authManager.startAuth()
                syncManager.startSyncing(viewModel: viewModel)
            } catch {
                print("Auth failed: \(error)")
            }
        }
    }

    // MARK: - No Claude Code

    private var noClaudeCodeView: some View {
        VStack(spacing: 12) {
            statusCard {
                HStack(spacing: 10) {
                    statusDot(color: .eluuYellow)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Claude Code Not Found")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.eluuCream)

                        Text("Install Claude Code and run\n`claude /login` to connect.")
                            .font(.system(size: 11))
                            .foregroundColor(.eluuCreamDim)
                            .lineSpacing(2)
                    }

                    Spacer()
                }
            }

            secondaryButton("Retry") {
                Task {
                    await syncManager.performSync(viewModel: viewModel)
                }
            }
        }
    }

    // MARK: - Syncing

    private var syncingView: some View {
        statusCard {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.eluuCream)

                Text("Syncing credentials...")
                    .font(.system(size: 13))
                    .foregroundColor(.eluuCream)

                Spacer()
            }
        }
    }

    // MARK: - Connected

    private func connectedView(email: String?, subscription: String?, expiresAt: Date, lastSynced: Date) -> some View {
        VStack(spacing: 12) {
            statusCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        statusDot(color: .eluuGreen)
                        Text("Connected")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.eluuGreen)
                        Spacer()
                    }

                    if let email = email {
                        infoRow(icon: "person.circle", text: email)
                    }

                    if EnvironmentManager.shared.current == .onPrem, let token = AppEnvironment.onPremToken {
                        infoRow(icon: "building.2", text: "On-prem: \(token)")
                    }

                    if let subscription = subscription {
                        infoRow(icon: "creditcard", text: subscription.capitalized)
                    }

                    infoRow(icon: "clock", text: "Expires \(expiresAt, style: .relative)")

                    infoRow(icon: "arrow.clockwise", text: "Synced \(lastSynced, style: .relative)")
                }
            }

            HStack(spacing: 8) {
                secondaryButton("Sync Now") {
                    syncManager.lastDepositedExpiresAt = nil
                    Task {
                        await syncManager.performSync(viewModel: viewModel)
                    }
                }

                secondaryButton("Sign Out", role: .destructive) {
                    syncManager.stopSyncing()
                    syncManager.lastDepositedExpiresAt = nil
                    syncManager.consecutiveFailures = 0
                    authManager.signOut()
                    viewModel.state = .notSignedIn
                }
            }
        }
    }

    // MARK: - Token Expired

    private var tokenExpiredView: some View {
        VStack(spacing: 12) {
            statusCard {
                HStack(spacing: 10) {
                    statusDot(color: .eluuYellow)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Token Expired")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.eluuYellow)

                        Text("Run `claude /login` in your terminal to refresh.")
                            .font(.system(size: 11))
                            .foregroundColor(.eluuCreamDim)
                    }

                    Spacer()
                }
            }

            secondaryButton("Retry") {
                Task {
                    await syncManager.performSync(viewModel: viewModel)
                }
            }
        }
    }

    // MARK: - Auth Error

    private var authErrorView: some View {
        VStack(spacing: 12) {
            statusCard {
                HStack(spacing: 10) {
                    statusDot(color: .eluuRed)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Session Expired")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.eluuRed)

                        Text("Please sign in again.")
                            .font(.system(size: 11))
                            .foregroundColor(.eluuCreamDim)
                    }

                    Spacer()
                }
            }

            signInSection
        }
    }

    // MARK: - Network Error

    private func networkErrorView(failureCount: Int) -> some View {
        VStack(spacing: 12) {
            statusCard {
                HStack(spacing: 10) {
                    statusDot(color: .eluuOrange)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connection Issue")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.eluuOrange)

                        Text("\(failureCount) failed attempts. Retrying...")
                            .font(.system(size: 11))
                            .foregroundColor(.eluuCreamDim)
                    }

                    Spacer()
                }
            }

            secondaryButton("Retry Now") {
                Task {
                    await syncManager.performSync(viewModel: viewModel)
                }
            }
        }
    }

    // MARK: - Server Managed

    private func serverManagedView(email: String?) -> some View {
        VStack(spacing: 12) {
            statusCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        statusDot(color: .eluuGreen)
                        Text("Managed by Server")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.eluuGreen)
                        Spacer()
                    }

                    if let email = email {
                        infoRow(icon: "person.circle", text: email)
                    }

                    Text("Server-side refresh is active. Your token is being refreshed automatically.")
                        .font(.system(size: 11))
                        .foregroundColor(.eluuCreamDim)
                        .lineSpacing(2)

                    cloudSyncBadge
                }
            }

            secondaryButton("Sign Out", role: .destructive) {
                syncManager.stopSyncing()
                syncManager.lastDepositedExpiresAt = nil
                syncManager.consecutiveFailures = 0
                authManager.signOut()
                viewModel.state = .notSignedIn
            }
        }
    }

    // MARK: - Server Needs Recovery

    private func serverNeedsRecoveryView(email: String?) -> some View {
        VStack(spacing: 12) {
            statusCard {
                HStack(spacing: 10) {
                    statusDot(color: .eluuOrange)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connection Lost")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.eluuOrange)

                        if let email = email {
                            Text(email)
                                .font(.system(size: 11))
                                .foregroundColor(.eluuCreamDim)
                        }

                        Text("Your Claude Code connection expired after multiple retry attempts.")
                            .font(.system(size: 11))
                            .foregroundColor(.eluuCreamDim)
                            .lineSpacing(2)
                    }

                    Spacer()
                }
            }

            HStack(spacing: 8) {
                secondaryButton("Reconnect") {
                    Task {
                        await syncManager.performSync(viewModel: viewModel)
                    }
                }

                secondaryButton("Sign Out", role: .destructive) {
                    syncManager.stopSyncing()
                    syncManager.lastDepositedExpiresAt = nil
                    syncManager.consecutiveFailures = 0
                    authManager.signOut()
                    viewModel.state = .notSignedIn
                }
            }
        }
    }

    // MARK: - Cloud Sync Badge

    private var cloudSyncBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: "cloud.fill")
                .font(.system(size: 10))
                .foregroundColor(.eluuGreen)

            Text("Cloud sync enabled")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.eluuGreen.opacity(0.9))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.eluuGreen.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    // MARK: - Reusable Components

    private func statusCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.eluuDarker)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func statusDot(color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .shadow(color: color.opacity(0.5), radius: 4)
    }

    private func infoRow(icon: String, text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundColor(.eluuCreamDim)
                .frame(width: 14)

            Text(text)
                .font(.system(size: 11))
                .foregroundColor(.eluuCreamDim)
        }
    }

    private func infoRow(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundColor(.eluuCreamDim)
                .frame(width: 14)

            Text(text)
                .font(.system(size: 11))
                .foregroundColor(.eluuCreamDim)
        }
    }

    private func brandButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.eluuDark)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.eluuCream)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(role == .destructive ? .eluuRed : .eluuCream)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Color.eluuCream.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}
