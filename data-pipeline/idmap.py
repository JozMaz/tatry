"""Map segment IDs of the previous dataset to the new one (so saved hikes survive data updates).

Usage: .venv/bin/python -I idmap.py cache/segments.prev.geojson
Merges into ../ios/Tatry/Resources/id_map.json  {old_id: [new_id, ...]}
"""
import json
import os
import sys

from shapely.geometry import LineString
from shapely.strtree import STRtree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import OUT_DIR, log, to_xy  # noqa: E402

prev = json.load(open(sys.argv[1]))["features"]
new = json.load(open(os.path.join(OUT_DIR, "segments.geojson")))["features"]
new_ids = {f["properties"]["id"] for f in new}
lines = [LineString([to_xy(*c) for c in f["geometry"]["coordinates"]]) for f in new]
tree = STRtree(lines)
path = os.path.join(OUT_DIR, "id_map.json")
idmap = json.load(open(path)) if os.path.exists(path) else {}
mapped = unmapped = 0
for f in prev:
    oid = f["properties"]["id"]
    if oid in new_ids:
        continue
    old = LineString([to_xy(*c) for c in f["geometry"]["coordinates"]])
    zone = old.buffer(6)
    hits = []
    for i in tree.query(zone):
        cand = lines[int(i)]
        if cand.length > 0 and cand.intersection(zone).length / cand.length >= 0.6:
            hits.append(new[int(i)]["properties"]["id"])
    if hits:
        idmap[oid] = hits
        mapped += 1
    else:
        unmapped += 1
# resolve chains (old → older mappings pointing to ids that changed again)
for k, v in list(idmap.items()):
    out, stack, seen = [], list(v), set()
    while stack:
        x = stack.pop()
        if x in seen:
            continue
        seen.add(x)
        if x in new_ids:
            out.append(x)
        elif x in idmap:
            stack.extend(idmap[x])
    idmap[k] = sorted(set(out))
json.dump(idmap, open(path, "w"), separators=(",", ":"))
log("id_map: %d remapped, %d without successor, %d total entries" % (mapped, unmapped, len(idmap)))
