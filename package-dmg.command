#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${BLINKNOTE_BUILD_DIR:-$PROJECT_DIR/build}"
OUT_DIR="${BLINKNOTE_DIST_DIR:-$PROJECT_DIR/dist}"
APP="$BUILD_DIR/BlinkNote.app"
DMGBUILD="${BLINKNOTE_DMGBUILD:-dmgbuild}"
mkdir -p "$OUT_DIR"
if ! command -v "$DMGBUILD" >/dev/null 2>&1; then
    echo 'Install the installer build tools with python3 -m pip install -r Packaging/requirements.txt.'
    exit 1
fi
if [[ ! -d "$APP" ]]; then
    bash "$PROJECT_DIR/build.command"
fi
codesign --verify --deep --strict "$APP"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
OUTPUT="$OUT_DIR/BlinkNote-$VERSION-AppleSilicon.dmg"
SCRATCH="$(mktemp -d "$OUT_DIR/.blinknote-installer.XXXXXX")"
trap 'rm -rf -- "$SCRATCH"' EXIT
xcrun swift "$PROJECT_DIR/Packaging/InstallerArtwork.swift" "$SCRATCH/Install.png"
"$DMGBUILD" -s "$PROJECT_DIR/Packaging/dmg-settings.py" \
    -D "app=$APP" -D "background=$SCRATCH/Install.png" \
    BlinkNote "$SCRATCH/BlinkNote.dmg"
hdiutil verify "$SCRATCH/BlinkNote.dmg" -quiet
mv -f "$SCRATCH/BlinkNote.dmg" "$OUTPUT"
echo "Built: $OUTPUT"
