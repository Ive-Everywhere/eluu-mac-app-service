# Claude Code Auto-Install & Traveller Mode Setup Flow

## Overview

Automate Claude Code installation and OAuth login during onboarding, and add a Traveller Mode opt-in step. Users who don't have Claude Code installed get a seamless install-then-login experience without leaving the app. Users who already have credentials skip straight to confirmation.

## Setup Flow

**Always 5 steps:**

1. Welcome
2. Sign In (Google/Firebase)
3. Connect Claude Code (detect → install if needed → login if needed → poll for creds)
4. Traveller Mode (opt-in to server-side token refresh)
5. Success

If Claude Code credentials already exist in keychain, step 3 shows immediate confirmation. If not, step 3 runs the install + login + poll flow internally.

## ClaudeCodeInstaller (New File)

**File:** `Eluu AI/Managers/ClaudeCodeInstaller.swift`

`@MainActor @Observable` class with a state machine:

### States

| State | Description |
|-------|-------------|
| `.idle` | Initial state |
| `.checking` | Looking for claude CLI + keychain creds |
| `.credentialsFound(ClaudeOAuthData)` | Creds already in keychain (happy path) |
| `.notInstalled` | Claude CLI not found, show install button |
| `.installing` | Running `curl -fsSL https://claude.ai/install.sh \| sh` |
| `.installFailed(String)` | Script failed, show retry + manual link |
| `.installed` | CLI confirmed present, no creds yet |
| `.launchingLogin` | Running `claude auth login` |
| `.pollingForCredentials` | Checking keychain every 3 seconds |
| `.completed(ClaudeOAuthData)` | Creds found after polling |
| `.cancelled` | User cancelled polling |

### Detection Logic

1. Try keychain first (`KeychainManager.shared.readClaudeCodeCredentials()`) — if found and **not expired** → `.credentialsFound`. If found but expired → treat as `.installed` (CLI exists but needs fresh login)
2. Search for `claude` binary in hardcoded paths: `~/.claude/bin/claude`, `/usr/local/bin/claude`, `/opt/homebrew/bin/claude`
3. If none found, try `/bin/zsh -l -c "which claude"` as fallback (login shell to pick up user PATH)
4. Binary found → `.installed`, not found → `.notInstalled`

### Installation

- Run via `Process`: executable `/bin/sh`, arguments `["-c", "curl -fsSL https://claude.ai/install.sh | sh"]`
- Capture stdout/stderr in real-time via `Pipe` + `readabilityHandler`
- Show live log output in UI (monospace, scrolling mini terminal)
- On exit code 0: verify binary exists at `~/.claude/bin/claude`, then auto-advance to login immediately (no delay)
- On non-zero exit: show error with output, offer retry + "Install Manually" link (opens `https://docs.anthropic.com/en/docs/claude-code/getting-started`)

**Trust model:** The install script is fetched over HTTPS from `claude.ai`. We trust Anthropic's domain. This is the same installer users would run manually. The app is not sandboxed (it already uses `Process` for `security` CLI in KeychainManager).

### Login

- Run: `[claudePath, "auth", "login"]` via `Process`
- Claude CLI opens browser automatically for OAuth
- Monitor the login process exit code:
  - Non-zero exit → show error, offer retry
  - Zero exit → continue polling (creds should appear shortly)
- Start polling immediately alongside the login process (don't wait for exit)

### Credential Polling

- `Task` loop checking keychain every 3 seconds via `KeychainManager.shared.readClaudeCodeCredentials()`
- No timeout — runs until creds found or user cancels
- Once found, auto-advance to next step

### Cleanup

On cancel, back-navigation, or app quit:
- `cancel()` terminates any running `Process` (install or login) via `process.terminate()`
- Cancels the polling `Task`
- Resets state to `.idle`

### Properties

```
var state: InstallerState
var installLog: String          // accumulated stdout/stderr from install
func startCheck()               // begins detection flow
func install()                  // triggers installation
func login()                    // triggers claude auth login + starts polling
func cancel()                   // cancels polling
```

## Step 3 UI: Connect Claude Code

| State | Icon | Primary Text | Secondary Text | Action |
|-------|------|-------------|----------------|--------|
| `.checking` | spinner | Checking for Claude Code... | — | — |
| `.credentialsFound` | green checkmark | Claude Code Connected | subscription + email | Continue button |
| `.notInstalled` | terminal icon | Claude Code Not Found | "We'll install it for you" | Install button |
| `.installing` | spinner | Installing Claude Code... | live log output below | — |
| `.installFailed` | orange warning | Installation Failed | error message | Retry + "Install Manually" link |
| `.installed` | checkmark | Claude Code Installed | "Now let's log you in" | auto-advances immediately |
| `.launchingLogin` | spinner | Opening Browser... | — | — |
| `.pollingForCredentials` | pulsing dot | Waiting for Login... | "Complete login in your browser" | Cancel button |
| `.completed` | green checkmark | Claude Code Connected | subscription + email | Continue button |

Auto-advance whenever possible. Only stop for user action on errors or final confirmation.

## Step 4: Traveller Mode

New step between Connect Claude and Success.

**Prerequisite:** Credentials must be deposited before enabling Traveller Mode (the server needs tokens to refresh). At the end of step 3, after credentials are confirmed, call `APIClient.shared.deposit()` with the Claude creds and Eluu auth token before advancing to step 4.

**UI:**
- Cloud icon
- Title: "Enable Traveller Mode"
- Description: "Let Eluu refresh your Claude tokens in the cloud. You can close this app and your credentials will stay fresh automatically."
- Primary button: "Enable Traveller Mode" → calls API
- Secondary button: "Skip for Now" → advances to Success
- On success: green checkmark + "Traveller Mode enabled", then auto-advance
- On failure: error with retry + skip option

**Error handling** follows the same pattern as `deposit()`:
- 401: show auth error (session may have expired between steps)
- 409: treat as success (server refresh already enabled)
- Network/5xx: show retry + skip option

## API Changes

### APIClient.swift

Add `enableServerRefresh` method:

```swift
func enableServerRefresh(authToken: String) async throws
```

- `PUT /api/users/me/claude-oauth/server-refresh`
- Body: `{"enabled": true}`
- Auth: `Bearer <authToken>`
- Response: `{"data": {"serverRefreshEnabled": true, "takenOver": true}}`
- Same error handling pattern as `deposit()`

Add supporting types:

```swift
struct ServerRefreshRequest: Encodable {
    let enabled: Bool
}

struct ServerRefreshResult: Decodable {
    let serverRefreshEnabled: Bool
    let takenOver: Bool
}
```

Response is decoded via `APIResponse<ServerRefreshResult>` (consistent with existing pattern).

Error handling: same switch as `deposit()` — 401 → `.unauthorized`, 409 → treat as success (already enabled), 422 → `.validationFailed`, 429 → `.rateLimited`, 5xx → `.serverError`.

## Files Changed

| File | Change |
|------|--------|
| `Eluu AI/Managers/ClaudeCodeInstaller.swift` | **New** — state machine for detect/install/login/poll |
| `Eluu AI/Views/SetupView.swift` | Rework step 3, add step 4 (Traveller Mode), totalSteps → 5 |
| `Eluu AI/Services/APIClient.swift` | Add `enableServerRefresh()` method + types |

## Files NOT Changed

- AppState.swift
- SyncManager.swift
- KeychainManager.swift
- MenuBarView.swift
- MainWindowView.swift
- Eluu_AIApp.swift
