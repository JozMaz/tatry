"""Colour balancing of the Polish orthophoto (GUGiK) so its sheets match each other and the Slovak one.

Why: the GUGiK mosaic over the Tatras is assembled from 1:5000 sheets (1.875' x 1.25', geographic
grid from 48 N / 18 E) taken on different flights – a bluish hazy one, an olive one, … – so the
satellite map showed hard rectangles. The Slovak ZBGIS mosaic is uniform and overlaps the Polish
data along the border (the same ground in both images), which gives an absolute colour reference.

How (radiometric block adjustment, per channel, v' = g·v + o for every sheet):
- every pair of neighbouring sheets: thin strips right at the shared edge (~25 m on each side, i.e.
  the same ground) must have the same spread and median after correction – sheets of one flight end
  up with the same correction, sheets of different flights are pulled together;
- sheets overlapping the Slovak orthophoto: the overlap pixels must match the Slovak ones (anchors
  the whole Polish side to the Slovak colours);
- gains are solved first in log space (a joint shrinking of contrast cannot fake a match), then
  offsets; a weak pull towards identity keeps unconstrained sheets unchanged;
- what is left at a seam (flights differ depending on terrain – shadows) is feathered: a smooth
  offset ramp on both sides instead of a hard step.
Output ios/Tatry/Resources/sat_pl_balance.json; the app applies it to every GUGiK tile it loads
(SatelliteImagery.swift).

Input: cache/sat/mosaic_z14.npz from sat_fetch.py.
Usage: .venv/bin/python -I sat_balance.py [--preview out.png] [--debug]
"""
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "ios", "Tatry", "Resources", "sat_pl_balance.json")

LON0, LAT0 = 18.0, 48.0
DLON, DLAT = 1.875 / 60, 1.25 / 60
EDGE_W = 4              # px at z14 on each side of a sheet edge (~25 m on the ground)
QS = np.arange(5, 96, 5)
W_EDGE, W_ANCHOR, W_REG = 3.0, 0.3, 0.02
SAME_FLIGHT_STEP, SAME_FLIGHT_BOOST = 3.0, 20.0   # mean colour step at the edge [0-255]
RAMP = 0.45             # seam feathering reaches this fraction of a sheet (~1 km)


def main():
    m = np.load(os.path.join(HERE, "cache", "sat", "mosaic_z14.npz"))
    z, x0, y0 = int(m["z"]), int(m["x0"]), int(m["y0"])
    pl = m["pl"].astype(np.float32)
    sk = m["sk"].astype(np.float32)
    ok = m["pl_ok"]
    sk_ok = m["sk_ok"]
    H, W = ok.shape
    n = 2 ** z * 256

    def lon_of(px):
        return (x0 * 256 + px + 0.5) / n * 360 - 180

    def lat_of(py):
        t = math.pi * (1 - 2 * (y0 * 256 + py + 0.5) / n)
        return math.degrees(math.atan(math.sinh(t)))

    def px_of_lon(lon):
        return (lon + 180) / 360 * n - x0 * 256

    def py_of_lat(lat):
        return (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n - y0 * 256

    ci = np.array([math.floor((lon_of(x) - LON0) / DLON) for x in range(W)])
    cj = np.array([math.floor((lat_of(y) - LAT0) / DLAT) for y in range(H)])
    cell_px = {}
    for j in np.unique(cj):
        rows = cj == j
        for i in np.unique(ci):
            cnt = int(ok[np.ix_(rows, ci == i)].sum())
            if cnt > 2000:
                cell_px[(int(i), int(j))] = cnt
    cells = sorted(cell_px)
    index = {c: k for k, c in enumerate(cells)}
    N = len(cells)
    print("sheets with Polish imagery:", N)

    def edge_samples(a, b):
        """Mirrored thin strips on both sides of the shared edge of sheets a and b."""
        (ia, ja), (ib, jb) = a, b
        if ja == jb:   # vertical edge; first = west
            k = int(math.floor(px_of_lon(LON0 + max(ia, ib) * DLON)))
            rows = np.where(cj == ja)[0]
            first, second = (a, b) if ia < ib else (b, a)
            A = lambda d: (rows, np.full(len(rows), k - 1 - d))
            B = lambda d: (rows, np.full(len(rows), k + 1 + d))
        else:          # horizontal edge; first = north (smaller py)
            k = int(math.floor(py_of_lat(LAT0 + max(ja, jb) * DLAT)))
            cols = np.where(ci == ia)[0]
            first, second = (a, b) if ja > jb else (b, a)
            A = lambda d: (np.full(len(cols), k - 1 - d), cols)
            B = lambda d: (np.full(len(cols), k + 1 + d), cols)
        sa, sb, steps = [], [], []
        for d in range(EDGE_W):
            ia_, ib_ = A(d), B(d)
            if ia_[0].min() < 0 or ib_[0].max() >= H or ia_[1].min() < 0 or ib_[1].max() >= W:
                return None
            v = ok[ia_] & ok[ib_]
            sa.append(pl[ia_][v])
            sb.append(pl[ib_][v])
            if d == 0:
                steps = (pl[ib_] - pl[ia_])[v]
        sa, sb = np.concatenate(sa), np.concatenate(sb)
        if len(sa) < 150:
            return None
        return first, second, sa, sb, np.abs(steps.mean(axis=0))

    edges = []
    for (i, j) in cells:
        for nb in ((i + 1, j), (i, j + 1)):
            if nb in cell_px:
                e = edge_samples((i, j), nb)
                if e is not None:
                    edges.append(e)
    print("sheet edges with data on both sides:", len(edges))

    cell_mask = np.full((H, W), -1, np.int32)
    for (i, j), k in index.items():
        cell_mask[np.ix_(cj == j, ci == i)] = k
    cell_mask[~ok] = -1
    overlap = ok & sk_ok
    anchors = []
    for k in range(N):
        sel = overlap & (cell_mask == k)
        if sel.sum() > 1500:
            anchors.append((k, pl[sel], sk[sel]))
    print("sheets anchored to the Slovak orthophoto:", len(anchors))

    # two linear least-squares problems per channel (no shrinking of contrast possible):
    #   1. log-gains from robust spreads:  log g_a + log s_a = log g_b + log s_b,  anchors fix the level
    #   2. offsets with the gains known:   g_a·c_a + o_a = g_b·c_b + o_b
    def centre(v):
        return np.median(v)

    def spread(v):
        lo, hi = np.percentile(v, [15, 85])
        return max(hi - lo, 4.0)

    def edge_w(sa, step):
        # an edge without a colour step lies inside one flight: the two sheets must get the same
        # correction (near-hard constraint). Across a real seam the measured ratio depends on the
        # terrain at that edge, so those constraints are softer – loops of seams are not consistent.
        same_flight = step.max() < SAME_FLIGHT_STEP
        return W_EDGE * math.sqrt(len(sa) / 1000) * (SAME_FLIGHT_BOOST if same_flight else 1.0)

    result = np.zeros((N, 3, 2))
    for ch in range(3):
        def solve(eqs):
            A = np.zeros((len(eqs), N))
            b = np.zeros(len(eqs))
            for r, (coef, val, w) in enumerate(eqs):
                for col, v in coef.items():
                    A[r, col] += v * w
                b[r] = val * w
            return np.linalg.lstsq(A, b, rcond=None)[0]

        eqs = []
        for first, second, sa, sb, st in edges:
            a, b = index[first], index[second]
            eqs.append(({a: 1, b: -1}, math.log(spread(sb[:, ch])) - math.log(spread(sa[:, ch])), edge_w(sa, st)))
        for k, p, s in anchors:
            w = W_ANCHOR * math.sqrt(len(p) / 10000)
            eqs.append(({k: 1}, math.log(spread(s[:, ch])) - math.log(spread(p[:, ch])), w))
        for k in range(N):
            eqs.append(({k: 1}, 0.0, W_REG))
        gains = np.exp(np.clip(solve(eqs), math.log(0.5), math.log(2.0)))

        eqs = []
        for first, second, sa, sb, st in edges:
            a, b = index[first], index[second]
            eqs.append(({a: 1, b: -1}, gains[b] * centre(sb[:, ch]) - gains[a] * centre(sa[:, ch]), edge_w(sa, st)))
        for k, p, s in anchors:
            w = W_ANCHOR * math.sqrt(len(p) / 10000)
            eqs.append(({k: 1}, centre(s[:, ch]) - gains[k] * centre(p[:, ch]), w))
        for k in range(N):
            eqs.append(({k: 1}, 0.0, W_REG))
        result[:, ch, 0] = gains
        result[:, ch, 1] = solve(eqs)

    def corrected(k, v):
        return v * result[k, :, 0] + result[k, :, 1]

    before = [e[4].max() for e in edges]
    after = []
    for first, second, sa, sb, _ in edges:
        a, b = index[first], index[second]
        after.append(np.abs(np.median(corrected(a, sa), axis=0) - np.median(corrected(b, sb), axis=0)).max())
    print("edge colour step (max channel): before median %.1f / p90 %.1f / max %.1f; after median %.1f / p90 %.1f / max %.1f" % (
        np.median(before), np.percentile(before, 90), max(before), np.median(after), np.percentile(after, 90), max(after)))
    # feathering: what is left at a seam (terrain-dependent differences between flights, e.g. a slope
    # in shadow on one flight and in sun on the other) is spread as a smooth ramp over RAMP of the sheet
    # on both sides, so no hard step remains: half of the difference on each side, fading to zero.
    ramps = np.zeros((N, 4, 3))      # sides: west, east, south, north
    for first, second, sa, sb, _ in edges:
        a, b = index[first], index[second]
        delta = np.median(corrected(b, sb), axis=0) - np.median(corrected(a, sa), axis=0)
        side_a, side_b = (1, 0) if first[1] == second[1] else (2, 3)   # west|east or north|south
        ramps[a, side_a] += delta / 2
        ramps[b, side_b] -= delta / 2

    if "--edge" in sys.argv:
        want = sys.argv[sys.argv.index("--edge") + 1]
        for first, second, sa, sb, st in edges:
            if ("%s-%s" % (first, second)).replace(" ", "") == want.replace(" ", ""):
                a, b = index[first], index[second]
                print("edge", want, "n", len(sa), "spread a", [spread(sa[:, c]) for c in range(3)], "b", [spread(sb[:, c]) for c in range(3)])
                print("  centre a", [centre(sa[:, c]) for c in range(3)], "b", [centre(sb[:, c]) for c in range(3)])
                print("  gains a", result[a, :, 0], "b", result[b, :, 0], "off a", result[a, :, 1], "b", result[b, :, 1])
    if "--debug" in sys.argv:
        for (first, second, _, _, st), aft in zip(edges, after):
            print("  edge %s-%s step before %s after %.1f" % (first, second, np.round(st, 1), aft))
        for k, c in enumerate(cells):
            print("  sheet %s gain %s offset %s" % (c, np.round(result[k, :, 0], 2), np.round(result[k, :, 1], 1)))

    i_min, i_max = min(c[0] for c in cells), max(c[0] for c in cells)
    j_min, j_max = min(c[1] for c in cells), max(c[1] for c in cells)
    out = {
        "about": "GUGiK orthophoto colour balance per 1:5000 sheet: v' = g*v + o per channel (data-pipeline/sat_balance.py)",
        "lon0": LON0 + i_min * DLON, "lat0": LAT0 + j_min * DLAT, "dlon": DLON, "dlat": DLAT,
        "cols": i_max - i_min + 1, "rows": j_max - j_min + 1,
        # row-major from the south-west sheet; index into transforms or -1 (leave as is)
        "cells": [index.get((i, j), -1) for j in range(j_min, j_max + 1) for i in range(i_min, i_max + 1)],
        "transforms": [[round(float(result[k, ch, c]), 4) for ch in range(3) for c in range(2)] for k in range(N)],
        # per sheet: offsets at its west, east, south, north edge (r, g, b each), fading out over `ramp`
        # of the sheet with smoothstep
        "ramp": RAMP,
        "ramps": [[round(float(v), 1) for v in ramps[k].ravel()] for k in range(N)],
    }
    with open(OUT, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    print("wrote", os.path.relpath(OUT, HERE), os.path.getsize(OUT), "bytes")

    if "--preview" in sys.argv:
        from PIL import Image
        path = sys.argv[sys.argv.index("--preview") + 1]
        cor = pl.copy()
        fx = np.array([(lon_of(x) - LON0) / DLON for x in range(W)]) - ci
        fy = np.array([(lat_of(y) - LAT0) / DLAT for y in range(H)]) - cj
        FX, FY = np.meshgrid(fx, fy)

        def fade(d):
            t = np.clip(d / RAMP, 0, 1)
            return 1 - t * t * (3 - 2 * t)
        for k in range(N):
            sel = cell_mask == k
            v = corrected(k, cor[sel])
            if "--no-ramps" not in sys.argv:
                fxs, fys = FX[sel], FY[sel]
                for side, d in enumerate((fxs, 1 - fxs, fys, 1 - fys)):
                    v += fade(d)[:, None] * ramps[k, side][None, :]
            cor[sel] = v
        cor = np.clip(cor, 0, 255)

        def comp(img):
            o = np.full((H, W, 3), 255, np.float32)
            o[ok] = img[ok]
            o[sk_ok] = sk[sk_ok]
            return o.astype(np.uint8)
        both = np.concatenate([comp(pl), np.full((20, W, 3), 255, np.uint8), comp(cor)])
        Image.fromarray(both).resize((W // 4, both.shape[0] // 4)).save(path)
        if "--crop" in sys.argv:   # lat,lon of a detail to compare at full z14 resolution
            lat, lon = map(float, sys.argv[sys.argv.index("--crop") + 1].split(","))
            cx, cy = int(px_of_lon(lon)), int(py_of_lat(lat))
            box = (max(cx - 400, 0), max(cy - 300, 0))
            a = comp(pl)[box[1]:box[1] + 600, box[0]:box[0] + 800]
            b = comp(cor)[box[1]:box[1] + 600, box[0]:box[0] + 800]
            Image.fromarray(np.concatenate([a, np.full((10, a.shape[1], 3), 255, np.uint8), b])).save(
                path.replace(".png", "_crop.png"))
        print("preview", path)


if __name__ == "__main__":
    main()
