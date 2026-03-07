#!/bin/bash
#
# create-dmg.sh — Build a branded DMG installer for Eluu AI
#
# Usage: ./scripts/create-dmg.sh [path-to-app]
#

set -euo pipefail

APP_NAME="Eluu AI"
DMG_NAME="Eluu-AI-Installer"
DMG_TEMP_NAME="Eluu-AI-temp"
VOLUME_NAME="Eluu AI"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
OUTPUT_DIR="$PROJECT_DIR/build"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${GREEN}=== Eluu AI DMG Builder ===${NC}"

# Determine app path
if [ -n "${1:-}" ]; then
    APP_PATH="$1"
else
    echo "Usage: $0 /path/to/Eluu AI.app"
    exit 1
fi

if [ ! -d "$APP_PATH" ]; then
    echo "Error: App not found at $APP_PATH"
    exit 1
fi

echo -e "${GREEN}App: $APP_PATH${NC}"

mkdir -p "$OUTPUT_DIR"

# Step 1: Generate the oversized background image
# Contains: title, subtitle, arrow, and folder icon (no icon labels)
echo -e "${YELLOW}Generating DMG background...${NC}"
BACKGROUND_IMG="$OUTPUT_DIR/dmg-background.png"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift \
    -sdk "$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun --sdk macosx --show-sdk-path)" \
    "$SCRIPT_DIR/generate-dmg-background.swift" "$BACKGROUND_IMG"

# Step 2: Create staging folder
STAGING_DIR="$OUTPUT_DIR/dmg-staging"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"

# Copy app — name it with a single space so Finder's label is invisible
# (.app extension is hidden by Finder automatically)
cp -R "$APP_PATH" "$STAGING_DIR/ .app"

# Create Applications alias via Python for reliable Unicode handling
# Named with a non-breaking space (U+00A0) so label is invisible
echo -e "${YELLOW}Creating Applications alias...${NC}"
python3 << PYEOF
import subprocess
staging = """$STAGING_DIR"""
script = 'tell application "Finder"\n'
script += '    set stagingFolder to (POSIX file "' + staging + '" as alias)\n'
script += '    set appsAlias to make new alias file at stagingFolder to (POSIX file "/Applications" as alias)\n'
script += '    set name of appsAlias to "\u00A0"\n'
script += 'end tell'
subprocess.run(['osascript', '-e', script], check=True)
PYEOF

# Hidden background folder
mkdir -p "$STAGING_DIR/.background"
cp "$BACKGROUND_IMG" "$STAGING_DIR/.background/background.png"

# Step 3: Create a read-write DMG
RW_DMG="$OUTPUT_DIR/${DMG_TEMP_NAME}.dmg"
FINAL_DMG="$OUTPUT_DIR/${DMG_NAME}.dmg"
rm -f "$RW_DMG" "$FINAL_DMG"

echo -e "${YELLOW}Creating temporary DMG...${NC}"
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDRW \
    -size 20m \
    "$RW_DMG"

# Step 4: Mount and customize
echo -e "${YELLOW}Customizing DMG window layout...${NC}"

MOUNT_DIR="/Volumes/${VOLUME_NAME}"

# Unmount if already mounted
if [ -d "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" -quiet -force 2>/dev/null || true
    sleep 1
fi

hdiutil attach "$RW_DMG" -mountpoint "$MOUNT_DIR" -noverify -noautoopen

sleep 2

# Apply layout — reference items by their invisible names
# App = " .app" (space), Alias = U+00A0 (non-breaking space)
python3 << PYEOF
import subprocess
script = '''
tell application "Finder"
    tell disk "Eluu AI"
        open
        delay 2

        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false

        set the bounds of container window to {200, 200, 740, 580}

        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 80
        set text size of theViewOptions to 10
        set background picture of theViewOptions to file ".background:background.png"

        set position of item " .app" of container window to {135, 200}
        set position of item "\u00A0" of container window to {405, 200}

        close
        open
        delay 2
        close
    end tell
end tell
'''
subprocess.run(['osascript', '-e', script], check=True)
PYEOF

sync
sleep 2
hdiutil detach "$MOUNT_DIR" -quiet

# Step 5: Convert to compressed read-only DMG
echo -e "${YELLOW}Compressing final DMG...${NC}"
hdiutil convert "$RW_DMG" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -o "$FINAL_DMG"

# Cleanup
rm -f "$RW_DMG"
rm -rf "$STAGING_DIR"
rm -f "$BACKGROUND_IMG"

echo ""
echo -e "${GREEN}=== DMG created successfully ===${NC}"
echo -e "Output: ${FINAL_DMG}"
echo -e "Size:   $(du -h "$FINAL_DMG" | cut -f1)"
