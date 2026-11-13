"""Download Terrarium elevation tiles (AWS Open Data terrain tiles) covering the bbox.

Usage: .venv/bin/python -I fetch_dem.py
Writes cache/dem/{z}_{x}_{y}.png
"""
import math
import os
import sys

import requests

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, CACHE, USER_AGENT, log  # noqa: E402

Z = 13
URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
DEM_DIR = os.path.join(CACHE, "dem")


def tile_xy(lat, lon, z):
    n = 2 ** z
    x = (lon + 180.0) / 360.0 * n
    lat_r = math.radians(lat)
    y = (1.0 - math.log(math.tan(lat_r) + 1 / math.cos(lat_r)) / math.pi) / 2.0 * n
    return x, y


def tile_range():
    s, w, n, e = BBOX
    x0, y0 = tile_xy(n + 0.02, w - 0.02, Z)
    x1, y1 = tile_xy(s - 0.02, e + 0.02, Z)
    return range(int(x0), int(x1) + 1), range(int(y0), int(y1) + 1)


if __name__ == "__main__":
    os.makedirs(DEM_DIR, exist_ok=True)
    xs, ys = tile_range()
    sess = requests.Session()
    sess.headers["User-Agent"] = USER_AGENT
    n = 0
    for x in xs:
        for y in ys:
            p = os.path.join(DEM_DIR, f"{Z}_{x}_{y}.png")
            if os.path.exists(p):
                continue
            r = sess.get(URL.format(z=Z, x=x, y=y), timeout=60)
            r.raise_for_status()
            with open(p, "wb") as f:
                f.write(r.content)
            n += 1
    log("dem tiles downloaded:", n, "total:", len(xs) * len(ys))
