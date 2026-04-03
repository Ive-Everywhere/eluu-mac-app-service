# Claude Code Auto-Install & Traveller Mode Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Automate Claude Code CLI installation, OAuth login, and credential polling during onboarding, plus add a Traveller Mode opt-in step.

**Architecture:** New `ClaudeCodeInstaller` state machine handles detect/install/login/poll. SetupView gains a dynamic step 3 that renders based on installer state, plus a new step 4 for Traveller Mode. APIClient gets one new endpoint.

**Tech Stack:** Swift/SwiftUI, Foundation Process API, macOS Keychain

---

## File Structure

| File | Action | Responsibility |
|------|--------|---------------|
| `Eluu AI/Managers/ClaudeCodeInstaller.swift` | Create | State machine: detect CLI, install via curl, trigger `claude auth login`, poll keychain |
| `Eluu AI/Services/APIClient.swift` | Modify | Add `enableServerRefresh(authToken:)` + request/response types |
| `Eluu AI/Views/SetupView.swift` | Modify | Rework step 3 to observe `ClaudeCodeInstaller`, add step 4 (Traveller Mode), `totalSteps` → 5 |

---

## Chunk 1: APIClient — enableServerRefresh endpoint

### Task 1: Add server refresh types and method to APIClient

**Files:**
- Modify: `Eluu AI/Services/APIClient.swift`

- [ ] **Step 1: Add request/response types after `ConnectionStatus`**

Add at line 69 (after `ConnectionStatus` closing brace):

```swift
struct ServerRefreshRequest: Encodable {
    let enabled: Bool
}

struct ServerRefreshResult: Decodable {
    let serverRefreshEnabled: Bool
    let takenOver: Bool
}
```

- [ ] **Step 2: Add `enableServerRefresh` method to `APIClient`**

Add after the `getStatus` method (after line 188):

```swift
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
```

- [ ] **Step 3: Build to verify compilation**

Run: `xcodebuild build -scheme "Eluu AI" -destination "platform=macOS" -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add "Eluu AI/Services/APIClient.swift"
git commit -m "feat: add enableServerRefresh API endpoint for Traveller Mode"
```

---

## Chunk 2: ClaudeCodeInstaller state machine

### Task 2: Create ClaudeCodeInstaller with state enum and detection

**Files:**
- Create: `Eluu AI/Managers/ClaudeCodeInstaller.swift`

- [ ] **Step 1: Create the file with state enum and class skeleton**

```swift
import Foundation
import Observation
import os

private let logger = Logger(subsystem: "ai.eluu.companion", category: "ClaudeCodeInstaller")

enum InstallerState: Equatable {
    case idle
    case checking
    case credentialsFound(ClaudeOAuthData)
    case notInstalled
    case installing
    case installFailed(String)
    case installed(claudePath: String)
    case launchingLogin
    case pollingForCredentials
    case loginFailed(String)
    case completed(ClaudeOAuthData)
    case cancelled

    static func == (lhs: InstallerState, rhs: InstallerState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle),
             (.checking, .checking),
             (.notInstalled, .notInstalled),
             (.installing, .installing),
             (.launchingLogin, .launchingLogin),
             (.pollingForCredentials, .pollingForCredentials),
             (.cancelled, .cancelled):
            return true
        case (.credentialsFound(let a), .credentialsFound(let b)):
            return a.expiresAt == b.expiresAt
        case (.installFailed(let a), .installFailed(let b)):
            return a == b
        case (.installed(let a), .installed(let b)):
            return a == b
        case (.loginFailed(let a), .loginFailed(let b)):
            return a == b
        case (.completed(let a), .completed(let b)):
            return a.expiresAt == b.expiresAt
        default:
            return false
        }
    }
}

@MainActor
@Observable
final class ClaudeCodeInstaller {
    var state: InstallerState = .idle
    var installLog: String = ""

    private var runningProcess: Process?
    private var pollingTask: Task<Void, Never>?
    private var detectedClaudePath: String?

    // MARK: - Detection

    func startCheck() {
        state = .checking
        logger.info("Starting Claude Code detection")

        // 1. Try keychain first
        do {
            let creds = try KeychainManager.shared.readClaudeCodeCredentials()
            if !creds.isExpired {
                logger.info("Found valid credentials in keychain")
                state = .credentialsFound(creds)
                return
            } else {
                logger.info("Found expired credentials — will prompt for re-login")
            }
        } catch {
            logger.info("No keychain credentials: \(error.localizedDescription)")
        }

        // 2. Check hardcoded paths (fast, safe on MainActor)
        if let path = findClaudeBinaryFast() {
            logger.info("Found claude binary at \(path)")
            detectedClaudePath = path
            state = .installed(claudePath: path)
            return
        }

        // 3. Fallback: `which claude` via login shell (runs off MainActor to avoid blocking)
        Task.detached { [weak self] in
            let path = Self.whichClaude()
            await MainActor.run {
                guard let self, case .checking = self.state else { return }
                if let path {
                    logger.info("Found claude via which: \(path)")
                    self.detectedClaudePath = path
                    self.state = .installed(claudePath: path)
                } else {
                    logger.info("Claude Code not found")
                    self.state = .notInstalled
                }
            }
        }
    }

    /// Check hardcoded paths only (no Process spawn, safe on MainActor).
    private func findClaudeBinaryFast() -> String? {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(homeDir)/.claude/bin/claude",
            "/usr/local/bin/claude",
            "/opt/homebrew/bin/claude"
        ]

        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Find claude binary via any method (hardcoded paths + which fallback).
    /// Called from detached tasks (install verification, login fallback).
    nonisolated private static func whichClaude() -> String? {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(homeDir)/.claude/bin/claude",
            "/usr/local/bin/claude",
            "/opt/homebrew/bin/claude"
        ]

        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "which claude"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let path = output, !path.isEmpty {
                    return path
                }
            }
        } catch {
            // which claude fallback failed — will return nil
        }

        return nil
    }

    // MARK: - Installation

    func install() {
        state = .installing
        installLog = ""
        logger.info("Starting Claude Code installation")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "curl -fsSL https://claude.ai/install.sh | sh"]

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        // Real-time stdout capture
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if let str = String(data: data, encoding: .utf8), !str.isEmpty {
                Task { @MainActor [weak self] in
                    self?.installLog += str
                }
            }
        }

        // Real-time stderr capture
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if let str = String(data: data, encoding: .utf8), !str.isEmpty {
                Task { @MainActor [weak self] in
                    self?.installLog += str
                }
            }
        }

        runningProcess = process

        Task.detached { [weak self] in
            do {
                try process.run()
                process.waitUntilExit()

                // Clean up handlers
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil

                let exitCode = process.terminationStatus

                await MainActor.run {
                    guard let self, self.state == .installing else { return }
                    self.runningProcess = nil

                    if exitCode == 0 {
                        // Verify binary exists (use fast check since we're on MainActor)
                        if let path = self.findClaudeBinaryFast() {
                            logger.info("Installation successful, binary at \(path)")
                            self.detectedClaudePath = path
                            self.state = .installed(claudePath: path)
                        } else {
                            logger.error("Install exited 0 but binary not found")
                            self.state = .installFailed("Installation completed but claude binary not found. Try installing manually.")
                        }
                    } else {
                        logger.error("Installation failed with exit code \(exitCode)")
                        self.state = .installFailed("Installation failed (exit code \(exitCode)). Check the log above.")
                    }
                }
            } catch {
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil

                await MainActor.run {
                    guard let self, self.state == .installing else { return }
                    self.runningProcess = nil
                    logger.error("Failed to start install process: \(error.localizedDescription)")
                    self.state = .installFailed("Failed to start installation: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Login + Polling

    func login() {
        // Guard against re-entrancy (onAppear can fire multiple times)
        switch state {
        case .installed, .loginFailed: break  // allowed to start login
        default: return  // already logging in, polling, or completed
        }

        guard let claudePath = detectedClaudePath ?? findClaudeBinaryFast() else {
            state = .loginFailed("Claude binary not found")
            return
        }

        state = .launchingLogin
        logger.info("Launching claude auth login")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: claudePath)
        process.arguments = ["auth", "login"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        runningProcess = process

        // Start polling immediately alongside login process
        startPolling()

        Task.detached { [weak self] in
            do {
                try process.run()
                process.waitUntilExit()
                let exitCode = process.terminationStatus

                await MainActor.run {
                    guard let self else { return }
                    self.runningProcess = nil

                    if exitCode != 0 {
                        logger.warning("claude auth login exited with code \(exitCode)")
                        // Only show error if we haven't already found creds via polling
                        if case .pollingForCredentials = self.state {
                            self.stopPolling()
                            self.state = .loginFailed("Login failed (exit code \(exitCode)). Please try again.")
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.runningProcess = nil
                    logger.error("Failed to start login process: \(error.localizedDescription)")
                    self.stopPolling()
                    self.state = .loginFailed("Failed to start login: \(error.localizedDescription)")
                }
            }
        }

        // Transition to polling state after a brief moment for the browser to open
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if case .launchingLogin = state {
                state = .pollingForCredentials
            }
        }
    }

    private func startPolling() {
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { break }

                do {
                    let creds = try KeychainManager.shared.readClaudeCodeCredentials()
                    if !creds.isExpired {
                        logger.info("Credentials found via polling")
                        self?.stopRunningProcess()
                        self?.state = .completed(creds)
                        return
                    }
                } catch {
                    // Not found yet — keep polling
                }
            }
        }
    }

    // MARK: - Cleanup

    func cancel() {
        logger.info("Cancelling installer")
        stopRunningProcess()
        stopPolling()
        state = .cancelled
    }

    func reset() {
        stopRunningProcess()
        stopPolling()
        installLog = ""
        state = .idle
    }

    private func stopRunningProcess() {
        if let process = runningProcess, process.isRunning {
            process.terminate()
        }
        runningProcess = nil
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }
}
```

- [ ] **Step 2: Add file to Xcode project**

The new file must be added to the Xcode project's target. Open `Eluu AI.xcodeproj/project.pbxproj` and add `ClaudeCodeInstaller.swift` to the "Eluu AI" target's Compile Sources build phase, following the same pattern as `SyncManager.swift` and `KeychainManager.swift` in the Managers group. (Alternatively, open Xcode and drag the file into the Managers group.)

- [ ] **Step 3: Build to verify compilation**

Run: `xcodebuild build -scheme "Eluu AI" -destination "platform=macOS" -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add "Eluu AI/Managers/ClaudeCodeInstaller.swift" "Eluu AI.xcodeproj/project.pbxproj"
git commit -m "feat: add ClaudeCodeInstaller state machine for detect/install/login/poll"
```

---

## Chunk 3: SetupView — Rework step 3 and add step 4

### Task 3: Update SetupView with new step flow

**Files:**
- Modify: `Eluu AI/Views/SetupView.swift`

- [ ] **Step 1: Add installer state and update totalSteps**

Replace the state declarations (lines 9-20) with:

```swift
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

private let totalSteps = 5
```

- [ ] **Step 2: Update the step switch in body**

Replace the step switch (lines 31-38) with:

```swift
switch currentStep {
case 0: welcomeStep
case 1: signInStep
case 2: connectClaudeStep
case 3: travellerModeStep
case 4: successStep
default: EmptyView()
}
```

- [ ] **Step 3: Replace the connectClaudeStep computed property**

Replace the entire `connectClaudeStep` (lines 139-196) with:

```swift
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
    case .notInstalled: return "We'll install it for you — just one click."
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
```

- [ ] **Step 4: Add the Traveller Mode step**

Add after `connectClaudeStep` and before `successStep`:

```swift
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
```

- [ ] **Step 5: Add the depositAndAdvance and enableTravellerMode actions**

Replace the existing `connectClaude()` function (lines 337-357) with:

```swift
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
```

- [ ] **Step 6: Update successStep to use new step index and add Traveller Mode to summary**

Replace the `successStep` (lines 200-242). Key changes:
- Summary card shows Traveller Mode status
- Remove the old `claudeConnected` and `claudeEmail` state vars

```swift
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
```

- [ ] **Step 7: Remove old unused code**

The following are no longer needed after the replacements above:

1. **State vars** (lines 17-19 in original, but already replaced in Step 1): `claudeConnected`, `claudeEmail`, `claudeSubscription` — these were replaced by `installer`, `claudeCredentials`, and `claudeSubscription` in the new declarations.

2. **`connectedInfoCard`** (original lines 246-275): This computed property showed the old "credentials found" card. Delete it entirely — the new `connectClaudeStep` renders its own state-based UI.

3. **`connectClaude()`** (original lines 337-357): Already replaced by `depositAndAdvance()` and `enableTravellerMode()` in Step 5.

Note: Step 1 already replaced lines 9-21 (which included the old state vars and `totalSteps`), so those are already gone. The `connectedInfoCard` at lines 246-275 is the main remaining item to delete.

- [ ] **Step 8: Build to verify compilation**

Run: `xcodebuild build -scheme "Eluu AI" -destination "platform=macOS" -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 9: Commit**

```bash
git add "Eluu AI/Views/SetupView.swift"
git commit -m "feat: rework setup wizard with auto-install flow and Traveller Mode step"
```

---

## Chunk 4: Manual testing

### Task 4: Verify the full flow

- [ ] **Step 1: Test happy path (creds already exist)**

Build and run the app. Reset setup state if needed (`defaults delete ai.eluu.companion hasCompletedSetup`). Walk through setup — step 3 should immediately show "Claude Code Connected" with subscription info.

- [ ] **Step 2: Test install path (simulate no Claude Code)**

This requires temporarily renaming `~/.claude/bin/claude` or testing on a machine without Claude Code. Verify:
- Step 3 shows "Claude Code Not Found"
- "Install Claude Code" button triggers installation with live log
- After install, auto-advances to login
- Browser opens, polling starts
- After completing OAuth in browser, creds are detected and step advances

- [ ] **Step 3: Test Traveller Mode step**

After step 3 completes, verify:
- Step 4 shows "Enable Traveller Mode" with cloud icon
- "Enable" button calls API and shows success
- "Skip for Now" advances without calling API
- Success step shows correct Traveller Mode status

- [ ] **Step 4: Test cancel and back navigation**

Verify:
- Cancel button during polling stops the process
- Back button during any state cleans up processes
- No orphan processes left running

- [ ] **Step 5: Final commit if any fixes needed**

```bash
git add -A
git commit -m "fix: address issues found during manual testing"
```
