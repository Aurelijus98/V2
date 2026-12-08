"""Builds the photoreal Earth textures used by the space view.

Every source is free:
  * NASA Blue Marble Next Generation (public domain) — daytime surface colour.
  * NASA/NOAA VIIRS Black Marble 2016 (public domain) — city lights.
  * NASA MODIS water mask (public domain) — ocean/lake mask for sun glint.
  * Mapterhorn terrain (Copernicus GLO-30 et al., free with attribution) — relief.
  * Solar System Scope 8K clouds and Milky Way (CC BY 4.0, attribution).

NASA layers come from GIBS WMTS (no key). Outputs are mip "atlases": level 0
fills the top W×H, levels 1..n sit in a W×H/2 strip below it
(level k at x = W·(1 − 2^(1−k)), y = H). The shader picks the level
analytically, so sampling never aliases and the ±180° seam never shows.

  *_color.webp   sRGB day surface (lossy WebP)
  *_clouds.webp  cloud cover (greyscale, so no colour transform mixes data)
  *_lights.webp  0 = water, else 40 + 215 · city lights^(1/2.2) (half res.)
  *_relief.webp  0 = water, else 1 + height / 30 m (half res., lossless)
  stars*.webp    Milky Way in galactic coordinates

Tiers: low (2048 px, first frame), high (4096), ultra (8192, on demand).

Usage (needs numpy, pillow, scipy):
  python tool/earth_textures.py <cache_dir> <ssc_clouds.jpg> <ssc_stars.jpg>
"""

from __future__ import annotations

import concurrent.futures as cf
import math
import os
import sys
import urllib.error
import urllib.request

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
UA = {"User-Agent": "earth-texture-builder/1.0"}
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "earth")


# ── Downloads ────────────────────────────────────────────────────────────────


def _fetch(url: str, path: str) -> bool:
    """Downloads url to path once. Returns False for a 404 (no data)."""
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return True
    if os.path.exists(path + ".404"):
        return False
    for attempt in range(5):
        try:
            data = urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60).read()
            with open(path, "wb") as f:
                f.write(data)
            return True
        except urllib.error.HTTPError as e:
            if e.code == 404:
                open(path + ".404", "w").close()
                return False
            if attempt == 4:
                raise
        except OSError:
            if attempt == 4:
                raise
    return False


def gibs_mosaic(cache: str, layer: str, tms: str, date: str, ext: str) -> Image.Image:
    """GIBS EPSG:4326 level 4: 20×10 tiles of 512 px = 10240×5120, 18° per tile."""
    folder = os.path.join(cache, f"{layer}_4")
    os.makedirs(folder, exist_ok=True)
    cols, rows = 20, 10
    mode = "RGBA" if ext == "png" else "RGB"
    mosaic = Image.new(mode, (cols * 512, rows * 512))

    def one(rc):
        r, c = rc
        p = os.path.join(folder, f"{r}_{c}.{ext}")
        url = f"https://gibs.earthdata.nasa.gov/wmts/epsg4326/best/{layer}/default/{date}/{tms}/4/{r}/{c}.{ext}"
        _fetch(url, p)
        return rc, Image.open(p).convert(mode)

    with cf.ThreadPoolExecutor(16) as ex:
        for (r, c), tile in ex.map(one, [(r, c) for r in range(rows) for c in range(cols)]):
            mosaic.paste(tile, (c * 512, r * 512))
    return mosaic


def mapterhorn_mercator(cache: str, z: int = 4) -> np.ndarray:
    """Terrarium-encoded web-mercator DEM mosaic, metres (ocean tiles = 0)."""
    folder = os.path.join(cache, f"mapterhorn_{z}")
    os.makedirs(folder, exist_ok=True)
    n = 2**z
    out = np.zeros((n * 512, n * 512), np.float32)

    def one(xy):
        x, y = xy
        p = os.path.join(folder, f"{x}_{y}.webp")
        ok = _fetch(f"https://tiles.mapterhorn.com/{z}/{x}/{y}.webp", p)
        if not ok:
            return xy, None
        a = np.asarray(Image.open(p).convert("RGB")).astype(np.float32)
        return xy, a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768

    with cf.ThreadPoolExecutor(16) as ex:
        for (x, y), h in ex.map(one, [(x, y) for x in range(n) for y in range(n)]):
            if h is not None:
                out[y * 512 : (y + 1) * 512, x * 512 : (x + 1) * 512] = h
    return out


# ── Image maths ──────────────────────────────────────────────────────────────


def srgb_to_linear(a: np.ndarray) -> np.ndarray:
    a = a / 255.0
    return np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4).astype(np.float32)


def linear_to_srgb(a: np.ndarray) -> np.ndarray:
    a = np.clip(a, 0, 1)
    s = np.where(a <= 0.0031308, a * 12.92, 1.055 * np.power(a, 1 / 2.4) - 0.055)
    return np.clip(np.round(s * 255), 0, 255).astype(np.uint8)


def resize_float(a: np.ndarray, w: int, h: int) -> np.ndarray:
    """Area-averaging resize of a float image (per channel)."""
    if a.ndim == 2:
        return np.asarray(Image.fromarray(a, "F").resize((w, h), Image.BOX))
    return np.stack([resize_float(a[..., i], w, h) for i in range(a.shape[2])], axis=-1)


def half(a: np.ndarray) -> np.ndarray:
    return 0.25 * (a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2])


def mip_atlas(level0: np.ndarray, encode, min_size: int = 8) -> np.ndarray:
    """Packs level0 (H×W×C, linear float) and its mips into a W×1.5H atlas."""
    h, w = level0.shape[:2]
    c = level0.shape[2]
    atlas = np.zeros((h + h // 2, w, c), np.uint8)
    atlas[:h] = encode(level0)
    level, k, x = level0, 1, 0
    while level.shape[0] // 2 >= min_size:
        level = half(level)
        lh, lw = level.shape[:2]
        atlas[h : h + lh, x : x + lw] = encode(level)
        x += lw
        k += 1
    return atlas


def mercator_to_equirect(dem: np.ndarray, w: int, h: int) -> np.ndarray:
    """Reprojects a square web-mercator mosaic to w×h plate carrée (linear in y)."""
    src = resize_float(dem, w, dem.shape[0]) if dem.shape[1] != w else dem
    n = src.shape[0]
    lat = np.radians(90 - (np.arange(h) + 0.5) * 180 / h)
    lat = np.clip(lat, -math.radians(85.05), math.radians(85.05))
    ym = (1 - np.log(np.tan(np.pi / 4 + lat / 2)) / np.pi) / 2 * n - 0.5
    y0 = np.clip(np.floor(ym).astype(np.int64), 0, n - 1)
    y1 = np.clip(y0 + 1, 0, n - 1)
    f = np.clip(ym - np.floor(ym), 0, 1)[:, None].astype(np.float32)
    return src[y0] * (1 - f) + src[y1] * f


# ── Build ────────────────────────────────────────────────────────────────────


def build(cache: str, clouds_path: str, stars_path: str) -> None:
    os.makedirs(OUT, exist_ok=True)
    W, H = 8192, 4096

    print("day colour (Blue Marble NG)…")
    day = srgb_to_linear(np.asarray(gibs_mosaic(cache, "BlueMarble_NextGeneration", "500m", "default", "jpeg"), np.float32))
    day = resize_float(day, W, H)

    print("city lights (Black Marble 2016)…")
    bm = np.asarray(gibs_mosaic(cache, "VIIRS_Black_Marble", "500m", "2016-01-01", "png").convert("RGB"), np.float32)
    # The layer is composited on a dim blue land backdrop (B ≈ 1.8 R); warm
    # emission has R ≥ B, so R − 0.55·B isolates the lights.
    lights = np.clip((bm[..., 0] - 0.55 * bm[..., 2] - 3.0) / 165.0, 0, 1) ** 2.2  # → linear
    lights = resize_float(lights.astype(np.float32), W, H)
    del bm

    print("water mask (MODIS)…")
    wm = np.asarray(gibs_mosaic(cache, "MODIS_Water_Mask", "250m", "default", "png"))[..., 3].astype(np.float32) / 255
    water = resize_float(wm, W, H)
    del wm

    print("terrain (Mapterhorn)…")
    dem = mercator_to_equirect(mapterhorn_mercator(cache), W, H)
    dem = np.clip(dem, 0, None)
    hcode = np.where(water > 0.5, 0.0, (1.0 + dem / 30.0) / 255.0).astype(np.float32)

    print("clouds…")
    clouds = np.asarray(Image.open(clouds_path).convert("L").resize((W, H), Image.LANCZOS), np.float32) / 255
    clouds = np.clip((clouds - 0.03) / 0.97, 0, 1)  # black point: drop sensor haze

    def enc_day(a):
        return linear_to_srgb(a)

    def enc_gray(a):
        return np.clip(np.round(a * 255), 0, 255).astype(np.uint8)

    def enc_lights(a):
        # a[..., 0] linear lights, a[..., 1] water fraction.
        lights = np.power(np.clip(a[..., 0], 0, 1), 1 / 2.2)
        code = np.where(a[..., 1] > 0.5, 0.0, 40.0 + 215.0 * lights)
        return np.clip(np.round(code), 0, 255).astype(np.uint8)[..., None]

    def enc_relief(a):
        return np.clip(np.round(a * 255), 0, 255).astype(np.uint8)

    def save_gray(atlas, path, **kw):
        Image.fromarray(atlas[..., 0], "L").save(path, "WEBP", method=6, **kw)

    lw = np.stack([lights, water], -1)
    clouds = clouds[..., None]
    del lights
    lw_half = half(lw)
    relief = half(hcode)[..., None]  # relief only needs half resolution

    for tier, scale in (("ultra", 1), ("high", 2), ("low", 4)):
        def down(a, n=scale):
            while n > 1:
                a, n = half(a), n // 2
            return a

        Image.fromarray(mip_atlas(down(day), enc_day)).save(
            f"{OUT}/{tier}_color.webp", "WEBP", quality=85, method=6)
        save_gray(mip_atlas(down(clouds), enc_gray), f"{OUT}/{tier}_clouds.webp", quality=80)
        save_gray(mip_atlas(down(lw_half), enc_lights), f"{OUT}/{tier}_lights.webp", quality=90)
        save_gray(mip_atlas(down(relief), enc_relief, min_size=4), f"{OUT}/{tier}_relief.webp", lossless=True)
        print(tier, "done")

    print("stars (galactic: l grows to the left, b grows downward)…")
    stars = srgb_to_linear(np.asarray(Image.open(stars_path).convert("RGB"), np.float32))
    stars = resize_float(stars, 4096, 2048)
    Image.fromarray(mip_atlas(stars, linear_to_srgb)).save(f"{OUT}/stars.webp", "WEBP", quality=85, method=6)
    Image.fromarray(mip_atlas(half(stars), linear_to_srgb)).save(f"{OUT}/stars_low.webp", "WEBP", quality=85, method=6)

    for f in sorted(os.listdir(OUT)):
        print(f, os.path.getsize(os.path.join(OUT, f)) // 1024, "KiB")


if __name__ == "__main__":
    build(sys.argv[1], sys.argv[2], sys.argv[3])
