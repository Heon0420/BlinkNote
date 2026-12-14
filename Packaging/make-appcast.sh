#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${BLINKNOTE_BUILD_DIR:-$ROOT/build}"
SPARKLE_DIR="${BLINKNOTE_SPARKLE_DIR:-$BUILD_DIR/Sparkle-2.10.1}"
bash "$ROOT/Packaging/fetch-sparkle.sh" "$SPARKLE_DIR"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$BUILD_DIR/BlinkNote.app/Contents/Info.plist")"
key="$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$BUILD_DIR/BlinkNote.app/Contents/Info.plist")"
test "$("$SPARKLE_DIR/bin/generate_keys" --account blinknote -p)" = "$key" || {
    echo 'The BlinkNote update-signing key is missing or does not match the app.' >&2
    exit 1
}
DIST="${BLINKNOTE_DIST_DIR:-$ROOT/dist}"
archive="$DIST/BlinkNote-$version-AppleSilicon.dmg"
test -f "$archive"
temp="$(mktemp -d)"
trap 'rm -rf -- "$temp"' EXIT
cp "$archive" "$temp/"
"$SPARKLE_DIR/bin/generate_appcast" --account blinknote \
    --download-url-prefix "https://github.com/Heon0420/BlinkNote/releases/download/v$version/" \
    "$temp"
mv -f "$temp/appcast.xml" "$DIST/appcast.xml"
echo "Built: $DIST/appcast.xml"
