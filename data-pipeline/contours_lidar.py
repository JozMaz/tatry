"""Contours from the national LIDAR terrain models (cached by lidar.py), ~9.5 m grid.

Usage: .venv/bin/python -I contours_lidar.py [interval_m]
Output: ../ios/Tatry/Resources/contours.geojson  (same schema as contours.py: e, k)
"""
import math
import os
import sys

import contourpy
import numpy as np
from shapely.geometry import LineString, box

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lidar  # noqa: E402
from common import BBOX, OUT_DIR, log, save_json, to_lonlat, to_xy  # noqa: E402

INTERVAL = int(sys.argv[1]) if len(sys.argv) > 1 else 25
lidar.PX, lidar.PAD = 512, 8          # ≈ 9.5 m mercator / 6 m ground per pixel

tiles = lidar.tiles_for_bbox(lidar.ZB)
xs = sorted({x for x, _ in tiles})
ys = sorted({y for _, y in tiles})
P = lidar.PX
mosaic = np.zeros((len(ys) * P, len(xs) * P), dtype=np.float32)
fallback = lidar.terrarium_mosaic()
for i, (x, y) in enumerate(tiles):
    dem, _, _ = lidar.dem_for_tile(x, y, fallback)
    dem = lidar.smooth(dem, 3)[lidar.PAD:-lidar.PAD, lidar.PAD:-lidar.PAD]
    mosaic[ys.index(y) * P:(ys.index(y) + 1) * P, xs.index(x) * P:(xs.index(x) + 1) * P] = dem
log("mosaic", mosaic.shape, "ele %.0f–%.0f" % (mosaic.min(), mosaic.max()))

x0m, y0m = lidar.tile_bounds_3857(lidar.ZB, xs[0], ys[0])[0], lidar.tile_bounds_3857(lidar.ZB, xs[0], ys[0])[3]
res = (2 * lidar.R / 2 ** lidar.ZB) / P


def px_to_lonlat(col, row):
    mx = x0m + (col + 0.5) * res
    my = y0m - (row + 0.5) * res
    lon = mx / lidar.R * 180
    lat = math.degrees(math.atan(math.sinh(my / lidar.R * math.pi)))
    return lon, lat


S, W, N, E = BBOX
clip = box(*to_xy(W - 0.01, S - 0.01), *to_xy(E + 0.01, N + 0.01))
gen = contourpy.contour_generator(z=mosaic, line_type=contourpy.LineType.Separate)
features, vertices = [], 0
for level in range(int(math.ceil(mosaic.min() / INTERVAL) * INTERVAL), int(mosaic.max()) + 1, INTERVAL):
    kind = 2 if level % 100 == 0 else (1 if level % 50 == 0 else 0)
    for arr in gen.lines(level):
        if len(arr) < 6:
            continue
        ls = LineString([to_xy(*px_to_lonlat(c, r)) for c, r in arr])
        if ls.length < 150:
            continue
        g = ls.intersection(clip)
        parts = [g] if g.geom_type == "LineString" else [p for p in getattr(g, "geoms", []) if p.geom_type == "LineString"]
        for p in parts:
            p = p.simplify(3.0, preserve_topology=False)
            if p.length < 150 or len(p.coords) < 2:
                continue
            coords = [[round(lon, 5), round(lat, 5)] for lon, lat in (to_lonlat(x, y) for x, y in p.coords)]
            vertices += len(coords)
            features.append({"type": "Feature", "geometry": {"type": "LineString", "coordinates": coords},
                             "properties": {"e": level, "k": kind}})

out = os.path.join(OUT_DIR, "contours.geojson")
save_json(out, {"type": "FeatureCollection", "features": features})
log("contours (LIDAR): %d lines, %d vertices, %.1f MB" % (len(features), vertices, os.path.getsize(out) / 1e6))
