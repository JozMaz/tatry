"""Terrain emphasis rasters computed from the DEM (cache/dem):

- slope_shade.png  – warm dark tint whose opacity grows with slope (steep walls/gullies pop out);
                     part of the app's base map
- slope_classes.png – avalanche-map style slope classes (25/30/35/40/45°), optional overlay
- slope.json        – the image's corner coordinates (Web Mercator quad) for MapLibre

Usage: .venv/bin/python -I slope.py
"""
import json
import math
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, OUT_DIR, log  # noqa: E402
from fetch_dem import DEM_DIR, Z, tile_range  # noqa: E402

xs, ys = (list(r) for r in tile_range())
H, W = len(ys) * 256, len(xs) * 256
dem = np.zeros((H, W), dtype=np.float32)
for j, y in enumerate(ys):
    for i, x in enumerate(xs):
        a = np.asarray(Image.open(os.path.join(DEM_DIR, f"{Z}_{x}_{y}.png")).convert("RGB"), dtype=np.float32)
        dem[j * 256:(j + 1) * 256, i * 256:(i + 1) * 256] = a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768

# light smoothing against DEM noise
k = np.array([1, 2, 1], dtype=np.float32) / 4
dem = np.apply_along_axis(lambda r: np.convolve(r, k, mode="same"), 1, dem)
dem = np.apply_along_axis(lambda c: np.convolve(c, k, mode="same"), 0, dem)

n = 2 ** Z


def lat_of(gy):
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * gy / (256 * n)))))


def lon_of(gx):
    return gx / (256 * n) * 360 - 180


# Crop to the bbox (+ small margin) to keep the image small
S, Wd, N, E = BBOX
gx0, gy0 = xs[0] * 256, ys[0] * 256


def to_px(lat, lon):
    gx = (lon + 180) / 360 * 256 * n
    lr = math.radians(lat)
    gy = (1 - math.log(math.tan(lr) + 1 / math.cos(lr)) / math.pi) / 2 * 256 * n
    return gx - gx0, gy - gy0


c0, r0 = (int(v) for v in to_px(N + 0.01, Wd - 0.01))
c1, r1 = (int(math.ceil(v)) for v in to_px(S - 0.01, E + 0.01))
c0, r0 = max(c0, 1), max(r0, 1)
c1, r1 = min(c1, W - 1), min(r1, H - 1)

# Slope in degrees (pixel size in metres depends on latitude in Web Mercator)
lat_mid = (S + N) / 2
px_m = 2 * math.pi * 6378137 * math.cos(math.radians(lat_mid)) / (256 * n)
dzdy, dzdx = np.gradient(dem, px_m)
slope = np.degrees(np.arctan(np.hypot(dzdx, dzdy)))[r0:r1, c0:c1]
log("slope: %dx%d px, pixel %.1f m, max %.0f°, >35° %.1f%%" % (
    slope.shape[1], slope.shape[0], px_m, slope.max(), 100 * (slope > 35).mean()))

# smooth the slope field a bit so class edges aren't jagged (DEM is ~30 m underneath)
k5 = np.array([1, 4, 6, 4, 1], dtype=np.float32) / 16
slope = np.apply_along_axis(lambda r: np.convolve(r, k5, mode="same"), 1, slope)
slope = np.apply_along_axis(lambda c: np.convolve(c, k5, mode="same"), 0, slope)

# 1) Slope shade – warm brown, alpha rises from 18° to 55°
t = np.clip((slope - 18) / (55 - 18), 0, 1) ** 1.25
alpha = (t * 128).astype(np.uint8)
shade = np.zeros(slope.shape + (4,), dtype=np.uint8)
shade[..., 0], shade[..., 1], shade[..., 2] = 70, 74, 88
shade[..., 3] = alpha
Image.fromarray(shade).save(os.path.join(OUT_DIR, "slope_shade.png"), optimize=True)

# 2) Slope classes (avalanche-map style)
classes = [  # lower bound °, RGBA
    (25, (246, 232, 98, 150)),
    (30, (247, 176, 52, 170)),
    (35, (232, 76, 48, 180)),
    (40, (184, 30, 140, 185)),
    (45, (92, 40, 140, 190)),
]
cls = np.zeros(slope.shape + (4,), dtype=np.uint8)
for lo, rgba in classes:
    cls[slope >= lo] = rgba
Image.fromarray(cls).save(os.path.join(OUT_DIR, "slope_classes.png"), optimize=True)

quad = {
    "north": lat_of(gy0 + r0), "south": lat_of(gy0 + r1),
    "west": lon_of(gx0 + c0), "east": lon_of(gx0 + c1),
}
with open(os.path.join(OUT_DIR, "slope.json"), "w") as f:
    json.dump(quad, f, indent=1)
for name in ("slope_shade.png", "slope_classes.png"):
    log("%s %.2f MB" % (name, os.path.getsize(os.path.join(OUT_DIR, name)) / 1e6))
log("quad", quad)
