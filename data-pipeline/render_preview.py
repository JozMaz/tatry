"""Render a quick PNG preview of the exported dataset (for QA without a browser).

Usage: .venv/bin/python -I render_preview.py [out.png] [s w n e]
"""
import json
import os
import sys

from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, CACHE, OUT_DIR  # noqa: E402

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(CACHE, "preview.png")
s, w, n, e = [float(x) for x in sys.argv[2:6]] if len(sys.argv) >= 6 else BBOX
W = 2400
import math  # noqa: E402
kx = math.cos(math.radians((s + n) / 2))
H = int(W * (n - s) / ((e - w) * kx))
img = Image.new("RGB", (W, H), "white")
d = ImageDraw.Draw(img)


def px(lon, lat):
    return ((lon - w) / (e - w) * W, (n - lat) / (n - s) * H)


COL = {"red": (220, 40, 40), "blue": (30, 80, 220), "green": (30, 150, 60), "yellow": (230, 180, 0), "black": (0, 0, 0)}
KIND = {"unmarked": (120, 70, 30), "restricted": (180, 60, 160), "track": (170, 170, 170), "road": (120, 120, 120), "via_ferrata": (0, 0, 0)}
segs = json.load(open(os.path.join(OUT_DIR, "segments.geojson")))["features"]
order = {"track": 0, "road": 0, "unmarked": 1, "restricted": 1, "via_ferrata": 2, "marked": 3}
for f in sorted(segs, key=lambda f: order[f["properties"]["kind"]]):
    p = f["properties"]
    c = COL.get(p["colors"][0]) if p["colors"] else KIND.get(p["kind"], (100, 100, 100))
    width = 3 if p["kind"] == "marked" else 1
    d.line([px(*xy) for xy in f["geometry"]["coordinates"]], fill=c, width=width)
pois = json.load(open(os.path.join(OUT_DIR, "pois.geojson")))["features"]
for f in pois:
    p = f["properties"]
    x, y = px(*f["geometry"]["coordinates"])
    if p["type"] == "peak":
        d.polygon([(x, y - 5), (x - 4, y + 3), (x + 4, y + 3)], fill=(40, 40, 40))
    elif p["type"] == "lake":
        d.ellipse([x - 3, y - 3, x + 3, y + 3], fill=(60, 140, 230))
img.save(out)
print(out, img.size)
