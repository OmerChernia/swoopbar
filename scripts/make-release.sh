#!/bin/bash
# Builds build/Swoopbar-<version>.zip for Apple silicon, to give to others. Installs nothing and leaves /Applications alone.
# With DMG=1 it makes a disk image too. Without notarization macOS stops the image and then the app, so people would have to
# approve both; the ZIP needs one approval.
#
# SIGN_ID         name or SHA-1 of a signing identity; ad hoc without it. A .signing-id file is not used here on purpose:
#                 the name of the certificate can be read by everyone who has the app.
# NOTARY_PROFILE  a profile saved with `xcrun notarytool store-credentials`. Needs a Developer ID identity in SIGN_ID.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
ID=${SIGN_ID:--}
PROFILE=${NOTARY_PROFILE:-}
[ -n "$PROFILE" ] && [ "$ID" = - ] && { echo "NOTARY_PROFILE needs a Developer ID identity in SIGN_ID." >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" scripts/Info.plist)
OUT=build/Swoopbar-$VERSION
STAGE=.build/release-stage
APP=$STAGE/Swoopbar.app

# A build folder of its own, and no path of this Mac in the program.
BUILD=(-c release --arch arm64 --product Swoopbar --scratch-path .build/arm64 -debug-info-format none
       -Xswiftc -file-prefix-map -Xswiftc "$ROOT=." -Xcc "-ffile-prefix-map=$ROOT=.")
swift build "${BUILD[@]}"
BIN=$(swift build "${BUILD[@]}" --show-bin-path)

rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build
cp "$BIN/Swoopbar" "$APP/Contents/MacOS/"
cp scripts/Info.plist "$APP/Contents/"
cp Assets/AppIcon.icns LICENSE THIRD-PARTY.md "$APP/Contents/Resources/"
strip -S -x "$APP/Contents/MacOS/Swoopbar"          # debug symbols hold source paths
xattr -cr "$APP"
if LC_ALL=C grep -aqF -e "$HOME" -e "$ROOT" -r "$APP"; then echo "A path of this Mac is still in the app." >&2; exit 1; fi

# Apple's time stamp is needed for notarization, and only works with an identity from Apple.
STAMP=--timestamp=none
[ -n "$PROFILE" ] && STAMP=--timestamp
codesign --force --options runtime $STAMP --sign "$ID" "$APP"
codesign --verify --strict "$APP"

pack() { rm -f "$OUT.zip"; ditto -c -k --norsrc --noextattr --keepParent "$APP" "$OUT.zip"; }
notarize() { xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait; }
pack
if [ -n "$PROFILE" ]; then notarize "$OUT.zip"; xcrun stapler staple "$APP"; pack; fi

if [ -n "${DMG:-}" ]; then
    ln -s /Applications "$STAGE/Applications"
    rm -f "$OUT.dmg"
    hdiutil create -quiet -volname Swoopbar -srcfolder "$STAGE" -fs HFS+ -format UDZO "$OUT.dmg"
    [ "$ID" = - ] || codesign --force $STAMP --sign "$ID" "$OUT.dmg"
    if [ -n "$PROFILE" ]; then notarize "$OUT.dmg"; xcrun stapler staple "$OUT.dmg"; fi
    shasum -a 256 "$OUT.dmg"
fi
rm -rf "$STAGE"
shasum -a 256 "$OUT.zip"
