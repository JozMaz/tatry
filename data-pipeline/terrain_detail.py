"""Crisp terrain detail from the LIDAR terrain model, as one set of vector tiles (layers):

- terrain : sharp-edged shadow shapes in rocky terrain (level 1 = shadow, 2 = deep shadow)
- contours: 10 m contours (k = 2 every 100 m, 1 every 50 m, 0 the rest; 10 m lines only from z13)
- flecks  : small irregular spots in rock / scree (OSM natural=bare_rock|scree) taken from the LIDAR
            micro-relief – map-anchored polygons that grow when zooming in and follow the terrain
- cliffs  : OSM natural=cliff lines

Usage: .venv/bin/python -I terrain_detail.py
Output: ../ios/Tatry/Resources/terrain/{z}/{x}/{y}.pbf (tippecanoe)
"""
import json
import math
import os
import shutil
import subprocess
import sys

import numpy as np
import contourpy
import rasterio.features
from rasterio.transform import Affine
from shapely.geometry import LineString, MultiPolygon, Polygon, mapping
from shapely.geometry import box as shp_box
from shapely.ops import polygonize, unary_union

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lidar  # noqa: E402
from common import BBOX, CACHE, OUT_DIR, load_json, log  # noqa: E402

lidar.PX, lidar.PAD = 768, 12          # ≈ 6.4 m mercator / 4.2 m ground per pixel
tiles = lidar.tiles_for_bbox(lidar.ZB)
xs = sorted({x for x, _ in tiles})
ys = sorted({y for _, y in tiles})
P = lidar.PX
H, W = len(ys) * P, len(xs) * P
dem = np.zeros((H, W), dtype=np.float32)
fallback = lidar.terrarium_mosaic()
for x, y in tiles:
    d, _, _ = lidar.dem_for_tile(x, y, fallback)
    j, i = ys.index(y), xs.index(x)
    dem[j * P:(j + 1) * P, i * P:(i + 1) * P] = d[lidar.PAD:-lidar.PAD, lidar.PAD:-lidar.PAD]
log("mosaic", dem.shape)

x0, y1 = lidar.tile_bounds_3857(lidar.ZB, xs[0], ys[0])[0], lidar.tile_bounds_3857(lidar.ZB, xs[0], ys[0])[3]
res = (2 * lidar.R / 2 ** lidar.ZB) / P
lat_mid = math.degrees(math.atan(math.sinh((y1 - H * res / 2) / lidar.R * math.pi)))
ground = res * math.cos(math.radians(lat_mid))

# Smooth a little so shapes are organic (features ≥ ~10 m), then light from the north-west
dem_s = lidar.smooth(dem, 1).astype(np.float32)
dzdy, dzdx = np.gradient(dem_s, np.float32(ground))
dzdy = -dzdy
slope = np.degrees(np.arctan(np.hypot(dzdx, dzdy)))
aspect = np.arctan2(dzdy, -dzdx)
alt, az = math.radians(40), math.radians(360 - 315 + 90)
hs = np.clip(math.sin(alt) * np.cos(np.radians(slope)) + math.cos(alt) * np.sin(np.radians(slope)) * np.cos(az - aspect), 0, 1)

# rocky = steep terrain above the treeline (meadows are rarely steeper than ~30°)
alpine = (dem > 1550) & (slope > 30)


def box(a, r):
    """Fast separable box blur (radius r px) via cumulative sums."""
    k = 2 * r + 1
    p = np.pad(a, ((r + 1, r), (0, 0)), mode="edge")
    c = np.cumsum(p, axis=0)
    a = (c[k:] - c[:-k]) / k
    p = np.pad(a, ((0, 0), (r + 1, r)), mode="edge")
    c = np.cumsum(p, axis=1)
    return (c[:, k:] - c[:, :-k]) / k


# Local shading detail: how much darker a spot is than its ~25 m surroundings → ribs, gullies,
# ledges show up on lit and shadowed faces alike (large-scale light/shadow comes from the relief raster)
detail = hs - box(box(hs, 6), 6)
lvl = np.zeros(dem.shape, dtype=np.uint8)
lvl[alpine & (detail < -0.07)] = 1
lvl[alpine & (detail < -0.17)] = 2
log("alpine %.0f%%, level1 %.1f%%, level2 %.1f%%" % (100 * alpine.mean(), 100 * (lvl == 1).mean(), 100 * (lvl == 2).mean()))

MIN_AREA = 110 / math.cos(math.radians(lat_mid)) ** 2  # ≈150 m² on the ground, in mercator m²


def px_to_lonlat(cx, cy):
    mx = x0 + (np.asarray(cx) + 0.5) * res
    my = y1 - (np.asarray(cy) + 0.5) * res
    return mx / lidar.R * 180, np.degrees(np.arctan(np.sinh(my / lidar.R * np.pi)))


features = []
for level in (1, 2):
    # smooth the binary mask in raster space and take the 0.5 iso-line: organic, sub-pixel outlines
    field = lidar.smooth((lvl >= level).astype(np.float32), 1)
    gen = contourpy.contour_generator(z=field, fill_type=contourpy.FillType.OuterOffset)
    pts_list, offs_list = gen.filled(0.5, 2.0)
    n = 0
    for pts, offs in zip(pts_list, offs_list):
        rings = [pts[offs[i]:offs[i + 1]] for i in range(len(offs) - 1)]
        outer = rings[0]
        # area in mercator m² (shoelace in pixel units × res²)
        xo, yo = outer[:, 0], outer[:, 1]
        area = 0.5 * abs(np.dot(xo, np.roll(yo, 1)) - np.dot(yo, np.roll(xo, 1))) * res * res
        if area < MIN_AREA:
            continue
        holes = [r for r in rings[1:] if len(r) >= 4]
        ring_ll = [np.column_stack(px_to_lonlat(r[:, 0], r[:, 1])) for r in [outer] + holes]
        g = Polygon(ring_ll[0], ring_ll[1:])
        g = g.simplify(0.000012, preserve_topology=True)  # ≈1 m
        if g.is_empty:
            continue
        features.append({"type": "Feature", "properties": {"l": level},
                         "geometry": {"type": "Polygon", "coordinates": [[[round(x, 6), round(y, 6)] for x, y in ring.coords]
                                                                          for ring in [g.exterior] + list(g.interiors)]}})
        n += 1
    log("level", level, "polygons", n)

gj = os.path.join(CACHE, "terrain_patches.geojson")
with open(gj, "w") as f:
    json.dump({"type": "FeatureCollection", "features": features}, f, separators=(",", ":"))
log("patches geojson %.1f MB" % (os.path.getsize(gj) / 1e6))


def write(name, feats):
    path = os.path.join(CACHE, "terrain_%s.geojson" % name)
    with open(path, "w") as f:
        json.dump({"type": "FeatureCollection", "features": feats}, f, separators=(",", ":"))
    log("%s: %d features, %.1f MB" % (name, len(feats), os.path.getsize(path) / 1e6))
    return path


# ---- 10 m contours ------------------------------------------------------------------
S, Wb, N, Eb = BBOX
dem_c = lidar.smooth(dem, 3)


def chaikin(pts, iters=2, closed=False):
    """Corner-cutting smoothing → round, flowing contour lines."""
    for _ in range(iters):
        if len(pts) < 3:
            return pts
        a = pts if closed else pts[:-1]
        b = np.roll(pts, -1, axis=0) if closed else pts[1:]
        q = 0.75 * a + 0.25 * b
        r = 0.25 * a + 0.75 * b
        mid = np.empty((2 * len(a), 2))
        mid[0::2], mid[1::2] = q, r
        pts = mid if closed else np.vstack([pts[:1], mid, pts[-1:]])
    return pts

gen = contourpy.contour_generator(z=dem_c, line_type=contourpy.LineType.Separate)
cfeats = []
for level in range(int(math.ceil(float(dem_c.min()) / 10) * 10), int(float(dem_c.max())) + 1, 10):
    k = 2 if level % 100 == 0 else (1 if level % 50 == 0 else 0)
    for arr in gen.lines(level):
        if len(arr) < 6:
            continue
        # orient every contour so that higher ground lies on the LEFT of its direction:
        # labels drawn along the line (keep-upright off) then always have their top uphill
        seg = arr[1:] - arr[:-1]
        seglen = np.hypot(seg[:, 0], seg[:, 1]) + 1e-9
        nx, ny = seg[:, 1] / seglen, -seg[:, 0] / seglen      # left normal (pixel coords, y down)
        mid = (arr[1:] + arr[:-1]) / 2
        idx = np.linspace(0, len(mid) - 1, min(len(mid), 24)).astype(int)
        lpx = np.clip(np.round(mid[idx, 0] + 2.5 * nx[idx]).astype(int), 0, dem_c.shape[1] - 1)
        lpy = np.clip(np.round(mid[idx, 1] + 2.5 * ny[idx]).astype(int), 0, dem_c.shape[0] - 1)
        rpx = np.clip(np.round(mid[idx, 0] - 2.5 * nx[idx]).astype(int), 0, dem_c.shape[1] - 1)
        rpy = np.clip(np.round(mid[idx, 1] - 2.5 * ny[idx]).astype(int), 0, dem_c.shape[0] - 1)
        if float(np.mean(dem_c[lpy, lpx] - dem_c[rpy, rpx])) < 0:
            arr = arr[::-1]
        lon, lat = px_to_lonlat(arr[:, 0], arr[:, 1])
        ls = LineString(np.column_stack([lon, lat]))
        if ls.length < 0.0006:  # ≈ 45 m
            continue
        closed = bool(np.allclose(arr[0], arr[-1]))
        c = np.asarray(ls.simplify(0.000012).coords)  # ≈ 1 m, then round the corners
        if closed and len(c) > 3:
            c = chaikin(c[:-1], 2, closed=True)
            c = np.vstack([c, c[:1]])
        else:
            c = chaikin(c, 2)
        ls = LineString(c).simplify(0.000003)  # ≈ 0.25 m
        cfeats.append({"type": "Feature", "properties": {"e": level, "k": k},
                       "geometry": {"type": "LineString", "coordinates": [[round(x, 6), round(y, 6)] for x, y in ls.coords]}})
contours_gj = write("contours", cfeats)

# ---- rock / scree mask from OSM, stipple dots ---------------------------------------
osm_rock = load_json(os.path.join(CACHE, "osm_rock.json"))["elements"]


def merc(lon, lat):
    return lon * lidar.R / 180, math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * lidar.R / math.pi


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


tr = Affine(res, 0, x0, 0, -res, y1)
masks = {}
cliffs = []
for kind in ("bare_rock", "scree"):
    shapes = []
    for el in osm_rock:
        if el.get("tags", {}).get("natural") == kind or (kind == "scree" and el.get("tags", {}).get("natural") == "shingle"):
            g = polys_of(el)
            if g is not None and not g.is_empty:
                shapes.append((g, 1))
    masks[kind] = rasterio.features.rasterize(shapes, out_shape=dem.shape, transform=tr, fill=0, dtype="uint8").astype(bool) if shapes else np.zeros(dem.shape, bool)
    log(kind, "mask %.1f km²" % (masks[kind].sum() * (res * math.cos(math.radians(lat_mid))) ** 2 / 1e6))
for el in osm_rock:
    if el.get("tags", {}).get("natural") == "cliff" and el["type"] == "way" and el.get("geometry"):
        cliffs.append({"type": "Feature", "properties": {},
                       "geometry": {"type": "LineString", "coordinates": [[round(p["lon"], 6), round(p["lat"], 6)] for p in el["geometry"] if p]}})
cliffs_gj = write("cliffs", cliffs)

# ---- rock "flecks": small irregular spots from the LIDAR micro-relief ------------------
# Computed tile by tile on a fine ≈2 m grid: each fleck is a real micro-feature (rib, ledge,
# gully wall) a bit darker than its surroundings, broken up by fine correlated noise so the
# texture looks natural. Map-anchored polygons: they grow when zooming in and follow the terrain.
rock_shapes = []
for kind in ("bare_rock", "scree", "shingle"):
    for el in osm_rock:
        if el.get("tags", {}).get("natural") == kind:
            g = polys_of(el)
            if g is not None and not g.is_empty:
                rock_shapes.append(g)
rock_union = unary_union(rock_shapes)
FP, FPAD = 1536, 16
rng = np.random.default_rng(7)
FMIN = 3 / math.cos(math.radians(lat_mid)) ** 2       # ≈ 3 m² on the ground
FMAX = 160 / math.cos(math.radians(lat_mid)) ** 2     # ≈ 160 m²
dfeats = []
old_px, old_pad = lidar.PX, lidar.PAD
lidar.PX, lidar.PAD = FP, FPAD
for (tx, ty) in tiles:
    b = lidar.tile_bounds_3857(lidar.ZB, tx, ty)
    tb = shp_box(*b)
    if not rock_union.intersects(tb):
        continue
    fres = (b[2] - b[0]) / FP
    tdem, _, _ = lidar.dem_for_tile(tx, ty, fallback)
    tdem = lidar.smooth(tdem, 1)
    g_m = fres * math.cos(math.radians(lat_mid))
    gy, gx = np.gradient(tdem, g_m)
    gy = -gy
    sl = np.arctan(np.hypot(gx, gy))
    asp = np.arctan2(gy, -gx)
    ths = np.clip(math.sin(alt) * np.cos(sl) + math.cos(alt) * np.sin(sl) * np.cos(az - asp), 0, 1)
    tfine = (ths - box(ths, 3))[FPAD:-FPAD, FPAD:-FPAD]
    ttr = Affine(fres, 0, b[0], 0, -fres, b[3])
    tmask = rasterio.features.rasterize([(g, 1) for g in rock_shapes if g.intersects(tb)], out_shape=(FP, FP),
                                        transform=ttr, fill=0, dtype="uint8").astype(bool)
    if not tmask.any():
        continue
    tnoise = lidar.smooth(rng.normal(0, 1, (FP, FP)).astype(np.float32), 1)
    tnoise /= tnoise.std()
    sd = max(float(tfine[tmask].std()), 1e-3)
    field = np.where(tmask, 0.55 * (-tfine / sd) + tnoise, -5).astype(np.float32)
    pl, ol = contourpy.contour_generator(z=field, fill_type=contourpy.FillType.OuterOffset).filled(1.05, 1e9)
    for pts, offs in zip(pl, ol):
        outer = pts[offs[0]:offs[1]]
        xo, yo = outer[:, 0], outer[:, 1]
        area = 0.5 * abs(np.dot(xo, np.roll(yo, 1)) - np.dot(yo, np.roll(xo, 1))) * fres * fres
        if area < FMIN or area > FMAX:
            continue
        mx = b[0] + (xo + 0.5) * fres
        my = b[3] - (yo + 0.5) * fres
        lon = mx / lidar.R * 180
        lat = np.degrees(np.arctan(np.sinh(my / lidar.R * np.pi)))
        ring = np.column_stack([lon, lat])
        if len(ring) > 4:
            ring = chaikin(ring[:-1], 2, closed=True)        # round, organic spots instead of polygons
            ring = np.vstack([ring, ring[:1]])
        poly = Polygon(ring).simplify(0.000003, preserve_topology=True)  # ≈ 0.25 m
        if poly.is_empty or poly.geom_type != "Polygon" or len(poly.exterior.coords) < 4:
            continue
        dfeats.append({"type": "Feature", "properties": {},
                       "geometry": {"type": "Polygon", "coordinates": [[[round(x, 6), round(y, 6)] for x, y in poly.exterior.coords]]}})
lidar.PX, lidar.PAD = old_px, old_pad
dots_gj = write("flecks", dfeats)

out_dir = os.path.join(OUT_DIR, "terrain")
if os.path.exists(out_dir):
    shutil.rmtree(out_dir)
flt = json.dumps({"contours": ["any", [">=", "$zoom", 13], [">=", "k", 1]], "flecks": [">=", "$zoom", 13]})
subprocess.run(["tippecanoe", "-e", out_dir, "-n", "Tatry terrain", "-N", "LIDAR terrain detail", "-Z", "11", "-z", "15",
                "-L", "terrain:" + gj, "-L", "contours:" + contours_gj, "-L", "flecks:" + dots_gj, "-L", "cliffs:" + cliffs_gj,
                "-j", flt, "--no-tile-compression", "--no-feature-limit", "--no-tile-size-limit", "--simplification=2",
                "--drop-rate=2", "--base-zoom=15", "--force", "-q"], check=True)
total = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(out_dir) for f in fs)
count = sum(len(fs) for _, _, fs in os.walk(out_dir))
log("terrain vector tiles: %d files, %.1f MB" % (count, total / 1e6))
