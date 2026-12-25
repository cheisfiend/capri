#!/bin/bash
# Archives Capri and packages it as a disk image, ready to share.
#
#     scripts/package.sh [output folder]        (default: build/release)
#
# With no credentials it makes an ad-hoc signed app, which macOS only opens after the user
# approves it in System Settings. For a build anyone can open, set:
#
#   CAPRI_SIGNING_IDENTITY   "Developer ID Application: Name (TEAMID)", in the keychain
#   CAPRI_TEAM_ID            the ten-character team ID
#
# and, to have Apple notarize it, an App Store Connect API key:
#
#   CAPRI_NOTARY_KEY         path to the AuthKey_….p8 file
#   CAPRI_NOTARY_KEY_ID      the key's ID
#   CAPRI_NOTARY_ISSUER      the issuer ID (leave out for an individual key)
#
# Nothing here is ever written to the repository.
set -euo pipefail

cd "$(dirname "$0")/.."
output="${1:-build/release}"
identity="${CAPRI_SIGNING_IDENTITY:-}"
team="${CAPRI_TEAM_ID:-}"
notary_key="${CAPRI_NOTARY_KEY:-}"

fail() { echo "error: $1" >&2; exit 1; }
[[ -z "$identity" || -n "$team" ]] || fail "CAPRI_SIGNING_IDENTITY needs CAPRI_TEAM_ID too."
[[ -z "$notary_key" || -n "$identity" ]] || fail "Only a build signed with a Developer ID can be notarized."
[[ -z "$notary_key" || -n "${CAPRI_NOTARY_KEY_ID:-}" ]] || fail "CAPRI_NOTARY_KEY needs CAPRI_NOTARY_KEY_ID too."

mkdir -p "$output"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
archive="$work/Capri.xcarchive"

if [[ -n "$identity" ]]; then
    signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$identity" "DEVELOPMENT_TEAM=$team"
             "OTHER_CODE_SIGN_FLAGS=--timestamp" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
else
    echo "No signing identity: making an ad-hoc signed build."
    signing=()
fi

echo "Archiving…"
xcodebuild -project Capri.xcodeproj -scheme Capri -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$archive" -quiet \
    archive ${signing[@]+"${signing[@]}"}

app="$archive/Products/Applications/Capri.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
codesign --verify --deep --strict "$app"

notarize() {
    local issuer=()
    [[ -z "${CAPRI_NOTARY_ISSUER:-}" ]] || issuer=(--issuer "$CAPRI_NOTARY_ISSUER")
    local result="$work/notary.json"
    xcrun notarytool submit "$1" --key "$notary_key" --key-id "$CAPRI_NOTARY_KEY_ID" \
        ${issuer[@]+"${issuer[@]}"} --wait --timeout 30m --output-format json > "$result" || true
    if [[ "$(plutil -extract status raw "$result" 2>/dev/null)" != "Accepted" ]]; then
        cat "$result" >&2
        fail "Apple didn't notarize $(basename "$1")."
    fi
}

if [[ -n "$notary_key" ]]; then
    # The app gets its own ticket, so it opens offline after being dragged out of the image.
    echo "Notarizing the app…"
    ditto -c -k --keepParent "$app" "$work/Capri.zip"
    notarize "$work/Capri.zip"
    xcrun stapler staple -q "$app"
fi

echo "Making the disk image…"
mkdir "$work/image"
ditto "$app" "$work/image/Capri.app"
ln -s /Applications "$work/image/Applications"
dmg="$output/Capri-$version.dmg"
hdiutil create -quiet -volname Capri -srcfolder "$work/image" -fs APFS -format ULFO -ov "$dmg"

if [[ -n "$identity" ]]; then
    codesign --sign "$identity" --timestamp "$dmg"
fi
if [[ -n "$notary_key" ]]; then
    echo "Notarizing the disk image…"
    notarize "$dmg"
    xcrun stapler staple -q "$dmg"
fi

(cd "$output" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
echo "Made $dmg"
