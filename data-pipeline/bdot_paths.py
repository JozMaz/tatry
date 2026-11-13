"""Convert BDOT10k footpaths (GUGiK, powiat tatrzański, EPSG:2180) to GeoJSON (EPSG:4326).

Usage: .venv/bin/python -I bdot_paths.py   (expects cache/bdot/x/*OT_SKRP_L.shp from 1217_SHP.zip)
Output: cache/bdot/paths.geojson
"""
import glob
import json
import os
import sys

import shapefile
from rasterio.warp import transform

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, CACHE, log  # noqa: E402

shp = glob.glob(os.path.join(CACHE, "bdot", "x", "*OT_SKRP_L.shp"))[0]
r = shapefile.Reader(shp, encoding="utf-8")
S, W, N, E = BBOX
feats = []
for sr in r.iterShapeRecords():
    rec = sr.record.as_dict()
    if rec.get("RODZAJ") != "ścieżka" or (rec.get("KAT_ISTNIE") or "").startswith("w budowie"):
        continue
    pts = sr.shape.points
    parts = list(sr.shape.parts) + [len(pts)]
    for a, b in zip(parts, parts[1:]):
        seg = pts[a:b]
        if len(seg) < 2:
            continue
        xs, ys = zip(*seg)
        lon, lat = transform("EPSG:2180", "EPSG:4326", list(xs), list(ys))
        if not any(S <= la <= N and W <= lo <= E for lo, la in zip(lon, lat)):
            continue
        feats.append({"type": "Feature", "properties": {"id": rec.get("LOKALNYID"), "src": "bdot", "kat": rec.get("KAT_ISTNIE")},
                      "geometry": {"type": "LineString", "coordinates": [[round(x, 7), round(y, 7)] for x, y in zip(lon, lat)]}})
out = os.path.join(CACHE, "bdot", "paths.geojson")
json.dump({"type": "FeatureCollection", "features": feats}, open(out, "w"))
log("bdot footpaths in bbox:", len(feats))
