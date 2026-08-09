#!/bin/bash
# Puts Clipbin in /Applications. Builds first if there is no bundle to install.
#   ./install.sh              # build if needed, install, launch
#   DEST=~/Applications ./install.sh
set -e
cd "$(dirname "$0")"
APP=Clipbin.app
DEST=${DEST:-/Applications}
[ -d "$APP" ] || ./build.sh
# A running copy cannot be replaced in place, and LSUIElement means there is no Dock icon to quit
# from — ask politely, then insist, then wait for the process to actually be gone.
if pgrep -x Clipbin >/dev/null; then
  osascript -e 'quit app "Clipbin"' >/dev/null 2>&1 || killall Clipbin 2>/dev/null || true
  for _ in $(seq 25); do pgrep -x Clipbin >/dev/null || break; sleep 0.2; done
fi
# Writing into /Applications needs a password only when the directory is not already ours.
SUDO=""; [ -w "$DEST" ] || SUDO=sudo
$SUDO rm -rf "${DEST:?}/$APP"
$SUDO cp -R "$APP" "$DEST/$APP"
# Only matters for a bundle that arrived from a browser; harmless on one built here.
$SUDO xattr -dr com.apple.quarantine "$DEST/$APP" 2>/dev/null || true
open "$DEST/$APP"
echo "installed $DEST/$APP"
