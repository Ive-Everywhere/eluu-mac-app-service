#!/bin/bash
# Signs, notarizes and packages an unsigned Eluu Desktop build.
# Logs are public. Print nothing from the environment, and never run the app here.
# Usage: scripts/sign-desktop.sh VERSION UNSIGNED_ZIP OUTPUT_DIR
set -euo pipefail

VERSION="$1"
ZIP="$2"
OUT="$3"

PRODUCT="Eluu Desktop"
ID="ai.eluu.desktop"
TEAM="$APPLE_TEAM_ID"
ARCH="arm64"
PLATFORM="darwin-aarch64"
TAG="desktop-v$VERSION"
DOWNLOADS="https://github.com/$GITHUB_REPOSITORY/releases/download"
FEED="$DOWNLOADS/desktop-feed/latest.json"
ARCHIVE="Eluu-Desktop-$VERSION-$PLATFORM.app.tar.gz"
DMG="Eluu-Desktop-$VERSION-macos-$ARCH.dmg"

fail() { echo "::error::$*"; exit 1; }
plist() { /usr/bin/plutil -extract "$2" raw -o - "$1/Contents/Info.plist"; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Expected a MAJOR.MINOR.PATCH version."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$OUT" "$work/image" "$work/check"

ditto -x -k "$ZIP" "$work/image"
[[ "$(ls -A "$work/image")" == "$PRODUCT.app" ]] || fail "The build must contain only $PRODUCT.app."
app="$work/image/$PRODUCT.app"
desktop="$app/Contents/MacOS/eluu-desktop"
agent="$app/Contents/MacOS/eluu-device"

[[ "$(plist "$app" CFBundleIdentifier)" == "$ID" ]] || fail "Unexpected bundle identifier."
[[ "$(plist "$app" CFBundleShortVersionString)" == "$VERSION" ]] || fail "The build is not version $VERSION."
[[ "$(plist "$app" CFBundleExecutable)" == "eluu-desktop" ]] || fail "Unexpected executable."
for binary in "$desktop" "$agent"; do
  [[ -f "$binary" && -x "$binary" && ! -L "$binary" ]] || fail "Missing $(basename "$binary")."
  [[ "$(lipo -archs "$binary")" == "$ARCH" ]] || fail "$(basename "$binary") is not $ARCH."
done
# An app built without these could be installed but would never update itself.
grep -aqF "$FEED" "$desktop" || fail "The build does not use this update feed."
grep -aqF "$ELUU_UPDATE_PUBKEY" "$desktop" || fail "The build does not trust this update key."

# minisign 2 can also make a newer key type, which the app cannot read.
[[ "$(printf '%s' "$ELUU_UPDATE_PUBKEY" | base64 -d | tail -n 1 | base64 -d | head -c 2)" == "Ed" ]] ||
  fail "The update key is not an Ed25519 key."

identity="$(security find-identity -v -p codesigning "$SIGNING_KEYCHAIN" |
  awk -v team="($TEAM)\"" '/"Developer ID Application: / && index($0, team) {print $2}')"
[[ "$identity" =~ ^[0-9A-F]{40}$ ]] || fail "Expected exactly one Developer ID certificate for the team."

sign() { codesign --force --timestamp --keychain "$SIGNING_KEYCHAIN" --sign "$identity" "$@"; }
trusted() {
  codesign --verify --strict \
    -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\" and identifier \"$2\"" "$1"
}
check_app() {
  trusted "$1/Contents/MacOS/eluu-device" "$ID.agent"
  trusted "$1" "$ID"
  codesign --verify --deep --strict "$1"
  xcrun stapler validate "$1"
  codesign --verify --check-notarization -R="notarized" "$1"
}
notarize() {
  # A finished submission can still be rejected, so check the verdict itself.
  local report="$work/notary.json" status
  xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_ID_PASSWORD" \
    --team-id "$TEAM" --wait --timeout 45m --output-format json > "$report" ||
    fail "Apple did not finish checking $(basename "$1")."
  status="$(plutil -extract status raw -o - "$report")"
  [[ "$status" == "Accepted" ]] ||
    fail "Apple returned $status for submission $(plutil -extract id raw -o - "$report")."
  xcrun stapler staple "$2"
}

echo "Signing the app"
sign --options runtime --identifier "$ID.agent" "$agent"
sign --options runtime "$app"
ditto -c -k --keepParent "$app" "$work/app.zip"
notarize "$work/app.zip" "$app"
check_app "$app"

echo "Creating the update"
COPYFILE_DISABLE=1 tar -czf "$OUT/$ARCHIVE" -C "$work/image" "$PRODUCT.app"
tar -xzf "$OUT/$ARCHIVE" -C "$work/check"
check_app "$work/check/$PRODUCT.app"

(umask 077; printf '%s\n' "$ELUU_UPDATE_KEY" > "$work/update.key")
printf '%s' "$ELUU_UPDATE_PUBKEY" | base64 -d > "$work/update.pub"
printf '%s\n' "$ELUU_UPDATE_KEY_PASSWORD" |
  minisign -Sm "$OUT/$ARCHIVE" -x "$work/update.minisig" -s "$work/update.key" \
    -t "version:$VERSION" >/dev/null 2>&1 || fail "Could not sign the update."
rm "$work/update.key"
# Installed apps reject an update unless this signed comment matches its version.
comment="$(minisign -VQm "$OUT/$ARCHIVE" -x "$work/update.minisig" -p "$work/update.pub")" ||
  fail "The update signature is not valid."
[[ "$comment" == "version:$VERSION" ]] || fail "The update signature has the wrong version."

jq -n --arg version "$VERSION" --arg platform "$PLATFORM" \
  --arg url "$DOWNLOADS/$TAG/$ARCHIVE" \
  --arg signature "$(base64 < "$work/update.minisig" | tr -d '\n')" \
  '{version: $version, platforms: {($platform): {url: $url, signature: $signature}}}' > "$OUT/latest.json"

echo "Creating the installer"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -srcfolder "$work/image" -volname "$PRODUCT" -format UDZO -fs HFS+ "$OUT/$DMG"
sign --identifier "$ID.dmg" "$OUT/$DMG"
notarize "$OUT/$DMG" "$OUT/$DMG"
trusted "$OUT/$DMG" "$ID.dmg"
xcrun stapler validate "$OUT/$DMG"
hdiutil verify -quiet "$OUT/$DMG"

(cd "$OUT" && shasum -a 256 "$DMG" "$ARCHIVE" latest.json)
