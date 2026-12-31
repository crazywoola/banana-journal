#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local/workspace-check
scratch=$(mktemp -d "$PWD/.local/workspace-check/scratch-XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/home"
compiler=(xcrun --sdk macosx swiftc -swift-version 5 -enable-bare-slash-regex
          -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$scratch/modules")
"${compiler[@]}" -module-name JournalCore -emit-module -emit-module-path "$scratch/JournalCore.swiftmodule" \
    -emit-library -static -o "$scratch/libJournalCore.a" Sources/JournalCore/*.swift
"${compiler[@]}" -parse-as-library -I "$scratch" -L "$scratch" -lJournalCore \
    App/Support/{InsightReview,JournalVersion,Notebook,SearchLibrary,SyncAccess}.swift App/Design/DesignTokens.swift \
    App/Views/{Appearance,ReviewPanel}.swift Tests/Workspace/main.swift -o "$scratch/check"
cd "$scratch"
env -i HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch" "$scratch/check" -AppleShowScrollBars Always
