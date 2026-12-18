#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d /tmp/zephyr-visual.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
OUTPUT_DIR="${ZEPHYR_BUILD_OUTPUT_DIR:-$ROOT/build}"
AUDIT_DIR="${ZEPHYR_AUDIT_DIR:-$OUTPUT_DIR/audit}"
mkdir -p "$AUDIT_DIR"
"$OUTPUT_DIR/Zephyr.app/Contents/MacOS/Zephyr" --diagnostics > "$AUDIT_DIR/diagnostics.json"
xcrun clang -target "$(uname -m)-apple-macosx13.0" -Wall -Wextra -Werror -c "$ROOT/Tests/MockSMC.c" -o "$WORK/mock.o"
SOURCES=()
for file in "$ROOT"/Sources/*.swift; do
  case "$file" in */HelperMain.swift) ;; *) SOURCES+=("$file") ;; esac
done
xcrun swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 5 -parse-as-library -strict-concurrency=minimal -warnings-as-errors -D ZEPHYR_TESTING \
  -import-objc-header "$ROOT/Tests/MockSMC.h" -framework Cocoa -framework SwiftUI -framework Security \
  "${SOURCES[@]}" "$ROOT/Tests/VisualChecks.swift" "$WORK/mock.o" -o "$WORK/visual-checks"
cd "$ROOT"
"$WORK/visual-checks" "$AUDIT_DIR/diagnostics.json" "$AUDIT_DIR"
