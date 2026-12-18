#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d /tmp/zephyr-tests.XXXXXX)"
VARIANT_FLAGS=(-D ZEPHYR_PRODUCTION)
if [ "${ZEPHYR_BUILD_VARIANT:-production}" = sandbox ]; then VARIANT_FLAGS=(-D ZEPHYR_SANDBOX); fi
trap 'rm -rf "$WORK"' EXIT
if [ "${1:-}" != "--skip-build" ]; then "$ROOT/build.sh"; fi
xcrun clang -Wall -Wextra -Werror -framework IOKit -framework CoreFoundation "$ROOT/Tests/SMCTransportTests.c" -o "$WORK/transport"
"$WORK/transport"
xcrun clang -Wall -Wextra -Werror -framework CoreFoundation "$ROOT/Tests/HIDTests.c" -o "$WORK/hid"
"$WORK/hid"
xcrun clang -target "$(uname -m)-apple-macosx13.0" -Wall -Wextra -Werror -c "$ROOT/Tests/MockSMC.c" -o "$WORK/mock.o"
SOURCES=()
for file in "$ROOT"/Sources/*.swift; do
  case "$file" in */HelperMain.swift) ;; *) SOURCES+=("$file") ;; esac
done
xcrun swiftc "${VARIANT_FLAGS[@]}" -target "$(uname -m)-apple-macosx13.0" -swift-version 5 -parse-as-library -strict-concurrency=minimal -warnings-as-errors -D ZEPHYR_TESTING \
  -import-objc-header "$ROOT/Tests/MockSMC.h" -framework Cocoa -framework SwiftUI -framework Security \
  "${SOURCES[@]}" "$ROOT/Tests/ManualControlTests.swift" "$ROOT/Tests/RegressionTests.swift" "$WORK/mock.o" -o "$WORK/regressions"
mkdir -p "$WORK/cases"
if [ "${2:-}" = "--temperatures" ]; then
  "$WORK/regressions" --temperatures
  exit 0
fi
"$WORK/regressions" "$WORK/cases" "${ZEPHYR_TEST_APP:-$ROOT/build/Zephyr.app}"
python3 "$ROOT/Tests/socket_regression.py" "$WORK/regressions" "$WORK"
