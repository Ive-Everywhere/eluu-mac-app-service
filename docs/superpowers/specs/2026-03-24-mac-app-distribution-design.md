# Mac App Distribution Pipeline

## Context

The Eluu AI Mac companion app is built locally in Xcode and manually uploaded to GitHub Releases on a separate repo (`Eluu-AI-Mac-Companion`). There is no CI/CD, no notarization (Gatekeeper warns users), and no auto-update mechanism. Users must manually download new versions.

## Goals

1. Automate build, sign, notarize, and release via GitHub Actions on tag push
2. Consolidate releases to the source repo (`eluu-mac-app-service`)
3. Add Sparkle auto-update so users are prompted when a new version is available

## Architecture

```
Tag push (v1.2.0)
  -> GitHub Actions (macos-latest runner)
    -> xcodebuild archive + export (Developer ID)
    -> notarytool submit + stapler staple
    -> scripts/create-dmg.sh (existing branded DMG script)
    -> Sparkle EdDSA sign
    -> gh release create (DMG + appcast.xml)

App launch
  -> Sparkle checks appcast.xml (every 24h)
  -> "Update available" dialog if newer version found
  -> User clicks Install -> download, replace, relaunch
```

## CI/CD Pipeline

### Trigger

Tag push matching `v*` (e.g., `v1.2.0`).

### Workflow: `.github/workflows/release.yml`

**Steps:**

1. **Checkout** code at the tagged commit.

2. **Import signing certificate.** Decode `DEVELOPER_ID_CERT_P12` secret (base64-encoded .p12) into a temporary keychain. This avoids touching the system keychain.

3. **Set version.** Extract version from tag (`v1.2.0` -> `1.2.0`). Set `MARKETING_VERSION` in the Xcode project. Set `CURRENT_PROJECT_VERSION` to the git commit count (auto-incrementing build number).

4. **Build.** `xcodebuild archive` with the `Release` configuration and `Developer ID` signing. Then `xcodebuild -exportArchive` using an `ExportOptions.plist` that specifies Developer ID distribution.

5. **Notarize.** `xcrun notarytool submit` the .app (zipped) to Apple. Wait for approval. Then `xcrun stapler staple` the ticket into the .app so it passes Gatekeeper offline.

6. **Create DMG.** Run the existing `scripts/create-dmg.sh` with the notarized .app. Output: `build/Eluu-AI-Installer.dmg`.

7. **Sign for Sparkle.** Use Sparkle's `sign_update` tool to generate an EdDSA signature of the DMG. This signature goes into the appcast.

8. **Generate appcast.xml.** Create the Sparkle appcast XML with: version, build number, download URL, file size, EdDSA signature. The download URL points to the GitHub Release asset.

9. **Create GitHub Release.** `gh release create v1.2.0` with the DMG and appcast.xml as assets. Release title: `Eluu AI v1.2.0`.

### ExportOptions.plist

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

### GitHub Secrets

| Secret | Purpose |
|--------|---------|
| `DEVELOPER_ID_CERT_P12` | Base64 of the Developer ID Application .p12 certificate |
| `DEVELOPER_ID_CERT_PASSWORD` | Password for the .p12 file |
| `APPLE_ID` | Apple ID email for notarytool |
| `APPLE_ID_PASSWORD` | App-specific password for notarytool |
| `APPLE_TEAM_ID` | `3XTA7ATAPR` |
| `SPARKLE_EDDSA_KEY` | EdDSA private key for signing Sparkle updates |

### Version Handling

- `MARKETING_VERSION` (user-facing, e.g., `1.2.0`) comes from the git tag.
- `CURRENT_PROJECT_VERSION` (build number) is the git commit count, auto-incrementing.
- CI updates both in the Xcode project before building. No manual version bumps needed.

## Sparkle Auto-Update

### Integration

1. **Add Sparkle via SPM.** Add `https://github.com/sparkle-project/Sparkle` as a Swift Package dependency in the Xcode project.

2. **Info.plist entries:**
   - `SUFeedURL`: `https://github.com/Ive-Everywhere/eluu-mac-app-service/releases/latest/download/appcast.xml`
   - `SUPublicEDKey`: The EdDSA public key (generated once, embedded in the app)

3. **Updater controller.** Add `SPUStandardUpdaterController` in `Eluu_AIApp.swift`. Sparkle handles check-on-launch, the update dialog, download, and relaunch.

4. **Entitlements.** `com.apple.security.network.client` is already present. No additional entitlements needed.

### appcast.xml Format

```xml
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Eluu AI</title>
    <item>
      <title>1.2.0</title>
      <sparkle:version>42</sparkle:version>
      <sparkle:shortVersionString>1.2.0</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <enclosure
        url="https://github.com/Ive-Everywhere/eluu-mac-app-service/releases/download/v1.2.0/Eluu-AI-Installer.dmg"
        sparkle:edSignature="BASE64_SIGNATURE_HERE"
        length="FILE_SIZE_BYTES"
        type="application/octet-stream"/>
    </item>
  </channel>
</rss>
```

### Update Flow (User Perspective)

1. App launches. Sparkle silently checks appcast.xml (first launch, then every 24h).
2. If a newer version exists, macOS-native dialog appears: "A new version of Eluu AI is available."
3. User clicks "Install Update." Sparkle downloads the DMG, extracts the .app, replaces the running app, relaunches.
4. No action needed if already on the latest version.

### Security

- Updates are verified via EdDSA signature. Public key is in the app, private key is in GitHub secrets.
- Even if a GitHub release is tampered with, the signature won't match and Sparkle rejects the update.

## Frontend Update

Update the download URL in `eluu-app` to point to the consolidated repo:

**From:** `https://github.com/Ive-Everywhere/Eluu-AI-Mac-Companion/releases/latest/download/Eluu-AI-Installer.dmg`
**To:** `https://github.com/Ive-Everywhere/eluu-mac-app-service/releases/latest/download/Eluu-AI-Installer.dmg`

Affected files: `coding-plan-page.tsx`, `plans-billing-page.tsx`.

## Deliverables

| File | Repo | Description |
|------|------|-------------|
| `.github/workflows/release.yml` | `eluu-mac-app-service` | CI/CD pipeline |
| `ExportOptions.plist` | `eluu-mac-app-service` | Developer ID export config |
| Sparkle SPM dependency | `eluu-mac-app-service` | Package.resolved entry |
| `Eluu_AIApp.swift` changes | `eluu-mac-app-service` | SPUStandardUpdaterController |
| `Info.plist` changes | `eluu-mac-app-service` | SUFeedURL, SUPublicEDKey |
| Download URL update | `eluu-app` | Point to source repo |

## One-Time Manual Setup

1. Export Developer ID Application certificate as .p12 from Keychain Access.
2. Base64-encode it: `base64 -i cert.p12 | pbcopy`. Add as `DEVELOPER_ID_CERT_P12` secret.
3. Create app-specific password at appleid.apple.com. Add as `APPLE_ID_PASSWORD` secret.
4. Generate Sparkle EdDSA keypair: download Sparkle, run `bin/generate_keys`. Add private key as `SPARKLE_EDDSA_KEY` secret. Copy public key into Info.plist as `SUPublicEDKey`.
5. Add all secrets to `Ive-Everywhere/eluu-mac-app-service` repo settings.
