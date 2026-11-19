"""Direction in which the map writes the names of valleys, gullies and streams (terrain_labels.geojson).

The names are points in the registers (ZBGIS, PRNG, OSM). A valley or a gully has a direction, though:
its name belongs along it, like on a printed hiking map. From the named point the fall line is followed
downhill (where water would run, on a smoothed LIDAR model – the gully / valley floor); the name is written
at the point, turned in that direction (upper end first where the text can be read that way). A point with
an angle and not a line along the place: the map would put a line's label in the middle of each tile's
piece of the line, i.e. also far from the place. Only the label comes from this – nothing about the place.
Places where no clear fall line is found (flat floor, edge of the model) keep their point label in the app.
Usage: .venv/bin/python -I terrain_label_lines.py   (needs build.py and dem_grid.py first)
"""
import json
import math
import os
import sys

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import CACHE, OUT_DIR, log  # noqa: E402

R = 6378137.0
# type: (half length of the line in metres, smoothing of the terrain in metres, minimum share of the half length found)
TYPES = {"valley": (1200, 80, 0.45), "gully": (350, 25, 0.5), "stream": (700, 40, 0.45)}
STEP = 6.0  # metres on the ground per tracing step
DIRECTION = {"valley": 600, "gully": 200, "stream": 300}   # metres below the point that give the direction


def main():
    d = np.load(os.path.join(CACHE, "dem_grid.npz"))
    z = d["elev"].astype(np.float64)
    x0, y1, res = float(d["x0"]), float(d["y1"]), float(d["res"])
    rows, cols = z.shape
    z = np.where(np.isfinite(z) & (z > 0), z, np.nanmean(z))
    lat0 = math.degrees(2 * math.atan(math.exp((y1 - rows / 2 * res) / R)) - math.pi / 2)
    ground = res * math.cos(math.radians(lat0))       # metres on the ground per cell (≈ 12.5 m)

    pois = json.load(open(os.path.join(OUT_DIR, "pois.geojson")))["features"]
    out, skipped = [], {t: 0 for t in TYPES}
    for t, (half, smooth, need) in TYPES.items():
        zs = gaussian_filter(z, smooth / ground)
        gy, gx = np.gradient(zs)                         # per cell; rows grow southwards
        gy = -gy                                         # → northward
        for f in pois:
            p = f["properties"]
            if p.get("type") != t or not p.get("name"):
                continue
            lon, lat = f["geometry"]["coordinates"][:2]
            mx = math.radians(lon) * R
            my = math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R
            c, r = (mx - x0) / res - 0.5, (y1 - my) / res - 0.5
            down = trace(c, r, gx, gy, half / ground, STEP / ground, rows, cols)
            if down is None or len(down) * STEP < need * half:
                skipped[t] += 1
                continue
            # direction of the fall line over the first stretch below the point (not the local wiggle)
            pts = np.array(down)
            k = min(len(pts) - 1, int(DIRECTION[t] / STEP))
            dc, dr = pts[k] - pts[0]
            east, north = dc, -dr
            angle = math.degrees(math.atan2(-north, east))   # map text rotation: clockwise from east
            if angle > 90:
                angle -= 180                                 # keep the text upright (then it reads from below)
            elif angle <= -90:
                angle += 180
            props = {k2: p[k2] for k2 in ("id", "type", "name", "lblSK", "lblPL") if k2 in p}
            props["angle"] = round(angle, 1)
            out.append({"type": "Feature", "geometry": f["geometry"], "properties": props})

    path = os.path.join(OUT_DIR, "terrain_labels.geojson")
    with open(path, "w") as fh:
        json.dump({"type": "FeatureCollection", "features": out}, fh, ensure_ascii=False, separators=(",", ":"))
    counts = {t: sum(1 for o in out if o["properties"]["type"] == t) for t in TYPES}
    log(f"{path}: {len(out)} turned labels {counts}; level (no clear fall line) {skipped}")


def trace(c, r, gx, gy, max_cells, step, rows, cols):
    """steepest descent from (c, r) on the smoothed terrain; list of (col, row) points or None"""
    pts = [(c, r)]
    prev = None
    n = int(max_cells / step)
    for _ in range(n):
        if not (1 <= c < cols - 2 and 1 <= r < rows - 2):
            break
        dx = map_coordinates(gx, [[r], [c]], order=1)[0]
        dy = map_coordinates(gy, [[r], [c]], order=1)[0]
        norm = math.hypot(dx, dy)
        if norm < 1e-3:                                  # flat – no direction
            break
        ux, uy = -dx / norm, -dy / norm                  # downhill: east, north
        if prev is not None and ux * prev[0] + uy * prev[1] < 0.3:   # turns back / zigzags in a pit
            break
        prev = (ux, uy)
        c, r = c + ux * step, r - uy * step
        pts.append((c, r))
    return pts if len(pts) > 2 else None


def simplify(pts, tol):
    """Douglas–Peucker in grid cells – fewer bends, so the text can follow the line"""
    if len(pts) < 3:
        return pts
    a, b = pts[0], pts[-1]
    ab = b - a
    L = np.hypot(*ab) or 1e-9
    d = np.abs(np.cross(ab, pts - a)) / L
    i = int(np.argmax(d))
    if d[i] <= tol:
        return np.array([a, b])
    return np.vstack([simplify(pts[:i + 1], tol)[:-1], simplify(pts[i:], tol)])


if __name__ == "__main__":
    main()
