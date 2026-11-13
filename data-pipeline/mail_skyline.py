"""Skyline of the High Tatras seen from the south (max LIDAR elevation per column) for the e-mail header.

Usage: .venv/bin/python -I mail_skyline.py   →  ../backend/public/mail/skyline.png (1040 × 112 px, transparent)
"""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import CACHE  # noqa: E402

R = 6378137.0
W, H = 1040, 112
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "backend", "public", "mail", "skyline.png")


def mx(lon):
    return math.radians(lon) * R


def my(lat):
    return math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R


def profile(d, west, east, south, north):
    elev, x0, y1, res = d["elev"], float(d["x0"]), float(d["y1"]), float(d["res"])
    c0, c1 = int((mx(west) - x0) / res), int((mx(east) - x0) / res)
    r0, r1 = int((y1 - my(north)) / res), int((y1 - my(south)) / res)
    block = np.nan_to_num(elev[r0:r1, c0:c1], nan=0.0)
    cols = block.max(axis=0)
    # resample to the image width
    xs = np.linspace(0, len(cols) - 1, W)
    return np.interp(xs, np.arange(len(cols)), cols)


def main():
    d = np.load(os.path.join(CACHE, "dem_grid.npz"))
    # Kriváň … Kežmarský štít, everything between the foothills and the main ridge
    # main ridge behind, the southern spurs (Slavkovský, Gerlach massif …) in front; heights ×2 like a photo
    back = profile(d, 19.93, 20.27, 49.13, 49.27)
    front = profile(d, 19.93, 20.27, 49.10, 49.175)
    lo, hi = 1350.0, 2700.0

    def pts(p, lift=0.0):
        ys = H - (np.clip(p, lo, hi) - lo) / (hi - lo) * (H - 4) + lift
        return [(0, H)] + [(i, float(y)) for i, y in enumerate(ys)] + [(W - 1, H)]

    s = 2  # supersample for smooth edges
    img = Image.new("RGBA", (W * s, H * s), (0, 0, 0, 0))
    g = ImageDraw.Draw(img)
    g.polygon([(x * s, y * s) for x, y in pts(back)], fill=(255, 255, 255, 40))
    g.polygon([(x * s, y * s) for x, y in pts(front, 14)], fill=(255, 255, 255, 34))
    img = img.resize((W, H), Image.LANCZOS)
    img.save(OUT, optimize=True)
    print(OUT, os.path.getsize(OUT), "bytes; peak", int(back.max()), "m")


if __name__ == "__main__":
    main()
