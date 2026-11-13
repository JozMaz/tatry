"""Sanity check of the LIDAR terrain model: no pits / spikes vs. the independent coarse DEM.

Seams of 0 values between map sheets once produced fake pits hundreds of metres deep. Run after lidar.py.
Usage: .venv/bin/python -I check_dem.py   (exit code 1 if pits are found)
"""
import os
import sys

import numpy as np
from scipy.ndimage import median_filter
from rasterio.transform import from_bounds
from rasterio.warp import Resampling, reproject

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lidar  # noqa: E402
from common import log  # noqa: E402

lidar.PX, lidar.PAD = 256, 0
fb = lidar.terrarium_mosaic()
pits, spikes = [], []
for (x, y) in lidar.tiles_for_bbox(13):
    dem, _, _ = lidar.dem_for_tile(x, y, fb)
    t = from_bounds(*lidar.tile_bounds_3857(13, x, y), 256, 256)
    ref = np.full((256, 256), np.nan, np.float32)
    reproject(fb[0], ref, src_transform=fb[1], src_crs="EPSG:3857", dst_transform=t, dst_crs="EPSG:3857",
              src_nodata=np.nan, dst_nodata=np.nan, resampling=Resampling.bilinear)
    d = dem - ref
    # a real artefact is also a local pit/spike in the LIDAR model itself; the coarse reference DEM
    # has its own void-fill errors (e.g. flat 1600 m patches), which must not raise an alarm
    local = median_filter(dem, size=9)
    pit = (d < -250) & (dem < local - 60)
    spike = (d > 250) & (dem > local + 60)
    if pit.any():
        pits.append((x, y, int(pit.sum()), int(d[pit].min())))
    if spike.any():
        spikes.append((x, y, int(spike.sum()), int(d[spike].max())))
log("pits (< -250 m):", pits or "none")
log("spikes (> +250 m, usually real cliffs the coarse DEM smooths away):", spikes or "none")
sys.exit(1 if pits else 0)
