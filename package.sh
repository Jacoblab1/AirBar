#!/bin/bash
# Preview builds are ad-hoc signed and never uploaded. A release uses the chosen
# Developer ID identity and the active asc profile for Apple's notary service.
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-preview}
case "$mode" in
  preview) ;;
  release)
    : "${DEVELOPER_ID:?Set DEVELOPER_ID to the fingerprint of a Developer ID Application identity}"
    security find-identity -v -p codesigning | grep -F "Developer ID Application:" | grep -Fq " $DEVELOPER_ID " || {
        echo "The selected Developer ID Application identity is unavailable." >&2
        exit 1
    }
    command -v asc >/dev/null
    ;;
  *) echo "Usage: ./package.sh [preview|release]" >&2; exit 2 ;;
esac

# Package the existing tested build. Work on a separate copy for signing.
original=build/AirBar.app
codesign --verify --strict "$original"
version=$(plutil -extract CFBundleShortVersionString raw "$original/Contents/Info.plist")
bundle=$(plutil -extract CFBundleIdentifier raw "$original/Contents/Info.plist")
arch=$(lipo -archs "$original/Contents/MacOS/AirBar")
case "$arch" in
    arm64) target=Apple-Silicon ;;
    x86_64) target=Intel ;;
    "arm64 x86_64"|"x86_64 arm64") target=Universal ;;
    *) echo "Unexpected architecture $arch" >&2; exit 1 ;;
esac
name="AirBar-$version-$target"
if [[ "$mode" == preview ]]; then name="$name-UNNOTARIZED"; fi
output="build/$name.dmg"
mkdir -p .build/modules
if [[ ! -x .build/dmgtools/bin/dmgbuild ]]; then
    python3 -m venv .build/dmgtools
    .build/dmgtools/bin/python -m pip install --only-binary=:all: dmgbuild==1.6.7
fi
work=$(mktemp -d "$PWD/.build/package.XXXXXX")
echo "Packaging in $work"
app="$work/AirBar.app"
dmg="$work/$name.dmg"
ditto --noextattr --noacl --norsrc "$original" "$app"
if [[ "$mode" == release ]]; then
    codesign --force --sign "$DEVELOPER_ID" --timestamp --options runtime \
        --entitlements Resources/Distribution.entitlements "$app"
    codesign -dvv "$app" 2>&1 | grep -E '^(Authority|Timestamp|TeamIdentifier|CodeDirectory)'
else
    codesign --force --sign - --options runtime --entitlements Resources/Distribution.entitlements "$app"
fi
codesign --verify --strict --verbose=2 "$app"
swiftc -module-cache-path .build/modules Tools/Installer.swift -o "$work/artwork"
"$work/artwork" "$work"
.build/dmgtools/bin/dmgbuild -s Tools/Installer.py -D "app=$app" \
    -D "background=$work/Mountain.png" AirBar "$dmg"
if [[ "$mode" == release ]]; then
    codesign --sign "$DEVELOPER_ID" --timestamp --identifier "$bundle.dmg" "$dmg"
    codesign --verify --strict --verbose=2 "$dmg"
fi

# Test the actual contents Finder will install, including extended attributes.
inspect_image() (
    set -e
    hdiutil verify -quiet "$dmg"
    mount="$work/volume"
    mkdir -p "$mount"
    hdiutil attach -readonly -quiet -nobrowse -noautoopen -mountpoint "$mount" "$dmg"
    trap 'hdiutil detach -quiet "$mount"' EXIT
    test "$(readlink "$mount/Applications")" = "/Applications"
    test -f "$mount/.DS_Store" && test -s "$mount/.background.tiff" || exit 1
    codesign --verify --strict --verbose=2 "$mount/AirBar.app"
    diff -qr "$app" "$mount/AirBar.app"
    if [[ "$1" == notarized ]]; then
        spctl --assess --type execute --verbose=2 "$mount/AirBar.app"
    fi
)
inspect_image local
if [[ "$mode" == release ]]; then
    # Apple notarizes the signed app together with its outermost container.
    asc notarization submit --file "$dmg" --wait --timeout 1h --output json | tee "$work/notary.json"
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    codesign --verify --strict --verbose=2 "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
    inspect_image notarized
fi
mv "$dmg" "$output"
echo "Created $output"
