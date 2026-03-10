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

    // Claude Code results
    @State private var claudeConnected = false
    @State private var claudeEmail: String?
    @State private var claudeSubscription: String?

    private let totalSteps = 4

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
                case 3: successStep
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
                brandButton("Sign In with Google", isLoading: isLoading) {
                    signIn()
                }
                .disabled(isLoading)

                secondaryButton("Back") {
                    errorMessage = nil
                    currentStep = 0
                }
            }
        }
    }

    // MARK: - Step 3: Connect Claude Code

    private var connectClaudeStep: some View {
        VStack(spacing: 24) {
            Spacer()

            if claudeConnected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48))
                    .foregroundColor(.eluuGreen)
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: 48))
                    .foregroundColor(.eluuCream.opacity(0.6))
            }

            VStack(spacing: 12) {
                Text("Connect Claude Code")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.eluuCream)

                if claudeConnected {
                    connectedInfoCard
                } else {
                    Text("We'll read your Claude Code credentials automatically. Make sure Claude Code is installed and you've logged in with `claude auth login`.")
                        .font(.system(size: 14))
                        .foregroundColor(.eluuCreamDim)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .frame(maxWidth: 340)
                }
            }

            if let error = errorMessage {
                errorCard(message: error)
            }

            Spacer()

            VStack(spacing: 12) {
                if claudeConnected {
                    brandButton("Continue") {
                        errorMessage = nil
                        currentStep = 3
                    }
                } else {
                    brandButton("Connect", isLoading: isLoading) {
                        connectClaude()
                    }
                    .disabled(isLoading)
                }

                secondaryButton("Back") {
                    errorMessage = nil
                    claudeConnected = false
                    currentStep = 1
                }
            }
        }
    }

    // MARK: - Step 4: Success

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

    // MARK: - Connected Info Card

    private var connectedInfoCard: some View {
        VStack(spacing: 8) {
            if let email = claudeEmail {
                HStack(spacing: 6) {
                    Image(systemName: "person.circle")
                        .font(.system(size: 12))
                        .foregroundColor(.eluuGreen)
                    Text(email)
                        .font(.system(size: 13))
                        .foregroundColor(.eluuCream)
                }
            }
            if let sub = claudeSubscription {
                HStack(spacing: 6) {
                    Image(systemName: "creditcard")
                        .font(.system(size: 12))
                        .foregroundColor(.eluuGreen)
                    Text(sub)
                        .font(.system(size: 13))
                        .foregroundColor(.eluuCream)
                }
            }
            Text("Credentials found successfully")
                .font(.system(size: 12))
                .foregroundColor(.eluuGreen.opacity(0.8))
        }
        .padding(12)
        .background(Color.eluuGreen.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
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
        isLoading = true

        Task {
            do {
                let credentials = try await authManager.startAuth()
                signedInEmail = credentials.email
                isLoading = false
                currentStep = 2
            } catch {
                isLoading = false
                errorMessage = "Sign in failed. Please try again."
            }
        }
    }

    private func connectClaude() {
        errorMessage = nil
        isLoading = true

        Task {
            do {
                let creds = try KeychainManager.shared.readClaudeCodeCredentials()
                claudeConnected = true
                claudeSubscription = creds.subscriptionType
                // Claude OAuth doesn't include an email directly; use the Eluu sign-in email if available
                claudeEmail = signedInEmail
                isLoading = false
            } catch KeychainError.itemNotFound {
                isLoading = false
                errorMessage = "Claude Code not found. Please install Claude Code and run `claude auth login` first."
            } catch {
                isLoading = false
                errorMessage = "Failed to read credentials: \(error.localizedDescription)"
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
