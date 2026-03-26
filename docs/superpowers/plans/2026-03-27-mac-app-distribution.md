# Mac App Distribution Pipeline — Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Automate Mac app build/sign/notarize/release via GitHub Actions on tag push, and add Sparkle auto-update so users get prompted for new versions.

**Architecture:** GitHub Actions workflow triggered by `v*` tag push. Builds with xcodebuild, signs with Developer ID, notarizes with Apple, packages DMG using existing script, signs for Sparkle, generates appcast.xml, uploads to GitHub Release. Sparkle framework in the app checks the appcast on launch and prompts users to update.

**Tech Stack:** GitHub Actions (macos-latest), xcodebuild, xcrun notarytool, Sparkle 2.x (SPM), EdDSA signing, hdiutil/create-dmg.sh

**Spec:** `docs/superpowers/specs/2026-03-24-mac-app-distribution-design.md`

---

## File Structure

**New files:**
- `.github/workflows/release.yml` — CI/CD pipeline (the main deliverable)
- `ExportOptions.plist` — xcodebuild export config for Developer ID distribution
- `scripts/generate-appcast.sh` — generates appcast.xml from release metadata

**Modified files:**
- `Eluu AI/Eluu_AIApp.swift` — add Sparkle updater controller
- `Eluu AI/Info.plist` — add SUFeedURL, SUPublicEDKey
- `Eluu AI.xcodeproj/project.pbxproj` — Sparkle SPM dependency (via Xcode)

**Frontend (separate repo):**
- `eluu-app: src/features/settings/components/coding-plan-page.tsx` — update download URL
- `eluu-app: src/features/settings/components/plans-billing-page.tsx` — update download URL

---

## Chunk 1: CI/CD Pipeline

### Task 1: Create ExportOptions.plist

**Files:**
- Create: `ExportOptions.plist`

- [x] **Step 1: Create the export options file**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>teamID</key>
  <string>3XTA7ATAPR</string>
  <key>signingStyle</key>
  <string>automatic</string>
</dict>
</plist>
```

- [ ] **Step 2: Commit**

```bash
git add ExportOptions.plist
git commit -m "chore: add ExportOptions.plist for Developer ID export"
```

---

### Task 2: Create appcast generation script

**Files:**
- Create: `scripts/generate-appcast.sh`

This script takes version, build number, DMG path, and EdDSA signature as inputs and outputs `appcast.xml`.

- [x] **Step 1: Create the script**

```bash
#!/bin/bash
#
# generate-appcast.sh — Generate Sparkle appcast.xml for a release
#
# Usage: ./scripts/generate-appcast.sh <version> <build> <dmg-url> <dmg-path> <signature>
#

set -euo pipefail

VERSION="$1"
BUILD="$2"
DMG_URL="$3"
DMG_PATH="$4"
SIGNATURE="$5"

FILE_SIZE=$(stat -f%z "$DMG_PATH")

cat <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Eluu AI</title>
    <item>
      <title>${VERSION}</title>
      <sparkle:version>${BUILD}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <enclosure
        url="${DMG_URL}"
        sparkle:edSignature="${SIGNATURE}"
        length="${FILE_SIZE}"
        type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
```

- [ ] **Step 2: Make executable and commit**

```bash
chmod +x scripts/generate-appcast.sh
git add scripts/generate-appcast.sh
git commit -m "chore: add appcast.xml generation script for Sparkle"
```

---

### Task 3: Create GitHub Actions release workflow

**Files:**
- Create: `.github/workflows/release.yml`

This is the main CI/CD pipeline. Triggered on `v*` tag push.

- [x] **Step 1: Create the workflow file**

```yaml
name: Release

on:
  push:
    tags:
      - 'v*'

jobs:
  build-and-release:
    runs-on: macos-latest
    permissions:
      contents: write

    steps:
      - name: Checkout
        uses: actions/checkout@v4
        with:
          fetch-depth: 0  # full history for commit count

      - name: Extract version from tag
        id: version
        run: |
          TAG="${GITHUB_REF#refs/tags/v}"
          BUILD=$(git rev-list --count HEAD)
          echo "tag=$TAG" >> "$GITHUB_OUTPUT"
          echo "build=$BUILD" >> "$GITHUB_OUTPUT"
          echo "Version: $TAG, Build: $BUILD"

      - name: Set Xcode version numbers
        run: |
          sed -i '' "s/MARKETING_VERSION = .*;/MARKETING_VERSION = ${{ steps.version.outputs.tag }};/" \
            "Eluu AI.xcodeproj/project.pbxproj"
          sed -i '' "s/CURRENT_PROJECT_VERSION = .*;/CURRENT_PROJECT_VERSION = ${{ steps.version.outputs.build }};/" \
            "Eluu AI.xcodeproj/project.pbxproj"

      - name: Import signing certificate
        env:
          CERT_P12: ${{ secrets.DEVELOPER_ID_CERT_P12 }}
          CERT_PASSWORD: ${{ secrets.DEVELOPER_ID_CERT_PASSWORD }}
        run: |
          KEYCHAIN_PATH="$RUNNER_TEMP/signing.keychain-db"
          KEYCHAIN_PASSWORD="$(openssl rand -base64 32)"

          # Create temporary keychain
          security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
          security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
          security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"

          # Import certificate
          echo "$CERT_P12" | base64 --decode > "$RUNNER_TEMP/cert.p12"
          security import "$RUNNER_TEMP/cert.p12" \
            -P "$CERT_PASSWORD" \
            -A \
            -t cert \
            -f pkcs12 \
            -k "$KEYCHAIN_PATH"
          rm "$RUNNER_TEMP/cert.p12"

          # Add to search list
          security list-keychain -d user -s "$KEYCHAIN_PATH"

          # Allow codesign access without prompt
          security set-key-partition-list -S apple-tool:,apple: \
            -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"

      - name: Select Xcode
        run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer

      - name: Resolve SPM dependencies
        run: |
          xcodebuild -resolvePackageDependencies \
            -project "Eluu AI.xcodeproj" \
            -scheme "Eluu AI"

      - name: Build archive
        run: |
          xcodebuild archive \
            -project "Eluu AI.xcodeproj" \
            -scheme "Eluu AI" \
            -configuration Release \
            -archivePath "$RUNNER_TEMP/EluuAI.xcarchive" \
            CODE_SIGN_STYLE=automatic \
            DEVELOPMENT_TEAM=3XTA7ATAPR

      - name: Export archive
        run: |
          xcodebuild -exportArchive \
            -archivePath "$RUNNER_TEMP/EluuAI.xcarchive" \
            -exportOptionsPlist ExportOptions.plist \
            -exportPath "$RUNNER_TEMP/export"

      - name: Notarize app
        env:
          APPLE_ID: ${{ secrets.APPLE_ID }}
          APPLE_ID_PASSWORD: ${{ secrets.APPLE_ID_PASSWORD }}
          APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
        run: |
          APP_PATH="$RUNNER_TEMP/export/Eluu AI.app"

          # Zip for notarization
          ditto -c -k --keepParent "$APP_PATH" "$RUNNER_TEMP/EluuAI.zip"

          # Submit and wait
          xcrun notarytool submit "$RUNNER_TEMP/EluuAI.zip" \
            --apple-id "$APPLE_ID" \
            --password "$APPLE_ID_PASSWORD" \
            --team-id "$APPLE_TEAM_ID" \
            --wait

          # Staple the ticket into the app
          xcrun stapler staple "$APP_PATH"

      - name: Create DMG
        run: |
          ./scripts/create-dmg.sh "$RUNNER_TEMP/export/Eluu AI.app"

      - name: Sign DMG for Sparkle
        id: sparkle_sign
        env:
          SPARKLE_EDDSA_KEY: ${{ secrets.SPARKLE_EDDSA_KEY }}
        run: |
          DMG_PATH="build/Eluu-AI-Installer.dmg"

          # Download Sparkle sign_update tool
          SPARKLE_VERSION="2.7.5"
          curl -sL "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz" \
            | tar -xJ -C "$RUNNER_TEMP" "bin/sign_update"

          # Sign DMG
          SIGNATURE=$("$RUNNER_TEMP/bin/sign_update" "$DMG_PATH" --ed-key-file <(echo "$SPARKLE_EDDSA_KEY") | grep "sparkle:edSignature=" | sed 's/.*sparkle:edSignature="\(.*\)".*/\1/')
          echo "signature=$SIGNATURE" >> "$GITHUB_OUTPUT"

      - name: Generate appcast.xml
        run: |
          VERSION="${{ steps.version.outputs.tag }}"
          BUILD="${{ steps.version.outputs.build }}"
          DMG_URL="https://github.com/${{ github.repository }}/releases/download/v${VERSION}/Eluu-AI-Installer.dmg"
          DMG_PATH="build/Eluu-AI-Installer.dmg"
          SIGNATURE="${{ steps.sparkle_sign.outputs.signature }}"

          ./scripts/generate-appcast.sh "$VERSION" "$BUILD" "$DMG_URL" "$DMG_PATH" "$SIGNATURE" > build/appcast.xml

      - name: Create GitHub Release
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          VERSION="${{ steps.version.outputs.tag }}"
          gh release create "v${VERSION}" \
            --title "Eluu AI v${VERSION}" \
            --generate-notes \
            build/Eluu-AI-Installer.dmg \
            build/appcast.xml

      - name: Cleanup keychain
        if: always()
        run: |
          security delete-keychain "$RUNNER_TEMP/signing.keychain-db" 2>/dev/null || true
```

- [ ] **Step 2: Commit**

```bash
mkdir -p .github/workflows
git add .github/workflows/release.yml
git commit -m "ci: add GitHub Actions release workflow for build, sign, notarize, DMG, and release"
```

---

## Chunk 2: Sparkle Integration

### Task 4: Add Sparkle SPM dependency

This step must be done in Xcode (SPM packages modify the .xcodeproj).

- [ ] **Step 1: Add Sparkle package in Xcode**

Open `Eluu AI.xcodeproj` in Xcode. Go to:
File → Add Package Dependencies → Enter URL: `https://github.com/sparkle-project/Sparkle`
Select version rule: Up to Next Major (2.x).
Add `Sparkle` framework to the `Eluu AI` target.

- [ ] **Step 2: Commit the Xcode project changes**

```bash
git add "Eluu AI.xcodeproj/project.pbxproj"
git add "Eluu AI.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/"
git commit -m "chore: add Sparkle 2.x SPM dependency"
```

---

### Task 5: Update Info.plist for Sparkle

**Files:**
- Modify: `Eluu AI/Info.plist`

- [x] **Step 1: Add Sparkle keys to Info.plist**

Add `SUFeedURL` and `SUPublicEDKey` to the existing plist. The `SUPublicEDKey` value is a placeholder — replace with the real key from the one-time setup step.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>LSUIElement</key>
	<true/>
	<key>SUFeedURL</key>
	<string>https://github.com/Ive-Everywhere/eluu-mac-app-service/releases/latest/download/appcast.xml</string>
	<key>SUPublicEDKey</key>
	<string>REPLACE_WITH_EDDSA_PUBLIC_KEY</string>
</dict>
</plist>
```

- [ ] **Step 2: Commit**

```bash
git add "Eluu AI/Info.plist"
git commit -m "chore: add Sparkle feed URL and public key to Info.plist"
```

---

### Task 6: Add Sparkle updater to the app

**Files:**
- Modify: `Eluu AI/Eluu_AIApp.swift`

- [x] **Step 1: Add SPUStandardUpdaterController**

Add `import Sparkle` and instantiate the updater controller. Sparkle's `SPUStandardUpdaterController` handles everything: check on launch, update dialog, download, install, relaunch.

The controller must be initialized at startup and retained for the app's lifetime. Using `@State` in the `App` struct keeps it alive.

```swift
import SwiftUI
import Sparkle

@main
struct Eluu_AIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel()
    @State private var authManager = AuthManager()
    @State private var syncManager = SyncManager()
    @AppStorage("hasCompletedSetup") private var hasCompletedSetup = false

    // Sparkle auto-updater — checks for updates on launch and every 24h
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    var body: some Scene {
        // Main window — opened on launch and reopen
        Window("Eluu", id: "main") {
            Group {
                if hasCompletedSetup {
                    MainWindowView(
                        viewModel: viewModel,
                        authManager: authManager,
                        syncManager: syncManager
                    )
                } else {
                    SetupView(
                        viewModel: viewModel,
                        authManager: authManager,
                        syncManager: syncManager,
                        onComplete: { hasCompletedSetup = true }
                    )
                }
            }
            .onAppear {
                if hasCompletedSetup {
                    if let _ = try? KeychainManager.shared.readEluuCredentials() {
                        syncManager.startSyncing(viewModel: viewModel)
                    }
                }
            }
        }
        .defaultSize(width: 480, height: 600)
        .windowResizability(.contentSize)

        // Menu bar icon — always present
        MenuBarExtra("Eluu Companion", systemImage: viewModel.menuBarIcon) {
            MenuBarView(
                viewModel: viewModel,
                authManager: authManager,
                syncManager: syncManager
            )
        }
        .menuBarExtraStyle(.window)
    }
}
```

Note: The only changes from the current file are:
1. `import Sparkle` at the top
2. The `updaterController` property declaration

- [ ] **Step 2: Commit**

```bash
git add "Eluu AI/Eluu_AIApp.swift"
git commit -m "feat: add Sparkle auto-updater — checks for updates on launch"
```

---

## Chunk 3: Frontend URL Update

### Task 7: Update download URL in frontend

**Files:**
- Modify: `eluu-app: src/features/settings/components/coding-plan-page.tsx`
- Modify: `eluu-app: src/features/settings/components/plans-billing-page.tsx`

- [ ] **Step 1: Update the constant in coding-plan-page.tsx**

Change:
```typescript
const MAC_COMPANION_DOWNLOAD_URL =
  'https://github.com/Ive-Everywhere/Eluu-AI-Mac-Companion/releases/latest/download/Eluu-AI-Installer.dmg';
```
To:
```typescript
const MAC_COMPANION_DOWNLOAD_URL =
  'https://github.com/Ive-Everywhere/eluu-mac-app-service/releases/latest/download/Eluu-AI-Installer.dmg';
```

- [ ] **Step 2: Find and update the same URL in plans-billing-page.tsx**

Search for `Eluu-AI-Mac-Companion` and replace with `eluu-mac-app-service`.

- [ ] **Step 3: Commit**

```bash
git add src/features/settings/components/coding-plan-page.tsx
git add src/features/settings/components/plans-billing-page.tsx
git commit -m "fix(web): update Mac app download URL to source repo"
```

---

## Chunk 4: One-Time Manual Setup

### Task 8: Export certificate and configure secrets

These steps must be done by the developer manually. They cannot be automated.

- [ ] **Step 1: Export Developer ID Application certificate**

Open Keychain Access → My Certificates → Find "Developer ID Application: [Your Name]" → Right-click → Export as .p12 → Set a password.

- [ ] **Step 2: Base64 encode and add as secret**

```bash
base64 -i ~/Desktop/cert.p12 | pbcopy
```

Go to https://github.com/Ive-Everywhere/eluu-mac-app-service/settings/secrets/actions and add:
- `DEVELOPER_ID_CERT_P12` — paste the base64 string
- `DEVELOPER_ID_CERT_PASSWORD` — the .p12 password

- [ ] **Step 3: Create Apple app-specific password**

Go to https://appleid.apple.com → Sign-In and Security → App-Specific Passwords → Generate.

Add secrets:
- `APPLE_ID` — your Apple ID email
- `APPLE_ID_PASSWORD` — the app-specific password
- `APPLE_TEAM_ID` — `3XTA7ATAPR`

- [ ] **Step 4: Generate Sparkle EdDSA keypair**

```bash
# Download Sparkle
curl -sL "https://github.com/sparkle-project/Sparkle/releases/download/2.7.5/Sparkle-2.7.5.tar.xz" | tar -xJ -C /tmp
# Generate keys
/tmp/bin/generate_keys
```

This prints the public key and saves the private key.
- Copy the **public key** → replace `REPLACE_WITH_EDDSA_PUBLIC_KEY` in `Eluu AI/Info.plist`
- Copy the **private key** → add as `SPARKLE_EDDSA_KEY` secret on GitHub

- [ ] **Step 5: Commit the public key**

```bash
git add "Eluu AI/Info.plist"
git commit -m "chore: add Sparkle EdDSA public key"
```

---

## Chunk 5: Test Release

### Task 9: Tag and release

- [ ] **Step 1: Tag the release**

```bash
git tag v1.2.0
git push origin v1.2.0
```

- [ ] **Step 2: Monitor the GitHub Actions run**

Go to https://github.com/Ive-Everywhere/eluu-mac-app-service/actions and watch the workflow. Expected: ~10 minutes to complete.

- [ ] **Step 3: Verify the release**

Check https://github.com/Ive-Everywhere/eluu-mac-app-service/releases — should have:
- `Eluu-AI-Installer.dmg` — notarized, branded DMG
- `appcast.xml` — Sparkle update feed

- [ ] **Step 4: Test the DMG**

Download the DMG. Mount it. Drag app to Applications. Launch. Verify:
- No Gatekeeper warning (notarization worked)
- App opens in menu bar
- Console.app shows no Sparkle errors

- [ ] **Step 5: Test auto-update (next release)**

After a successful v1.2.0 release, bump and tag v1.2.1. Launch the v1.2.0 app. Within 24h (or relaunch), Sparkle should show "Update available" dialog.
