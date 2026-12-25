#!/bin/bash
# Installs or updates Swoopbar from its GitHub release:
#   curl -fsSL https://raw.githubusercontent.com/OmerChernia/swoopbar/main/scripts/install.sh | bash
# No sudo, and nothing but the app itself is changed. The app is not notarized, and a download with curl skips the check that macOS
# does for files from a browser. So this checks the file against the hash below and the certificate of the project instead.
#
# SWOOPBAR_DEST puts the app in another folder, without opening it. SWOOPBAR_URL takes the ZIP from elsewhere. Both are for tests.
set -euo pipefail

VERSION=0.2.0
SHA256=a4bd2aa63d55a6343ad3064abbfb23b15921cab780f4fe4383a56e64f4acfb9e
SIGNED='identifier "io.github.omerchernia.swoopbar" and certificate leaf = H"7c73e34af7fcf488675ec09ed86f39a865416409"'

URL=${SWOOPBAR_URL:-https://github.com/OmerChernia/swoopbar/releases/download/v$VERSION/Swoopbar-$VERSION.zip}
PROTOCOL==https
[ -z "${SWOOPBAR_URL:-}" ] || PROTOCOL==https,http

fail() { echo "Swoopbar was not installed: $1" >&2; exit 1; }

# Runs at every exit. The old app comes back if the new one did not take its place.
clean_up() {
    [ ! -d "$OLD" ] || [ -e "$APP" ] || mv "$OLD" "$APP"
    rm -rf "$TMP" "$NEW" "$OLD"
}

# In a function, so that nothing runs if the download of this script is cut off.
main() {
    [ "$(uname -s)" = Darwin ] || fail "it is a Mac app."
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || fail "it needs an Apple silicon Mac (M1 or newer)."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "it needs macOS 26 or later."

    local dest=${SWOOPBAR_DEST:-/Applications}
    [ -w "$dest" ] || fail "you cannot write to $dest. An administrator of this Mac can."
    APP=$dest/Swoopbar.app; NEW=$dest/.Swoopbar-new.app; OLD=$dest/.Swoopbar-old.app
    ! pgrep -qf "^$APP/Contents/MacOS/Swoopbar" || fail "it is running. Quit it from the menu bar, then run this again."

    TMP=$(mktemp -d)
    trap clean_up EXIT
    echo "Downloading Swoopbar $VERSION"
    curl -fL --proto "$PROTOCOL" --progress-bar -o "$TMP/app.zip" "$URL" || fail "the download failed."
    [ "$(shasum -a 256 "$TMP/app.zip" | cut -d' ' -f1)" = "$SHA256" ] || fail "the file is not the published one."
    ditto -x -k "$TMP/app.zip" "$TMP/app"
    codesign --verify --strict -R="$SIGNED" "$TMP/app/Swoopbar.app" 2>/dev/null || fail "the signature is not the one of this project."

    # The new app is complete on the same disk before the old one makes room.
    rm -rf "$NEW"
    ditto "$TMP/app/Swoopbar.app" "$NEW" || fail "it could not be copied to $dest."
    [ ! -e "$APP" ] || rm -rf "$OLD"        # left by a run that was killed
    [ ! -e "$APP" ] || mv "$APP" "$OLD" || fail "the old copy could not be replaced."
    mv "$NEW" "$APP" || fail "it could not be moved into place."
    echo "Installed $APP"
    [ -n "${SWOOPBAR_DEST:-}" ] || open "$APP"
}
main
