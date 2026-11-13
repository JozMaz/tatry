"""High-resolution relief from national LIDAR terrain models (5 m), rendered as raster tiles.

Sources (both open data, fetched via WCS in 5 m resolution):
- SK: ÚGKK/GKÚ DMR 5.0 – INSPIRE Elevation WCS (EPSG:3046, 1 m native)
- PL: GUGiK NMT – WCS DTM_PL-KRON86-NH (EPSG:2180, 1 m native)
Gaps are filled from the AWS Terrarium DEM (cache/dem).

Output: ../ios/Tatry/Resources/relief/{z}/{x}/{y}.webp (z11–z15), RGBA shading:
dark warm shadows + soft white highlights, extra darkening of steep slopes.

Usage: .venv/bin/python -I lidar.py [--download-only]
"""
import concurrent.futures as cf
import math
import os
import shutil
import subprocess
import sys

import numpy as np
import rasterio
from PIL import Image
from rasterio.fill import fillnodata
from rasterio.transform import from_bounds
from rasterio.warp import Resampling, reproject, transform_bounds

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, CACHE, OUT_DIR, USER_AGENT, log  # noqa: E402
from fetch_dem import DEM_DIR  # noqa: E402

LIDAR_DIR = os.path.join(CACHE, "lidar")
TILE_DIR = os.path.join(OUT_DIR, "relief")
ZB = 13          # base tile zoom for processing
PX = 1024        # pixels per z13 tile → z15 resolution (≈3 m ground)
PAD = 24         # padding pixels for gradient computation
R = 20037508.342789244

# The SK WCS returns ETRS89 *ellipsoidal* heights; PL (Kronstadt86) and OSM use normal heights.
# Quasigeoid correction plane fitted on the SK/PL overlap (6.6 M px, median SK−PL = 42.07 m,
# residuals ≤ 0.4 m): N = c0 + a·(lat − 49.2) + b·(lon − 20.15)
GEOID_SK = (42.524, -8.4, -2.208)
_geoid_path = os.path.join(CACHE, "geoid_sk.json")
if os.path.exists(_geoid_path):
    import json as _json
    GEOID_SK = tuple(_json.load(open(_geoid_path))["coef"])


def fit_geoid():
    """Fit the SK→normal-height correction on every tile where SK and PL data overlap."""
    import json as _json
    rows = []
    for (x, y) in tiles_for_bbox(ZB):
        ps, pp = (os.path.join(LIDAR_DIR, "%s_%d_%d_%d.tif" % (c, ZB, x, y)) for c in ("sk", "pl"))
        if not (os.path.exists(ps) and os.path.exists(pp) and os.path.getsize(ps) > 1000 and os.path.getsize(pp) > 1000):
            continue
        b = tile_bounds_3857(ZB, x, y)
        t = from_bounds(*b, 512, 512)
        arrs = []
        for p in (ps, pp):
            with rasterio.open(p) as src:
                a = src.read(1).astype(np.float32)
                bad = ~np.isfinite(a) | (a < 100) | (a > 3000)
                if src.nodata is not None:
                    bad |= a == src.nodata
                a[bad] = np.nan
                o = np.full((512, 512), np.nan, np.float32)
                reproject(a, o, src_transform=src.transform, src_crs=src.crs, src_nodata=np.nan,
                          dst_transform=t, dst_crs="EPSG:3857", dst_nodata=np.nan, resampling=Resampling.bilinear)
                arrs.append(o)
        m = np.isfinite(arrs[0]) & np.isfinite(arrs[1])
        if m.sum() < 300:
            continue
        d = arrs[0][m] - arrs[1][m]
        lat = math.degrees(math.atan(math.sinh(((b[1] + b[3]) / 2) / R * math.pi)))
        lon = ((b[0] + b[2]) / 2) / R * 180
        rows.append((lat, lon, float(np.median(d)), int(m.sum())))
    if len(rows) < 4:
        log("geoid fit: not enough overlap tiles (%d), keeping" % len(rows), GEOID_SK)
        return GEOID_SK
    A = np.array([[1, la - 49.2, lo - 20.15] for la, lo, _, _ in rows])
    bvec = np.array([d for _, _, d, _ in rows])
    w = np.sqrt(np.array([n for _, _, _, n in rows], dtype=float))
    coef, *_ = np.linalg.lstsq(A * w[:, None], bvec * w, rcond=None)
    resid = bvec - A @ coef
    log("geoid fit on %d overlap tiles: N = %.3f %+.3f·dlat %+.3f·dlon, residuals max %.2f m" % (
        len(rows), coef[0], coef[1], coef[2], float(np.abs(resid).max())))
    _json.dump({"coef": [float(c) for c in coef], "tiles": len(rows), "max_resid": float(np.abs(resid).max())},
               open(_geoid_path, "w"), indent=1)
    return tuple(float(c) for c in coef)

SK_URL = ("https://inspirews.skgeodesy.sk/geoserver/el/ows?service=WCS&version=2.0.1&request=GetCoverage"
          "&CoverageId=el__EL.GridCoverage&subset=E({w:.0f},{e:.0f})&subset=N({s:.0f},{n:.0f})"
          "&scalefactor=0.25&format=image/tiff")
PL_URL = ("https://mapy.geoportal.gov.pl/wss/service/PZGIK/NMT/GRID1/WCS/DigitalTerrainModelFormatTIFF?SERVICE=WCS"
          "&VERSION=2.0.1&REQUEST=GetCoverage&COVERAGEID=DTM_PL-KRON86-NH_TIFF&FORMAT=image/tiff"
          "&SUBSET=x({w:.0f},{e:.0f})&SUBSET=y({s:.0f},{n:.0f})&SCALEFACTOR=0.2")


def tile_bounds_3857(z, x, y):
    s = 2 * R / 2 ** z
    return (x * s - R, R - (y + 1) * s, (x + 1) * s - R, R - y * s)


def tiles_for_bbox(z):
    S, W, N, E = BBOX
    n = 2 ** z

    def txy(lat, lon):
        lr = math.radians(lat)
        return int((lon + 180) / 360 * n), int((1 - math.log(math.tan(lr) + 1 / math.cos(lr)) / math.pi) / 2 * n)

    x0, y0 = txy(N, W)
    x1, y1 = txy(S, E)
    return [(x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]


def readable(path):
    try:
        with rasterio.open(path) as d:
            d.read(1)
        return True
    except Exception:
        return False


def download(country, x, y):
    path = os.path.join(LIDAR_DIR, f"{country}_{ZB}_{x}_{y}.tif")
    if os.path.exists(path):
        if os.path.getsize(path) <= 1000:
            return None
        if readable(path):
            return path
        os.remove(path)  # truncated download – fetch again
    b = tile_bounds_3857(ZB, x, y)
    m = 150  # metres margin (mercator)
    b = (b[0] - m, b[1] - m, b[2] + m, b[3] + m)
    if country == "sk":
        w, s, e, n = transform_bounds("EPSG:3857", "EPSG:3046", *b)
        url = SK_URL.format(w=w, s=s, e=e, n=n)
    else:
        w, s, e, n = transform_bounds("EPSG:3857", "EPSG:2180", *b)
        url = PL_URL.format(w=w, s=s, e=e, n=n)
    tmp = path + ".part"
    for attempt in range(3):
        r = subprocess.run(["curl", "-s", "--max-time", "300", "-A", USER_AGENT, "-o", tmp, "-w", "%{http_code}", url],
                           capture_output=True, text=True)
        code = r.stdout.strip()
        if code == "200" and os.path.exists(tmp) and open(tmp, "rb").read(4) in (b"II*\x00", b"MM\x00*", b"II+\x00") \
                and readable(tmp):
            os.replace(tmp, path)
            return path
        body = open(tmp, "rb").read(600).decode("utf8", "ignore") if os.path.exists(tmp) else ""
        if "does not intersect" in body or "outside" in body.lower():
            break
    # mark as empty so we don't retry
    open(path, "wb").close()
    if os.path.exists(tmp):
        os.remove(tmp)
    return None


def terrarium_mosaic():
    """AWS Terrarium z13 tiles as one array + its 3857 transform (fallback for gaps)."""
    files = [f for f in os.listdir(DEM_DIR) if f.endswith(".png")]
    xs = sorted({int(f.split("_")[1]) for f in files})
    ys = sorted({int(f.split("_")[2].split(".")[0]) for f in files})
    arr = np.full((len(ys) * 256, len(xs) * 256), np.nan, dtype=np.float32)
    for f in files:
        _, x, y = f[:-4].split("_")
        i, j = xs.index(int(x)), ys.index(int(y))
        a = np.asarray(Image.open(os.path.join(DEM_DIR, f)).convert("RGB"), dtype=np.float32)
        arr[j * 256:(j + 1) * 256, i * 256:(i + 1) * 256] = a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768
    b0 = tile_bounds_3857(13, xs[0], ys[0])
    b1 = tile_bounds_3857(13, xs[-1], ys[-1])
    return arr, from_bounds(b0[0], b1[1], b1[2], b0[3], arr.shape[1], arr.shape[0])


def geoid_sk(dst_t, w):
    idx = np.arange(w) + 0.5
    lon = (dst_t.c + idx * dst_t.a) / R * 180
    lat = np.degrees(np.arctan(np.sinh((dst_t.f + idx * dst_t.e) / R * np.pi)))
    c0, a, b = GEOID_SK
    return (c0 + a * (lat[:, None] - 49.2) + b * (lon[None, :] - 20.15)).astype(np.float32)


def dem_for_tile(x, y, fallback):
    b = tile_bounds_3857(ZB, x, y)
    res = (b[2] - b[0]) / PX
    W = PX + 2 * PAD
    dst_t = from_bounds(b[0] - PAD * res, b[1] - PAD * res, b[2] + PAD * res, b[3] + PAD * res, W, W)
    dem = np.full((W, W), np.nan, dtype=np.float32)
    for country in ("sk", "pl"):
        p = os.path.join(LIDAR_DIR, f"{country}_{ZB}_{x}_{y}.tif")
        if not os.path.exists(p) or os.path.getsize(p) < 1000:
            continue
        try:
            with rasterio.open(p) as src:
                arr = src.read(1).astype(np.float32)
                # invalid source pixels (0 = no data in the PL service, incl. seams between map
                # sheets; huge = SK nodata) must be masked BEFORE resampling, otherwise the
                # interpolation smears them into fake pits hundreds of metres deep
                bad = ~np.isfinite(arr) | (arr < 100) | (arr > 3000)
                if src.nodata is not None:
                    bad |= arr == src.nodata
                arr[bad] = np.nan
                tmp = np.full((W, W), np.nan, dtype=np.float32)
                reproject(arr, tmp, src_transform=src.transform, src_crs=src.crs, src_nodata=np.nan,
                          dst_transform=dst_t, dst_crs="EPSG:3857", dst_nodata=np.nan, resampling=Resampling.cubic_spline)
        except Exception as ex:
            log("  skip", p, ex)
            continue
        tmp[(tmp < 100) | (tmp > 3000)] = np.nan
        if country == "sk":
            tmp -= geoid_sk(dst_t, W)
        dem = np.where(np.isnan(dem), tmp, dem)
    lidar_share = 1 - np.isnan(dem).mean()
    # close small gaps (seams, single missing pixels) from the surrounding LIDAR data
    if np.isnan(dem).any() and lidar_share > 0.02:
        valid = ~np.isnan(dem)
        dem = fillnodata(np.where(valid, dem, 0).astype(np.float32), mask=valid.astype(np.uint8),
                         max_search_distance=max(8, W // 40), smoothing_iterations=0)
        dem[dem == 0] = np.nan
    if np.isnan(dem).any():
        farr, ft = fallback
        tmp = np.full((W, W), np.nan, dtype=np.float32)
        reproject(farr, tmp, src_transform=ft, src_crs="EPSG:3857", dst_transform=dst_t, dst_crs="EPSG:3857",
                  src_nodata=np.nan, dst_nodata=np.nan, resampling=Resampling.cubic)
        dem = np.where(np.isnan(dem), tmp, dem)
    return np.nan_to_num(dem, nan=float(np.nanmean(dem)) if not np.all(np.isnan(dem)) else 0), res, lidar_share


def smooth(a, passes=2):
    """Separable binomial blur (σ ≈ 1 px per pass) – removes resampling grid artefacts."""
    k = np.array([1, 4, 6, 4, 1], dtype=np.float32) / 16
    for _ in range(passes):
        p = np.pad(a, 2, mode="edge")
        a = sum(k[i] * p[i:i + a.shape[0], 2:-2] for i in range(5))
        p = np.pad(a, 2, mode="edge")
        a = sum(k[i] * p[2:-2, i:i + a.shape[1]] for i in range(5))
    return a


def shade(dem, res_merc, lat):
    """RGBA relief: multidirectional hillshade + slope darkening."""
    dem = smooth(dem.astype(np.float32), 2)
    ground = res_merc * math.cos(math.radians(lat))
    zf = 1.25
    dzdy, dzdx = np.gradient(dem * zf, ground)
    dzdy = -dzdy  # rows go south
    slope = np.arctan(np.hypot(dzdx, dzdy))
    aspect = np.arctan2(dzdy, -dzdx)
    alt = math.radians(42)
    hs = np.zeros_like(dem)
    for az, wgt in ((315, 0.55), (270, 0.2), (0, 0.15), (225, 0.1)):
        azr = math.radians(360 - az + 90)
        hs += wgt * (math.sin(alt) * np.cos(slope) + math.cos(alt) * np.sin(slope) * np.cos(azr - aspect))
    hs = np.clip(hs, 0, 1)
    flat = math.sin(alt)
    d = hs - flat
    shadow = np.clip(-d / flat, 0, 1) ** 0.85 * 0.68
    light = np.clip(d / (1 - flat), 0, 1) ** 0.9 * 0.5
    slope_deg = np.degrees(np.arctan(np.hypot(dzdx, dzdy) / zf))
    steep = np.clip((slope_deg - 28) / 30, 0, 1) ** 1.2 * 0.4
    a_d = np.clip(1 - (1 - shadow) * (1 - steep), 0, 0.8)
    a_w = light * (1 - steep)
    out_a = a_d + a_w * (1 - a_d)
    dark = np.array([60, 64, 78], dtype=np.float32)  # cool granite-slate shadows
    with np.errstate(invalid="ignore", divide="ignore"):
        rgb = (dark[None, None, :] * a_d[..., None] + 255 * (a_w * (1 - a_d))[..., None]) / out_a[..., None]
    rgb = np.nan_to_num(rgb, nan=255)
    rgba = np.dstack([rgb, out_a * 255]).clip(0, 255).astype(np.uint8)
    return rgba


def save_tile(img, z, x, y):
    d = os.path.join(TILE_DIR, str(z), str(x))
    os.makedirs(d, exist_ok=True)
    img.save(os.path.join(d, f"{y}.webp"), "WEBP", quality=72, method=4)


_FALLBACK = None


def render_tile(t):
    """Worker: render one z13 tile into z15/z14/z13 relief tiles; returns its z13 thumbnail."""
    global _FALLBACK
    if _FALLBACK is None:
        _FALLBACK = terrarium_mosaic()
    x, y = t
    dem, res, share = dem_for_tile(x, y, _FALLBACK)
    b = tile_bounds_3857(ZB, x, y)
    lat = math.degrees(math.atan(math.sinh(((b[1] + b[3]) / 2) / R * math.pi)))
    img = Image.fromarray(shade(dem, res, lat)[PAD:-PAD, PAD:-PAD])
    for z, k in ((15, 4), (14, 2), (13, 1)):
        lvl = img if z == 15 else img.resize((256 * k, 256 * k), Image.LANCZOS)
        for dx in range(k):
            for dy in range(k):
                save_tile(lvl.crop((dx * 256, dy * 256, (dx + 1) * 256, (dy + 1) * 256)), z, x * k + dx, y * k + dy)
    return (x, y), share, img.resize((256, 256), Image.LANCZOS)


def main():
    os.makedirs(LIDAR_DIR, exist_ok=True)
    tiles = tiles_for_bbox(ZB)
    log("z13 tiles:", len(tiles))
    jobs = [(c, x, y) for (x, y) in tiles for c in ("sk", "pl")]
    done = 0
    with cf.ThreadPoolExecutor(max_workers=4) as ex:
        for _ in ex.map(lambda j: download(*j), jobs):
            done += 1
            if done % 20 == 0:
                log("downloaded %d/%d" % (done, len(jobs)))
    if "--download-only" in sys.argv:
        return

    global GEOID_SK
    GEOID_SK = fit_geoid()
    if os.path.exists(TILE_DIR):
        shutil.rmtree(TILE_DIR)
    z13 = {}
    shares = []
    with cf.ProcessPoolExecutor(max_workers=max(2, (os.cpu_count() or 4) - 1)) as ex:
        for i, (key, share, small) in enumerate(ex.map(render_tile, tiles)):
            shares.append(share)
            z13[key] = small
            if (i + 1) % 10 == 0:
                log("rendered %d/%d" % (i + 1, len(tiles)))
    # z12, z11 from the z13 images
    for z in (12, 11):
        f = 2 ** (13 - z)
        parents = {(x // f, y // f) for (x, y) in z13}
        for (px, py) in parents:
            canvas = Image.new("RGBA", (256 * f, 256 * f), (0, 0, 0, 0))
            for dx in range(f):
                for dy in range(f):
                    t = z13.get((px * f + dx, py * f + dy))
                    if t is not None:
                        canvas.paste(t, (dx * 256, dy * 256))
            save_tile(canvas.resize((256, 256), Image.LANCZOS), z, px, py)
    total = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(TILE_DIR) for f in fs)
    count = sum(len(fs) for _, _, fs in os.walk(TILE_DIR))
    log("relief tiles: %d files, %.1f MB, LIDAR coverage %.0f%%" % (count, total / 1e6, 100 * np.mean(shares)))


if __name__ == "__main__":
    main()
