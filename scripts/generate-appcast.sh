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
