"""Generate contour lines from the cached Terrarium DEM tiles (cache/dem) for the app's own base map.

Usage: .venv/bin/python -I contours.py [interval_m]
Output: ../ios/Tatry/Resources/contours.geojson
  properties: e = elevation, k = 2 (index line, every 100 m), 1 (every 50 m), 0 (intermediate)
"""
import math
import os
import sys

import contourpy
import numpy as np
from PIL import Image
from shapely.geometry import LineString, box

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, OUT_DIR, log, save_json, to_lonlat, to_xy  # noqa: E402
from fetch_dem import DEM_DIR, Z, tile_range  # noqa: E402

INTERVAL = int(sys.argv[1]) if len(sys.argv) > 1 else 25

xs, ys = tile_range()
xs, ys = list(xs), list(ys)
H, W = len(ys) * 256, len(xs) * 256
dem = np.zeros((H, W), dtype=np.float32)
for j, y in enumerate(ys):
    for i, x in enumerate(xs):
        a = np.asarray(Image.open(os.path.join(DEM_DIR, f"{Z}_{x}_{y}.png")).convert("RGB"), dtype=np.float32)
        dem[j * 256:(j + 1) * 256, i * 256:(i + 1) * 256] = a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768

# Gentle smoothing (separable binomial kernel, one pass) – removes DEM stair-stepping
k = np.array([1, 4, 6, 4, 1], dtype=np.float32) / 16
for _ in range(1):
    dem = np.apply_along_axis(lambda r: np.convolve(r, k, mode="same"), 1, dem)
    dem = np.apply_along_axis(lambda c: np.convolve(c, k, mode="same"), 0, dem)
dem = dem[3:-3, 3:-3]  # drop convolution edge artefacts
OFF = 3

n = 256 * 2 ** Z


def px_to_lonlat(col, row):
    gx = xs[0] * 256 + col + OFF + 0.5
    gy = ys[0] * 256 + row + OFF + 0.5
    lon = gx / n * 360 - 180
    lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * gy / n))))
    return lon, lat


S, Wd, N, E = BBOX
clip = box(*to_xy(Wd - 0.01, S - 0.01), *to_xy(E + 0.01, N + 0.01))
gen = contourpy.contour_generator(z=dem, line_type=contourpy.LineType.Separate)
lo = int(math.ceil(float(dem.min()) / INTERVAL) * INTERVAL)
hi = int(float(dem.max()))
features = []
vertices = 0
for level in range(lo, hi + 1, INTERVAL):
    kind = 2 if level % 100 == 0 else (1 if level % 50 == 0 else 0)
    for arr in gen.lines(level):
        if len(arr) < 4:
            continue
        pts = [to_xy(*px_to_lonlat(c, r)) for c, r in arr]
        ls = LineString(pts)
        if ls.length < 120:
            continue
        g = ls.intersection(clip)
        if g.is_empty:
            continue
        parts = [g] if g.geom_type == "LineString" else [p for p in getattr(g, "geoms", []) if p.geom_type == "LineString"]
        for p in parts:
            p = p.simplify(4.0, preserve_topology=False)
            if p.length < 120 or len(p.coords) < 2:
                continue
            coords = [[round(lon, 5), round(lat, 5)] for lon, lat in (to_lonlat(x, y) for x, y in p.coords)]
            vertices += len(coords)
            features.append({"type": "Feature", "geometry": {"type": "LineString", "coordinates": coords},
                             "properties": {"e": level, "k": kind}})

out = os.path.join(OUT_DIR, "contours.geojson")
save_json(out, {"type": "FeatureCollection", "features": features})
log("contours: %d lines, %d vertices, %.1f MB (interval %d m, %d–%d m)" % (
    len(features), vertices, os.path.getsize(out) / 1e6, INTERVAL, lo, hi))
