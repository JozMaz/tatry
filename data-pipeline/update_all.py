"""Run the whole data pipeline in order (fresh data from every source + all checks).

Usage: .venv/bin/python -I -u update_all.py [--from STEP]
Steps: osm dem names photos official bdot lidar check demgrid build closures idmap places terrain slope eaws avalanche labels areas glyphs clip satfetch satbal
Log goes to stdout; a step marked critical stops the run when it fails.
"""
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PY = os.path.join(HERE, ".venv", "bin", "python")
RES = os.path.join(HERE, "..", "ios", "Tatry", "Resources")

STEPS = [
    ("osm", ["fetch_osm.py", "--refresh"], True),
    ("dem", ["fetch_dem.py"], True),
    ("names", ["fetch_names.py", "--refresh"], False),
    ("photos", ["fetch_photos.py", "--refresh"], False),   # Commons photos + author/licence
    ("official", ["fetch_official.py", "--refresh"], False),
    ("bdot", ["bdot_paths.py"], False),
    ("lidar", ["lidar.py"], True),
    ("check", ["check_dem.py"], True),
    ("demgrid", ["dem_grid.py"], True),        # LIDAR elevation grid for trail profiles / ascents
    ("build", ["build.py"], True),
    ("closures", ["export_closures.py"], False),   # closure calendar for the server's notifications
    ("idmap", ["idmap.py", os.path.join(HERE, "cache", "segments.prev.geojson")], False),
    ("places", ["check_places.py"], False),
    ("terrain", ["terrain_detail.py"], True),
    ("slope", ["slope.py"], False),
    ("eaws", ["fetch_eaws_regions.py", "--refresh"], False),   # avalanche warning regions (EAWS, CC0)
    ("avalanche", ["avalanche_terrain.py"], False),            # steep terrain × aspect × region for the avalanche layer
    ("labels", ["terrain_label_lines.py"], False),             # direction to write valley / gully / stream names in
    ("areas", ["terrain_areas.py"], False),                    # area of each gully (shown when tapped)
    ("glyphs", ["glyphs.py"], False),
    ("clip", ["clip_tiles.py"], False),       # only the Tatras: drop tiles outside the outline
    ("satfetch", ["sat_fetch.py", "14", "--refresh"], False),   # orthophotos PL + SK (z14) for the balance
    ("satbal", ["sat_balance.py"], False),    # colour balance of the Polish orthophoto sheets
]


def main():
    start = sys.argv[sys.argv.index("--from") + 1] if "--from" in sys.argv else None
    active = start is None
    for name, args, critical in STEPS:
        if not active:
            active = name == start
            if not active:
                continue
        if name == "build":
            seg = os.path.join(RES, "segments.geojson")
            if os.path.exists(seg):
                shutil.copy(seg, os.path.join(HERE, "cache", "segments.prev.geojson"))
        t0 = time.time()
        print("=== %s: %s" % (name, " ".join(args)), flush=True)
        r = subprocess.run([PY, "-I", "-u"] + args, cwd=HERE, capture_output=True, text=True)
        lines = [l for l in (r.stdout + r.stderr).splitlines() if "NotOpenSSLWarning" not in l and "warnings.warn" not in l]
        for l in lines[-25:]:
            print("   ", l, flush=True)
        print("=== %s %s in %.0f s" % (name, "OK" if r.returncode == 0 else "FAILED (%d)" % r.returncode, time.time() - t0), flush=True)
        if r.returncode != 0 and critical:
            print("!!! stopping: critical step failed", flush=True)
            sys.exit(1)


if __name__ == "__main__":
    main()
