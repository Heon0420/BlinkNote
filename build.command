#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${BLINKNOTE_BUILD_DIR:-$PROJECT_DIR/build}"
APP_PATH="$BUILD_DIR/BlinkNote.app"
SPARKLE_DIR="${BLINKNOTE_SPARKLE_DIR:-$BUILD_DIR/Sparkle-2.10.1}"
bash "$PROJECT_DIR/Packaging/fetch-sparkle.sh" "$SPARKLE_DIR"
FRAMEWORK="$APP_PATH/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP_PATH/Contents/Frameworks"
ditto "$SPARKLE_DIR/Sparkle.framework" "$FRAMEWORK"
ditto "$SPARKLE_DIR/LICENSE" "$APP_PATH/Contents/Resources/Sparkle-LICENSE.txt"
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install the Apple Command Line Tools with xcode-select --install."
    exit 1
fi
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources" "$BUILD_DIR/ModuleCache"

ditto "$PROJECT_DIR/Resources" "$APP_PATH/Contents/Resources"

xcrun swiftc -O -whole-module-optimization -swift-version 6 \
    -target arm64-apple-macosx13.0 \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    -framework AppKit -F "$SPARKLE_DIR" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "$PROJECT_DIR/Sources/L10n.swift" "$PROJECT_DIR/Sources/Notebook.swift" "$PROJECT_DIR/Sources/NoteFormatting.swift" "$PROJECT_DIR/Sources/NativeChrome.swift" "$PROJECT_DIR/Sources/NoteWindow.swift" "$PROJECT_DIR/Sources/TabShelf.swift" "$PROJECT_DIR/Sources/AppDelegate.swift" "$PROJECT_DIR/Sources/main.swift" \
    -o "$APP_PATH/Contents/MacOS/BlinkNote"
cp "$PROJECT_DIR/Info.plist" "$APP_PATH/Contents/Info.plist"
if [[ -n "${BLINKNOTE_DEVELOPER_ID:-}" ]]; then
    sign=(codesign --force --options runtime --timestamp --sign "$BLINKNOTE_DEVELOPER_ID")
    version="$FRAMEWORK/Versions/Current"
    for component in "$version"/XPCServices/*.xpc "$version/Autoupdate" "$version/Updater.app" "$FRAMEWORK" "$APP_PATH"; do
        "${sign[@]}" "$component"
    done
else
    codesign --force --sign - "$APP_PATH"
fi
codesign --verify --deep --strict "$APP_PATH"
echo "Built: $APP_PATH"
echo "Run: open \"$APP_PATH\""
