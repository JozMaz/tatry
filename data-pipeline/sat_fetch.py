"""Download the satellite imagery of the Tatras (z14) used by the app, for colour balancing.

PL: GUGiK ORTO WMS (StandardResolution) rendered per Web-Mercator tile, exactly like the app asks.
SK: ZBGIS Ortofoto tile cache (transparent outside Slovakia).
Writes cache/sat/z{z}/{pl,sk}_{x}_{y}.{jpg,png} and a stitched mosaic cache/sat/mosaic_z{z}.npz
(rgb arrays + validity masks + the tile range).

Usage: .venv/bin/python -I sat_fetch.py [zoom] [--refresh]   (--refresh downloads again, otherwise cached tiles are kept)
"""
import io
import math
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np
import requests
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
UA = {"User-Agent": "tatry-trail-prototype/0.1 (personal research)"}
R = 20037508.342789244
# the Polish part of the Tatras + the Slovak strip along the border (for anchoring)
BBOX = (49.15, 19.68, 49.345, 20.24)  # south, west, north, east

PL_WMS = ("https://mapy.geoportal.gov.pl/wss/service/PZGIK/ORTO/WMS/StandardResolution?SERVICE=WMS&REQUEST=GetMap"
          "&VERSION=1.3.0&LAYERS=Raster&STYLES=&CRS=EPSG:3857&BBOX={bbox}&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg")
SK_TILE = "https://zbgis.skgeodesy.sk/zbgis/rest/services/Ortofoto/MapServer/tile/{z}/{y}/{x}"


def tile_xy(lat, lon, z):
    n = 2 ** z
    return int((lon + 180) / 360 * n), int((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n)


def tile_bbox(z, x, y):
    s = 2 * R / 2 ** z
    return (-R + x * s, R - (y + 1) * s, -R + (x + 1) * s, R - y * s)


def url(kind, z, x, y):
    if kind == "pl":
        return PL_WMS.format(bbox="%f,%f,%f,%f" % tile_bbox(z, x, y))
    return SK_TILE.format(z=z, x=x, y=y)


def fetch(job):
    kind, z, x, y, path = job
    if "--refresh" not in sys.argv and os.path.exists(path) and os.path.getsize(path) > 0:
        return
    for attempt in range(5):
        try:
            r = requests.get(url(kind, z, x, y), headers=UA, timeout=60)
            if r.status_code == 200 and r.headers.get("content-type", "").startswith("image/"):
                with open(path, "wb") as f:
                    f.write(r.content)
                return
            if r.status_code == 404:
                open(path, "wb").close()
                return
        except requests.RequestException:
            pass
        time.sleep(2 + 3 * attempt)
    print("  failed", kind, z, x, y)


def load(path):
    if not os.path.exists(path) or os.path.getsize(path) == 0:
        return None
    return Image.open(path).convert("RGBA")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    z = int(args[0]) if args else 14
    d = os.path.join(HERE, "cache", "sat", "z%d" % z)
    os.makedirs(d, exist_ok=True)
    x0, y0 = tile_xy(BBOX[2], BBOX[1], z)
    x1, y1 = tile_xy(BBOX[0], BBOX[3], z)
    jobs = [(k, z, x, y, os.path.join(d, "%s_%d_%d" % (k, x, y)))
            for k in ("pl", "sk") for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]
    print("z%d: %d x %d tiles per source" % (z, x1 - x0 + 1, y1 - y0 + 1))
    with ThreadPoolExecutor(4) as ex:
        list(ex.map(fetch, jobs))

    W, H = (x1 - x0 + 1) * 256, (y1 - y0 + 1) * 256
    pl = np.zeros((H, W, 3), np.uint8)
    sk = np.zeros((H, W, 3), np.uint8)
    pl_ok = np.zeros((H, W), bool)
    sk_ok = np.zeros((H, W), bool)
    for x in range(x0, x1 + 1):
        for y in range(y0, y1 + 1):
            oy, ox = (y - y0) * 256, (x - x0) * 256
            p = load(os.path.join(d, "pl_%d_%d" % (x, y)))
            if p is not None:
                a = np.asarray(p)[:, :, :3]
                pl[oy:oy + 256, ox:ox + 256] = a
                # no-data of the WMS is pure black or pure white
                bad = (a.max(axis=2) <= 6) | (a.min(axis=2) >= 250)
                pl_ok[oy:oy + 256, ox:ox + 256] = ~bad
            s = load(os.path.join(d, "sk_%d_%d" % (x, y)))
            if s is not None:
                a = np.asarray(s)
                sk[oy:oy + 256, ox:ox + 256] = a[:, :, :3]
                sk_ok[oy:oy + 256, ox:ox + 256] = a[:, :, 3] == 255
    out = os.path.join(HERE, "cache", "sat", "mosaic_z%d.npz" % z)
    np.savez_compressed(out, pl=pl, sk=sk, pl_ok=pl_ok, sk_ok=sk_ok, z=z, x0=x0, y0=y0)
    print("mosaic", W, H, "PL valid %.0f %%, SK valid %.0f %%" % (100 * pl_ok.mean(), 100 * sk_ok.mean()))


if __name__ == "__main__":
    main()
