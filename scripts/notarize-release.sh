#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${ZEPHYR_SIGNING_IDENTITY:?Set a Developer ID Application signing identity}"
NOTARY_ARGS=()
if [ -n "${ZEPHYR_NOTARY_PROFILE:-}" ]; then
  NOTARY_ARGS=(--keychain-profile "$ZEPHYR_NOTARY_PROFILE")
else
  : "${ZEPHYR_NOTARY_KEY:?Set a notarytool Keychain profile or an existing Apple API key file}"
  : "${ZEPHYR_NOTARY_KEY_ID:?Set the Apple API key identifier}"
  NOTARY_ARGS=(--key "$ZEPHYR_NOTARY_KEY" --key-id "$ZEPHYR_NOTARY_KEY_ID")
  if [ -n "${ZEPHYR_NOTARY_ISSUER:-}" ]; then NOTARY_ARGS+=(--issuer "$ZEPHYR_NOTARY_ISSUER"); fi
fi
OUTPUT_DIR="${ZEPHYR_BUILD_OUTPUT_DIR:-$ROOT/build}"
export ZEPHYR_TEST_APP="$OUTPUT_DIR/Zephyr.app"
case "$ZEPHYR_SIGNING_IDENTITY" in
  'Developer ID Application:'*) ;;
  *) echo "Distribution requires a Developer ID Application identity." >&2; exit 1 ;;
esac
"$ROOT/build.sh" || exit 1
ZEPHYR_REQUIRE_DEVELOPER_ID=1 "$ROOT/scripts/test.sh" --skip-build || exit 1
APP="$OUTPUT_DIR/Zephyr.app"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zephyr-notary.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
ditto -c -k --keepParent "$APP" "$WORK/Zephyr.zip"
mkdir -p "$OUTPUT_DIR/release"
xcrun notarytool submit "$WORK/Zephyr.zip" "${NOTARY_ARGS[@]}" --wait --output-format json > "$OUTPUT_DIR/release/notarization.json"
python3 - "$OUTPUT_DIR/release/notarization.json" <<'PY'
import json, sys
result = json.load(open(sys.argv[1]))
if result.get('status') != 'Accepted':
    raise SystemExit('Notarization was not accepted; inspect the submission log before distributing.')
PY
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
codesign --verify --deep --strict "$APP"
spctl --assess --type execute --verbose=2 "$APP"
# Stapling changes the archive: hash the final deliverable, never the submission ZIP.
"$ROOT/scripts/package-release.sh" --skip-build
echo "Notarized release prepared locally; nothing published."
