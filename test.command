#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${BLINKNOTE_BUILD_DIR:-$PROJECT_DIR/build}"
mkdir -p "$BUILD_DIR/ModuleCache"
TEST_BUNDLE="$BUILD_DIR/TestResources.bundle"
mkdir -p "$TEST_BUNDLE/Contents/Resources"
cp "$PROJECT_DIR/Info.plist" "$TEST_BUNDLE/Contents/Info.plist"
ditto "$PROJECT_DIR/Resources" "$TEST_BUNDLE/Contents/Resources"
export BLINKNOTE_TEST_BUNDLE="$TEST_BUNDLE"
xcrun swiftc -D BLINKNOTE_TESTS -swift-version 6 -target arm64-apple-macosx13.0 \
    -module-cache-path "$BUILD_DIR/ModuleCache" -framework AppKit \
    "$PROJECT_DIR/Sources/L10n.swift" "$PROJECT_DIR/Sources/Notebook.swift" "$PROJECT_DIR/Sources/NoteFormatting.swift" "$PROJECT_DIR/Sources/NativeChrome.swift" "$PROJECT_DIR/Sources/NoteWindow.swift" "$PROJECT_DIR/Sources/TabShelf.swift" "$PROJECT_DIR/Sources/AppDelegate.swift" "$PROJECT_DIR/Tests/BehaviorTests.swift" \
    -o "$BUILD_DIR/BehaviorTests"
"$BUILD_DIR/BehaviorTests"

RESTORE_DIR="$(mktemp -d)"
WRITER_PID=""
cleanup() {
    if [[ -n "$WRITER_PID" ]]; then kill -KILL "$WRITER_PID" 2>/dev/null || true; fi
    rm -rf -- "$RESTORE_DIR"
}
trap cleanup EXIT
"$BUILD_DIR/BehaviorTests" --writer "$RESTORE_DIR" &
WRITER_PID=$!
for attempt in {1..100}; do
    if [[ -f "$RESTORE_DIR/ready" ]]; then break; fi
    if ! kill -0 "$WRITER_PID" 2>/dev/null; then break; fi
    sleep 0.05
done
if [[ ! -f "$RESTORE_DIR/ready" ]]; then
    echo 'FAIL: test process did not finish typing' >&2
    exit 1
fi
kill -KILL "$WRITER_PID"
STATUS=0
wait "$WRITER_PID" 2>/dev/null || STATUS=$?
WRITER_PID=""
if [[ "$STATUS" -ne 137 ]]; then
    echo "FAIL: expected SIGKILL, got exit code $STATUS" >&2
    exit 1
fi
"$BUILD_DIR/BehaviorTests" --reader "$RESTORE_DIR"
