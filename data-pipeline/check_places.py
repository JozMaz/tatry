"""Completeness check: must-have places of the whole Tatras exist, have sane elevations, and the
summits that have a trail are reachable (POI within a few metres of a trail).

Usage: .venv/bin/python -I check_places.py   (exit code 1 if something essential is missing)
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import OUT_DIR, log, norm_name  # noqa: E402

# (name, type, expected elevation or None, should have a trail on the summit)
MUST = [
    # Western Tatras – SK
    ("Bystrá", "peak", 2248, True), ("Baníkov", "peak", 2178, True), ("Baranec", "peak", 2185, True),
    ("Jakubina", "peak", 2194, True), ("Klin", "peak", 2173, False), ("Plačlivé", "peak", 2125, True),
    ("Ostrý Roháč", "peak", 2088, True), ("Volovec", "peak", 2063, True), ("Salatín", "peak", 2048, True),
    ("Brestová", "peak", 1903, True), ("Sivý vrch", "peak", 1805, True), ("Osobitá", "peak", 1687, False),
    ("Hrubá kopa", "peak", 2166, True), ("Tri kopy", "peak", 2136, True), ("Pachoľa", "peak", 2167, False),
    # Western Tatras – PL
    ("Giewont", "peak", 1895, True), ("Kondracka Kopa", "peak", 2005, True), ("Krzesanica", "peak", 2122, True),
    ("Ciemniak", "peak", 2096, True), ("Małołączniak", "peak", 2096, True), ("Starorobociański Wierch", "peak", 2176, True),
    ("Jarząbczy Wierch", "peak", 2137, True), ("Kominiarski Wierch", "peak", 1829, False), ("Kasprowy Wierch", "peak", 1987, True),
    # High / Belianske Tatras
    ("Gerlachovský štít", "peak", 2655, True), ("Lomnický štít", "peak", 2634, True), ("Rysy", "peak", 2503, True),
    ("Kriváň", "peak", 2494, True), ("Ľadový štít", "peak", 2627, True), ("Havran", "peak", 2152, False),
    ("Świnica", "peak", 2301, True), ("Kozi Wierch", "peak", 2291, True),
    # huts
    ("Žiarska chata", "hut", None, False), ("Ťatliakova chata", "hut", None, False),
    ("Hala Kondratowa", "hut", None, False), ("Schronisko PTTK na Hali Ornak", "hut", None, False),
    ("Schronisko PTTK na Polanie Chochołowskiej", "hut", None, False), ("Chata pod Rysmi", "hut", None, False),
    ("Téryho chata", "hut", None, False), ("Murowaniec", "hut", None, False),
    # lakes
    ("Smreczyński Staw", "lake", None, False), ("Štrbské pleso", "lake", None, False), ("Morskie Oko", "lake", None, False),
]

pois = [f["properties"] | {"lon": f["geometry"]["coordinates"][0], "lat": f["geometry"]["coordinates"][1]}
        for f in json.load(open(os.path.join(OUT_DIR, "pois.geojson")))["features"]]
problems = []
for name, typ, ele, trail in MUST:
    key = norm_name(name)
    hits = [p for p in pois if p["type"] == typ and (key in norm_name(p.get("name", "")) or any(key in norm_name(v) for v in (p.get("names") or {}).values()))]
    if not hits:
        problems.append("MISSING %s %s" % (typ, name))
        continue
    # same names exist in several places (two Volovec, two Hrubá kopa…): take the one matching the elevation
    p = min(hits, key=lambda p: abs((p.get("ele") or 0) - ele)) if ele else max(hits, key=lambda p: p.get("ele") or 0)
    note = ""
    if ele and p.get("ele") and abs(p["ele"] - ele) > 15:
        problems.append("ELEVATION %s: %s m (expected ~%d)" % (name, p["ele"], ele))
    if trail and (p.get("trail") is None or p["trail"] > 40):
        problems.append("NO TRAIL near summit %s (nearest %s m)" % (name, p.get("trail")))
    log("ok  %-40s %-6s %6s m  trail %s m" % (p.get("name", "")[:40], typ, p.get("ele"), p.get("trail")))
log("\n".join(problems) if problems else "all must-have places OK")
sys.exit(1 if any(p.startswith("MISSING") for p in problems) else 0)
