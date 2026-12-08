"""Cloud cover as Web Mercator raster tiles for the close-up map.

The close-up (MapLibre) shows the same clouds as the space view while the
camera is still high, then fades them out on the way down, so the handover
between the two renderers never makes clouds pop in or out.

Reads the Solar System Scope 8K cloud map (CC BY 4.0, equirectangular) and
writes web/tiles/clouds/{z}/{x}/{y}.webp, 512 px, zoom 0–3: white with the
cloud cover in alpha, the same black point and contrast curve as
shaders/earth.frag.

Usage (needs numpy, pillow):
  python tool/cloud_tiles.py <ssc_clouds.jpg>
"""

from __future__ import annotations

import math
import os
import sys

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
OUT = os.path.join(os.path.dirname(__file__), "..", "web", "tiles", "clouds")
TILE = 512
MAX_Z = 3


def smoothstep(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def main(clouds_path: str) -> None:
    src = np.asarray(Image.open(clouds_path).convert("L"), np.float32) / 255
    src = np.clip((src - 0.03) / 0.97, 0, 1)
    src = smoothstep(0.06, 0.95, src)
    h, w = src.shape
    for z in range(MAX_Z + 1):
        n = 2 ** z
        size = n * TILE
        # Latitude of every pixel row of the whole mercator world at this zoom.
        y = (np.arange(size) + 0.5) / size
        lat = np.degrees(np.arctan(np.sinh(math.pi * (1 - 2 * y))))
        rows = np.clip((90 - lat) / 180 * h - 0.5, 0, h - 1)
        x = (np.arange(size) + 0.5) / size
        cols = x * w - 0.5
        r0 = np.floor(rows).astype(int)
        r1 = np.minimum(r0 + 1, h - 1)
        fr = (rows - r0)[:, None]
        c0 = np.floor(cols).astype(int) % w
        c1 = (c0 + 1) % w
        fc = (cols - np.floor(cols))[None, :]
        world = ((src[r0][:, c0] * (1 - fc) + src[r0][:, c1] * fc) * (1 - fr)
                 + (src[r1][:, c0] * (1 - fc) + src[r1][:, c1] * fc) * fr)
        alpha = np.clip(np.round(world * 255), 0, 255).astype(np.uint8)
        for tx in range(n):
            os.makedirs(f"{OUT}/{z}/{tx}", exist_ok=True)
            for ty in range(n):
                a = alpha[ty * TILE:(ty + 1) * TILE, tx * TILE:(tx + 1) * TILE]
                rgba = np.dstack([np.full_like(a, 255)] * 3 + [a])
                Image.fromarray(rgba, "RGBA").save(
                    f"{OUT}/{z}/{tx}/{ty}.webp", "WEBP", quality=80, alpha_quality=70, method=6)
        print("zoom", z, "done")
    total = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(OUT) for f in fs)
    print("total", total // 1024, "KiB")


if __name__ == "__main__":
    main(sys.argv[1])
