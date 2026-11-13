"""Elevation sampling: LIDAR grid (cache/dem_grid.npz from dem_grid.py) where available,
otherwise the cached Terrarium tiles (cache/dem/13_x_y.png)."""
import math
import os

from PIL import Image

from common import CACHE, haversine

Z = 13
DEM_DIR = os.path.join(CACHE, "dem")
_tiles = {}


def available():
    return os.path.isdir(DEM_DIR) and len(os.listdir(DEM_DIR)) > 10


def _tile(x, y):
    key = (x, y)
    if key not in _tiles:
        p = os.path.join(DEM_DIR, f"{Z}_{x}_{y}.png")
        if not os.path.exists(p):
            _tiles[key] = None
        else:
            im = Image.open(p).convert("RGB")
            _tiles[key] = (im.load(), im.size[0])
    return _tiles[key]


def _px(lon, lat):
    n = 2 ** Z
    x = (lon + 180.0) / 360.0 * n
    lr = math.radians(lat)
    y = (1.0 - math.log(math.tan(lr) + 1 / math.cos(lr)) / math.pi) / 2.0 * n
    return x * 256, y * 256


def _raw(gx, gy):
    tx, ty = int(gx // 256), int(gy // 256)
    t = _tile(tx, ty)
    if t is None:
        return None
    pix, _ = t
    r, g, b = pix[int(gx) % 256, int(gy) % 256]
    return r * 256 + g + b / 256.0 - 32768


_grid = None
R_MERC = 20037508.342789244


def _lidar(lon, lat):
    global _grid
    if _grid is None:
        p = os.path.join(CACHE, "dem_grid.npz")
        if os.path.exists(p):
            import numpy as np
            d = np.load(p)
            _grid = (d["elev"], float(d["x0"]), float(d["y1"]), float(d["res"]))
        else:
            _grid = False
    if not _grid:
        return None
    arr, x0, y1, res = _grid
    mx = lon * R_MERC / 180
    my = math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R_MERC / math.pi
    gx, gy = (mx - x0) / res - 0.5, (y1 - my) / res - 0.5
    i, j = math.floor(gx), math.floor(gy)
    if i < 0 or j < 0 or i + 1 >= arr.shape[1] or j + 1 >= arr.shape[0]:
        return None
    fx, fy = gx - i, gy - j
    v = arr[j:j + 2, i:i + 2]
    if not (v == v).all():      # NaN
        return None
    return float((v[0, 0] * (1 - fx) + v[0, 1] * fx) * (1 - fy) + (v[1, 0] * (1 - fx) + v[1, 1] * fx) * fy)


def elevation(lon, lat):
    """Bilinear-interpolated elevation in metres (LIDAR grid first)."""
    e = _lidar(lon, lat)
    if e is not None:
        return e
    gx, gy = _px(lon, lat)
    gx -= 0.5
    gy -= 0.5
    x0, y0 = math.floor(gx), math.floor(gy)
    fx, fy = gx - x0, gy - y0
    v = [_raw(x0, y0), _raw(x0 + 1, y0), _raw(x0, y0 + 1), _raw(x0 + 1, y0 + 1)]
    if any(a is None for a in v):
        return None
    top = v[0] * (1 - fx) + v[1] * fx
    bot = v[2] * (1 - fx) + v[3] * fx
    return top * (1 - fy) + bot * fy


def resample(pts, step):
    """pts: [(lon, lat)] -> evenly spaced points every `step` metres (incl. both ends)."""
    out = [pts[0]]
    carry = 0.0
    for (lon1, lat1), (lon2, lat2) in zip(pts, pts[1:]):
        d = haversine(lat1, lon1, lat2, lon2)
        if d == 0:
            continue
        pos = step - carry
        while pos < d:
            f = pos / d
            out.append((lon1 + (lon2 - lon1) * f, lat1 + (lat2 - lat1) * f))
            pos += step
        carry = d - (pos - step)
    if out[-1] != pts[-1]:
        out.append(pts[-1])
    return out


def profile(pts, step=25.0):
    """Returns (elevations every `step` m, total ascent, total descent)."""
    samples = resample(pts, step)
    els = [elevation(lon, lat) for lon, lat in samples]
    els = [e for e in els if e is not None]
    if not els:
        return [], 0, 0
    # light smoothing (3-point moving average) to suppress DEM noise
    if len(els) >= 3:
        sm = [els[0]] + [(els[i - 1] + els[i] + els[i + 1]) / 3 for i in range(1, len(els) - 1)] + [els[-1]]
    else:
        sm = els
    up, down = climb(sm)
    return sm, int(round(up)), int(round(down))


def climb(els, threshold=3.0):
    """Total ascent / descent with hysteresis: wiggles smaller than `threshold` metres are terrain
    model noise, not climbing (the usual approach of GPS devices)."""
    up = down = 0.0
    ref = els[0]
    for e in els[1:]:
        if e - ref >= threshold:
            up += e - ref
            ref = e
        elif ref - e >= threshold:
            down += ref - e
            ref = e
    # the remainder to the end point (keeps up − down equal to the net height difference)
    if els[-1] > ref:
        up += els[-1] - ref
    else:
        down += ref - els[-1]
    return up, down
