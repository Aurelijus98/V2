"""The vector map's land colours as Web Mercator raster tiles, zoom 0–5.

OpenMapTiles has land cover (woods, grass, fields, sand) only from zoom 7,
so without these the region view would be one flat colour while the space
globe right above it shows forests, steppes and deserts. The tiles use the
globe's own classification (shaders/earth.frag): classes read from the
Blue Marble albedo, the relief and the water mask, drawn in the map's
daylight palette (AuroraMapStyle.coverTones), with the albedo's own fine
variation kept as a light texture and mountains tinted by height
(AuroraMapStyle.reliefColor). No photo pixels: only palette colours.
Water is transparent (the vector water is drawn over it anyway). At night
the map darkens these tiles with its raster paint.

Reads the bundled mip atlases (assets/earth/ultra_*.webp) and writes
web/tiles/ground/{z}/{x}/{y}.webp, 256 px, zoom 0–5 (zoom 5 = the atlas's
8192 px base level at the equator).

Usage (needs numpy, pillow):
  python tool/ground_tiles.py
"""

from __future__ import annotations

import math
import os

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
ROOT = os.path.join(os.path.dirname(__file__), "..")
OUT = os.path.join(ROOT, "web", "tiles", "ground")
TILE = 256
MAX_Z = 5


def smoothstep(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def mix(a, b, t):
    return a + (b - a) * t


def mip(atlas: np.ndarray, w: int, k: int) -> np.ndarray:
    """Level k of a mip atlas whose base level is w × w/2 (atlasUV)."""
    s = 2.0 ** -k
    if k == 0:
        return atlas[: w // 2, :w]
    x0 = int(w * (1 - 2 * s))
    return atlas[w // 2 : w // 2 + int(w * s / 2), x0 : x0 + int(w * s)]


def sample(src: np.ndarray, lat: np.ndarray, lon: np.ndarray) -> np.ndarray:
    """Bilinear lookup of an equirectangular image at (lat, lon) grids."""
    h, w = src.shape[:2]
    rows = np.clip((90 - lat) / 180 * h - 0.5, 0, h - 1)
    cols = (lon + 180) / 360 * w - 0.5
    r0 = np.floor(rows).astype(int)
    r1 = np.minimum(r0 + 1, h - 1)
    fr = rows - r0
    c0 = np.floor(cols).astype(int) % w
    c1 = (c0 + 1) % w
    fc = cols - np.floor(cols)
    if src.ndim == 3:
        fr = fr[..., None]
        fc = fc[..., None]
    top = src[r0, c0] * (1 - fc) + src[r0, c1] * fc
    bottom = src[r1, c0] * (1 - fc) + src[r1, c1] * fc
    return top * (1 - fr) + bottom * fr


def relief_tint(h: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Day colours of AuroraMapStyle.reliefColor: (rgb 0–1, alpha)."""
    stops = [
        (500, (196, 180, 138), 0.0),
        (1400, (196, 178, 134), 0.24),
        (2400, (168, 151, 127), 0.38),
        (3600, (162, 154, 144), 0.44),
        (5400, (180, 175, 172), 0.5),
        (6400, (246, 248, 251), 0.7),
        (7600, (255, 255, 255), 0.85),
    ]
    hs = np.array([s[0] for s in stops], np.float32)
    rgb = np.stack(
        [np.interp(h, hs, [s[1][c] / 255 for s in stops]) for c in range(3)], -1
    )
    alpha = np.interp(h, hs, [s[2] for s in stops])
    return rgb, alpha


def ground(photo: np.ndarray, hgt: np.ndarray, water: np.ndarray) -> np.ndarray:
    """RGBA 0–255 of the map's day ground, as earth.frag classifies it."""
    r, g, b = photo[..., 0], photo[..., 1], photo[..., 2]
    bl = 0.299 * r + 0.587 * g + 0.114 * b
    bmax = photo.max(-1)
    bsat = (bmax - photo.min(-1)) / np.maximum(bmax, 1e-3)
    warm = r - b
    ice = smoothstep(0.52, 0.76, bl) * (1 - smoothstep(0.14, 0.34, bsat))
    ice *= 1 - smoothstep(0.04, 0.12, warm)
    ice = np.maximum(ice, smoothstep(6200, 7400, hgt) * smoothstep(0.32, 0.5, bl))
    sand = smoothstep(0.28, 0.46, bl) * smoothstep(0.05, 0.15, warm) * (1 - ice)
    forest = smoothstep(0.0, 0.05, g - r) * (1 - smoothstep(0.2, 0.36, bl)) * (1 - ice)
    meadow = smoothstep(-0.03, 0.02, g - r) * (1 - forest) * (1 - sand) * (1 - ice) * 0.75

    def c(*v):
        return np.array(v, np.float32) / 255

    pd = np.broadcast_to(c(232, 227, 215), photo.shape).copy()
    mean = np.full(bl.shape, 0.30, np.float32)
    for w, col, m in (
        (meadow, c(183, 217, 150), 0.22),
        (forest, c(154, 196, 134), 0.12),
        (sand, c(240, 222, 172), 0.50),
        (ice, c(243, 247, 251), 0.80),
    ):
        pd = mix(pd, col, w[..., None])
        mean = mix(mean, m, w)
    # The albedo's own variation (fields, valleys, river plains) as a
    # light texture, so the land does not read as flat paint.
    tex = np.clip(bl / np.maximum(mean, 0.05), 0.7, 1.3)
    pd *= mix(1.0, tex, 0.25)[..., None]
    tint, a = relief_tint(hgt)
    pd = mix(pd, tint, (a * (1 - ice))[..., None])
    rgb = np.clip(np.round(pd * 255), 0, 255)
    alpha = np.clip(np.round((1 - water) * 255), 0, 255)
    return np.concatenate([rgb, alpha[..., None]], -1).astype(np.uint8)


def main() -> None:
    def load(name: str) -> np.ndarray:
        path = os.path.join(ROOT, "assets", "earth", f"ultra_{name}.webp")
        return np.asarray(Image.open(path).convert("RGB"), np.float32) / 255

    color = load("color")  # base 8192 × 4096
    relief = load("relief")[..., 0]  # base 4096 × 2048, height code
    lights = load("lights")[..., 0]  # base 4096 × 2048, water below code 28
    for z in range(MAX_Z + 1):
        n = 2**z
        size = n * TILE
        col = mip(color, 8192, max(0, MAX_Z - z))
        rel = mip(relief, 4096, max(0, MAX_Z - 1 - z))
        lit = mip(lights, 4096, max(0, MAX_Z - 1 - z))
        x = (np.arange(size) + 0.5) / size
        lon = x * 360 - 180
        for ty in range(n):
            y = (ty * TILE + np.arange(TILE) + 0.5) / size
            lat = np.degrees(np.arctan(np.sinh(math.pi * (1 - 2 * y))))
            la, lo = np.meshgrid(lat, lon, indexing="ij")
            photo = sample(col, la, lo)
            hgt = np.maximum(sample(rel, la, lo) * 255 - 1, 0) * 30
            water = 1 - smoothstep(12, 28, sample(lit, la, lo) * 255)
            strip = ground(photo, hgt, water)
            for tx in range(n):
                tile = strip[:, tx * TILE : (tx + 1) * TILE]
                os.makedirs(f"{OUT}/{z}/{tx}", exist_ok=True)
                Image.fromarray(tile, "RGBA").save(
                    f"{OUT}/{z}/{tx}/{ty}.webp", quality=80, method=6
                )
        print("zoom", z, "done")


if __name__ == "__main__":
    main()
