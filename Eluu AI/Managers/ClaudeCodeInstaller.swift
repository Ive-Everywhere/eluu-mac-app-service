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

    #if DEBUG
    /// Set via launch argument `--force-install-flow` to skip detection and test the install UI.
    private var forceInstallFlow: Bool {
        ProcessInfo.processInfo.arguments.contains("--force-install-flow")
    }
    #endif

    // MARK: - Detection

    func startCheck() {
        state = .checking
        logger.info("Starting Claude Code detection")

        #if DEBUG
        if forceInstallFlow {
            logger.info("DEBUG: forcing install flow via launch argument")
            state = .notInstalled
            return
        }
        #endif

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
            let path = ClaudeCodeInstaller.whichClaude()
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

    /// All known absolute install locations for the `claude` binary, across every
    /// install method. Checked via `FileManager` so detection does NOT depend on the
    /// process PATH — GUI apps launched from Finder/Dock don't inherit the user's
    /// interactive shell PATH, which is why PATH/`which`-based detection failed on
    /// machines where Claude Code is installed only under `~/.local/bin` (native
    /// installer) and that dir isn't on the app's PATH.
    nonisolated private static func binaryCandidates() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/claude",        // native installer (primary symlink)
            "/opt/homebrew/bin/claude",         // Homebrew (Apple Silicon) / brew node npm-global
            "/usr/local/bin/claude",            // Homebrew (Intel) / default npm global
            "\(home)/.npm-global/bin/claude",   // npm global with custom prefix
            "\(home)/.claude/local/claude",     // legacy local install
            "\(home)/.claude/bin/claude",       // legacy
        ]

        // nvm: ~/.nvm/versions/node/<version>/bin/claude
        let nvmBase = "\(home)/.nvm/versions/node"
        if let nodes = try? FileManager.default.contentsOfDirectory(atPath: nvmBase) {
            for node in nodes { candidates.append("\(nvmBase)/\(node)/bin/claude") }
        }

        // Native versioned binaries, in case the ~/.local/bin symlink is missing/broken:
        // ~/.local/share/claude/versions/<version>
        let versionsBase = "\(home)/.local/share/claude/versions"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: versionsBase) {
            for v in versions { candidates.append("\(versionsBase)/\(v)") }
        }

        return candidates
    }

    /// Check known absolute paths only (no Process spawn, safe on MainActor).
    private func findClaudeBinaryFast() -> String? {
        for path in Self.binaryCandidates() {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Find claude binary via known paths, then login shell `which`. Called from detached tasks.
    nonisolated private static func whichClaude() -> String? {
        for path in binaryCandidates() {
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
            // which claude fallback failed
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
