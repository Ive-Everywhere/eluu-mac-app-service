#!/bin/bash
# Publishes a signed Eluu Desktop draft, then points installed apps at it.
# Usage: scripts/publish-desktop.sh VERSION
set -euo pipefail

VERSION="$1"
TAG="desktop-v$VERSION"
FEED_TAG="desktop-feed"
ARCHIVE="Eluu-Desktop-$VERSION-darwin-aarch64.app.tar.gz"
DMG="Eluu-Desktop-$VERSION-macos-arm64.dmg"
DOWNLOADS="https://github.com/$GITHUB_REPOSITORY/releases/download"

fail() { echo "::error::$*"; exit 1; }
latest() { gh api "repos/$GITHUB_REPOSITORY/releases/latest" -q .tag_name; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Expected a MAJOR.MINOR.PATCH version."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The unsigned build must be gone, and nothing unexpected may become public.
assets="$(gh release view "$TAG" --json assets -q '.assets[].name' | sort)"
expected="$(printf '%s\n' "$ARCHIVE" "$DMG" latest.json | sort)"
[[ "$assets" == "$expected" ]] || fail "The draft does not contain exactly the signed files."

gh release download "$TAG" --dir "$work" -p "$ARCHIVE" -p latest.json
[[ "$(jq -r .version "$work/latest.json")" == "$VERSION" ]] || fail "latest.json has the wrong version."
[[ "$(jq -r '.platforms["darwin-aarch64"].url' "$work/latest.json")" == "$DOWNLOADS/$TAG/$ARCHIVE" ]] ||
  fail "latest.json has the wrong download address."
jq -r '.platforms["darwin-aarch64"].signature' "$work/latest.json" | base64 -d > "$work/minisig"
printf '%s' "$ELUU_UPDATE_PUBKEY" | base64 -d > "$work/update.pub"
comment="$(minisign -VQm "$work/$ARCHIVE" -x "$work/minisig" -p "$work/update.pub")" ||
  fail "The update signature is not valid."
[[ "$comment" == "version:$VERSION" ]] || fail "The update signature has the wrong version."

# The Eluu AI app updates from this repo's "latest" release. Prereleases never become latest.
before="$(latest)"
gh release edit "$TAG" --draft=false --prerelease --latest=false
[[ "$(latest)" == "$before" ]] || fail "The latest release changed. Eluu AI updates need checking now."

curl -fsSL --retry 5 --retry-all-errors -o "$work/public" "$DOWNLOADS/$TAG/$ARCHIVE"
cmp "$work/public" "$work/$ARCHIVE" || fail "The public download does not match."

# Last, so installed apps only hear about files they can already download.
gh release view "$FEED_TAG" >/dev/null 2>&1 ||
  gh release create "$FEED_TAG" --target "$GITHUB_SHA" --prerelease --latest=false \
    --title "Eluu Desktop update feed" \
    --notes "Used by Eluu Desktop to find updates. Don't delete it. Installers are in the desktop-v releases."
gh release upload "$FEED_TAG" "$work/latest.json" --clobber
[[ "$(latest)" == "$before" ]] || fail "The latest release changed. Eluu AI updates need checking now."
echo "Published $DOWNLOADS/$TAG/$DMG"
