# Eluu Companion — macOS Menubar App

## What This App Does

A macOS menubar app that bridges Claude Code's local OAuth credentials to the Eluu (Agentic Ops) platform. It reads Claude Code's tokens from the macOS Keychain and pushes them to our API every 5 minutes.

**Why it exists:** Anthropic's OAuth client only allows `http://localhost` redirect URIs, so a server-deployed web app can't do the OAuth flow. This companion app runs locally, reads the tokens Claude Code already stored in the Keychain, and forwards them.

## Tech Stack

- **Language:** Swift 6
- **UI:** SwiftUI
- **Platform:** macOS 13+ (Ventura or later)
- **Build:** Xcode, Swift Package Manager
- **No external dependencies** — everything uses Apple-native APIs

## Architecture

```
┌──────────────────────────────────────┐
│         EluuCompanion (MenuBarExtra)  │
│                                      │
│  ┌────────────┐   ┌───────────────┐  │
│  │ KeychainMgr│   │  APIClient    │  │
│  │            │   │               │  │
│  │ reads:     │   │ POST /deposit │  │
│  │  Claude    │   │ GET  /status  │  │
│  │  Code      │   │               │  │
│  │  creds     │   │ Auth: Bearer  │  │
│  │            │   │  <firebase>   │  │
│  └────────────┘   └───────────────┘  │
│         │                │           │
│         ▼                ▼           │
│  ┌──────────────────────────────┐    │
│  │      SyncManager             │    │
│  │  Timer: every 5 min          │    │
│  │  Reads keychain → deposits   │    │
│  │  Compares expiresAt to skip  │    │
│  │  unchanged tokens            │    │
│  └──────────────────────────────┘    │
│                                      │
│  ┌──────────────────────────────┐    │
│  │      AuthManager             │    │
│  │  Starts localhost HTTP server│    │
│  │  Opens browser for Firebase  │    │
│  │  auth, receives token via    │    │
│  │  callback, stores in Keychain│    │
│  └──────────────────────────────┘    │
└──────────────────────────────────────┘
```

## Key Data Formats

### Claude Code Keychain Entry

**Service name:** `Claude Code-credentials`
**Read via:** `SecItemCopyMatching` with `kSecAttrService: "Claude Code-credentials"`

```json
{
  "claudeAiOauth": {
    "accessToken": "sk-ant-oat01-...",
    "refreshToken": "sk-ant-ort01-...",
    "expiresAt": 1741305960000,
    "scopes": ["user:inference", "user:profile"]
  }
}
```

- `expiresAt` is epoch **milliseconds** (not seconds)
- Access tokens expire every 8-15 hours
- Claude Code refreshes tokens locally, so the Keychain always has a fresh token as long as Claude Code is running

### Eluu Credentials Keychain Entry

**Service name:** `eluu-ai-credentials`
**Stored by:** This app after Firebase auth

```json
{
  "firebaseToken": "<firebase_id_token>",
  "email": "user@example.com"
}
```

## API Endpoints

**Base URL:** `https://api.keepacheque.com` (production), `http://localhost:3001` (dev)

All endpoints require `Authorization: Bearer <firebase_id_token>` header.

### POST /api/users/me/claude-oauth/deposit

Deposits Claude Code tokens to the API. Rate limited to 2 requests per 30 seconds.

**Request:**
```json
{
  "accessToken": "sk-ant-oat01-...",
  "refreshToken": "sk-ant-ort01-...",
  "expiresAt": 1741305960000,
  "email": "user@claude.ai"
}
```
- `expiresAt`: epoch milliseconds, must be in the future, must be > 1_000_000_000_000
- `email`: optional, displayed in the web UI

**Response (201):**
```json
{ "data": { "success": true } }
```

**Errors:**
- `401` — Firebase token invalid/expired → re-auth needed
- `422` — Validation failed (expiresAt in past, missing fields)
- `429` — Rate limited (more than 2 deposits in 30 seconds)

### GET /api/users/me/claude-oauth/status

Returns connection status (no tokens exposed).

**Response (200):**
```json
{
  "data": {
    "connected": true,
    "claudeEmail": "user@claude.ai",
    "sharedWithTeam": false,
    "serverRefreshEnabled": false,
    "tokenExpiresAt": "2026-03-06T15:26:00.000Z",
    "lastRefreshedAt": "2026-03-06T14:20:00.000Z"
  }
}
```

Or when not connected:
```json
{ "data": { "connected": false } }
```

## App States

| State | Condition | UI |
|-------|-----------|-----|
| **Not Signed In** | No Firebase token in Keychain | "Sign in to Eluu" button |
| **No Claude Code** | Signed in, but `Claude Code-credentials` not in Keychain | "Install Claude Code and run `claude /login`" message |
| **Syncing** | Has both tokens, actively depositing | Green dot, spinning indicator |
| **Connected** | Last deposit succeeded | Green dot, email, expiry countdown, last synced |
| **Token Expired** | Claude Code token `expiresAt` is in the past | Yellow warning, "Run `claude /login`" |
| **Auth Error** | API returned 401 on deposit | Red dot, "Sign in again" button |
| **Network Error** | 3+ consecutive deposit failures (non-401) | Orange warning, retry button |

## Auth Flow (Firebase via Browser)

1. App starts a lightweight HTTP server on a random available port (e.g., `localhost:48293`)
2. App opens `https://app.keepacheque.com/auth/desktop?port=48293` in the default browser
3. The web app authenticates the user (Google/GitHub OAuth via Firebase)
4. Web app redirects to `http://localhost:48293/callback?token=<firebase_id_token>&email=<user_email>`
5. App receives the token, stores `{ firebaseToken, email }` in Keychain as `eluu-ai-credentials`
6. App shuts down the HTTP server
7. App immediately reads Claude Code credentials and does first deposit

## Polling Logic

```
On launch:
  1. Read eluu-ai-credentials from Keychain → if missing, show sign-in
  2. Read Claude Code-credentials from Keychain → if missing, show "install Claude Code"
  3. Deposit immediately

Every 5 minutes:
  1. Read Claude Code-credentials
  2. Compare expiresAt with last deposited expiresAt
  3. If changed → deposit
  4. If unchanged → skip (saves API calls)

On deposit failure:
  - 401 → clear Firebase token, show sign-in screen
  - 429 → skip silently, retry next cycle
  - Network error → increment failure counter
    - After 3 consecutive → show warning
    - Reset counter on success
```

## Project Structure

```
EluuCompanion/
├── EluuCompanionApp.swift        # App entry, MenuBarExtra, no dock icon
├── Views/
│   ├── MenuBarView.swift         # Main popover with state-based UI
│   ├── SignInView.swift          # "Sign in to Eluu" button
│   ├── NoClaudeCodeView.swift    # "Install Claude Code" message
│   ├── ConnectedView.swift       # Green dot, email, countdown, last synced
│   └── ErrorView.swift           # Error states with actions
├── Managers/
│   ├── AuthManager.swift         # Firebase auth via browser, localhost callback
│   ├── SyncManager.swift         # Polling timer, deposit logic, state machine
│   └── KeychainManager.swift     # Read/write Keychain entries
├── Services/
│   └── APIClient.swift           # HTTP client for deposit + status endpoints
├── Models/
│   ├── ClaudeCredentials.swift   # Codable for Claude Code Keychain JSON
│   ├── EluuCredentials.swift     # Codable for our Keychain JSON
│   └── AppState.swift            # Enum for all UI states
└── Info.plist                    # LSUIElement = true (no dock icon)
```

## Key Implementation Notes

### No Dock Icon
Set `LSUIElement = true` in Info.plist to make the app menubar-only (no dock icon).

### Keychain Access
Use `Security` framework's `SecItemCopyMatching` / `SecItemAdd` / `SecItemUpdate`. Do NOT use the `security` CLI tool — use native APIs.

**Reading Claude Code credentials:**
```swift
let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "Claude Code-credentials",
    kSecReturnData as String: true,
    kSecMatchLimit as String: kSecMatchLimitOne
]
var result: AnyObject?
let status = SecItemCopyMatching(query as CFDictionary, &result)
```

### Localhost HTTP Server
Use `NWListener` from the `Network` framework to create a lightweight TCP listener. Parse HTTP requests manually — no need for a full HTTP framework. Only need to handle one route: `GET /callback?token=...&email=...`

### Timer
Use `Timer.scheduledTimer` or Swift Concurrency `Task.sleep` in a loop. The timer should fire every 5 minutes. Cancel and restart on sign-in/sign-out.

### No External Dependencies
Everything uses Apple frameworks: SwiftUI, Security, Network, Foundation. No SPM packages needed.

## Environment Configuration

For development, the app should connect to `http://localhost:3001`. For production, `https://api.keepacheque.com`. Use a simple compile-time flag or scheme configuration:

```swift
#if DEBUG
let apiBaseURL = "http://localhost:3001"
let webBaseURL = "http://localhost:3000"
#else
let apiBaseURL = "https://api.keepacheque.com"
let webBaseURL = "https://app.keepacheque.com"
#endif
```

## Testing Strategy

- **Unit tests:** KeychainManager (mock SecItem calls), APIClient (mock URLSession), SyncManager (mock both)
- **Manual testing:** Use the POC script at `scripts/dev/poc-claude-creds-deposit.ts` in the API repo as a reference for the deposit flow
- **Integration:** Run API locally on port 3001, launch app, verify deposit appears in database
