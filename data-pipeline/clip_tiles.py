"""Remove relief / terrain tiles that lie completely outside the Tatras outline.

The app only shows the Tatras (outline.geojson written by build.py – national parks TANAP + TPN,
+500 m); everything around is covered by a plain mask, so tiles out there are never visible.

Usage: .venv/bin/python -I clip_tiles.py [--dry-run]
"""
import json
import math
import os
import sys

from shapely.geometry import Polygon, box
from shapely.ops import unary_union
from shapely.prepared import prep

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import OUT_DIR, log, to_xy  # noqa: E402

DRY = "--dry-run" in sys.argv
MARGIN_M = 400   # keep tiles that touch the outline (+ a little for the soft edge)


def tile_lonlat(z, x, y):
    n = 2 ** z
    lon0, lon1 = x / n * 360 - 180, (x + 1) / n * 360 - 180
    lat = lambda yy: math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * yy / n))))  # noqa: E731
    return lon0, lat(y + 1), lon1, lat(y)


def main():
    with open(os.path.join(OUT_DIR, "outline.geojson")) as f:
        feats = json.load(f)["features"]
    edge = next(f for f in feats if f["properties"]["role"] == "edge")
    outline = prep(unary_union([Polygon([to_xy(*c) for c in r]) for r in edge["geometry"]["coordinates"]]).buffer(MARGIN_M))
    for folder in ("relief", "terrain"):
        root = os.path.join(OUT_DIR, folder)
        if not os.path.isdir(root):
            continue
        removed = kept = freed = 0
        for z in sorted(os.listdir(root)):
            if not z.isdigit():
                continue
            for x in os.listdir(os.path.join(root, z)):
                xdir = os.path.join(root, z, x)
                for fn in os.listdir(xdir):
                    y = int(fn.split(".")[0])
                    w, s, e, n = tile_lonlat(int(z), int(x), y)
                    if outline.intersects(box(*to_xy(w, s), *to_xy(e, n))):
                        kept += 1
                        continue
                    p = os.path.join(xdir, fn)
                    freed += os.path.getsize(p)
                    removed += 1
                    if not DRY:
                        os.remove(p)
                if not DRY and not os.listdir(xdir):
                    os.rmdir(xdir)
        log("%s: removed %d tiles (%.1f MB), kept %d%s" % (folder, removed, freed / 1e6, kept, " [dry run]" if DRY else ""))


if __name__ == "__main__":
    main()
