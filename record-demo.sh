#!/bin/bash
# Records docs/demo.mp4 — one unbroken take of copying, searching, and dragging an image from the
# website onto the menu-bar icon. Keystrokes are burned in afterwards from a timestamp log rather
# than captured live, so the overlay is frame-accurate and needs no extra permission.
#
#   ./record-demo.sh              # stage, record, restore, encode
#   CALIBRATE=1 ./record-demo.sh  # move the cursor to each target and stop — no recording
#   NEW_SPACE=1 ./record-demo.sh  # also try Mission Control's "+" for a literal new Space
#
# Needs: cliclick (brew install cliclick), ffmpeg, and two one-time approvals in
# System Settings → Privacy & Security — Screen Recording and Accessibility, both for the terminal
# running this script. macOS will prompt on the first run; approve, then run it again.
set -euo pipefail
cd "$(dirname "$0")"

# ── Geometry. These are the numbers to change if a take misses; CALIBRATE=1 shows you where they
# land without recording anything. Safari's toolbar height is the one that moves between setups.
# The offsets below are the `top:` values in docs/demo.html, which is absolutely positioned and
# never scrolls — so these cannot drift with font metrics or scroll position. TOOLBAR is the only
# measured number: 78 with Safari's tab bar showing, ~50 without. CALIBRATE=1 checks it.
WIN_X=120; WIN_Y=90; WIN_W=1180; WIN_H=820   # Safari window, in points
TOOLBAR=78                                    # page origin below the window top
DRAG_IMG_X=$((WIN_X + WIN_W / 2))             # centre of the draggable image, .shot in demo.html
DRAG_IMG_Y=$((WIN_Y + TOOLBAR + 430))
TEXT_X=$((WIN_X + WIN_W / 2))                 # first line of .para, triple-clicked and copied
TEXT_Y=$((WIN_Y + TOOLBAR + 176))
DURATION=26                                   # seconds of capture; the take is ~23

APPSUP="$HOME/Library/Application Support/Clipbin"
RAW=$(mktemp -d)/take.mov
MARKERS=$(mktemp)
PORT=8765
PAGE="http://localhost:$PORT/demo.html"
FONT="/System/Library/Fonts/Supplemental/Arial Unicode.ttf"

need() { command -v "$1" >/dev/null || { echo "missing $1 — $2" >&2; exit 1; }; }
need cliclick "brew install cliclick"
need ffmpeg "brew install ffmpeg"
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time'; }
# cliclick's `kd:ctrl,shift kp:space` does not trigger Clipbin's Carbon hotkey — verified, it opens
# nothing — while a System Events key code does. cliclick stays for the mouse, where it is better.
key() { osascript -e "tell application \"System Events\" to key code $1 using {control down, shift down}"; }
# ⌘C has the same problem as the hotkey: driven through cliclick the copy never lands, and the take
# ends up showing an empty history. Verified by an earlier run that recorded exactly that.
cmd() { osascript -e "tell application \"System Events\" to keystroke \"$1\" using command down"; }
plain() { osascript -e "tell application \"System Events\" to key code $1"; }
mark() { printf '%s\t%s\n' "$(echo "$(now) - $START" | bc)" "$1" >> "$MARKERS"; }

# ── Staging. Everything here is undone by restore(), including the Clipbin data: the Vault is real
# user content, so it is moved aside and put back, never deleted.
DESKTOP_WAS=$(defaults read com.apple.finder CreateDesktop 2>/dev/null || echo 1)
STASH=""
restore() {
  for n in $(echo "${HIDDEN:-}" | tr ',' '\n' | sed 's/^ *//'); do
    [ -n "$n" ] && osascript -e "tell application \"System Events\" to set visible of process \"$n\" to true" 2>/dev/null || true
  done
  # Every line here must be non-fatal: this is a trap under `set -e`, and a false test would
  # abort the restore before the Vault gets moved back.
  if [ -n "${SERVER:-}" ]; then kill "$SERVER" 2>/dev/null || true; fi
  defaults write com.apple.finder CreateDesktop -bool "$([ "$DESKTOP_WAS" = 0 ] && echo false || echo true)"
  killall Finder 2>/dev/null || true
  if [ -n "$STASH" ] && [ -d "$STASH" ]; then
    osascript -e 'quit app "Clipbin"' 2>/dev/null || true
    sleep 1
    rm -rf "$APPSUP"; mv "$STASH" "$APPSUP"
    echo "restored your clipboard history and Vault from $STASH"
  fi
}
trap restore EXIT

# Calibration only checks whether three coordinates land on the right pixels. It must not touch
# the desktop, the Spaces, or anyone's clipboard data to do that.
if [ -z "${CALIBRATE:-}" ]; then
  echo "staging a clean desktop…"
  defaults write com.apple.finder CreateDesktop -bool false && killall Finder 2>/dev/null || true
  osascript -e 'quit app "Clipbin"' 2>/dev/null || true
  sleep 1
  if [ -d "$APPSUP" ]; then
    STASH="$APPSUP.recording-stash"
    rm -rf "$STASH"; mv "$APPSUP" "$STASH"    # a demo with someone's real clipboard in it is a leak
  fi
  printf '' | pbcopy                           # and the live pasteboard is part of that
  # Hiding every other app is what actually produces the clean desktop, and it is the reliable
  # half: clicking Mission Control's "+" for a literal new Space depends on a hover target whose
  # position moves. Anything left on screen is also a privacy leak waiting to be recorded.
  HIDDEN=$(osascript -e 'tell application "System Events" to get name of every process whose visible is true and name is not "Finder"')
  for n in $(echo "$HIDDEN" | tr ',' '\n' | sed 's/^ *//'); do
    osascript -e "tell application \"System Events\" to set visible of process \"$n\" to false" 2>/dev/null || true
  done
  osascript -e 'tell application "System Settings" to quit' 2>/dev/null || true
  osascript -e 'tell application "Finder" to close every window' 2>/dev/null || true
  sleep 1.5
fi

# A brand-new Space, so nothing from the current desktop is in frame. Done before the recorder
# starts, so a missed click costs a retry rather than a ruined take. The "+" only appears once the
# pointer is over the Spaces bar, hence the move-then-click.
if [ "${NEW_SPACE:-0}" = 1 ] && [ -z "${CALIBRATE:-}" ]; then
  read -r SW SH <<<"$(osascript -e 'tell application "Finder" to get bounds of window of desktop' \
                      | awk -F', ' '{print $3, $4}')"
  osascript -e 'tell application "Mission Control" to launch'; sleep 1.2
  cliclick "m:$((SW - 120)),40" w:400 "c:$((SW - 46)),40"; sleep 1.5
fi

# Served over http rather than opened as file://, because Safari puts a modal "Confirm the file to
# load" sheet in front of any AppleScript navigation to a local file — which would freeze the take
# behind a dialog. A new window rather than `open -a Safari`, which reuses an existing tab and
# silently drops the URL; it also keeps the tab count at one, which is what makes TOOLBAR a constant.
python3 -m http.server "$PORT" --directory docs >/dev/null 2>&1 &
SERVER=$!
sleep 1
osascript -e 'tell application "Safari" to activate' \
          -e "tell application \"Safari\" to make new document with properties {URL:\"$PAGE\"}" \
          -e "tell application \"Safari\" to set bounds of front window to {$WIN_X, $WIN_Y, $((WIN_X+WIN_W)), $((WIN_Y+WIN_H))}"
sleep 2.5
open -g Clipbin.app 2>/dev/null || open -g /Applications/Clipbin.app; sleep 2

# The status item is wherever the menu bar happens to put it, so ask rather than guess.
read -r ICON_X ICON_Y <<<"$(osascript -e \
  'tell application "System Events" to tell process "Clipbin" to get position of menu bar item 1 of menu bar 1' \
  | awk -F', ' '{print $1, $2}')"
if [ "$ICON_Y" -lt 0 ]; then
  echo "the menu bar is hidden — a full-screen app owns the screen, and macOS will not draw" >&2
  echo "Clipbin's panel over it. Leave full screen, then rerun." >&2
  exit 1
fi
ICON_X=$((ICON_X + 12)); ICON_Y=$((ICON_Y + 11))
echo "menu-bar icon at $ICON_X,$ICON_Y"

if [ -n "${CALIBRATE:-}" ]; then
  for t in "$TEXT_X,$TEXT_Y paragraph" "$DRAG_IMG_X,$DRAG_IMG_Y image" "$ICON_X,$ICON_Y menu-bar icon"; do
    set -- $t; echo "→ $2 at $1"; cliclick "m:$1"; sleep 2
  done
  echo "calibration done — adjust the geometry block if any of those missed"; exit 0
fi

# ── The take. Every sleep is deliberate: an action the eye cannot follow reads as a glitch.
echo "recording ${DURATION}s…"
screencapture -v -k -V "$DURATION" -D 1 "$RAW" &
CAPPID=$!
START=$(now)
sleep 2

cliclick "tc:$TEXT_X,$TEXT_Y"; sleep 0.8          # triple-click selects the paragraph
mark "⌘ C"; cmd c; sleep 1.8                       # …and copy it

mark "⌃ ⇧ V"; key 9; sleep 3.2                     # history popover
plain 53; sleep 1

mark "⌃ ⇧ Space"; key 49; sleep 1.2
cliclick t:clip; sleep 1.8                        # the list narrows as it types
plain 53; sleep 0.8

# Drag the sample image out of the page and onto the menu-bar icon. Interpolated rather than a
# straight jump: a single move event does not read as a drag to AppKit, or to a viewer.
mark "drag → Vault"
ARGS=("m:$DRAG_IMG_X,$DRAG_IMG_Y" "w:300" "dd:$DRAG_IMG_X,$DRAG_IMG_Y" "w:250")
for i in $(seq 1 14); do
  ARGS+=("m:$((DRAG_IMG_X + (ICON_X - DRAG_IMG_X) * i / 14)),$((DRAG_IMG_Y + (ICON_Y - DRAG_IMG_Y) * i / 14))" "w:35")
done
ARGS+=("w:400" "du:$ICON_X,$ICON_Y")
cliclick "${ARGS[@]}"; sleep 1.5

# …and there it is. The Vault tab is reached by cycling with ⇥ — the panel has no direct-index
# shortcut, so All → Text → Images → Vault is three presses, shown one at a time.
mark "⌃ ⇧ Space"; key 49; sleep 1.2
mark "⇥ ⇥ ⇥"; plain 48; sleep .45; plain 48; sleep .45; plain 48; sleep 3.2
plain 53

wait $CAPPID
echo "captured $RAW"

# ── Encode. The keycaps come from $MARKERS, one drawtext per mark, each on screen for 1.8s.
OUT_W=1440
FILTER="scale=$OUT_W:-2"
while IFS=$'\t' read -r t label; do
  FILTER="$FILTER,drawtext=fontfile='$FONT':text='$label':fontcolor=white:fontsize=40"
  FILTER="$FILTER:box=1:boxcolor=black@0.62:boxborderw=22:x=(w-text_w)/2:y=h-h/7"
  FILTER="$FILTER:enable='between(t,$t,$(echo "$t + 1.8" | bc))'"
done < "$MARKERS"

mkdir -p docs
ffmpeg -y -loglevel error -i "$RAW" -vf "$FILTER" \
  -c:v libx264 -crf 22 -preset slow -pix_fmt yuv420p -movflags +faststart -an docs/demo.mp4
ffmpeg -y -loglevel error -i docs/demo.mp4 \
  -vf "fps=10,scale=760:-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=bayer:bayer_scale=3" docs/demo.gif

echo "wrote docs/demo.mp4 ($(du -h docs/demo.mp4 | cut -f1)) and docs/demo.gif ($(du -h docs/demo.gif | cut -f1))"
