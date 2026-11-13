"""Elevation grid from the national LIDAR models for trail profiles (≈12 m, Web Mercator).

The coarse global DEM (Terrarium, ~30 m) makes trails on side slopes look bumpy and inflates the
climb. Profiles and ascents are therefore sampled from the LIDAR terrain model instead
(the same data as the map relief: SK ÚGKK DMR 5.0, PL GUGiK NMT, geoid-corrected).

Usage: .venv/bin/python -I dem_grid.py
Output: cache/dem_grid.npz  (elev float32 [rows, cols], x0, y1, res – EPSG:3857, north-up)
"""
import os
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lidar  # noqa: E402
from common import CACHE, log  # noqa: E402

DOWN = 4                      # 1024 px per z13 tile → 256 px (≈12.5 m on the ground)
OUT = os.path.join(CACHE, "dem_grid.npz")
_fallback = None


def _init():
    global _fallback
    _fallback = lidar.terrarium_mosaic()


def _tile(xy):
    x, y = xy
    dem, res, share = lidar.dem_for_tile(x, y, _fallback)
    p = lidar.PAD
    core = dem[p:p + lidar.PX, p:p + lidar.PX]
    n = lidar.PX // DOWN
    return x, y, core.reshape(n, DOWN, n, DOWN).mean(axis=(1, 3)).astype(np.float32), share


def main():
    tiles = lidar.tiles_for_bbox(lidar.ZB)
    xs = sorted({x for x, _ in tiles})
    ys = sorted({y for _, y in tiles})
    n = lidar.PX // DOWN
    grid = np.full((len(ys) * n, len(xs) * n), np.nan, dtype=np.float32)
    shares = []
    with ProcessPoolExecutor(max_workers=max(2, (os.cpu_count() or 4) - 1), initializer=_init) as ex:
        for x, y, a, share in ex.map(_tile, tiles, chunksize=2):
            i, j = xs.index(x), ys.index(y)
            grid[j * n:(j + 1) * n, i * n:(i + 1) * n] = a
            shares.append(share)
    b0 = lidar.tile_bounds_3857(lidar.ZB, xs[0], ys[0])
    res = (b0[2] - b0[0]) / n
    np.savez_compressed(OUT, elev=grid, x0=b0[0], y1=b0[3], res=res)
    export_app(grid, b0[0], b0[3], res)
    log("dem grid %dx%d, %.1f m (mercator), LIDAR share %.0f %%" % (grid.shape[1], grid.shape[0], res, 100 * float(np.mean(shares))))


def export_app(grid, x0, y1, res, factor=2):
    """Compact copy for the app (route profiles of off-trail lines): ~25 m, int16 metres,
    raw-deflate compressed. Header: b"TDEM", width, height (uint32), x0, y1, res (float64, EPSG:3857)."""
    import struct
    import zlib
    h, w = grid.shape[0] // factor, grid.shape[1] // factor
    g = grid[:h * factor, :w * factor].reshape(h, factor, w, factor)
    g = np.nanmean(g, axis=(1, 3))
    a = np.nan_to_num(np.round(g), nan=0).astype("<i2")
    comp = zlib.compressobj(9, zlib.DEFLATED, -15)
    payload = comp.compress(a.tobytes()) + comp.flush()
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ios", "Tatry", "Resources", "dem.bin")
    with open(out, "wb") as f:
        f.write(b"TDEM" + struct.pack("<II3d", w, h, x0, y1, res * factor) + payload)
    log("app DEM %dx%d (%.0f m mercator) %.1f MB" % (w, h, res * factor, os.path.getsize(out) / 1e6))


if __name__ == "__main__":
    main()
