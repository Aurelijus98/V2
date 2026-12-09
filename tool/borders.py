"""Builds the country borders and labels of the space view.

Sources (all free):
  * Natural Earth 1:50m admin-0 land boundary lines and countries (public
    domain) — border geometry, label points, label rank and zoom.
  * Unicode CLDR territory names in English (Unicode License).

Outputs:
  assets/earth/borders.webp   4096×2048 equirectangular distance field,
                              lossless greyscale: value = 32 · distance to
                              the nearest land border in texels (one texel
                              = 180°/2048 of arc, east-west distances scaled
                              by cos latitude), 255 = 8 texels or farther.
                              The shader draws soft lines of a constant
                              on-screen width from it at any zoom.
  assets/earth/countries.json [{n, lat, lng, r, z}]: English name, label
                              point, Natural Earth label rank and minimum
                              label zoom.

Usage (needs numpy, pillow):
  python tool/borders.py <cache_dir>
"""

from __future__ import annotations

import json
import math
import os
import sys
import urllib.request

import numpy as np
from PIL import Image

UA = {"User-Agent": "globe-border-builder/1.0"}
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "earth")
NE = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/"
CLDR = (
    "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/"
    "cldr-localenames-full/main/en/territories.json"
)

W, H = 4096, 2048
RANGE = 8.0  # texels encoded
SCALE = 255.0 / RANGE

# Shorter forms that read better on a globe.
OVERRIDES = {"US": "USA"}


def fetch(url: str, path: str) -> str:
    if not os.path.exists(path):
        data = urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60).read()
        with open(path, "wb") as f:
            f.write(data)
    return path


def lines(geojson: dict) -> list[np.ndarray]:
    out = []
    for feature in geojson["features"]:
        g = feature["geometry"]
        parts = [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
        for part in parts:
            a = np.asarray(part, dtype=np.float64)
            # Texel coordinates: x east from −180°, y south from +90°.
            out.append(np.stack([(a[:, 0] + 180.0) / 360.0 * W, (90.0 - a[:, 1]) / 180.0 * H], axis=1))
    return out


def distance_field(polylines: list[np.ndarray]) -> np.ndarray:
    d = np.full((H, W), RANGE, dtype=np.float32)
    rows_lat = np.radians(90.0 - (np.arange(H) + 0.5) / H * 180.0)
    rows_cos = np.maximum(np.cos(rows_lat), 0.05)
    for pl in polylines:
        for (ax, ay), (bx, by) in zip(pl[:-1], pl[1:]):
            j0 = max(0, int(math.floor(min(ay, by) - RANGE)))
            j1 = min(H - 1, int(math.ceil(max(ay, by) + RANGE)))
            c = rows_cos[j0 : j1 + 1][:, None]
            reach = RANGE / float(c.min())
            i0 = int(math.floor(min(ax, bx) - reach))
            i1 = int(math.ceil(max(ax, bx) + reach))
            cols = np.arange(i0, i1 + 1)
            px = (cols[None, :] + 0.5 - ax) * c
            py = (np.arange(j0, j1 + 1)[:, None] + 0.5 - ay) * np.ones_like(px)
            sx = (bx - ax) * c
            sy = (by - ay) * np.ones_like(c)
            ll = sx * sx + sy * sy
            t = np.clip((px * sx + py * sy) / np.maximum(ll, 1e-12), 0.0, 1.0)
            dist = np.hypot(px - t * sx, py - t * sy).astype(np.float32)
            idx = np.ix_(np.arange(j0, j1 + 1), cols % W)
            d[idx] = np.minimum(d[idx], dist)
    return d


def labels(countries: dict, names: dict) -> list[dict]:
    out = []
    for feature in countries["features"]:
        p = feature["properties"]
        code = p.get("ISO_A2_EH") or p.get("ISO_A2")
        name = OVERRIDES.get(code) or names.get(code) or p.get("NAME")
        if not name or p.get("MIN_LABEL") is None or p["MIN_LABEL"] > 6:
            continue
        out.append(
            {
                "n": name,
                "lat": round(p["LABEL_Y"], 3),
                "lng": round(p["LABEL_X"], 3),
                "r": int(p["LABELRANK"]),
                "z": float(p["MIN_LABEL"]),
            }
        )
    out.sort(key=lambda e: (e["r"], e["z"]))
    return out


def main() -> None:
    cache = sys.argv[1]
    os.makedirs(cache, exist_ok=True)
    border_path = fetch(NE + "ne_50m_admin_0_boundary_lines_land.geojson", os.path.join(cache, "ne_borders.geojson"))
    country_path = fetch(NE + "ne_50m_admin_0_countries.geojson", os.path.join(cache, "ne_countries.geojson"))
    cldr_path = fetch(CLDR, os.path.join(cache, "cldr_en_territories.json"))

    with open(border_path, encoding="utf-8") as f:
        d = distance_field(lines(json.load(f)))
    img = np.clip(np.round(d * SCALE), 0, 255).astype(np.uint8)
    Image.fromarray(img, "L").save(os.path.join(OUT, "borders.webp"), lossless=True, quality=100, method=6)

    with open(cldr_path, encoding="utf-8") as f:
        names = json.load(f)["main"]["en"]["localeDisplayNames"]["territories"]
    with open(country_path, encoding="utf-8") as f:
        out = labels(json.load(f), names)
    with open(os.path.join(OUT, "countries.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    print("borders.webp", os.path.getsize(os.path.join(OUT, "borders.webp")), "bytes;", len(out), "labels")


if __name__ == "__main__":
    main()
