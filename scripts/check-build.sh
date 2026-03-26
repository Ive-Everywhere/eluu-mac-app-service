#!/bin/bash
#
# check-build.sh — Local CI check matching GitHub Actions build config
#
# Runs xcodebuild with the same flags as CI (Release, no signing,
# strict concurrency via MemberImportVisibility).
#
# Usage: ./scripts/check-build.sh
#

set -euo pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${YELLOW}Running local CI build check...${NC}"

# Ensure xcodebuild is available
if ! command -v xcodebuild &>/dev/null; then
    echo -e "${RED}xcodebuild not found. Run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer${NC}"
    exit 1
fi

cd "$(git rev-parse --show-toplevel)"

xcodebuild build \
    -project "Eluu AI.xcodeproj" \
    -scheme "Eluu AI" \
    -configuration Release \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    MACOSX_DEPLOYMENT_TARGET=15.0 \
    OTHER_SWIFT_FLAGS="-enable-upcoming-feature MemberImportVisibility" \
    -quiet \
    2>&1

if [ $? -eq 0 ]; then
    echo -e "${GREEN}Build check passed.${NC}"
else
    echo -e "${RED}Build check failed. Fix errors before pushing.${NC}"
    exit 1
fi
