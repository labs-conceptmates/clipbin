#!/usr/bin/env python3
"""Draws Clipbin.icns. Run after editing; build.sh picks the .icns up on its own.

Vector-ish by hand rather than an .svg because macOS ships no SVG rasteriser and Pillow is
already here. Everything is drawn at SS× and downsampled, which is the whole antialiasing story.
"""
import json, math, shutil, subprocess, sys, tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1024          # the icns master size; every other size is a downsample of it
SS = 4            # supersampling factor
INSET = 100       # Apple's macOS grid: an 824pt body inside a 1024pt canvas
# System blue rather than a brand colour: this is a utility that sits next to Apple's own, and a
# louder palette would only read as louder.
TOP = (10, 132, 255)      # systemBlue, light end
BOTTOM = (0, 90, 209)     # systemBlue, dark end
ACCENT = (21, 79, 158)    # the clip — the plate's own blue, darkened. A second hue here reads as
                          # decoration; darker-of-the-same still separates the clip at 16px.
INK = (0, 122, 255)       # "text" bars, i.e. the background colour on white


def squircle(size, n=6.6, steps=720):
    """Apple's corner is a continuous curve, not an arc; a superellipse is the cheap match."""
    a = size / 2
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        pts.append((a + a * math.copysign(abs(c) ** (2 / n), c),
                    a + a * math.copysign(abs(s) ** (2 / n), s)))
    return pts


def vertical_gradient(size, top, bottom):
    ramp = Image.new("RGB", (1, size))
    for y in range(size):
        k = y / (size - 1)
        ramp.putpixel((0, y), tuple(round(t + (b - t) * k) for t, b in zip(top, bottom)))
    return ramp.resize((size, size), Image.BILINEAR)


def render():
    px = S * SS
    inset, body = INSET * SS, (S - 2 * INSET) * SS
    canvas = Image.new("RGBA", (px, px), (0, 0, 0, 0))

    mask = Image.new("L", (body, body), 0)
    ImageDraw.Draw(mask).polygon(squircle(body), fill=255)

    # Shadow first, offset down, so the body sits on the Dock the way system icons do.
    shadow = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 110), (inset, inset + 10 * SS), mask)
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(14 * SS)))

    plate = vertical_gradient(body, TOP, BOTTOM).convert("RGBA")
    plate.putalpha(mask)
    canvas.alpha_composite(plate, (inset, inset))

    # Top-edge sheen: a white wash that fades out by the middle, so the plate isn't flat.
    sheen = Image.new("L", (1, body))
    for y in range(body):
        sheen.putpixel((0, y), max(0, round(46 * (1 - y / (body * 0.55)))))
    wash = Image.new("RGBA", (body, body), (255, 255, 255, 255))
    wash.putalpha(Image.composite(sheen.resize((body, body), Image.BILINEAR),
                                  Image.new("L", (body, body), 0), mask))
    canvas.alpha_composite(wash, (inset, inset))

    u = SS  # everything below is written in 1024-space units

    # Two sheets fanned out behind the board: without them this is a clipboard, not a history of
    # one. Rotated on their own layers because ImageDraw has no transform.
    for angle, alpha, dx in ((-15, 90, 44), (-7, 150, 22)):
        card = Image.new("RGBA", (px, px), (0, 0, 0, 0))
        ImageDraw.Draw(card).rounded_rectangle(
            [(470 + dx) * u, 316 * u, (700 + dx) * u, 720 * u], radius=44 * u,
            fill=(255, 255, 255, alpha))
        canvas.alpha_composite(card.rotate(angle, resample=Image.BICUBIC,
                                           center=(500 * u, 620 * u)))

    d = ImageDraw.Draw(canvas)

    # The board.
    d.rounded_rectangle([272 * u, 330 * u, 648 * u, 762 * u], radius=54 * u,
                        fill=(255, 255, 255, 255))
    for i in range(3):
        y = (424 + i * 86) * u
        right = (556 if i < 2 else 500) * u
        d.rounded_rectangle([340 * u, y, right, y + 42 * u], radius=21 * u, fill=INK + (60,))

    # The clip, straddling the board's top edge.
    d.rounded_rectangle([382 * u, 276 * u, 538 * u, 380 * u], radius=34 * u, fill=ACCENT + (255,))
    d.rounded_rectangle([420 * u, 250 * u, 500 * u, 318 * u], radius=26 * u, fill=ACCENT + (255,))

    return canvas.resize((S, S), Image.LANCZOS)


SIZES = [(pt, scale) for pt in (16, 32, 128, 256, 512) for scale in (1, 2)]


def write_xcassets(master, root):
    """The App Store path needs the icon in an asset catalog.

    A loose CFBundleIconFile is enough for Finder and for build.sh's direct-download bundle, but
    App Store Connect rejects a macOS upload whose icon did not come from a compiled catalog. Same
    ten PNGs, second container.
    """
    appicon = root / "Clipbin.xcassets" / "AppIcon.appiconset"
    appicon.mkdir(parents=True, exist_ok=True)
    images = []
    for pt, scale in SIZES:
        name = f"icon_{pt}x{pt}{'' if scale == 1 else '@2x'}.png"
        master.resize((pt * scale, pt * scale), Image.LANCZOS).save(appicon / name)
        images.append({"size": f"{pt}x{pt}", "idiom": "mac", "filename": name,
                       "scale": f"{scale}x"})
    (appicon / "Contents.json").write_text(json.dumps(
        {"images": images, "info": {"version": 1, "author": "make-icon.py"}}, indent=2) + "\n")
    (root / "Clipbin.xcassets" / "Contents.json").write_text(json.dumps(
        {"info": {"version": 1, "author": "make-icon.py"}}, indent=2) + "\n")
    return appicon


def write_banner(master, root, size=(1280, 640)):
    """The repository social-preview card, also used as the page's og:image.

    1280x640 is GitHub's social preview size and crops safely to Twitter/Slack's 2:1. Everything is
    drawn from the same constants as the icon, so the banner cannot drift away from it.
    """
    W, H = size
    canvas = vertical_gradient_wh(W, H, TOP, (BOTTOM[0] // 2, BOTTOM[1] // 2, BOTTOM[2] // 2))
    canvas = canvas.convert("RGBA")

    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([-W * .1, H * .35, W * .75, H * 1.6], fill=(120, 190, 255, 80))
    canvas.alpha_composite(glow.filter(ImageFilter.GaussianBlur(150)))

    icon = master.resize((230, 230), Image.LANCZOS)
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 120), (86, 214), icon.split()[3])
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(26)))
    canvas.alpha_composite(icon, (80, 200))

    d = ImageDraw.Draw(canvas)
    font_path = "/System/Library/Fonts/Supplemental/Helvetica.ttc"
    title = ImageFont.truetype(font_path, 96, index=1)
    sub = ImageFont.truetype(font_path, 40, index=0)
    small = ImageFont.truetype(font_path, 30, index=0)
    d.text((350, 232), "Clipbin", font=title, fill=(255, 255, 255, 255))
    d.text((356, 346), "Clipboard history for the macOS menu bar,", font=sub,
           fill=(225, 238, 255, 235))
    d.text((356, 396), "with a Vault for what you keep.", font=sub, fill=(225, 238, 255, 235))
    d.text((356, 466), "Free and open source  ·  macOS 14+", font=small, fill=(170, 205, 255, 220))

    out = root / "docs" / "banner.png"
    canvas.convert("RGB").save(out, quality=95)
    return out


def vertical_gradient_wh(w, h, top, bottom):
    ramp = Image.new("RGB", (1, h))
    for y in range(h):
        k = y / (h - 1)
        ramp.putpixel((0, y), tuple(round(t + (b - t) * k) for t, b in zip(top, bottom)))
    return ramp.resize((w, h), Image.BILINEAR)


def main():
    master = render()
    root = Path(__file__).parent
    out = root / "Clipbin.icns"
    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "Clipbin.iconset"
        iconset.mkdir()
        for pt, scale in SIZES:
            master.resize((pt * scale, pt * scale), Image.LANCZOS).save(
                iconset / f"icon_{pt}x{pt}{'' if scale == 1 else '@2x'}.png")
        if shutil.which("iconutil") is None:
            sys.exit("iconutil not found — this only runs on macOS")
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out)], check=True)
    master.save(out.with_suffix(".png"))   # for a README or a store listing
    appicon = write_xcassets(master, root)
    banner = write_banner(master, root)
    print(f"wrote {out}, {out.with_suffix('.png')}, {appicon} and {banner}")


if __name__ == "__main__":
    main()
