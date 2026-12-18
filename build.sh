#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
ZEPHYR_BUILD_DIR="${ZEPHYR_BUILD_OUTPUT_DIR:-$ROOT/build}"
SDK="$(xcrun --show-sdk-path)"
VARIANT="${ZEPHYR_BUILD_VARIANT:-production}"
SWIFT_FLAGS=(-D ZEPHYR_PRODUCTION)
BUNDLE_ID=com.alcanca.zephyr
if [ "$VARIANT" = sandbox ]; then
  [ -n "${ZEPHYR_BUILD_OUTPUT_DIR:-}" ] || { echo "Sandbox requires an isolated output directory" >&2; exit 1; }
  SWIFT_FLAGS=(-D ZEPHYR_SANDBOX)
  BUNDLE_ID=com.alcanca.zephyr.sandbox
elif [ "$VARIANT" != production ]; then echo "Invalid build variant" >&2; exit 1; fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zephyr-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Zephyr.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
if [ "$VARIANT" = sandbox ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Zephyr QA" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName Zephyr QA" "$APP/Contents/Info.plist"
  if [ -n "${ZEPHYR_QA_VERSION:-}" ] || [ -n "${ZEPHYR_QA_BUILD:-}" ]; then
    [[ "${ZEPHYR_QA_VERSION:-}" =~ ^1\.[0-9]+\.[0-9]+$ ]] && [[ "${ZEPHYR_QA_BUILD:-}" =~ ^[0-9]+$ ]] || { echo "Invalid QA version/build" >&2; exit 1; }
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $ZEPHYR_QA_VERSION" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $ZEPHYR_QA_BUILD" "$APP/Contents/Info.plist"
  fi
fi

COMMON=("$ROOT/Sources/ZephyrEnvironment.swift" "$ROOT/Sources/SMCController.swift" "$ROOT/Sources/FanControlService.swift" "$ROOT/Sources/SocketIO.swift" "$ROOT/Sources/HelperClient.swift" "$ROOT/Sources/Base64URL.swift")
APP_SOURCES=("$ROOT/Sources/FadingScrollView.swift" "$ROOT/Sources/ThermalMonitor.swift" "$ROOT/Sources/TemperatureSelection.swift" "$ROOT/Sources/TemperatureViews.swift" "$ROOT/Sources/ContentView.swift" "$ROOT/Sources/ZephyrApp.swift" "$ROOT/Sources/ZephyrModel.swift" "$ROOT/Sources/FanCommandClient.swift" "$ROOT/Sources/HelperInstaller.swift" "$ROOT/Sources/UpdateService.swift")
compile() {
  local arch="$1"
  local target="${arch}-apple-macosx13.0"
  xcrun clang -c "$ROOT/Sources/smc.c" -target "$target" -isysroot "$SDK" -O2 -Wall -Wextra -Werror -o "$WORK/smc-$arch.o"
  xcrun clang -c "$ROOT/Sources/hid.c" -target "$target" -isysroot "$SDK" -O2 -Wall -Wextra -Werror -o "$WORK/hid-$arch.o"
  xcrun swiftc "${SWIFT_FLAGS[@]}" -swift-version 5 -O -parse-as-library -strict-concurrency=minimal -warnings-as-errors -target "$target" -sdk "$SDK" \
    -import-objc-header "$ROOT/Sources/smc.h" -framework IOKit -framework Foundation -framework Security \
    "${COMMON[@]}" "$ROOT/Sources/HelperAuthentication.swift" "$ROOT/Sources/HelperServer.swift" "$ROOT/Sources/HelperMain.swift" \
    "$WORK/smc-$arch.o" "$WORK/hid-$arch.o" -o "$WORK/ZephyrHelper-$arch"
  xcrun swiftc "${SWIFT_FLAGS[@]}" -swift-version 5 -O -parse-as-library -strict-concurrency=minimal -warnings-as-errors -target "$target" -sdk "$SDK" \
    -import-objc-header "$ROOT/Sources/smc.h" -framework IOKit -framework Cocoa -framework SwiftUI -framework Security \
    "${COMMON[@]}" "${APP_SOURCES[@]}" "$WORK/smc-$arch.o" "$WORK/hid-$arch.o" -o "$WORK/Zephyr-$arch"
}
compile arm64
compile x86_64
lipo -create "$WORK/Zephyr-arm64" "$WORK/Zephyr-x86_64" -output "$APP/Contents/MacOS/Zephyr"
lipo -create "$WORK/ZephyrHelper-arm64" "$WORK/ZephyrHelper-x86_64" -output "$APP/Contents/MacOS/ZephyrHelper"
chmod 755 "$APP/Contents/MacOS/Zephyr" "$APP/Contents/MacOS/ZephyrHelper"
IDENTITY="${ZEPHYR_SIGNING_IDENTITY:--}"
SIGNING_OPTIONS=(--force --sign "$IDENTITY")
if [ "$IDENTITY" != "-" ]; then SIGNING_OPTIONS+=(--options runtime --timestamp); fi
codesign "${SIGNING_OPTIONS[@]}" --identifier "$BUNDLE_ID.helper" "$APP/Contents/MacOS/ZephyrHelper"
codesign "${SIGNING_OPTIONS[@]}" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --deep --strict "$APP"
# Preserve the last successful build until every compile and signing check has passed.
mkdir -p "$ZEPHYR_BUILD_DIR"
STAGED="$ZEPHYR_BUILD_DIR/.Zephyr-$(uuidgen).app"
ditto "$APP" "$STAGED"
rm -rf "$ZEPHYR_BUILD_DIR/Zephyr.app"
mv "$STAGED" "$ZEPHYR_BUILD_DIR/Zephyr.app"
echo "built $ZEPHYR_BUILD_DIR/Zephyr.app"
