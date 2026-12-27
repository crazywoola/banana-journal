#!/bin/bash
# Create a signed universal DMG, then notarize the exact bytes delivered.
# Credentials stay in the macOS Keychain. This script never publishes a release.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
project=(-project BananaJournal.xcodeproj -scheme BananaJournalMac -configuration Release
         -destination 'generic/platform=macOS')
settings=$(xcodebuild "${project[@]}" -showBuildSettings -json)
setting() {
    /usr/bin/python3 -c 'import json,sys
values = next(x["buildSettings"] for x in json.load(sys.stdin) if x["target"] == "BananaJournalMac")
print(values.get(sys.argv[1], ""))' "$1" <<< "$settings"
}
team=$(setting DEVELOPMENT_TEAM)
version=$(setting MARKETING_VERSION)
bundle=$(setting PRODUCT_BUNDLE_IDENTIFIER)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid release version" >&2; exit 1; }
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo "Set DEVELOPMENT_TEAM in Config/Signing.local.xcconfig" >&2; exit 1; }
dmg="$PWD/dist/BananaJournal-$version-universal.dmg"
mkdir -p .local/release dist
work=$(mktemp -d "$PWD/.local/release/pack.XXXXXXXX")
mounted=false
cleanup() {
    if $mounted; then hdiutil detach "$work/mount" -quiet || return; fi
    rm -rf -- "$work"
}
trap cleanup EXIT

verify_signature() {
    local info
    codesign --verify --strict --verbose=1 "$1"
    info=$(codesign -dvvv "$1" 2>&1)
    grep -Fxq "TeamIdentifier=$team" <<< "$info"
    grep -Fxq "Identifier=$2" <<< "$info"
    grep -q '^Authority=Developer ID Application:' <<< "$info"
    grep -q '^Timestamp=' <<< "$info"
}

verify_app() {
    local app="$1"
    verify_signature "$app" "$bundle"
    codesign --verify --deep --strict "$app"
    codesign -dv "$app" 2>&1 | grep '(runtime)' >/dev/null
    [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version" ]]
    [[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$(setting CURRENT_PROJECT_VERSION)" ]]
    local archs
    archs=$(lipo -archs "$app/Contents/MacOS/BananaJournal")
    [[ "$archs" = "arm64 x86_64" || "$archs" = "x86_64 arm64" ]]
    codesign -d --entitlements - --xml "$app" > "$work/entitlements.plist" 2>/dev/null
    local framework="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
    test -x "$framework/XPCServices/Installer.xpc/Contents/MacOS/Installer"
    test -x "$framework/Autoupdate"
    test -s "$app/Contents/Resources/Sparkle-LICENSE.txt"
    local component
    for component in "$framework"/{Autoupdate,Updater.app,XPCServices/*.xpc}; do
        codesign -dvv "$component" 2>&1 | grep -Fx "TeamIdentifier=$team" >/dev/null
    done
    /usr/bin/python3 - "$work/entitlements.plist" "$app/Contents/Info.plist" "$bundle" <<'PY'
import plistlib,sys
from pathlib import Path
granted = plistlib.loads(Path(sys.argv[1]).read_bytes())
expected = plistlib.loads(Path("Config/Mac.entitlements").read_bytes().replace(
    b"$(PRODUCT_BUNDLE_IDENTIFIER)", sys.argv[3].encode()))
if granted != expected:
    raise SystemExit("Review unexpected app entitlements before release")
info = plistlib.loads(Path(sys.argv[2]).read_bytes())
updates = plistlib.loads(Path("Config/Mac.plist").read_bytes())
if any(info.get(k) != v for k, v in updates.items()):
    raise SystemExit("Review unexpected Sparkle configuration before release")
PY
}

inspect_image() {
    hdiutil verify -quiet "$dmg"
    verify_signature "$dmg" "$bundle.dmg"
    mkdir -p "$work/mount"
    hdiutil attach "$dmg" -readonly -nobrowse -noautoopen -mountpoint "$work/mount" -quiet
    mounted=true
    [[ "$(readlink "$work/mount/Applications")" = "/Applications" ]]
    verify_app "$work/mount/蕉记.app"
    if [[ "$1" = notarized ]]; then
        spctl --assess --type execute --verbose=2 "$work/mount/蕉记.app"
    fi
    hdiutil detach "$work/mount" -quiet
    mounted=false
}

case "${1:-}" in
    package)
        [[ ! -e "$dmg" ]] || { echo "Output already exists: $dmg" >&2; exit 1; }
        identity=$(security find-identity -v -p codesigning |
            awk -v suffix="($team)\"" '/"Developer ID Application:/ && index($0, suffix) && !/REVOKED|EXPIRED/ {print $2}')
        [[ "$identity" =~ ^[A-F0-9]{40}$ ]] || {
            echo "Expected one valid Developer ID Application certificate for the configured team" >&2; exit 1;
        }
        app="${2:-}"
        if [[ -z "$app" ]]; then
            xcodebuild -quiet "${project[@]}" -derivedDataPath "$PWD/.local/release/derived" \
                -archivePath "$work/BananaJournal.xcarchive" CODE_SIGN_STYLE=Manual \
                CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" ONLY_ACTIVE_ARCH=NO \
                ARCHS="arm64 x86_64" OTHER_CODE_SIGN_FLAGS="--options runtime --timestamp" archive
            # Export through Xcode to re-sign Sparkle's embedded helpers and XPC services.
            /usr/bin/python3 - "$work/options.plist" "$identity" "$team" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as output:
    plistlib.dump(dict(method="developer-id", destination="export", signingStyle="manual",
                       signingCertificate=sys.argv[2], teamID=sys.argv[3], uploadSymbols=False), output)
PY
            xcodebuild -quiet -exportArchive -archivePath "$work/BananaJournal.xcarchive" \
                -exportOptionsPlist "$work/options.plist" -exportPath "$work/signed"
            app="$work/signed/BananaJournal.app"
        fi
        verify_app "$app"
        mkdir -m 755 "$work/image"
        ditto "$app" "$work/image/蕉记.app"
        ln -s /Applications "$work/image/Applications"
        hdiutil create -quiet -volname "蕉记" -srcfolder "$work/image" -fs HFS+ -format UDZO "$work/package.dmg"
        codesign --sign "$identity" --identifier "$bundle.dmg" --timestamp "$work/package.dmg"
        mv "$work/package.dmg" "$dmg"
        inspect_image signed
        echo "Signed, pending DMG notarization: $dmg"
        ;;
    notarize|verify|appcast)
        verify_signature "$dmg" "$bundle.dmg"
        if [[ "$1" = notarize ]]; then
            xcrun notarytool submit "$dmg" -p "${NOTARY_PROFILE:?Set NOTARY_PROFILE to the Keychain profile name}" --wait
            xcrun stapler staple "$dmg"
        fi
        xcrun stapler validate "$dmg"
        spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
        inspect_image notarized
        (cd dist && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
        echo "Verified for release: $dmg"
        if [[ "$1" = appcast ]]; then
            bin="${SPARKLE_BIN:-$PWD/.local/release/derived/SourcePackages/artifacts/sparkle/Sparkle/bin}"
            /usr/bin/python3 Scripts/appcast.py "$dmg" "$(setting CURRENT_PROJECT_VERSION)" \
                "$(setting MACOSX_DEPLOYMENT_TARGET)" "$bin" "$bundle" "${2:-}"
        fi
        ;;
    *)
        echo "Usage: $0 package [path-to-signed-app] | notarize | verify | appcast [notes.txt]" >&2
        exit 2
        ;;
esac
