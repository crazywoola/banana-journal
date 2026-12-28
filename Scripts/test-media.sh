#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local/media-check
scratch=$(mktemp -d "$PWD/.local/media-check/scratch-XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/home"
compiler=(xcrun --sdk macosx swiftc -swift-version 5 -enable-bare-slash-regex
          -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$scratch/modules")
"${compiler[@]}" -module-name JournalCore -emit-module -emit-module-path "$scratch/JournalCore.swiftmodule" \
    -emit-library -static -o "$scratch/libJournalCore.a" Sources/JournalCore/*.swift
"${compiler[@]}" -parse-as-library -I "$scratch" -L "$scratch" -lJournalCore \
    App/Design/DesignTokens.swift App/Views/{Appearance,JournalMediaView}.swift Tests/NativeMedia/main.swift -o "$scratch/check"
# Exercise the real card artwork with our bundled landscape asset.
card="$scratch/CardChecks.app/Contents"
mkdir -p "$card/MacOS" "$card/Resources"
plutil -create xml1 "$card/Info.plist"
plutil -insert CFBundleIdentifier -string tests.banana.card "$card/Info.plist"
plutil -insert CFBundleExecutable -string check-card "$card/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$card/Info.plist"
xcrun actool --platform macosx --minimum-deployment-target 14.0 --target-device mac \
    --output-format human-readable-text --compile "$card/Resources" App/Assets.xcassets
"${compiler[@]}" -parse-as-library -I "$scratch" -L "$scratch" -lJournalCore \
    App/Design/DesignTokens.swift App/Views/{Appearance,JournalMediaView,MemoCard}.swift \
    Tests/MemoCard/main.swift -o "$card/MacOS/check-card"
cd "$scratch"
env -i HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch" "$scratch/check"
env -i HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch" "$card/MacOS/check-card"
