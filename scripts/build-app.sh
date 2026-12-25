#!/bin/bash
# Builds Swoopbar.app and installs it in /Applications, or puts it in the folder given. Does not launch it.
# Quit Swoopbar first when installing.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Swoopbar
TO=${1:-/Applications}
if [ -z "$1" ] && pgrep -qf "$TO/Swoopbar.app/Contents/MacOS/Swoopbar"; then
    echo "Swoopbar is running from $TO: quit it first." >&2; exit 1
fi
APP=.build/stage/Swoopbar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Swoopbar "$APP/Contents/MacOS/"
cp scripts/Info.plist "$APP/Contents/"
cp Assets/AppIcon.icns "$APP/Contents/Resources/"
# Ad hoc signatures change with every build, and macOS then asks for the permissions again. To avoid that, put the name
# or SHA-1 of a code signing certificate of your own in SIGN_ID, or in a file called .signing-id (not in git).
ID=${SIGN_ID:-$(cat .signing-id 2>/dev/null || true)}
# The hardened runtime keeps other programs from loading code into the app and using its permissions.
codesign --force --options runtime --timestamp=none --sign "${ID:--}" "$APP"
codesign --verify --strict "$APP"
# Only one copy may stay, or macOS could open the wrong one at login.
mkdir -p "$TO"
rm -rf "$TO/Swoopbar.app"
mv "$APP" "$TO/"
echo "Built $TO/Swoopbar.app (signed: ${ID:-ad hoc})"
