#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -gt 2 || ( $# -gt 0 && "$1" != "--ios" ) ]]; then
    echo "Usage: Scripts/test-editor.sh [--ios [booted-simulator-udid]]" >&2
    exit 2
fi

build=$(mktemp -d "${TMPDIR:-/tmp}/banana-editor.XXXXXXXX")
cleanup() {
    for binary in "$build/mac" "$build/ios"; do
        if [[ -f "$binary" ]]; then rm "$binary"; fi
    done
    rmdir "$build"
}
trap cleanup EXIT

editor=(App/Design/DesignTokens.swift App/Editor/NativeJournalEditor.swift)
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    "${editor[@]}" Tests/NativeEditor/main.swift -o "$build/mac"
"$build/mac"

# Explicitly opt in to the simulator. No app is installed or brought forward.
if [[ ${1:-} == "--ios" ]]; then
    xcrun --sdk iphonesimulator swiftc -swift-version 5 -target "$(uname -m)-apple-ios17.0-simulator" \
        "${editor[@]}" Tests/NativeEditor/iOS/main.swift -o "$build/ios"
    xcrun simctl spawn "${2:-booted}" "$build/ios"
fi
