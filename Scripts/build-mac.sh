#!/bin/bash
# Build a locally runnable, ad-hoc signed copy without accessing a developer account.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -quiet -project BananaJournal.xcodeproj -scheme BananaJournalMac \
  -configuration Release -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath .local/mac build
bundle="$PWD/.local/mac/Build/Products/Release/BananaJournal.app"
codesign --verify --deep --strict "$bundle"
printf '构建完成\n%s\n' "$bundle"
du -sh "$bundle"
