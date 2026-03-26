#!/bin/bash
#
# generate-dmg-bg.sh — Generate branded DMG background image
#
# Creates a dark background with title, subtitle, and dashed arrow.
# Retina (2x) resolution to look sharp on HiDPI displays.
#
# Usage: ./scripts/generate-dmg-bg.sh <output.png> [window-width] [window-height]
#

set -euo pipefail

OUTPUT="${1:?Usage: $0 <output.png>}"
WIDTH="${2:-540}"
HEIGHT="${3:-380}"

# Retina: 2x
W=$((WIDTH * 2))
H=$((HEIGHT * 2))

# Icon center positions (2x) — must match create-dmg.sh
APP_X=$((140 * 2))
DROP_X=$((400 * 2))
ICON_Y=$((200 * 2))

# Colors
BG="#1C1C1E"
TITLE="#F5F0E8"
SUBTITLE="#A8A29E"
ARROW="#6B6560"

# Fonts
FONT_BOLD="/System/Library/Fonts/Helvetica.ttc"
FONT_REG="/System/Library/Fonts/HelveticaNeue.ttc"
[ -f "/Library/Fonts/SF-Pro-Text-Medium.otf" ] && FONT_BOLD="/Library/Fonts/SF-Pro-Text-Medium.otf"
[ -f "/Library/Fonts/SF-Pro-Text-Regular.otf" ] && FONT_REG="/Library/Fonts/SF-Pro-Text-Regular.otf"

# Build MVG draw file for the dashed arrow
DRAW_FILE=$(mktemp)
trap 'rm -f "$DRAW_FILE"' EXIT

{
    echo "stroke $ARROW"
    echo "stroke-width 3"
    echo "fill none"

    # Dashed line segments
    X=$((APP_X + 110))
    END=$((DROP_X - 110))
    while [ $X -lt $((END - 16)) ]; do
        echo "line $X,$ICON_Y $((X + 16)),$ICON_Y"
        X=$((X + 28))
    done

    # Arrowhead
    echo "stroke-width 3.5"
    echo "line $END,$ICON_Y $((END - 22)),$((ICON_Y - 22))"
    echo "line $END,$ICON_Y $((END - 22)),$((ICON_Y + 22))"
} > "$DRAW_FILE"

magick -size "${W}x${H}" "xc:${BG}" \
    -font "$FONT_BOLD" -pointsize 52 -fill "$TITLE" \
    -gravity North -annotate +0+60 "Eluu AI" \
    -font "$FONT_REG" -pointsize 26 -fill "$SUBTITLE" \
    -gravity North -annotate +0+130 "Drag to Applications to install" \
    -draw "@${DRAW_FILE}" \
    "$OUTPUT"

echo "Generated: $OUTPUT (${W}x${H})"
