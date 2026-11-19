"""Avalanche terrain grid for the app's avalanche layer (aval_terrain.bin).

Per cell (~38 m, Web Mercator, from the LIDAR elevation grid cache/dem_grid.npz):
  - slope class: 0 below 30°, 1 30–35°, 2 35–40°, 3 40° and steeper (the steepest of the 2×2 source cells)
  - aspect: 8 sectors N NE E SE S SW W NW (the direction the slope faces, of that steepest cell)
  - avalanche warning region: 1 SK-01, 2 SK-02, 3 SK-03 (HZS), 4 PL-12 (TOPR) – EAWS regions, CC0
  - elevation in 10 m steps
Only cells inside the Tatras outline. The app colours the cells whose elevation and aspect match an
avalanche problem of today's bulletin for their region.

File: "TAVT", u32 width, u32 height, f64 x0 (west edge), f64 y1 (north edge), f64 res (metres, EPSG:3857),
then raw deflate (as dem.bin – what Apple's .zlib decompression reads) of class bytes [w*h] + elevation bytes [w*h]. class byte = slope | aspect << 2 | region << 5;
elevation byte = (metres - 500) / 10 (0 where the slope is below 30°).
Usage: .venv/bin/python -I avalanche_terrain.py   (needs dem_grid.py and fetch_eaws_regions.py first)
"""
import json
import math
import os
import struct
import sys
import zlib

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import CACHE, OUT_DIR, log  # noqa: E402

R = 6378137.0
REGIONS = {"SK-01": 1, "SK-02": 2, "SK-03": 3, "PL-12": 4}
FACTOR = 2


def merc(lon, lat):
    return math.radians(lon) * R, math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R


def lat_of(y):
    return math.degrees(2 * math.atan(math.exp(y / R)) - math.pi / 2)


def rings(geom):
    """outer rings of a (Multi)Polygon as lists of (lon, lat)"""
    if geom["type"] == "Polygon":
        return [geom["coordinates"][0]]
    if geom["type"] == "MultiPolygon":
        return [p[0] for p in geom["coordinates"]]
    return []


def main():
    d = np.load(os.path.join(CACHE, "dem_grid.npz"))
    z = d["elev"].astype(np.float64)
    x0, y1, res = float(d["x0"]), float(d["y1"]), float(d["res"])
    rows, cols = z.shape
    z[z <= 0] = np.nan

    # ground distance of a cell: Mercator metres × cos(latitude) of the row
    lat = np.array([lat_of(y1 - (j + 0.5) * res) for j in range(rows)])
    g = res * np.cos(np.radians(lat))[:, None]
    dzdx = np.full_like(z, np.nan)
    dzdy = np.full_like(z, np.nan)
    dzdx[:, 1:-1] = (z[:, 2:] - z[:, :-2]) / (2 * g)
    dzdy[1:-1, :] = (z[:-2, :] - z[2:, :]) / (2 * g[1:-1])   # northward
    slope = np.degrees(np.arctan(np.hypot(dzdx, dzdy)))
    aspect = (np.degrees(np.arctan2(-dzdx, -dzdy)) + 360) % 360   # azimuth of the downhill direction
    sector = (np.round(aspect / 45).astype(np.int64) % 8)

    # 2×2 blocks: the steepest cell decides slope and aspect, elevation is the block's mean
    H, W = rows // FACTOR, cols // FACTOR
    s = np.nan_to_num(slope[:H * FACTOR, :W * FACTOR], nan=-1).reshape(H, FACTOR, W, FACTOR).transpose(0, 2, 1, 3).reshape(H, W, -1)
    pick = s.argmax(axis=2)
    bs = np.take_along_axis(s, pick[..., None], axis=2)[..., 0]
    sec = sector[:H * FACTOR, :W * FACTOR].reshape(H, FACTOR, W, FACTOR).transpose(0, 2, 1, 3).reshape(H, W, -1)
    bsec = np.take_along_axis(sec, pick[..., None], axis=2)[..., 0]
    belev = np.nanmean(z[:H * FACTOR, :W * FACTOR].reshape(H, FACTOR, W, FACTOR), axis=(1, 3))
    rs = res * FACTOR

    cls = np.zeros((H, W), dtype=np.uint8)
    cls[bs >= 30] = 1
    cls[bs >= 35] = 2
    cls[bs >= 40] = 3

    # regions (EAWS) and the Tatras outline, rasterised onto the grid
    def px(lon, la):
        mx, my = merc(lon, la)
        return (mx - x0) / rs, (y1 - my) / rs

    region = Image.new("L", (W, H), 0)
    draw = ImageDraw.Draw(region)
    for f in ("SK_micro-regions.geojson.json", "PL-12_micro-regions.geojson.json"):
        for feat in json.load(open(os.path.join(CACHE, "eaws", f)))["features"]:
            code = REGIONS.get(feat["properties"]["id"])
            if code:
                for ring in rings(feat["geometry"]):
                    draw.polygon([px(*c[:2]) for c in ring], fill=code)
    inside = Image.new("L", (W, H), 0)
    di = ImageDraw.Draw(inside)
    feats = json.load(open(os.path.join(OUT_DIR, "outline.geojson")))["features"]
    edge = next(f for f in feats if f["properties"]["role"] == "edge")
    for ring in edge["geometry"]["coordinates"]:   # MultiLineString: closed lines around the parks
        di.polygon([px(*c[:2]) for c in ring], fill=1)
    reg = np.asarray(region, dtype=np.uint8) * np.asarray(inside, dtype=np.uint8)

    steep = (cls > 0) & (reg > 0) & np.isfinite(belev)
    cls[~steep] = 0
    byte = np.where(steep, cls | (bsec.astype(np.uint8) << 2) | (reg << 5), 0).astype(np.uint8)
    elev = np.where(steep, np.clip(np.round((np.nan_to_num(belev) - 500) / 10), 1, 255), 0).astype(np.uint8)

    # crop to the cells that matter
    ys, xs = np.nonzero(byte)
    r0, r1, c0, c1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    byte, elev = byte[r0:r1, c0:c1], elev[r0:r1, c0:c1]
    h, w = byte.shape
    gx0, gy1 = x0 + c0 * rs, y1 - r0 * rs
    comp = zlib.compressobj(9, zlib.DEFLATED, -15)   # raw deflate, no zlib header
    payload = comp.compress(byte.tobytes() + elev.tobytes()) + comp.flush()
    out = os.path.join(OUT_DIR, "aval_terrain.bin")
    with open(out, "wb") as fh:
        fh.write(b"TAVT" + struct.pack("<IIddd", w, h, gx0, gy1, rs) + payload)

    counts = {name: int(((byte >> 5) == code).sum()) for name, code in REGIONS.items()}
    log(f"{out}: {w}×{h} cells of {rs:.1f} m, {len(payload) / 1e6:.2f} MB; steep cells per region {counts}; "
        f"30–35° {int((byte & 3 == 1).sum())}, 35–40° {int((byte & 3 == 2).sum())}, ≥40° {int((byte & 3 == 3).sum())}")

    # preview for checking: regions in colour, steepness as brightness
    pal = {1: (230, 120, 40), 2: (220, 60, 60), 3: (60, 120, 220), 4: (60, 170, 90)}
    img = np.full((h, w, 3), 245, dtype=np.uint8)
    for code, col in pal.items():
        m = (byte >> 5) == code
        for k in range(3):
            img[..., k][m] = (np.array(col[k]) * (0.45 + 0.18 * (byte[m] & 3))).clip(0, 255).astype(np.uint8)
    Image.fromarray(img).save(os.path.join(CACHE, "aval_terrain_preview.png"))


if __name__ == "__main__":
    main()
