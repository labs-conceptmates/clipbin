#!/usr/bin/env python3
"""Builds the App Store screenshots into shots/.

The Mac App Store takes 1280x800, 1440x900, 2560x1600 or 2880x1800 and nothing else, and this
display is 16:9 — so a raw screen grab is the wrong shape whatever you do. Each shot is therefore
composed: capture the app's own window, then place it on a 2560x1600 canvas under a caption. That
is also just the better screenshot, since a menu-bar app's UI is a small panel and a full-screen
grab would be mostly wallpaper.

Nothing here touches real data, and nothing else on screen can leak into a shot: every other app is
hidden before the first capture, so the only thing in front of the wallpaper is the panel. That is
not cosmetic — the first version of this diffed two frames to find the panel, my own terminal output
scrolled between them, and the resulting "panel" was the whole editor window with a file tree and
session names in it. The history is seeded with four lines about Clipbin itself, and the Vault is
moved aside for the duration and put back at the end.

    python3 make-shots.py            # capture and compose
    python3 make-shots.py --compose  # recompose from the last captures, no screen takeover
"""
import json, os, shutil, subprocess, sys, time
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).parent
RAW = ROOT / "shots" / "raw"
OUT = ROOT / "shots"
APPSUP = Path.home() / "Library/Application Support/Clipbin"
STASH = APPSUP.with_suffix(".shots-stash")
W, H = 2560, 1600
BG_TOP, BG_BOTTOM = (10, 90, 209), (7, 40, 96)
FONT_BOLD = "/System/Library/Fonts/Supplemental/Helvetica.ttc"

SEED = [
    "Clipbin keeps the last 200 things you copied, and forgets them at every launch.",
    "https://labs-conceptmates.github.io/clipbin",
    "brew install --cask labs-conceptmates/tap/clipbin",
]

# key code, because cliclick's `kd:ctrl,shift kp:space` does not trigger the Carbon hotkey while
# System Events' key code does — the same difference bit record-demo.sh.
SHOTS = [
    ("search", 49, "Search your clipboard\nfrom inside any app"),
    ("history", 9, "Everything you copied,\none keystroke away"),
]


def sh(*args, **kw):
    return subprocess.run(args, capture_output=True, text=True, **kw)


def osa(script):
    return sh("osascript", "-e", script).stdout.strip()


def grab(path):
    sh("screencapture", "-x", str(path))
    return Image.open(path).convert("RGB")


def search_region(w, h):
    """Where the panel is allowed to be found: a generous box around screen centre.

    Clipping the diff to this is what makes the crop safe rather than merely usually-right. A
    background window that does not change cannot enter a diff, and one that does — a terminal
    printing this script's own output — cannot reach past the box. The panel is Spotlight-shaped and
    centred, so the box is far larger than it needs to be and still excludes everything at the edges.
    """
    # Starts at the very top: the history popover hangs off the menu bar, so a region that begins
    # below it clips the popover's head. Nothing else up there moves once the other apps are hidden,
    # and the clock sits outside this horizontal band.
    bw = int(w * .62)
    return ((w - bw) // 2, 0, (w + bw) // 2, int(h * .92))


def panel_bbox(before, after, pad=30, thresh=22):
    """Locate the panel as the bounding box of what changed between the two frames.

    Exact, as long as the desktop picture holds still — an animated one changes a little everywhere
    and drags the box out to contain all of it. Clipped to search_region() so a background window
    that does happen to redraw cannot reach the crop, and the caller rejects any box too large to be
    a panel rather than shipping whatever it found.
    """
    from PIL import ImageChops
    rx0, ry0, rx1, ry1 = search_region(after.width, after.height)
    diff = ImageChops.difference(before, after).convert("L").point(lambda v: 255 if v > thresh else 0)
    clipped = Image.new("L", diff.size, 0)
    clipped.paste(diff.crop((rx0, ry0, rx1, ry1)), (rx0, ry0))
    box = clipped.getbbox()
    if box is None:
        return None
    x0, y0, x1, y1 = box
    return (max(0, x0 - pad), max(0, y0 - pad),
            min(after.width, x1 + pad), min(after.height, y1 + pad))


def assert_menu_bar():
    """A full-screen app hides the menu bar and owns its own Space, and macOS will not draw a
    background agent's panel over it. Every capture silently fails; fail loudly instead."""
    pos = osa('tell application "System Events" to tell process "Clipbin" '
              'to get position of menu bar item 1 of menu bar 1')
    if not pos or int(float(pos.split(",")[1])) < 0:
        sys.exit("the menu bar is hidden — take the frontmost app out of full screen, then rerun")


HIDDEN = []


def hide_everything():
    """Empty the screen before capturing.

    Two reasons, and the second is the one that matters: a bare desktop makes a better shot, and
    anything still on screen is a privacy leak waiting to be cropped into a public App Store image.
    """
    global HIDDEN
    names = osa('tell application "System Events" to get name of every process '
                'whose visible is true and name is not "Finder"')
    HIDDEN = [n.strip() for n in names.split(",") if n.strip()]
    for n in HIDDEN:
        osa(f'tell application "System Events" to set visible of process "{n}" to false')
    time.sleep(1.5)


def unhide_everything():
    for n in HIDDEN:
        osa(f'tell application "System Events" to set visible of process "{n}" to true')


def stage():
    print("staging…")
    sh("defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", "false")
    sh("killall", "Finder")
    osa('quit app "Clipbin"'); time.sleep(1)
    # These two ignore `set visible … to false`, and a Finder window behind the panel would sit
    # inside the crop region.
    osa('tell application "System Settings" to quit')
    osa('tell application "Finder" to close every window')
    if APPSUP.exists():
        shutil.rmtree(STASH, ignore_errors=True)
        APPSUP.rename(STASH)
    app = ROOT / "Clipbin.app"
    sh("open", "-g", str(app) if app.exists() else "/Applications/Clipbin.app")
    time.sleep(2.5)
    # Seeded after launch, because the history is wiped when the app starts.
    for line in SEED:
        subprocess.run(["pbcopy"], input=line, text=True); time.sleep(1.4)
    png = (ROOT / "docs" / "clipbin-512.png").resolve()
    osa(f'set the clipboard to (read (POSIX file "{png}") as «class PNGf»)'); time.sleep(1.6)
    hide_everything()


def restore():
    unhide_everything()
    sh("defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", "true")
    sh("killall", "Finder")
    osa('quit app "Clipbin"'); time.sleep(1)
    if STASH.exists():
        shutil.rmtree(APPSUP, ignore_errors=True)
        STASH.rename(APPSUP)
        print("restored your clipboard history and Vault")
    subprocess.run(["pbcopy"], input="", text=True)


def capture_all():
    # Wiped, not merged: a rejected capture must not leave the previous run's frame behind for
    # compose_all() to pick up. That is how a discarded shot silently ships.
    shutil.rmtree(RAW, ignore_errors=True)
    RAW.mkdir(parents=True, exist_ok=True)
    stage()
    assert_menu_bar()
    try:
        for name, code, _ in SHOTS:
            # Park the pointer in a corner: a cursor resting on a row raises a tooltip, and a
            # tooltip in an App Store screenshot looks like a defect.
            sh("cliclick", "m:40,900")
            time.sleep(.6)
            before = grab(RAW / "_before.png")
            osa(f'tell application "System Events" to key code {code} '
                'using {control down, shift down}')
            time.sleep(2.0)
            after = grab(RAW / "_after.png")
            box = panel_bbox(before, after)
            w = (box[2] - box[0]) if box else 0
            h = (box[3] - box[1]) if box else 0
            plausible = box and 200 < w < after.width * 0.75 and 150 < h < after.height * 0.85
            if plausible:
                after.crop(box).save(RAW / f"{name}.png")
                print(f"  {name}: captured {w}x{h}")
            else:
                print(f"  {name}: implausible crop {w}x{h} — skipped rather than risk a leak")
            osa('tell application "System Events" to key code 53'); time.sleep(1.0)
    finally:
        for tmp in ("_before.png", "_after.png"):
            (RAW / tmp).unlink(missing_ok=True)
        restore()


def gradient(w, h):
    ramp = Image.new("RGB", (1, h))
    for y in range(h):
        k = y / (h - 1)
        ramp.putpixel((0, y), tuple(round(a + (b - a) * k) for a, b in zip(BG_TOP, BG_BOTTOM)))
    return ramp.resize((w, h), Image.BILINEAR)


def compose(src, caption, dest):
    canvas = gradient(W, H).convert("RGBA")
    # A soft vignette of the icon's own blue, so the plate is not a flat rectangle of colour.
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([W * .12, H * .18, W * .88, H * 1.05], fill=(90, 175, 255, 70))
    canvas.alpha_composite(glow.filter(ImageFilter.GaussianBlur(220)))

    d = ImageDraw.Draw(canvas)
    font = ImageFont.truetype(FONT_BOLD, 92, index=1)
    y = 130
    for line in caption.split("\n"):
        tw = d.textbbox((0, 0), line, font=font)[2]
        d.text(((W - tw) / 2, y), line, font=font, fill=(255, 255, 255, 255))
        y += 112

    # Fill the band under the caption rather than sitting in the middle of it. The two captures
    # have very different aspect ratios — a wide search panel and a tall popover — so a fixed size
    # leaves one of them swimming in background. Scaling each to the band and centring inside it
    # makes both read as the subject of the image.
    band_top = y + 55
    band_h = H - band_top - 110
    max_w = int(W * .82)
    shot = Image.open(src).convert("RGBA")
    scale = min(max_w / shot.width, band_h / shot.height)
    shot = shot.resize((round(shot.width * scale), round(shot.height * scale)), Image.LANCZOS)
    canvas.alpha_composite(shot, ((W - shot.width) // 2,
                                  band_top + (band_h - shot.height) // 2))

    canvas.convert("RGB").save(dest, quality=95)
    print(f"  wrote {dest.name}  {canvas.width}x{canvas.height}")


def compose_all():
    OUT.mkdir(exist_ok=True)
    n = 0
    for i, (name, _, caption) in enumerate(SHOTS, 1):
        src = RAW / f"{name}.png"
        if not src.exists():
            print(f"  {name}: no capture — run without --compose first")
            continue
        compose(src, caption, OUT / f"{i:02d}-{name}.jpg")
        n += 1
    return n


if __name__ == "__main__":
    if "--compose" not in sys.argv:
        capture_all()
    if compose_all() == 0:
        sys.exit("nothing composed")
