#!/bin/bash
# Puts Clipbin in /Applications. Two ways in, and the script works out which one it is:
#
#   curl -fsSL https://raw.githubusercontent.com/labs-conceptmates/clipbin/main/install.sh | bash
#       No clone. Downloads the latest release and installs it.
#
#   ./install.sh
#       From a checkout. Builds from source first, so you install what you are looking at.
#
#   DEST=~/Applications ./install.sh
#       Per-user, and no password prompt.
set -euo pipefail
APP=Clipbin.app
DEST=${DEST:-/Applications}
REPO=${REPO:-labs-conceptmates/clipbin}
TMP=""
cleanup() { [ -n "$TMP" ] && rm -rf "$TMP"; return 0; }
trap cleanup EXIT

# `curl … | bash` leaves no file behind, so BASH_SOURCE points at nothing resolvable — that absence
# is exactly how the two modes are told apart, rather than by a flag the caller has to remember.
SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)

if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/build.sh" ] && [ -d "$SELF_DIR/Sources" ]; then
  cd "$SELF_DIR"
  [ -d "$APP" ] || ./build.sh
  SRC="$SELF_DIR/$APP"
else
  command -v curl >/dev/null || { echo "curl is required" >&2; exit 1; }
  echo "fetching the latest Clipbin release…"
  # Plain grep rather than a JSON parser: jq is not on a stock macOS, and asking someone to install
  # one before they can install anything is the wrong trade for a single field.
  # `|| true` because the pipeline's status is grep's: with no releases yet it finds nothing, exits
  # 1, and `set -e` would kill the assignment before the message below ever gets to explain why.
  URL=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
        | grep -o '"browser_download_url"[^,]*\.zip"' | head -1 | cut -d'"' -f4 || true)
  if [ -z "$URL" ]; then
    echo "no release with a .zip asset at github.com/$REPO/releases/latest." >&2
    echo "Clone the repository and run ./install.sh to build from source instead." >&2
    exit 1
  fi
  TMP=$(mktemp -d)
  curl -fsSL "$URL" -o "$TMP/clipbin.zip"
  # ditto, not unzip(1): it is the counterpart of the ditto that packaged the bundle, and the only
  # one that restores the symlinks and extended attributes the code signature is computed over.
  ditto -x -k "$TMP/clipbin.zip" "$TMP"
  SRC="$TMP/$APP"
  [ -d "$SRC" ] || { echo "the release archive did not contain $APP" >&2; exit 1; }
fi

# A running copy cannot be replaced in place, and LSUIElement means there is no Dock icon to quit
# from — ask politely, then insist, then wait for the process to actually be gone.
if pgrep -x Clipbin >/dev/null; then
  osascript -e 'quit app "Clipbin"' >/dev/null 2>&1 || killall Clipbin 2>/dev/null || true
  for _ in $(seq 25); do pgrep -x Clipbin >/dev/null || break; sleep 0.2; done
fi

# Writing into /Applications needs a password only when the directory is not already ours.
SUDO=""; [ -w "$DEST" ] || SUDO=sudo
$SUDO rm -rf "${DEST:?}/$APP"
$SUDO cp -R "$SRC" "$DEST/$APP"
# Only matters for a bundle that arrived over the network; harmless on one built here.
$SUDO xattr -dr com.apple.quarantine "$DEST/$APP" 2>/dev/null || true
open "$DEST/$APP"
echo "installed $DEST/$APP"
