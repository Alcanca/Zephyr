#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ "${1:-}" != "--skip-build" ]; then "$ROOT/build.sh"; fi
OUTPUT_DIR="${ZEPHYR_BUILD_OUTPUT_DIR:-$ROOT/build}"
APP="$OUTPUT_DIR/Zephyr.app"
codesign --verify --deep --strict "$APP"
mkdir -p "$OUTPUT_DIR/release"
ARCHIVE="$OUTPUT_DIR/release/Zephyr.zip"
# ditto updates an existing archive, so always create a fresh one.
rm -f "$ARCHIVE"
ditto -c -k --keepParent "$APP" "$ARCHIVE"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
xcrun stapler validate "$APP"
spctl --assess --type execute "$APP"
node "$ROOT/scripts/sign-update.mjs" "$ARCHIVE" "$VERSION" "$BUILD" "$OUTPUT_DIR/release/latest.json"
