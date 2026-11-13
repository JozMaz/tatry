"""Micro-specks for rock/scree at detailed zoom, as transparent raster tiles (retina, 512 px).

Billions of tiny specks can't be vector features, so they are rendered into raster tiles:
- only inside OSM rock / scree areas (cache/osm_rock.json)
- density follows the terrain: more specks on steep and shadowed rock (from the LIDAR model,
  cache/td_arrays.npz written by terrain_detail.py)
- tiles for z16 only (@2x); MapLibre over-zooms beyond, so the specks grow when zooming in.
  It is only a texture that suggests the terrain – individual specks are not stored anywhere.

Usage: .venv/bin/python -I specks.py
Output: ../ios/Tatry/Resources/specks/{z}/{x}/{y}.webp
"""
import math
import os
import shutil
import sys

import numpy as np
import rasterio.features
from PIL import Image
from rasterio.transform import Affine
from rasterio.warp import Resampling, reproject
from shapely.geometry import LineString
from shapely.geometry import box as shp_box
from shapely.ops import polygonize, unary_union

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lidar  # noqa: E402
from common import CACHE, OUT_DIR, load_json, log  # noqa: E402

OUT = os.path.join(OUT_DIR, "specks")
Z = 14          # processing chunk zoom
CH = 2048       # px per z14 chunk → z16 @2x (4×4 tiles of 512 px)
R = lidar.R


def merc(lon, lat):
    return lon * R / 180, math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R / math.pi


def polys_of(el):
    rings = []
    if el["type"] == "way" and el.get("geometry"):
        g = el["geometry"]
        if len(g) >= 4 and g[0] == g[-1]:
            rings.append([merc(p["lon"], p["lat"]) for p in g])
    for m in el.get("members", []) or []:
        if m.get("type") == "way" and m.get("geometry"):
            rings.append([merc(p["lon"], p["lat"]) for p in m["geometry"] if p])
    if not rings:
        return None
    try:
        polys = list(polygonize(unary_union([LineString(r) for r in rings if len(r) >= 2])))
        return unary_union(polys) if polys else None
    except Exception:  # noqa
        return None


def smooth(a, passes):
    return lidar.smooth(a, passes)


def main():
    osm_rock = load_json(os.path.join(CACHE, "osm_rock.json"))["elements"]
    shapes = [g for el in osm_rock if el.get("tags", {}).get("natural") in ("bare_rock", "scree", "shingle")
              for g in [polys_of(el)] if g is not None and not g.is_empty]
    union = unary_union(shapes)
    d = np.load(os.path.join(CACHE, "td_arrays.npz"))
    hs, res_m = d["hs"], float(d["res"])
    # rebuild the transform of the terrain_detail mosaic (768 px per z13 tile)
    tiles13 = lidar.tiles_for_bbox(13)
    x0 = lidar.tile_bounds_3857(13, min(x for x, _ in tiles13), min(y for _, y in tiles13))[0]
    y1 = lidar.tile_bounds_3857(13, min(x for x, _ in tiles13), min(y for _, y in tiles13))[3]
    hs_tr = Affine(res_m, 0, x0, 0, -res_m, y1)

    if os.path.exists(OUT):
        shutil.rmtree(OUT)
    rng = np.random.default_rng(11)
    n_tiles = 0
    for (x, y) in lidar.tiles_for_bbox(Z):
        b = lidar.tile_bounds_3857(Z, x, y)
        tb = shp_box(*b)
        if not union.intersects(tb):
            continue
        res = (b[2] - b[0]) / CH
        tr = Affine(res, 0, b[0], 0, -res, b[3])
        mask = rasterio.features.rasterize([(g, 1) for g in shapes if g.intersects(tb)], out_shape=(CH, CH),
                                           transform=tr, fill=0, dtype="uint8").astype(bool)
        if mask.sum() < 50:
            continue
        # terrain-driven density: shadowed / steep rock gets more specks
        hsc = np.full((CH, CH), np.nan, dtype=np.float32)
        reproject(hs.astype(np.float32), hsc, src_transform=hs_tr, src_crs="EPSG:3857", dst_transform=tr,
                  dst_crs="EPSG:3857", resampling=Resampling.bilinear)
        hsc = np.nan_to_num(hsc, nan=0.7)
        dens = 0.05 + 0.10 * np.clip((0.75 - hsc) / 0.5, 0, 1)          # 5 % … 15 % of pixels
        # irregular micro-specks: random seeds (density from the terrain) grown into 1–4 px blobs
        seeds = (rng.random((CH, CH), dtype=np.float32) < dens * 0.35).astype(np.float32)
        grown = smooth(seeds, 1)                      # each seed spreads into a small irregular blob
        grown = grown + 0.08 * rng.random((CH, CH), dtype=np.float32)
        sp = mask & (grown > 0.16)
        alpha = (np.clip((grown - 0.16) / 0.12, 0, 1) * 170 * sp).astype(np.uint8)
        rgba = np.zeros((CH, CH, 4), dtype=np.uint8)
        rgba[..., 0], rgba[..., 1], rgba[..., 2] = 70, 75, 90
        rgba[..., 3] = alpha
        img = Image.fromarray(rgba)
        for z, k in ((16, 4),):
            lvl = img
            for dx in range(k):
                for dy in range(k):
                    t = lvl.crop((dx * 512, dy * 512, (dx + 1) * 512, (dy + 1) * 512))
                    if t.getextrema()[3][1] == 0:
                        continue
                    dpath = os.path.join(OUT, str(z), str(x * k + dx))
                    os.makedirs(dpath, exist_ok=True)
                    t.save(os.path.join(dpath, "%d.webp" % (y * k + dy)), "WEBP", quality=70, alpha_quality=60, method=6)
                    n_tiles += 1
    total = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(OUT) for f in fs)
    log("speck tiles: %d, %.1f MB" % (n_tiles, total / 1e6))


if __name__ == "__main__":
    main()
