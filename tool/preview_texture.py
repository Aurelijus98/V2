"""Builds assets/preview/earth_mask.png for the web preview globe.

Equirectangular mask (lon -180..180 → x, lat 90..-90 → y):
  R = land coverage, G = country borders, B = 0.
Source: Natural Earth 1:50m via the `world-atlas` npm package (ISC / public
domain). Usage:
  python tool/preview_texture.py <world-atlas dir> assets/preview/earth_mask.png
Requires Pillow.
"""

import json
import sys
from collections import defaultdict

from PIL import Image, ImageDraw

WIDTH, HEIGHT = 4096, 2048
SUPERSAMPLE = 2


def decode_arcs(topo):
    sx, sy = topo["transform"]["scale"]
    tx, ty = topo["transform"]["translate"]
    arcs = []
    for arc in topo["arcs"]:
        x = y = 0
        points = []
        for dx, dy in arc:
            x += dx
            y += dy
            points.append((x * sx + tx, y * sy + ty))
        arcs.append(points)
    return arcs


def ring_points(ring, arcs):
    points = []
    for index in ring:
        arc = arcs[index] if index >= 0 else list(reversed(arcs[~index]))
        points.extend(arc if not points else arc[1:])
    return points


def polygons(geometry):
    if geometry["type"] == "Polygon":
        yield geometry["arcs"]
    elif geometry["type"] == "MultiPolygon":
        yield from geometry["arcs"]


def project(points, w, h):
    return [((lon + 180) / 360 * w, (90 - lat) / 180 * h) for lon, lat in points]


def unwrap(points):
    """Continuous longitudes; rings around a pole are closed through it."""
    out = [points[0]]
    for lon, lat in points[1:]:
        prev = out[-1][0]
        while lon - prev > 180:
            lon -= 360
        while lon - prev < -180:
            lon += 360
        out.append((lon, lat))
    if abs(out[-1][0] - out[0][0]) > 180:
        pole = -90 if sum(lat for _, lat in out) < 0 else 90
        out += [(out[-1][0], pole), (out[0][0], pole)]
    return out


def fill_ring(draw, points, w, h, fill):
    ring = unwrap(points)
    for shift in (-360, 0, 360):
        pts = project([(lon + shift, lat) for lon, lat in ring], w, h)
        draw.polygon(pts, fill=fill)


def main(atlas_dir, out_path):
    w, h = WIDTH * SUPERSAMPLE, HEIGHT * SUPERSAMPLE

    land_topo = json.load(open(f"{atlas_dir}/land-50m.json"))
    land_arcs = decode_arcs(land_topo)
    land = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(land)
    for geometry in land_topo["objects"]["land"]["geometries"]:
        for polygon in polygons(geometry):
            for i, ring in enumerate(polygon):
                pts = ring_points(ring, land_arcs)
                if len(pts) > 2:
                    fill_ring(draw, pts, w, h, 0 if i else 255)

    countries = json.load(open(f"{atlas_dir}/countries-50m.json"))
    arcs = decode_arcs(countries)
    owners = defaultdict(set)
    for n, geometry in enumerate(countries["objects"]["countries"]["geometries"]):
        for polygon in polygons(geometry):
            for ring in polygon:
                for index in ring:
                    owners[index if index >= 0 else ~index].add(n)
    borders = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(borders)
    for index, who in owners.items():
        if len(who) < 2:
            continue  # coastline, not a border
        pts = project(arcs[index], w, h)
        # Skip segments that jump across the antimeridian.
        run = [pts[0]]
        for a, b in zip(pts, pts[1:]):
            if abs(a[0] - b[0]) > w / 2:
                if len(run) > 1:
                    draw.line(run, fill=255, width=2 * SUPERSAMPLE)
                run = []
            run.append(b)
        if len(run) > 1:
            draw.line(run, fill=255, width=2 * SUPERSAMPLE)

    size = (WIDTH, HEIGHT)
    r = land.resize(size, Image.Resampling.BOX)
    g = borders.resize(size, Image.Resampling.BOX)
    b = Image.new("L", size, 0)
    Image.merge("RGB", (r, g, b)).save(out_path, optimize=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
