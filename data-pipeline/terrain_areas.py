"""The area of each named gully (terrain_areas.geojson).

The registers name a gully with a point only. The app shows the whole gully when it is tapped, computed
from the terrain the way a drainage basin is (LIDAR model, 12.5 m cells – gullies are narrow):
  1. depressions filled (lakes), flow direction of every cell (D8, steepest descent), and how much
     area drains through it (flow accumulation);
  2. from the named point downstream to the gully's lower end – where the steep channel ends (the
     scree cone below) or meets another channel;
  3. everything that drains to that end is the gully (bounded by the ribs around it).
Only gullies: valleys, streams, meadows, ridges, rocks and slopes are names on the map only – no source
documents where a valley ends (the terrain cannot tell: Dolina Pięciu Stawów drains into Roztoki).
Only for showing the place on the map – the names and points stay as in the registers.
Usage: .venv/bin/python -I terrain_areas.py   (needs build.py and dem_grid.py first)
"""
import json
import math
import os
import sys
from collections import deque

import numpy as np
import rasterio.features
from rasterio.transform import Affine
from scipy.ndimage import binary_dilation, gaussian_filter, grey_erosion
from shapely.geometry import Polygon, shape
from shapely.ops import unary_union

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import CACHE, OUT_DIR, log  # noqa: E402

R = 6378137.0
SIGMA = 0.7          # smoothing of the terrain, in cells
MAX_KM2 = 2.5        # a larger basin is not a gully – the point lies on the floor of something bigger
DIRS = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def main():
    d = np.load(os.path.join(CACHE, "dem_grid.npz"))
    z = d["elev"].astype(np.float64)
    x0, y1, res = float(d["x0"]), float(d["y1"]), float(d["res"])
    pois = json.load(open(os.path.join(OUT_DIR, "pois.geojson")))["features"]
    flow = Flow(z, x0, y1, res)
    log(f"flow on {flow.W}×{flow.H} cells of {flow.ground:.1f} m done")
    out, skipped = [], 0
    for f in pois:
        p = f["properties"]
        if p.get("type") != "gully" or not p.get("name"):
            continue
        geom = flow.gully(*f["geometry"]["coordinates"][:2])
        if geom is None:
            skipped += 1
        else:
            out.append(feature(p, geom))
    path = os.path.join(OUT_DIR, "terrain_areas.geojson")
    with open(path, "w") as fh:
        json.dump({"type": "FeatureCollection", "features": out}, fh, ensure_ascii=False, separators=(",", ":"))
    log(f"{path}: {len(out)} gullies, {skipped} without an area, {os.path.getsize(path) / 1e6:.2f} MB")


class Flow:
    def __init__(self, z, x0, y1, res):
        self.H, self.W = z.shape
        z = np.where(np.isfinite(z), z, np.nanmin(z))
        self.x0, self.y1, self.res = x0, y1, res
        lat0 = math.degrees(2 * math.atan(math.exp((y1 - self.H / 2 * res) / R)) - math.pi / 2)
        self.ground = res * math.cos(math.radians(lat0))
        self.cell_km2 = self.ground ** 2 / 1e6
        zs = gaussian_filter(z, SIGMA)
        filled = fill(zs)
        self.rec = receivers(filled, self.ground)
        self.acc = accumulate(filled, self.rec)
        gy, gx = np.gradient(zs, self.ground)
        self.slope = np.degrees(np.arctan(np.hypot(gx, gy)))
        self.ds, self.donors = donor_index(self.rec)
        self.transform = Affine(res, 0, x0, 0, -res, y1)

    def gully(self, lon, lat):
        mx = math.radians(lon) * R
        my = math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R
        c, r = int((mx - self.x0) / self.res), int((self.y1 - my) / self.res)
        if not (2 <= r < self.H - 2 and 2 <= c < self.W - 2):
            return None
        outlet = downstream(r * self.W + c, self.rec, self.acc, self.slope, self.ground, self.cell_km2, self.W)
        basin = watershed(outlet, self.ds, self.donors)
        if len(basin) < 4 or len(basin) * self.cell_km2 > MAX_KM2:
            return None
        return polygon(basin, self.W, self.transform, opening=1.2)


def fill(z):
    """depressions filled: morphological reconstruction by erosion from the edges (each cell gets the
    lowest level at which water can leave the grid), then a tiny slope on the flats towards their exits"""
    marker = np.full_like(z, np.inf)
    marker[0, :], marker[-1, :], marker[:, 0], marker[:, -1] = z[0, :], z[-1, :], z[:, 0], z[:, -1]
    while True:
        new = np.maximum(z, grey_erosion(marker, size=(3, 3)))
        new[0, :], new[-1, :], new[:, 0], new[:, -1] = z[0, :], z[-1, :], z[:, 0], z[:, -1]
        if np.array_equal(new, marker):
            return new
        marker = new


def receivers(f, ground):
    """index of the cell each cell drains to (steepest descent among 8 neighbours); flats: towards their exit"""
    H, W = f.shape
    best = np.zeros((H, W))
    rec = np.full((H, W), -1, dtype=np.int64)
    rr, cc = np.mgrid[0:H, 0:W]
    pad = np.pad(f, 1, mode="edge")
    for dr, dc in DIRS:
        drop = (f - pad[1 + dr:1 + dr + H, 1 + dc:1 + dc + W]) / (ground * math.hypot(dr, dc))
        better = drop > best
        best[better] = drop[better]
        rec[better] = ((rr + dr) * W + (cc + dc))[better]
    rec = rec.ravel()
    # flats (filled lakes, plateaus): breadth-first from the cells that already drain, inwards
    flat = rec < 0
    border = np.zeros((H, W), bool)
    border[0, :] = border[-1, :] = border[:, 0] = border[:, -1] = True
    flat &= ~border.ravel()
    fv = f.ravel()
    seeds = binary_dilation(flat.reshape(H, W), structure=np.ones((3, 3), bool)).ravel() & ~flat & (rec >= 0)
    q = deque(np.nonzero(seeds)[0].tolist())
    while q:
        i = q.popleft()
        r, c = divmod(i, W)
        for dr, dc in DIRS:
            n = (r + dr) * W + (c + dc)
            if 0 <= r + dr < H and 0 <= c + dc < W and flat[n] and fv[n] == fv[i]:
                rec[n] = i
                flat[n] = False
                q.append(n)
    return rec


def accumulate(f, rec):
    """cells draining through each cell (itself included) – in flow order: a cell is passed on only
    when everything draining into it is counted (also right on the flats, where heights are equal)"""
    r = rec.tolist()
    indeg = np.bincount(rec[rec >= 0], minlength=rec.size).tolist()
    a = [1.0] * rec.size
    q = deque(i for i, n in enumerate(indeg) if n == 0)
    while q:
        i = q.popleft()
        j = r[i]
        if j >= 0:
            a[j] += a[i]
            indeg[j] -= 1
            if indeg[j] == 0:
                q.append(j)
    return np.array(a)


def donor_index(rec):
    """for each cell the cells draining into it (CSR: donors[start[i]:start[i + 1]])"""
    valid = np.nonzero(rec >= 0)[0]
    order = np.argsort(rec[valid], kind="stable")
    donors = valid[order]
    counts = np.bincount(rec[valid], minlength=rec.size)
    start = np.concatenate([[0], np.cumsum(counts)])
    return start, donors


def downstream(start, rec, acc, slope, ground, cell_km2, W):
    """from the named point down the channel to the gully's lower end: where it stops being steep (the
    scree cone below, < 27°) or another channel joins, at least 60 m and at most 900 m below the point"""
    i, dist = start, 0.0
    while True:
        j = int(rec[i])
        if j < 0:
            break
        step = ground * (math.sqrt(2) if abs(j - i) not in (1, W) else 1)
        gain = (acc[j] - acc[i] - 1) * cell_km2
        merges = acc[j] > 1.5 * acc[i] and gain > 0.03
        if dist > 60 and (merges or slope.flat[j] < 27):
            break
        if dist + step > 900:
            break
        i, dist = j, dist + step
    return i


def watershed(outlet, ds, donors):
    out, q = [outlet], deque([outlet])
    while q:
        i = q.popleft()
        for n in donors[ds[i]:ds[i + 1]].tolist():
            out.append(n)
            q.append(n)
    return out


def polygon(cells, W, transform, opening):
    """the cells as one smooth polygon; strips narrower than ~2 × `opening` cells (a channel below a
    cirque's lip, a trail cut along a slope) are cut off"""
    rows, cols = np.divmod(np.array(cells), W)
    r0, c0 = rows.min(), cols.min()
    mask = np.zeros((rows.max() - r0 + 3, cols.max() - c0 + 3), dtype=np.uint8)
    mask[rows - r0 + 1, cols - c0 + 1] = 1
    t = transform * Affine.translation(c0 - 1, r0 - 1)
    polys = [shape(g) for g, v in rasterio.features.shapes(mask, mask=mask.astype(bool), transform=t) if v == 1]
    if not polys:
        return None
    merc = unary_union(polys)
    res = transform.a
    merc = merc.buffer(res * 0.6).buffer(-res * 0.6)                                # smooth the cell steps
    merc = merc.buffer(-res * opening).buffer(res * opening).simplify(res * 0.6)   # cut off thin strips
    if merc.is_empty:
        return None
    merc = max(merc.geoms, key=lambda g: g.area) if merc.geom_type == "MultiPolygon" else merc
    return Polygon([_ll(x, y) for x, y in merc.exterior.coords])


def _ll(x, y):
    return (round(math.degrees(x / R), 6), round(math.degrees(2 * math.atan(math.exp(y / R)) - math.pi / 2), 6))


def feature(p, geom):
    return {"type": "Feature", "geometry": json.loads(json.dumps(geom.__geo_interface__)),
            "properties": {"id": p["id"], "type": p["type"]}}


if __name__ == "__main__":
    main()
