#!/usr/bin/env python3
"""Builds every app icon from the vector logo, rendered at exact sizes.

  python3 tool/make_icons.py          # needs rsvg-convert (librsvg2-bin)

Master: brand/veromaps_logo.svg (2048 viewBox, first path = full-square
#0C0F16 background). brand/veromaps_mark.svg is the same without that
background path, for every place that needs transparency (Android adaptive
foreground and monochrome, the web splash mark, the SVG favicon is the full
logo). Nothing is upscaled: every PNG is a fresh render at its own size.
"""
import io
import os
import subprocess

from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
LOGO = os.path.join(ROOT, "brand/veromaps_logo.svg")
MARK = os.path.join(ROOT, "brand/veromaps_mark.svg")
BG = (12, 15, 22, 255)  # #0C0F16


def render(svg, size):
    png = subprocess.run(
        ["rsvg-convert", "-w", str(size), "-h", str(size), svg],
        check=True,
        capture_output=True,
    ).stdout
    return Image.open(io.BytesIO(png)).convert("RGBA")


def out(path):
    p = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    return p


def canvas_with(svg, canvas, scale, fill):
    """The art rendered at `scale` of the canvas, centred on `fill`."""
    s = round(canvas * scale)
    c = Image.new("RGBA", (canvas, canvas), fill)
    c.alpha_composite(render(svg, s), ((canvas - s) // 2, (canvas - s) // 2))
    return c


# --- web -----------------------------------------------------------------
for size in (192, 512):
    render(LOGO, size).save(out(f"web/icons/Icon-{size}.png"), optimize=True)
    # Maskable: the art's corners reach 44% of the width; Android masks keep a
    # circle of 40%, so the art is shown at 80%.
    canvas_with(LOGO, size, 0.80, BG).convert("RGB").save(
        out(f"web/icons/Icon-maskable-{size}.png"), optimize=True
    )
render(LOGO, 180).convert("RGB").save(out("web/apple-touch-icon.png"), optimize=True)
render(LOGO, 32).save(out("web/favicon.png"), optimize=True)
render(LOGO, 48).save(
    out("web/favicon.ico"),
    format="ICO",
    sizes=[(16, 16), (32, 32), (48, 48)],
    append_images=[render(LOGO, 16), render(LOGO, 32)],
)
with open(LOGO) as f:
    open(out("web/favicon.svg"), "w").write(f.read())
render(MARK, 256).save(out("web/icons/logo-mark.png"), optimize=True)  # splash
# Sidebar logo (on the dark UI): the mark without its square, 2x for retina.
render(MARK, 128).save(out("assets/brand/veromaps_icon.png"), optimize=True)

# --- Android ---------------------------------------------------------------
dens = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}
for name, d in dens.items():
    base = f"android/app/src/main/res/mipmap-{name}/"
    canvas = round(108 * d)
    # Adaptive: 108 dp canvas, 72 dp visible, 66 dp safe circle. The mark's
    # corners reach 88% of its width, so it is shown at 69% of the canvas.
    fg = canvas_with(MARK, canvas, 0.69, (0, 0, 0, 0))
    fg.save(out(base + "ic_launcher_foreground.png"), optimize=True)
    white = Image.new("RGBA", fg.size, (255, 255, 255, 255))
    white.putalpha(fg.getchannel("A"))
    white.save(out(base + "ic_launcher_monochrome.png"), optimize=True)
    Image.new("RGBA", (canvas, canvas), BG).save(
        out(base + "ic_launcher_background.png"), optimize=True
    )
    # Legacy (before Android 8): rounded square and circle of the full logo.
    s = round(48 * d)
    art = render(LOGO, s)
    big = 8
    for fn, shape in (("ic_launcher.png", "rr"), ("ic_launcher_round.png", "c")):
        m = Image.new("L", (s * big, s * big), 0)
        dr = ImageDraw.Draw(m)
        box = [0, 0, s * big - 1, s * big - 1]
        if shape == "rr":
            dr.rounded_rectangle(box, radius=s * big * 0.22, fill=255)
        else:
            dr.ellipse(box, fill=255)
        a = art.copy()
        a.putalpha(m.resize((s, s), Image.LANCZOS))
        a.save(out(base + fn), optimize=True)

# --- iOS (opaque) ------------------------------------------------------------
icon_dir = os.path.join(ROOT, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
for f in sorted(os.listdir(icon_dir)):
    if f.endswith(".png"):
        w = Image.open(os.path.join(icon_dir, f)).size[0]
        render(LOGO, w).convert("RGB").save(os.path.join(icon_dir, f), optimize=True)
print("icons done")
