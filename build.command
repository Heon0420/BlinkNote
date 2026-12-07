#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${BLINKNOTE_BUILD_DIR:-$PROJECT_DIR/build}"
APP_PATH="$BUILD_DIR/BlinkNote.app"
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install the Apple Command Line Tools with xcode-select --install."
    exit 1
fi
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources" "$BUILD_DIR/ModuleCache"

ditto "$PROJECT_DIR/Resources" "$APP_PATH/Contents/Resources"

xcrun swiftc -O -whole-module-optimization -swift-version 6 \
    -target arm64-apple-macosx13.0 \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    -framework AppKit \
    "$PROJECT_DIR/Sources/L10n.swift" "$PROJECT_DIR/Sources/Notebook.swift" "$PROJECT_DIR/Sources/NativeChrome.swift" "$PROJECT_DIR/Sources/NoteWindow.swift" "$PROJECT_DIR/Sources/TabShelf.swift" "$PROJECT_DIR/Sources/AppDelegate.swift" "$PROJECT_DIR/Sources/main.swift" \
    -o "$APP_PATH/Contents/MacOS/BlinkNote"
cp "$PROJECT_DIR/Info.plist" "$APP_PATH/Contents/Info.plist"
if [[ -n "${BLINKNOTE_DEVELOPER_ID:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$BLINKNOTE_DEVELOPER_ID" "$APP_PATH"
else
    codesign --force --sign - "$APP_PATH"
fi
codesign --verify --strict "$APP_PATH"
echo "Built: $APP_PATH"
echo "Run: open \"$APP_PATH\""
