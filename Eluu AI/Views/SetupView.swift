import SwiftUI

struct SetupView: View {
    var viewModel: AppViewModel
    var authManager: AuthManager
    var syncManager: SyncManager
    var onComplete: () -> Void

    @State private var currentStep = 0
    @State private var isLoading = false
    @State private var errorMessage: String?

    // Auth results
    @State private var signedInEmail: String?

    // Claude Code installer
    @State private var installer = ClaudeCodeInstaller()

    // Claude Code results (kept for deposit + success summary)
    @State private var claudeCredentials: ClaudeOAuthData?
    @State private var claudeSubscription: String?

    // Traveller Mode
    @State private var travellerEnabled = false

    // On-prem deployment
    @State private var showOnPremField = false
    @State private var onPremToken = AppEnvironment.onPremToken ?? ""

    private let totalSteps = 5

    var body: some View {
        VStack(spacing: 0) {
            // Progress indicator
            progressBar
                .padding(.top, 24)
                .padding(.horizontal, 40)

            // Step content
            Group {
                switch currentStep {
                case 0: welcomeStep
                case 1: signInStep
                case 2: connectClaudeStep
                case 3: travellerModeStep
                case 4: successStep
                default: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.vertical, 24)
        }
        .frame(width: 480, height: 600)
        .background(Color.eluuDark)
    }

    // MARK: - Progress Bar

    private var progressBar: some View {
        HStack(spacing: 8) {
            ForEach(0..<totalSteps, id: \.self) { step in
                Capsule()
                    .fill(step <= currentStep ? Color.eluuCream : Color.eluuCream.opacity(0.15))
                    .frame(height: 4)
                    .animation(.easeInOut(duration: 0.3), value: currentStep)
            }
        }
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 24) {
            Spacer()

            Image("Logo")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 16))

            VStack(spacing: 12) {
                Text("Welcome to Eluu")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(.eluuCream)

                Text("Sync your Claude Code credentials to Eluu for team sharing and server-side refresh.")
                    .font(.system(size: 14))
                    .foregroundColor(.eluuCreamDim)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 340)
            }

            Spacer()

            brandButton("Get Started") {
                currentStep = 1
            }
        }
    }

    // MARK: - Step 2: Sign In

    private var signInStep: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "person.crop.circle")
                .font(.system(size: 48))
                .foregroundColor(.eluuCream.opacity(0.6))

            VStack(spacing: 12) {
                Text("Sign in to Eluu")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.eluuCream)

                Text("Sign in with your Google account to connect your credentials with your team.")
                    .font(.system(size: 14))
                    .foregroundColor(.eluuCreamDim)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 340)
            }

            if let error = errorMessage {
                errorCard(message: error)
            }

            Spacer()

            VStack(spacing: 12) {
                if showOnPremField {
                    onPremTokenField
                }

                brandButton("Sign In with Google", isLoading: isLoading) {
                    signIn()
                }
                .disabled(isLoading)

                Button {
                    showOnPremField.toggle()
                } label: {
                    Text(showOnPremField ? "Use eluu.ai instead" : "Using an on-premise deployment?")
                        .font(.system(size: 12))
                        .foregroundColor(.eluuCreamDim)
                        .underline()
                }
                .buttonStyle(.plain)

                secondaryButton("Back") {
                    errorMessage = nil
                    currentStep = 0
                }
            }
        }
    }

    // MARK: - On-Prem Token Field

    private var trimmedOnPremToken: String {
        onPremToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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
                    Text("Will sign in via \(trimmedOnPremToken)-app.eluu.ai")
                        .font(.system(size: 11))
                        .foregroundColor(.eluuCreamDim)
                } else {
                    Text("Use lowercase letters, numbers and hyphens only")
                        .font(.system(size: 11))
                        .foregroundColor(.eluuOrange)
                }
            }
        }
    }

    // MARK: - Step 3: Connect Claude Code

    private var connectClaudeStep: some View {
        VStack(spacing: 24) {
            Spacer()

            // Icon based on installer state
            Group {
                switch installer.state {
                case .credentialsFound, .completed:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundColor(.eluuGreen)
                case .installFailed, .loginFailed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 48))
                        .foregroundColor(.eluuOrange)
                case .notInstalled:
                    Image(systemName: "terminal")
                        .font(.system(size: 48))
                        .foregroundColor(.eluuCream.opacity(0.6))
                default:
                    ProgressView()
                        .controlSize(.large)
                }
            }

            // Text based on installer state
            VStack(spacing: 12) {
                Text(connectClaudeTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.eluuCream)

                Text(connectClaudeSubtitle)
                    .font(.system(size: 14))
                    .foregroundColor(.eluuCreamDim)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 340)
            }

            // Install log (only during/after install)
            if !installer.installLog.isEmpty {
                installLogView
            }

            if let error = errorMessage {
                errorCard(message: error)
            }

            Spacer()

            // Actions based on installer state
            VStack(spacing: 12) {
                switch installer.state {
                case .credentialsFound:
                    brandButton("Continue") {
                        depositAndAdvance()
                    }
                case .completed:
                    brandButton("Continue") {
                        depositAndAdvance()
                    }
                case .notInstalled:
                    brandButton("Install Claude Code") {
                        installer.install()
                    }
                case .installed:
                    // Auto-advance to login
                    Color.clear.onAppear {
                        installer.login()
                    }
                case .installFailed:
                    brandButton("Retry Installation") {
                        installer.install()
                    }
                    secondaryButton("Install Manually") {
                        NSWorkspace.shared.open(URL(string: "https://docs.anthropic.com/en/docs/claude-code/getting-started")!)
                    }
                case .loginFailed:
                    brandButton("Retry Login") {
                        installer.login()
                    }
                case .pollingForCredentials:
                    secondaryButton("Cancel") {
                        installer.cancel()
                        installer.state = .notInstalled
                    }
                default:
                    EmptyView()
                }

                if case .credentialsFound = installer.state {} else
                if case .completed = installer.state {} else {
                    secondaryButton("Back") {
                        installer.cancel()
                        currentStep = 1
                    }
                }
            }
        }
        .onAppear {
            if case .idle = installer.state {
                installer.startCheck()
            }
        }
    }

    private var connectClaudeTitle: String {
        switch installer.state {
        case .checking: return "Checking for Claude Code..."
        case .credentialsFound: return "Claude Code Connected"
        case .notInstalled: return "Claude Code Not Found"
        case .installing: return "Installing Claude Code..."
        case .installFailed: return "Installation Failed"
        case .installed: return "Claude Code Installed"
        case .launchingLogin: return "Opening Browser..."
        case .pollingForCredentials: return "Waiting for Login..."
        case .loginFailed: return "Login Failed"
        case .completed: return "Claude Code Connected"
        case .idle, .cancelled: return "Connect Claude Code"
        }
    }

    private var connectClaudeSubtitle: String {
        switch installer.state {
        case .checking: return "Looking for Claude Code on your system..."
        case .credentialsFound(let creds):
            return creds.subscriptionType ?? "Credentials found successfully"
        case .notInstalled: return "We need to install Claude Code locally to authenticate. You will be prompted to login."
        case .installing: return "This may take a moment..."
        case .installFailed(let msg): return msg
        case .installed: return "Now let's log you in..."
        case .launchingLogin: return "Opening your browser for authentication..."
        case .pollingForCredentials: return "Complete the login in your browser."
        case .loginFailed(let msg): return msg
        case .completed(let creds):
            return creds.subscriptionType ?? "Credentials found successfully"
        case .idle, .cancelled: return "Connect your Claude Code credentials."
        }
    }

    private var installLogView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(installer.installLog)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.eluuCream.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id("logBottom")
            }
            .frame(maxHeight: 120)
            .padding(10)
            .background(Color.black.opacity(0.3))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onChange(of: installer.installLog) {
                proxy.scrollTo("logBottom", anchor: .bottom)
            }
        }
    }

    // MARK: - Step 4: Traveller Mode

    private var travellerModeStep: some View {
        VStack(spacing: 24) {
            Spacer()

            if travellerEnabled {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48))
                    .foregroundColor(.eluuGreen)
            } else {
                Image(systemName: "cloud")
                    .font(.system(size: 48))
                    .foregroundColor(.eluuCream.opacity(0.6))
            }

            VStack(spacing: 12) {
                Text(travellerEnabled ? "Traveller Mode Enabled" : "Enable Traveller Mode")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.eluuCream)

                Text(travellerEnabled
                     ? "Your tokens will be refreshed in the cloud automatically."
                     : "Let Eluu refresh your Claude tokens in the cloud. You can close this app and your credentials will stay fresh automatically.")
                    .font(.system(size: 14))
                    .foregroundColor(.eluuCreamDim)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 340)
            }

            if let error = errorMessage {
                errorCard(message: error)
            }

            Spacer()

            VStack(spacing: 12) {
                if travellerEnabled {
                    brandButton("Continue") {
                        currentStep = 4
                    }
                } else {
                    brandButton("Enable Traveller Mode", isLoading: isLoading) {
                        enableTravellerMode()
                    }
                    .disabled(isLoading)

                    secondaryButton("Skip for Now") {
                        errorMessage = nil
                        currentStep = 4
                    }
                }
            }
        }
    }

    // MARK: - Step 5: Success

    private var successStep: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundColor(.eluuGreen)

            VStack(spacing: 12) {
                Text("You're all set!")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(.eluuCream)

                Text("Eluu will keep your credentials synced in the background. You can access settings from the menu bar icon anytime.")
                    .font(.system(size: 14))
                    .foregroundColor(.eluuCreamDim)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 340)
            }

            // Summary card
            VStack(spacing: 10) {
                if let email = signedInEmail {
                    summaryRow(icon: "person.circle", label: "Signed in as", value: email)
                }
                if let sub = claudeSubscription {
                    summaryRow(icon: "creditcard", label: "Subscription", value: sub)
                }
                summaryRow(icon: "arrow.triangle.2.circlepath", label: "Auto-sync", value: "Enabled")
                summaryRow(
                    icon: "cloud",
                    label: "Traveller Mode",
                    value: travellerEnabled ? "Enabled" : "Disabled"
                )
            }
            .padding(16)
            .background(Color.eluuDarker)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            Spacer()

            brandButton("Get Started") {
                syncManager.startSyncing(viewModel: viewModel)
                onComplete()
            }
        }
    }

    // MARK: - Summary Row

    private func summaryRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(.eluuCreamDim)
                .frame(width: 16)

            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.eluuCreamDim)

            Spacer()

            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.eluuCream)
        }
    }

    // MARK: - Error Card

    private func errorCard(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(.eluuOrange)

            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.eluuOrange)
                .multilineTextAlignment(.leading)

            Spacer()
        }
        .padding(12)
        .background(Color.eluuOrange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Actions

    private func signIn() {
        errorMessage = nil

        // Route auth to the on-prem deployment when a token is entered;
        // otherwise make sure we're not still pinned to one.
        if showOnPremField, !trimmedOnPremToken.isEmpty {
            guard AppEnvironment.isValidOnPremToken(trimmedOnPremToken) else {
                errorMessage = "Invalid on-prem token. Use lowercase letters, numbers and hyphens."
                return
            }
            EnvironmentManager.shared.activateOnPrem(token: trimmedOnPremToken)
        } else {
            EnvironmentManager.shared.resetIfOnPrem()
        }

        isLoading = true

        // Skip auth if credentials already exist (e.g., user reset onboarding) —
        // but not when targeting on-prem, whose API won't accept old credentials.
        if EnvironmentManager.shared.current != .onPrem,
           let existing = try? KeychainManager.shared.readEluuCredentials() {
            signedInEmail = existing.email
            isLoading = false
            currentStep = 2
            return
        }

        Task {
            do {
                let credentials = try await authManager.startAuth()
                signedInEmail = credentials.email
                isLoading = false
                currentStep = 2
            } catch {
                isLoading = false
                errorMessage = "Sign in failed: \(error)"
            }
        }
    }

    private func depositAndAdvance() {
        let creds: ClaudeOAuthData
        switch installer.state {
        case .credentialsFound(let c): creds = c
        case .completed(let c): creds = c
        default: return
        }

        claudeCredentials = creds
        claudeSubscription = creds.subscriptionType
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let eluuCreds = try KeychainManager.shared.readEluuCredentials()
                try await APIClient.shared.deposit(
                    accessToken: creds.accessToken,
                    refreshToken: creds.refreshToken,
                    expiresAt: creds.expiresAt,
                    email: eluuCreds.email,
                    authToken: eluuCreds.authToken
                )
                isLoading = false
                currentStep = 3
            } catch {
                isLoading = false
                errorMessage = "Failed to sync credentials: \(error.localizedDescription)"
            }
        }
    }

    private func enableTravellerMode() {
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let eluuCreds = try KeychainManager.shared.readEluuCredentials()
                try await APIClient.shared.enableServerRefresh(authToken: eluuCreds.authToken)
                travellerEnabled = true
                isLoading = false
                // Auto-advance after brief pause
                try? await Task.sleep(for: .seconds(1))
                currentStep = 4
            } catch {
                isLoading = false
                errorMessage = "Failed to enable Traveller Mode: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Reusable Buttons

    private func brandButton(_ title: String, isLoading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.eluuDark)
                }
                Text(isLoading ? "Please wait..." : title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.eluuDark)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.eluuCream)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.eluuCream)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.eluuCream.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}
