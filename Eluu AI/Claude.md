# Eluu Companion — macOS Menubar App

## What This App Does

A macOS menubar app that bridges Claude Code's local OAuth credentials to the Eluu (Agentic Ops) platform. It reads Claude Code's tokens from the macOS Keychain and pushes them to our API every 5 minutes.

**Why it exists:** Anthropic's OAuth client only allows `http://localhost` redirect URIs, so a server-deployed web app can't do the OAuth flow. This companion app runs locally, reads the tokens Claude Code already stored in the Keychain, and forwards them.

## Tech Stack

- **Language:** Swift (language mode 5.0, compiled with Swift 6 toolchain)
- **UI:** SwiftUI
- **Platform:** macOS 15+ (Sequoia or later)
- **Build:** Xcode, Swift Package Manager
- **Dependencies:** Sparkle 2.x (auto-update framework)
- **CI/CD:** GitHub Actions (macOS runner)
- **Distribution:** Notarized DMG via GitHub Releases

## Project Structure

```
Eluu AI/
├── Eluu_AIApp.swift           # App entry, MenuBarExtra, Sparkle updater
├── Views/
│   ├── MenuBarView.swift      # Main popover with state-based UI
│   ├── MainWindowView.swift   # Main window (post-setup)
│   └── SetupView.swift        # First-run setup wizard
├── Managers/
│   ├── AuthManager.swift      # Firebase auth via browser, localhost callback
│   ├── SyncManager.swift      # Polling timer, deposit logic, state machine
│   └── KeychainManager.swift  # Read Claude Code credentials
├── Services/
│   └── APIClient.swift        # HTTP client for deposit + status endpoints
├── Models/
│   ├── ClaudeCredentials.swift # Codable for Claude Code Keychain JSON
│   ├── EluuCredentials.swift   # Codable for our credentials + file I/O
│   ├── AppState.swift          # Enum for all UI states
│   └── Environment.swift       # Multi-environment config (prod/staging/local)
└── Info.plist                  # LSUIElement, Sparkle keys
scripts/
├── create-dmg.sh              # Branded DMG builder (uses `create-dmg`)
├── generate-dmg-bg.sh         # DMG background image generator (ImageMagick)
├── dmg-background@2x.png      # Pre-built retina background
├── generate-appcast.sh        # Sparkle appcast.xml generator
└── check-build.sh             # Local CI build check (pre-push hook)
.github/workflows/
└── release.yml                # CI/CD pipeline (tag push → release)
.githooks/
└── pre-push                   # Runs check-build.sh before push
ExportOptions.plist            # xcodebuild Developer ID export config
```

## Build & Release Pipeline

### How releases work

1. Push a tag: `git tag v1.3.0 && git push origin v1.3.0`
2. GitHub Actions builds, signs (Developer ID), notarizes (Apple), creates DMG, signs for Sparkle, generates appcast.xml
3. Creates a GitHub Release with DMG + appcast.xml
4. Installed apps auto-detect the update via Sparkle

### CI/CD workflow (`.github/workflows/release.yml`)

Trigger: tag push matching `v*`

Steps:
1. **Checkout** with full history (for commit count as build number)
2. **Version** — extracts from tag, sets `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`
3. **Certificate** — imports Developer ID .p12 from secrets into temp keychain
4. **Build** — `xcodebuild archive` with Developer ID signing, `MACOSX_DEPLOYMENT_TARGET=15.0`
5. **Export** — `xcodebuild -exportArchive` with `ExportOptions.plist`
6. **Verify Sparkle** — ensures `Sparkle.framework` is embedded in the exported app
7. **Notarize** — `xcrun notarytool submit` + `xcrun stapler staple`
8. **DMG** — `scripts/create-dmg.sh` (requires `create-dmg` from brew)
9. **Sparkle sign** — EdDSA signature of the DMG
10. **Appcast** — generates `appcast.xml` with version, URL, signature
11. **Release** — `gh release create` with DMG + appcast.xml

### GitHub Secrets required

| Secret | Purpose |
|--------|---------|
| `DEVELOPER_ID_CERT_P12` | Base64 of Developer ID Application .p12 |
| `DEVELOPER_ID_CERT_PASSWORD` | .p12 password |
| `APPLE_ID` | Apple ID for notarytool (`keys.ideaception@gmail.com`) |
| `APPLE_ID_PASSWORD` | App-specific password for notarytool |
| `APPLE_TEAM_ID` | `3XTA7ATAPR` |
| `SPARKLE_EDDSA_KEY` | EdDSA private key for Sparkle update signing |

### Local pre-push hook

`git config core.hooksPath .githooks` enables the pre-push hook that runs `scripts/check-build.sh` — same build flags as CI to catch errors before push.

### Version handling

- `MARKETING_VERSION` (e.g., `1.2.0`) — from git tag
- `CURRENT_PROJECT_VERSION` (build number) — git commit count, auto-incrementing
- No manual version bumps needed

## Key Architecture Decisions

### Swift concurrency

- Project uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`
- CI compiles with Swift 5 language mode but the runtime enforces strict actor isolation
- `APIClient.baseURL` reads from `UserDefaults` directly (not `EnvironmentManager`) to avoid `@MainActor` isolation crashes on background threads
- `AuthManager.callbackPort` is `nonisolated static` for the same reason

### Session auth

- App calls `POST /api/auth/login` with Firebase token → gets session token (30-day, sliding window)
- Session token stored in `~/Library/Application Support/Eluu AI/credentials.json`
- `EluuCredentials.authToken` prefers session token, falls back to Firebase token
- On 401: tries re-login with Firebase token. If that fails (token expired after 1 hour), shows auth error **without clearing credentials** — session token may still work on retry

### Sparkle auto-update

- `SPUStandardUpdaterController` initialized in `Eluu_AIApp.swift`
- Checks `SUFeedURL` (appcast.xml on GitHub Releases) on launch and every 24h
- Updates verified via EdDSA signature (public key in `Info.plist`, private key in GitHub secrets)
- `LD_RUNPATH_SEARCH_PATHS` must be `@executable_path/../Frameworks` (not `@executable_path/Frameworks`) for macOS app bundles

### Keychain access

- Claude Code credentials: read via `security find-generic-password -s "Claude Code-credentials" -w` (CLI, not SecItem API — avoids ACL prompts)
- Eluu credentials: file-based at `~/Library/Application Support/Eluu AI/credentials.json` (not Keychain)

## Environment Configuration

Environments selectable via menu bar (persisted in UserDefaults key `eluu_app_environment`):

| Environment | API URL | Web URL |
|-------------|---------|---------|
| Production | `https://api.eluu.ai` | `https://app.eluu.ai` |
| Pre-Prod | `https://preprod-api.eluu.ai` | `https://preprod-app.eluu.ai` |
| Staging | `https://staging-api.eluu.ai` | `https://staging-app.eluu.ai` |
| Local (DEBUG only) | `http://localhost:3001` | `https://localhost:3000` |

### Auth flow

1. App starts NWListener on fixed port 57927
2. Opens `{webBaseURL}/auth/desktop?port=57927` in browser
3. User signs in with Google (Firebase)
4. Frontend sends token to `http://localhost:57927/callback?token=...&email=...`
5. NWListener responds with CORS headers (`Access-Control-Allow-Origin: *`)
6. App calls `POST /api/auth/login` → gets session token
7. Stores credentials, starts sync loop

## Common Issues

### App crashes on launch with "Library not loaded: Sparkle.framework"
- `LD_RUNPATH_SEARCH_PATHS` must include `@executable_path/../Frameworks`
- Sparkle.framework must be in `Contents/Frameworks/` (SPM xcframework handles this automatically)

### CI build fails with Swift concurrency errors
- CI uses `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY` which is stricter than local Xcode
- Don't access `@MainActor`-isolated properties from nonisolated contexts
- The pre-push hook (`scripts/check-build.sh`) catches these locally

### "Different Team IDs" error when running locally
- Local builds with `CODE_SIGN_IDENTITY="-"` (ad-hoc) can't load Sparkle (signed with a real team)
- Re-sign: `codesign --force --deep --sign "Apple Development: Krishna Kaipa (34ZF3T7P8R)" "path/to/Eluu AI.app"`
- Not an issue in CI where Developer ID signs everything

### DMG shows empty app name
- The old `create-dmg.sh` used invisible filenames — replaced with `create-dmg` brew tool
- If reverting, ensure `--icon "Eluu AI.app"` uses the real app name

## Commit Format

```
type: description

Types: feat, fix, chore, ci, docs
```
