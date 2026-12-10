#!/usr/bin/env python3
"""Builds every app icon from the one master logo (downscale only).

  python3 tool/make_icons.py /path/to/logo-2048.jpg

Master: dark #0C0F16 background, white V, partial ring, green dot. Where
transparency is needed (Android adaptive foreground / monochrome, the web
splash mark) the background is removed by an exact matte: alpha is the
smallest value that lets (colour over the background) reproduce each pixel,
so the mark composites back onto the same dark colour without a halo.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

SRC = sys.argv[1]
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
BG = (12, 15, 22)
master = Image.open(SRC).convert("RGB")
assert master.size[0] == master.size[1] >= 1024, master.size


def out(path):
    p = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    return p


def down(im, size):
    return im.resize((size, size), Image.LANCZOS)


def matte(im):
    """RGBA mark without the background (exact over BG)."""
    a = np.asarray(im.convert("RGB")).astype(np.float64)
    bg = np.array(BG, dtype=np.float64)
    alpha = np.clip(((a - bg) / (255.0 - bg)).max(axis=2), 0, 1)
    alpha[alpha < 0.02] = 0  # JPEG noise
    safe = np.maximum(alpha, 1e-6)[..., None]
    fg = np.clip((a - (1 - safe) * bg) / safe, 0, 255)
    fg[alpha == 0] = 255
    rgba = np.dstack([fg, alpha * 255]).round().astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


mark = matte(master)


def on_bg(rgba, size):
    base = Image.new("RGBA", (size, size), BG + (255,))
    base.alpha_composite(rgba)
    return base


def scaled_on_canvas(img, canvas, scale, bg):
    """img scaled to `scale` of the canvas, centred."""
    s = round(canvas * scale)
    small = img.resize((s, s), Image.LANCZOS)
    c = Image.new("RGBA", (canvas, canvas), bg)
    c.alpha_composite(small, ((canvas - s) // 2, (canvas - s) // 2))
    return c


# --- web -----------------------------------------------------------------
for size in (192, 512):
    down(master, size).save(out(f"web/icons/Icon-{size}.png"), optimize=True)
    # Maskable: the logo's corners reach 44% of the width; Android masks keep
    # a circle of 40%, so the art is shown at 80%.
    scaled_on_canvas(master.convert("RGBA"), size, 0.80, BG + (255,)).convert(
        "RGB"
    ).save(out(f"web/icons/Icon-maskable-{size}.png"), optimize=True)
down(master, 180).save(out("web/apple-touch-icon.png"), optimize=True)
down(master, 32).save(out("web/favicon.png"), optimize=True)
down(master, 256).save(
    out("web/favicon.ico"), format="ICO", sizes=[(16, 16), (32, 32), (48, 48)]
)
# Transparent mark for the splash on black.
down(mark, 256).save(out("web/icons/logo-mark.png"), optimize=True)
# Sidebar logo.
down(master, 128).save(out("assets/brand/veromaps_icon.png"), optimize=True)

# --- Android ---------------------------------------------------------------
dens = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}
white = Image.new("RGBA", mark.size, (255, 255, 255, 255))
mono = white.copy()
mono.putalpha(mark.getchannel("A"))
for name, d in dens.items():
    base = f"android/app/src/main/res/mipmap-{name}/"
    canvas = round(108 * d)
    # Adaptive: 108 dp canvas, 72 dp visible, 66 dp safe circle. The mark's
    # corners reach 88% of its width, so it is shown at 69% of the canvas.
    scaled_on_canvas(mark, canvas, 0.69, (0, 0, 0, 0)).save(
        out(base + "ic_launcher_foreground.png"), optimize=True
    )
    scaled_on_canvas(mono, canvas, 0.69, (0, 0, 0, 0)).save(
        out(base + "ic_launcher_monochrome.png"), optimize=True
    )
    Image.new("RGBA", (canvas, canvas), BG + (255,)).save(
        out(base + "ic_launcher_background.png"), optimize=True
    )
    # Legacy (pre-Android 8): rounded square and circle of the full art.
    s = round(48 * d)
    big = 4
    art = master.resize((s * big, s * big), Image.LANCZOS).convert("RGBA")
    for fn, shape in (("ic_launcher.png", "rr"), ("ic_launcher_round.png", "c")):
        m = Image.new("L", (s * big, s * big), 0)
        dr = ImageDraw.Draw(m)
        if shape == "rr":
            dr.rounded_rectangle([0, 0, s * big - 1, s * big - 1], radius=s * big * 0.22, fill=255)
        else:
            dr.ellipse([0, 0, s * big - 1, s * big - 1], fill=255)
        a = art.copy()
        a.putalpha(m)
        a.resize((s, s), Image.LANCZOS).save(out(base + fn), optimize=True)

# --- iOS (opaque, no alpha) -----------------------------------------------
icon_dir = os.path.join(ROOT, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
for f in sorted(os.listdir(icon_dir)):
    if f.endswith(".png"):
        w = Image.open(os.path.join(icon_dir, f)).size[0]
        down(master, w).save(os.path.join(icon_dir, f), optimize=True)
print("icons done")
