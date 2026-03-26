#!/bin/bash
#
# create-dmg.sh — Build a branded DMG installer for Eluu AI
#
# Uses `create-dmg` (brew install create-dmg) for reliable DMG creation.
# Background image is pre-built at scripts/dmg-background@2x.png.
#
# Usage: ./scripts/create-dmg.sh /path/to/Eluu\ AI.app
#

set -euo pipefail

APP_NAME="Eluu AI"
DMG_NAME="Eluu-AI-Installer"
VOLUME_NAME="Eluu AI"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
OUTPUT_DIR="$PROJECT_DIR/build"
FINAL_DMG="$OUTPUT_DIR/${DMG_NAME}.dmg"
BG_IMG="$SCRIPT_DIR/dmg-background@2x.png"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

# Validate input
if [ -z "${1:-}" ]; then
    echo "Usage: $0 /path/to/Eluu AI.app"
    exit 1
fi

APP_PATH="$1"

if [ ! -d "$APP_PATH" ]; then
    echo -e "${RED}Error: App not found at $APP_PATH${NC}"
    exit 1
fi

if ! command -v create-dmg &>/dev/null; then
    echo -e "${RED}create-dmg not found. Install: brew install create-dmg${NC}"
    exit 1
fi

echo -e "${GREEN}=== Eluu AI DMG Builder ===${NC}"
echo "App: $APP_PATH"

mkdir -p "$OUTPUT_DIR"
rm -f "$FINAL_DMG"

# Extract .icns from the app for the volume icon
VOLICON="$OUTPUT_DIR/volicon.icns"
cp "$APP_PATH/Contents/Resources/AppIcon.icns" "$VOLICON" 2>/dev/null || true

CREATE_DMG_ARGS=(
    --volname "$VOLUME_NAME"
    --window-pos 200 120
    --window-size 540 380
    --icon-size 128
    --icon "$APP_NAME.app" 140 200
    --app-drop-link 400 200
    --hide-extension "$APP_NAME.app"
    --no-internet-enable
)

# Add background if available
if [ -f "$BG_IMG" ]; then
    CREATE_DMG_ARGS+=(--background "$BG_IMG")
fi

# Add volume icon if available
if [ -f "$VOLICON" ]; then
    CREATE_DMG_ARGS+=(--volicon "$VOLICON")
fi

create-dmg "${CREATE_DMG_ARGS[@]}" "$FINAL_DMG" "$APP_PATH"

rm -f "$VOLICON"

echo ""
echo -e "${GREEN}=== DMG created successfully ===${NC}"
echo "Output: $FINAL_DMG"
echo "Size:   $(du -h "$FINAL_DMG" | cut -f1)"
