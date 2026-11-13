"""Build the app dataset: trail segments (junction-to-junction) + POIs.

Usage: .venv/bin/python -I build.py
Inputs : cache/osm_*.json, cache/dem/*.png, optional cache/extra_pois.json (fetch_names.py),
         optional cache/extra_paths.json (fetch_extra_paths.py)
Outputs: ../ios/Tatry/Resources/{segments,pois}.geojson, meta.json; report.md; cache/preview.png
"""
import datetime
import hashlib
import math
import os
import re
import sys
from collections import defaultdict
from difflib import SequenceMatcher

from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import linemerge, polygonize, unary_union
from shapely.strtree import STRtree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import (  # noqa: E402
    BBOX, CACHE, HERE, OUT_DIR, cache_path, haversine, line_length, load_json, log,
    norm_name, parse_ele, save_json, to_lonlat, to_xy,
)
import dem  # noqa: E402

# --------------------------------------------------------------------------------------
# Load
# --------------------------------------------------------------------------------------
paths_raw = load_json(cache_path("osm_paths.json"))["elements"]
routes_raw = load_json(cache_path("osm_routes.json"))["elements"]
pois_raw = load_json(cache_path("osm_pois.json"))["elements"]
border_raw = load_json(cache_path("osm_border.json"))["elements"]
parks_raw = load_json(cache_path("osm_parks.json"))["elements"]

warnings = []

# --------------------------------------------------------------------------------------
# Country polygon (PL side) and national parks
# --------------------------------------------------------------------------------------
S, W, N, E = BBOX
bbox_xy = box(*to_xy(W - 0.05, S - 0.05), *to_xy(E + 0.05, N + 0.05))


def ring_lines(elements):
    lines = []
    for el in elements:
        geoms = []
        if el["type"] == "way" and el.get("geometry"):
            geoms.append(el["geometry"])
        for m in el.get("members", []) or []:
            if m.get("type") == "way" and m.get("geometry"):
                geoms.append(m["geometry"])
        for g in geoms:
            pts = [to_xy(p["lon"], p["lat"]) for p in g if p]
            if len(pts) >= 2:
                lines.append(LineString(pts))
    return lines


border_line = linemerge(unary_union(ring_lines(border_raw)))
pl_poly = None
try:
    # Split the exact bbox by the state border (border ways extend past the bbox edges)
    split_box = box(*to_xy(W, S), *to_xy(E, N))
    parts = list(polygonize(unary_union([border_line, split_box.exterior])))
    parts = [p for p in parts if p.representative_point().within(split_box)]
    pl_probe = Point(*to_xy(19.985, 49.275))  # Kuźnice – certainly Poland
    for p in parts:
        if p.contains(pl_probe) and p.area < split_box.area * 0.9:
            pl_poly = p
            break
    log("country split: %d parts, PL share %.0f%%" % (len(parts), 100 * (pl_poly.area / split_box.area if pl_poly else 0)))
except Exception as e:  # noqa
    warnings.append("country split failed: %s" % e)
if pl_poly is None:
    warnings.append("PL polygon not found, all features tagged SK")


def country_of(x, y):
    if pl_poly is not None and pl_poly.contains(Point(x, y)):
        return "PL"
    return "SK"


park_polys = []
for rel in parks_raw:
    polys = list(polygonize(unary_union(ring_lines([rel]))))
    if polys:
        park_polys.append(unary_union(polys))
        log("park", rel.get("tags", {}).get("name"), "area km2 %.0f" % (park_polys[-1].area / 1e6))
park_area = unary_union(park_polys).buffer(300) if park_polys else bbox_xy
if not park_polys:
    warnings.append("no national park polygons – keeping everything in bbox")


def tatry_outline_of(polys):
    """The map shows only the Tatras: outer outline of TANAP + TPN (enclaves filled), +500 m so the
    trailhead villages at the edge (Ždiar, Tatranská Štrba, Kuźnice …) stay on the map; smoothed."""
    if not polys:
        return bbox_xy
    parts = [Polygon(p.exterior) for g in polys for p in getattr(g, "geoms", [g])]
    o = unary_union(parts).buffer(800, resolution=8).buffer(-300, resolution=8)
    gs = sorted(getattr(o, "geoms", [o]), key=lambda p: -p.area)
    keep = [gs[0]] + [p for p in gs[1:] if p.area > 1e6]          # drop tiny park exclaves
    return unary_union([Polygon(p.exterior) for p in keep]).simplify(15)


tatry_outline = tatry_outline_of(park_polys)
log("Tatry outline: %.0f km2" % (tatry_outline.area / 1e6))

# --------------------------------------------------------------------------------------
# Hiking routes -> colours per way
# --------------------------------------------------------------------------------------
COLOR_WORDS = {
    "red": "red", "blue": "blue", "green": "green", "yellow": "yellow", "black": "black",
    "czerwony": "red", "niebieski": "blue", "zielony": "green", "żółty": "yellow", "czarny": "black",
    "#ff0000": "red", "#0000ff": "blue", "#008000": "green", "#00ff00": "green", "#ffff00": "yellow",
    "#000000": "black",
}


def route_color(t):
    sym = t.get("osmc:symbol", "")
    if sym:
        c = sym.split(":")[0].strip().lower()
        if c in COLOR_WORDS:
            return COLOR_WORDS[c]
    return COLOR_WORDS.get(t.get("colour", "").strip().lower())


way_colors = defaultdict(set)
way_routes = defaultdict(set)
route_count = 0
for r in routes_raw:
    t = r.get("tags", {})
    if t.get("route") not in ("hiking", "foot"):
        continue
    col = route_color(t)
    rname = t.get("name") or t.get("ref") or ""
    route_count += 1
    for m in r.get("members", []):
        if m["type"] != "way":
            continue
        if col:
            way_colors[m["ref"]].add(col)
        if rname:
            way_routes[m["ref"]].add(rname)

# Verified manual corrections (fixes.json) – each one cites its evidence
fixes_path = os.path.join(HERE, "fixes.json")
applied_fixes = []
if os.path.exists(fixes_path):
    for fx in load_json(fixes_path).get("trail_colors", []):
        for c in fx.get("add_colors", []):
            way_colors[fx["way"]].add(c)
        if fx.get("route"):
            way_routes[fx["way"]].add(fx["route"])
        applied_fixes.append(fx)

# --------------------------------------------------------------------------------------
# POIs (OSM)
# --------------------------------------------------------------------------------------
LAKE_EXCLUDE = {"river", "canal", "stream", "wastewater", "basin", "reservoir", "ditch", "fountain", "pool"}


def poi_type(t):
    nat = t.get("natural")
    if nat == "peak":
        return "peak"
    if nat == "saddle" or t.get("mountain_pass") == "yes":
        return "saddle"
    if nat == "water":
        return None if t.get("water") in LAKE_EXCLUDE else "lake"
    tour = t.get("tourism")
    if tour in ("alpine_hut", "wilderness_hut") or t.get("amenity") == "shelter":
        return "hut"
    if tour in ("chalet", "hostel", "hotel"):
        name = norm_name(t.get("name", ""))
        if any(k in name for k in ("chata", "schronisko", "utulna", "chalupa", "bivak", "chatka")):
            return "hut"
        return None
    if tour == "viewpoint":
        return "viewpoint" if t.get("name") else None
    if tour == "information" and t.get("information") == "guidepost":
        return "guidepost"
    if t.get("waterway") == "waterfall":
        return "waterfall" if t.get("name") else None
    if nat == "cave_entrance":
        return "cave"
    if t.get("aerialway") == "station":
        return "cablecar" if t.get("name") else None
    if t.get("railway") in ("station", "halt"):
        return "station" if t.get("name") else None
    if nat == "spring" or t.get("amenity") == "drinking_water":
        return "spring"
    if t.get("emergency") in ("mountain_rescue", "rescue_station", "phone") or t.get("amenity") == "mountain_rescue":
        return "rescue"
    return None


NAME_KEYS = ["name:sk", "name:pl", "name:cs", "name:hu", "name:de", "name:en", "alt_name", "old_name", "loc_name"]

pois = []
poi_node_ids = {}
for el in pois_raw:
    t = el.get("tags", {})
    typ = poi_type(t)
    if not typ:
        continue
    lat = el.get("lat") or (el.get("center") or {}).get("lat")
    lon = el.get("lon") or (el.get("center") or {}).get("lon")
    if lat is None:
        continue
    if not (S <= lat <= N and W <= lon <= E):
        continue
    name = t.get("name") or t.get("name:sk") or t.get("name:pl")
    if typ == "peak" and not name and not parse_ele(t.get("ele")):
        continue
    if typ in ("lake", "hut", "cave") and not name:
        continue
    # unnamed springs / rescue points keep an empty name – the app shows the (localized) type
    pid = el["type"][0] + str(el["id"])
    names = {k.replace("name:", ""): t[k] for k in NAME_KEYS if t.get(k) and t.get(k) != name}
    p = {
        "id": pid, "type": typ, "name": name or "", "names": names,
        "ele": parse_ele(t.get("ele")), "lat": lat, "lon": lon,
        "src": ["osm"], "wikidata": t.get("wikidata"), "wikipedia": t.get("wikipedia"),
        "osm_node": el["id"] if el["type"] == "node" else None,
    }
    if typ == "lake" and el["type"] == "node":
        p["osm_node"] = None
    pois.append(p)
    if el["type"] == "node" and typ in ("peak", "saddle", "guidepost", "hut", "viewpoint"):
        poi_node_ids[el["id"]] = p

log("osm pois:", len(pois))

# Extra POIs from state registers / Wikidata (fetch_names.py) – conflate
EQUIV = [("szczyt", "stit"), ("wierch", "vrch"), ("przelecz", "sedlo"), ("turnia", "veza")]


def name_key(s):
    s = norm_name(s)
    for a, b in EQUIV:
        s = s.replace(a, b)
    return s


def similar(a, b):
    a, b = name_key(a), name_key(b)
    if not a or not b:
        return 0.0
    if a == b:
        return 1.0
    return SequenceMatcher(None, a, b).ratio()


# Named terrain from the state name registers (ZBGIS, PRNG): valleys, gullies, meadows, ridges,
# rocks, streams, slopes – searchable places, drawn on the map as labels only
NAMED_TERRAIN = ("valley", "gully", "meadow", "ridge", "rock", "stream", "slope")
GULLY = re.compile(r"(?i)^(żleb|žľab|žlab)\b|\b(żleb|žľab|žlab)$")

extra_path = cache_path("extra_pois.json")
added_extra = defaultdict(list)
enriched = defaultdict(int)
if os.path.exists(extra_path):
    extras = load_json(extra_path)
    by_type = defaultdict(list)
    for p in pois:
        by_type[p["type"]].append(p)
    by_qid = {p["wikidata"]: p for p in pois if p.get("wikidata")}
    BAD_WORDS = ("cesta", "droga", "proba", "próba", "sciezka", "ścieżka", "chodnik", "chodník")
    for x in extras:
        typ = x["type"]
        # a gully is not a summit or saddle – a few Wikidata items are typed that way; the name is the
        # evidence (its head noun is the gully: "Krčmárov žľab", "Żleb na Przełęcz")
        if typ in ("peak", "saddle") and GULLY.search(x.get("name") or ""):
            typ = "gully"
            x = dict(x, type="gully")
        if typ not in ("peak", "saddle", "lake") + NAMED_TERRAIN:
            continue
        if not (S <= x["lat"] <= N and W <= x["lon"] <= E):
            continue
        if any(w in norm_name(x.get("name", "")) for w in BAD_WORDS):
            continue
        xnames = [x["name"]] + [v for v in (x.get("names") or {}).values() if v]
        best, best_score = None, -1e9
        if x.get("wikidata") and x["wikidata"] in by_qid:
            best = by_qid[x["wikidata"]]
        else:
            for p in by_type[typ]:
                d = haversine(p["lat"], p["lon"], x["lat"], x["lon"])
                if d > 1500:
                    continue
                pnames = [p["name"]] + list(p["names"].values())
                sim = max(similar(a, b) for a in pnames for b in xnames)
                ok = (sim >= 0.999 and d < 1500) or (sim >= 0.78 and d < 450) or \
                     (d < 90 and (sim >= 0.45 or not p["name"])) or \
                     (x["src"] == "wikidata" and d < 70)
                score = sim - d / 1000.0
                if ok and score > best_score:
                    best, best_score = p, score
        if best is not None:
            if x["src"] in ("zbgis", "prng") and x["name"] and x.get("lang"):
                best.setdefault("official", {}).setdefault(x["lang"], x["name"])
            if x["src"] not in best["src"]:
                best["src"].append(x["src"])
            if not best["name"] and x["name"]:
                best["name"] = x["name"]
            lang = x.get("lang")
            if lang and x["name"] and x["name"] != best["name"] and lang not in best["names"]:
                best["names"][lang] = x["name"]
            for k, v in (x.get("names") or {}).items():
                if v and v != best["name"] and k not in best["names"]:
                    best["names"][k] = v
            if best["ele"] is None and x.get("ele"):
                best["ele"] = x["ele"]
            if not best.get("wikidata") and x.get("wikidata"):
                best["wikidata"] = x["wikidata"]
                by_qid[x["wikidata"]] = best
            if x.get("image") and not best.get("image"):
                best["image"] = x["image"]
            enriched[x["src"]] += 1
        else:
            if typ == "lake" or not x["name"]:
                continue
            if typ in NAMED_TERRAIN and any(norm_name(p["name"]) == norm_name(x["name"]) and
                                            haversine(p["lat"], p["lon"], x["lat"], x["lon"]) < 600 for p in by_type[typ]):
                continue          # the same place from the other register
            if x["src"] == "wikidata":
                ctry = country_of(*to_xy(x["lon"], x["lat"]))
                local = (x.get("names") or {}).get("sk" if ctry == "SK" else "pl")
                if local:
                    x = dict(x, name=local)
            p = {
                "id": "x" + hashlib.sha1(("%s%.5f%.5f" % (x["name"], x["lat"], x["lon"])).encode()).hexdigest()[:10],
                "type": typ, "name": x["name"], "names": dict(x.get("names") or {}),
                "ele": x.get("ele"), "lat": x["lat"], "lon": x["lon"], "src": [x["src"]],
                "wikidata": x.get("wikidata"), "wikipedia": None, "osm_node": None,
            }
            if x.get("image"):
                p["image"] = x["image"]
            if x["src"] in ("zbgis", "prng") and x.get("lang"):
                p["official"] = {x["lang"]: x["name"]}
            if typ in NAMED_TERRAIN and typ not in ("valley", "stream") and p["ele"] is None and dem.available():
                e = dem.elevation(x["lon"], x["lat"])
                if e is not None:
                    p["ele"], p["eleEst"] = round(e), True
            pois.append(p)
            by_type[typ].append(p)
            added_extra[x["src"]].append(p)
    log("extra pois added:", {k: len(v) for k, v in added_extra.items()}, "enriched:", dict(enriched))

# --------------------------------------------------------------------------------------
# Ways -> filter
# --------------------------------------------------------------------------------------
EXCLUDE_FOOTWAY = {"sidewalk", "crossing", "traffic_island", "access_aisle", "link", "lane"}
PATHLIKE_SET = {"path", "footway", "track", "steps", "bridleway", "via_ferrata", "cycleway", "pedestrian"}
PATHLIKE = {"path", "footway", "track", "steps", "bridleway", "via_ferrata", "cycleway", "pedestrian"}

ways = {}
for w in paths_raw:
    if w["type"] != "way" or "geometry" not in w:
        continue
    t = w.get("tags", {})
    hw = t.get("highway")
    if not hw or hw in ("proposed", "construction", "platform", "bus_stop", "corridor", "elevator"):
        continue
    if t.get("area") == "yes" or t.get("indoor") in ("yes", "corridor"):
        continue
    if t.get("footway") in EXCLUDE_FOOTWAY or t.get("path") in EXCLUDE_FOOTWAY:
        continue
    on_route = w["id"] in way_routes or w["id"] in way_colors
    if hw not in PATHLIKE and not on_route:
        continue
    geom = [g for g in w["geometry"] if g]
    if len(geom) != len(w["nodes"]) or len(geom) < 2:
        continue
    if not on_route and not ("sac_scale" in t or "trail_visibility" in t):
        mid = geom[len(geom) // 2]
        if not park_area.contains(Point(*to_xy(mid["lon"], mid["lat"]))):
            continue
        if hw in ("footway", "pedestrian", "cycleway") and t.get("footway") is None and \
                not any(k in t for k in ("sac_scale", "trail_visibility", "surface")) and \
                not park_area.buffer(-400).contains(Point(*to_xy(mid["lon"], mid["lat"]))):
            # urban footways at the park edge (settlements of Vysoké Tatry, Zakopane)
            continue
    ways[w["id"]] = w

log("ways kept:", len(ways), "of", len(paths_raw))

# Roads, tracks and paths around the trailheads (inside the Tatras outline but outside the national
# parks): you have to get from the car / bus stop to the trail. Roads are only for route planning –
# the base map draws them already.
roads_path = cache_path("osm_roads.json")
n_roads = n_outer = 0
if os.path.exists(roads_path):
    from shapely.prepared import prep as _prep
    _outline_prep = _prep(tatry_outline)
    for w in load_json(roads_path)["elements"]:
        if w["type"] != "way" or w["id"] in ways or "geometry" not in w:
            continue
        geom = [g for g in w["geometry"] if g]
        t = w.get("tags", {})
        if len(geom) != len(w["nodes"]) or len(geom) < 2 or t.get("area") == "yes":
            continue
        mid = Point(*to_xy(geom[len(geom) // 2]["lon"], geom[len(geom) // 2]["lat"]))
        if not _outline_prep.contains(mid):
            continue
        if t.get("highway") in ("track", "path"):
            if park_area.contains(mid):
                continue                      # inside the parks the main filter has decided already
            n_outer += 1
        else:
            w = dict(w, tags=dict(t, _street="yes"))
            n_roads += 1
        ways[w["id"]] = w
    log("roads for routing:", n_roads, "| tracks/paths between park and outline:", n_outer)
else:
    warnings.append("cache/osm_roads.json missing – no roads for route planning")

# Less-walked paths from OSM: abandoned / disused trails and climbing routes
extra_counts = defaultdict(int)
ep = cache_path("osm_extra.json")
if os.path.exists(ep):
    els = load_json(ep)["elements"]
    climb_meta = {}
    for r in els:
        if r["type"] == "relation":
            t = r.get("tags", {})
            grade = t.get("climbing:grade:uiaa") or t.get("climbing:grade:french") or t.get("climbing:grade")
            for m in r.get("members", []):
                if m["type"] == "way":
                    climb_meta[m["ref"]] = (t.get("name", ""), grade)
    for e in els:
        if e["type"] != "way" or e["id"] in ways or not e.get("geometry") or not all(e["geometry"]):
            continue
        t = dict(e.get("tags", {}))
        if len(e["geometry"]) != len(e["nodes"]) or len(e["geometry"]) < 2:
            continue
        if "abandoned:highway" in t or "disused:highway" in t or "was:highway" in t:
            cls = "abandoned"
        elif t.get("man_made") == "gully":
            # old paths traced from LIDAR by a Slovak mapper ("Staré pastierske lávky", "Starý chodník …")
            cls = "abandoned"
            if not t.get("name") and (t.get("note") or t.get("description")):
                t["name"] = (t.get("note") or t.get("description"))[:60]
        elif t.get("climbing") == "route" or e["id"] in climb_meta:
            cls = "climb"
            name, grade = climb_meta.get(e["id"], (t.get("name", ""), None))
            t.setdefault("name", name)
            grade = grade or t.get("climbing:grade:uiaa") or t.get("climbing:grade")
            if grade:
                t["_grade"] = grade
        else:
            continue
        if "highway" in t and cls == "climb" and t["highway"] in PATHLIKE_SET:
            continue  # already a normal path
        t["highway"] = "path"
        t["_class"] = cls
        e = dict(e, tags=t)
        ways[e["id"]] = e
        extra_counts[cls] += 1
    log("extra OSM paths:", dict(extra_counts))

# --------------------------------------------------------------------------------------
# Official Slovak data: TANAP marked trails (evidence for colours/closures) + ZBGIS paths
# --------------------------------------------------------------------------------------
FARBA = {"červená": "red", "modrá": "blue", "zelená": "green", "žltá": "yellow", "čierna": "black",
         "czerwony": "red", "niebieski": "blue", "zielony": "green", "żółty": "yellow", "czarny": "black"}
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


def geom_lines(g):
    if not g:
        return []
    if g["type"] == "LineString":
        parts = [g["coordinates"]]
    elif g["type"] == "MultiLineString":
        parts = g["coordinates"]
    else:
        return []
    return [LineString([to_xy(c[0], c[1]) for c in p]) for p in parts if len(p) >= 2]


def way_line(w):
    return LineString([to_xy(g["lon"], g["lat"]) for g in w["geometry"]])


tanap_lines, tanap_meta = [], []
tp = cache_path("tanap/trails.geojson")
if os.path.exists(tp):
    for f in load_json(tp).get("features", []):
        p = f.get("properties", {})
        col = FARBA.get((p.get("farba") or "").strip().lower())
        for ls in geom_lines(f.get("geometry")):
            tanap_lines.append(ls)
            tanap_meta.append({"colors": [col] if col else [], "cislo": p.get("cislo"), "usek": p.get("usek"), "src": "TANAP",
                               "closure": (p.get("uzavera_start_text"), p.get("uzavera_end_text")), "dogs": p.get("pes")})
# TPN (Polish national park) official marked trails – same role as TANAP on the Polish side
tpn_p = cache_path("tpn/trails.geojson")
if os.path.exists(tpn_p):
    for f in load_json(tpn_p).get("features", []):
        p = f.get("properties", {})
        if "pieszy" not in (p.get("TYP") or ""):
            continue
        cols = [FARBA[c.strip()] for c in (p.get("KOLOR_1") or "").split("/") if c.strip() in FARBA]
        for ls in geom_lines(f.get("geometry")):
            tanap_lines.append(ls)
            tanap_meta.append({"colors": cols, "cislo": None, "usek": p.get("ODCINEK"), "src": "TPN",
                               "closure": (None, None), "dogs": None,
                               "winter": (p.get("ZAMKNIECIE_ZIMA") or "").upper() == "TAK"})
tanap_tree = STRtree(tanap_lines) if tanap_lines else None


def official_overlay(path, attr):
    """Lines from an official layer → (lines, props) for coverage matching."""
    ls_, props_ = [], []
    if os.path.exists(path):
        for f in load_json(path).get("features", []):
            for ls in geom_lines(f.get("geometry")):
                ls_.append(ls)
                props_.append(f.get("properties", {}))
    return ls_, props_


def match_ways(lines_, props_, buf, min_cov):
    out = {}
    if not lines_:
        return out
    tree = STRtree(lines_)
    for wid, w in ways.items():
        ls = way_line(w)
        if ls.length < 5:
            continue
        for idx in tree.query(ls.buffer(buf)):
            cov = ls.intersection(lines_[int(idx)].buffer(buf)).length / ls.length
            if cov >= min_cov:
                out[wid] = props_[int(idx)]
                break
    return out


# aids as codes – the app shows them in its language (chains, clamps, ladder)
AIDS_PL = {"łańcuchy": "chains", "łańcuch": "chains", "klamry": "clamps", "klamra": "clamps", "drabinka": "ladder", "drabinki": "ladder"}
way_aid_official = {wid: ",".join(AIDS_PL.get(x.strip().lower(), x.strip()) for x in (p.get("SZT_ULATW") or "").split(","))
                    for wid, p in match_ways(*official_overlay(cache_path("tpn/aids.geojson"), "SZT_ULATW"), 12, 0.6).items()}
way_closed_now = {}
for wid, p in match_ways(*official_overlay(cache_path("tpn/closures.geojson"), "POWOD"), 12, 0.6).items():
    if str(p.get("ZAMK_UTRUD")) == "1":
        way_closed_now[wid] = (p.get("POWOD") or "-").strip().rstrip(".") or "-"   # the official reason (Polish); app adds the rest
log("TPN: %d ways with chains/clamps/ladders, %d currently closed" % (len(way_aid_official), len(way_closed_now)))


def ddmm_to_osm(a, b):
    try:
        d1, m1 = [int(x) for x in a.strip(".").split(".")[:2]]
        d2, m2 = [int(x) for x in b.strip(".").split(".")[:2]]
        return "%s %02d-%s %02d" % (MONTHS[m1 - 1], d1, MONTHS[m2 - 1], d2)
    except Exception:  # noqa
        return None


way_official = {}      # way id -> TANAP meta (closure, dogs) for SK ways on official marked trails
tanap_fixes = []
if tanap_tree is not None:
    # colour → set of nodes on ways of that colour (for the "must connect" rule)
    color_nodes = defaultdict(set)
    for wid, w in ways.items():
        for c in way_colors.get(wid, ()):
            color_nodes[c].update((w["nodes"][0], w["nodes"][-1]))
    for wid, w in ways.items():
        ls = way_line(w)
        if ls.length < 10:
            continue
        best = None
        for idx in tanap_tree.query(ls.buffer(15)):
            cov = ls.intersection(tanap_lines[int(idx)].buffer(15)).length / ls.length
            if cov >= 0.85 and (best is None or cov > best[0]):
                best = (cov, tanap_meta[int(idx)])
        if best is None:
            continue
        meta = best[1]
        way_official[wid] = meta
        cols = meta["colors"]
        if cols and not way_colors.get(wid):
            ends = (w["nodes"][0], w["nodes"][-1])
            connects = any(n in color_nodes[c] for c in cols for n in ends)
            if connects or ls.length > 300:
                for col in cols:
                    way_colors[wid].add(col)
                way_routes[wid].add(("TANAP %s" % (meta["cislo"] or "")) if meta["src"] == "TANAP" else "TPN: %s" % (meta["usek"] or ""))
                tanap_fixes.append((wid, "+".join(cols), meta["src"], meta["cislo"] or "", meta["usek"], round(ls.length)))
    log("TANAP+TPN: %d ways on official trails, %d colours added with evidence" % (len(way_official), len(tanap_fixes)))

# ZBGIS footpaths that OSM doesn't have (> 25 m from any OSM path) – added as extra ways
zbgis_added = []
way_src = {}
zp = cache_path("zbgis_paths/all.geojson")
if os.path.exists(zp):
    # compare against ALL OSM highways (incl. ones we filtered out), so nothing is duplicated
    all_osm = [e for e in paths_raw if e["type"] == "way" and e.get("geometry") and all(e["geometry"])]
    osm_lines = [LineString([to_xy(g["lon"], g["lat"]) for g in e["geometry"]]) for e in all_osm if len(e["geometry"]) >= 2]
    osm_tree = STRtree(osm_lines)
    node_pts, node_ids = [], []
    for w in ways.values():
        for nid, g in zip(w["nodes"], w["geometry"]):
            node_pts.append(Point(*to_xy(g["lon"], g["lat"])))
            node_ids.append(nid)
    node_tree = STRtree(node_pts)
    next_id = [-1]

    def new_id():
        next_id[0] -= 1
        return next_id[0]

    def snap(pt):
        best = None
        for idx in node_tree.query(pt.buffer(40)):
            d = node_pts[int(idx)].distance(pt)
            if d <= 40 and (best is None or d < best[0]):
                best = (d, int(idx))
        return best[1] if best else None

    extra_src = [("zbgis", f) for f in load_json(zp).get("features", [])]
    hp_ = cache_path("tpn/hist.geojson")
    if os.path.exists(hp_):
        for f in load_json(hp_).get("features", []):
            pr = f.setdefault("properties", {})
            pr["_class"] = "abandoned"
            pr["_name"] = pr.get("NAZWA_PL") or "Droga hawiarska"
            extra_src.append(("tpn-hist", f))
    cp_ = cache_path("tpn/caves.geojson")
    if os.path.exists(cp_):
        for f in load_json(cp_).get("features", []):
            f.setdefault("properties", {})["TXT"] = "neprístupný"   # taternické dojście – only for cavers/climbers
            extra_src.append(("tpn", f))
    bp = cache_path("bdot/paths.geojson")
    if os.path.exists(bp):
        extra_src += [("bdot", f) for f in load_json(bp).get("features", [])]
    for src_name, f in extra_src:
        p = f.get("properties", {})
        if p.get("USE") == 300:  # cycle paths
            continue
        for ls in geom_lines(f.get("geometry")):
            near = [osm_lines[int(i)] for i in osm_tree.query(ls.buffer(40))]
            rest = ls.difference(unary_union([l.buffer(40) for l in near])) if near else ls
            parts = [rest] if rest.geom_type == "LineString" else [g for g in getattr(rest, "geoms", []) if g.geom_type == "LineString"]
            for piece in parts:
                if piece.length < 100:
                    continue
                if not src_name.startswith("tpn") and not park_area.contains(piece.interpolate(0.5, normalized=True)):
                    continue  # same rule as for OSM paths: only inside the national parks
                pts = list(piece.coords)
                nids = [new_id() for _ in pts]
                geom = [to_lonlat(x, y) for x, y in pts]
                for end in (0, -1):
                    si = snap(Point(pts[end]))
                    if si is not None:
                        # connect to the OSM network: extend to the nearest OSM node
                        nid = node_ids[si]
                        lon, lat = to_lonlat(node_pts[si].x, node_pts[si].y)
                        if end == 0:
                            nids.insert(0, nid)
                            geom.insert(0, (lon, lat))
                        else:
                            nids.append(nid)
                            geom.append((lon, lat))
                txt = (p.get("TXT") or "")
                tags = {"highway": "steps" if p.get("USE") == 301 else "path", "source": src_name}
                if p.get("_class"):
                    tags["_class"] = p["_class"]
                if p.get("_name"):
                    tags["name"] = p["_name"]
                if "neprístup" in txt.lower() or "neprístup" in txt:
                    tags["access"] = "no"
                wid = new_id()
                ways[wid] = {"type": "way", "id": wid, "nodes": nids, "tags": tags,
                             "geometry": [{"lon": lo, "lat": la} for lo, la in geom]}
                zbgis_added.append((wid, round(piece.length), txt, src_name))
                way_src[wid] = src_name
    for sn in ("zbgis", "bdot", "tpn", "tpn-hist"):
        lst = [a for a in zbgis_added if a[3] == sn]
        log("%s: added %d path pieces, %.1f km" % (sn.upper(), len(lst), sum(a[1] for a in lst) / 1000))

SAC = {
    "hiking": 1, "mountain_hiking": 2, "demanding_mountain_hiking": 3,
    "alpine_hiking": 4, "demanding_alpine_hiking": 5, "difficult_alpine_hiking": 6,
}
VIS = {"excellent": 1, "good": 2, "intermediate": 3, "bad": 4, "horrible": 5, "no": 6}


def way_attrs(w):
    t = w.get("tags", {})
    hw = t["highway"]
    colors = tuple(sorted(way_colors.get(w["id"], ())))
    restricted = t.get("access") in ("no", "private", "permit") or t.get("foot") in ("no", "private", "permit")
    if t.get("_class") == "climb":
        kind = "climb"
    elif t.get("_class") == "abandoned":
        kind = "abandoned"
    elif hw == "via_ferrata" or "via_ferrata_scale" in t:
        kind = "via_ferrata"
    elif colors:
        kind = "marked"
    elif t.get("_street") == "yes":
        kind = "street"                       # road – routing only, not drawn as a trail
    elif restricted:
        kind = "restricted"
    elif hw == "track":
        kind = "track"
    elif hw in PATHLIKE:
        kind = "unmarked"
    else:
        kind = "road"
    # trail aids & warnings (shown as icons along the trail)
    aid = any(t.get(k) == "yes" for k in ("handrail", "handrail:left", "handrail:right", "handrail:center",
                                          "safety_rope", "assisted_trail")) or hw == "via_ferrata"
    closed = None
    for k in ("access:conditional", "foot:conditional"):
        v = t.get(k, "")
        if v.startswith("no @") or v.startswith("no@"):
            closed = v.split("@", 1)[1].strip().strip("()")
            break
    off = way_official.get(w["id"])
    if off and off["closure"][0] and off["closure"][1]:
        closed = ddmm_to_osm(*off["closure"]) or closed
    if off and off.get("winter") and not closed:
        closed = "winter"
    if w["id"] in way_aid_official:
        aid = True
    dogs_banned = bool(off and (off.get("dogs") or "").strip().lower() == "nie")
    return {
        "dogs": dogs_banned, "src": way_src.get(w["id"]),
        "aidText": way_aid_official.get(w["id"]), "closedNow": way_closed_now.get(w["id"]),
        "grade": t.get("_grade"),
        "informal": t.get("informal") == "yes",
        "kind": kind, "colors": colors, "sac": SAC.get(t.get("sac_scale"), 0),
        "vis": VIS.get(t.get("trail_visibility"), 0), "hw": hw,
        "routes": tuple(sorted(way_routes.get(w["id"], ()))),
        "name": t.get("name") or "",
        "aid": aid, "cairns": t.get("trailblazed") == "cairns", "hazard": t.get("hazard"), "closed": closed,
    }


# --------------------------------------------------------------------------------------
# Graph: split at junctions, merge degree-2 chains
# --------------------------------------------------------------------------------------
coord = {}
use = defaultdict(int)
for w in ways.values():
    ns = w["nodes"]
    for nid, g in zip(ns, w["geometry"]):
        coord[nid] = (g["lon"], g["lat"])
        use[nid] += 1
    use[ns[0]] += 1
    use[ns[-1]] += 1

split_nodes = {n for n, c in use.items() if c >= 2} | (set(poi_node_ids) & set(coord))

pieces = []
for w in ways.values():
    ns = w["nodes"]
    a = way_attrs(w)
    start = 0
    for i in range(1, len(ns)):
        if ns[i] in split_nodes or i == len(ns) - 1:
            pieces.append({"nodes": ns[start:i + 1], "a": a, "ways": [w["id"]]})
            start = i


def sig(a):
    return (a["kind"], a["colors"], a["aid"], a["cairns"], a["hazard"], a["closed"], a["dogs"], a["src"], a["aidText"], a["closedNow"], a["grade"], a["informal"])


ends = defaultdict(list)
for i, p in enumerate(pieces):
    ends[p["nodes"][0]].append(i)
    ends[p["nodes"][-1]].append(i)


def mergeable(n, i):
    lst = ends[n]
    if len(lst) != 2 or n in poi_node_ids:
        return None
    j = lst[0] if lst[1] == i else lst[1]
    if j == i:
        return None
    if sig(pieces[i]["a"]) != sig(pieces[j]["a"]):
        return None
    return j


used = [False] * len(pieces)
chains = []
for i in range(len(pieces)):
    if used[i]:
        continue
    used[i] = True
    seq = list(pieces[i]["nodes"])
    members = [i]
    # extend forward
    last = i
    while True:
        n = seq[-1]
        j = mergeable(n, last)
        if j is None or used[j]:
            break
        nj = pieces[j]["nodes"]
        nj = nj if nj[0] == n else nj[::-1]
        seq.extend(nj[1:])
        used[j] = True
        members.append(j)
        last = j
    # extend backward
    first = i
    while True:
        n = seq[0]
        j = mergeable(n, first)
        if j is None or used[j]:
            break
        nj = pieces[j]["nodes"]
        nj = nj if nj[-1] == n else nj[::-1]
        seq = nj[:-1] + seq
        used[j] = True
        members.append(j)
        first = j
    chains.append((seq, members))

log("pieces:", len(pieces), "segments:", len(chains))

# --------------------------------------------------------------------------------------
# Name lookup helpers (nearest named POI to segment endpoints)
# --------------------------------------------------------------------------------------
named_pts = [p for p in pois if p["name"] and p["type"] in ("guidepost", "peak", "saddle", "hut", "lake", "cablecar", "station", "viewpoint", "waterfall")]
named_geoms = [Point(*to_xy(p["lon"], p["lat"])) for p in named_pts]
named_tree = STRtree(named_geoms)
NAME_RADIUS = {"guidepost": 60, "peak": 60, "saddle": 60, "hut": 120, "lake": 150, "cablecar": 120, "station": 150, "viewpoint": 50, "waterfall": 60}
TYPE_PRIO = {"guidepost": 0, "saddle": 1, "peak": 1, "hut": 2, "cablecar": 3, "station": 3, "lake": 4, "viewpoint": 5, "waterfall": 5}


def place_name(lon, lat):
    pt = Point(*to_xy(lon, lat))
    best = None
    for idx in named_tree.query(pt.buffer(150)):
        p = named_pts[int(idx)]
        d = named_geoms[int(idx)].distance(pt)
        if d > NAME_RADIUS[p["type"]]:
            continue
        key = (TYPE_PRIO[p["type"]], d)
        if best is None or key < best[0]:
            best = (key, p["name"])
    return best[1] if best else None


# --------------------------------------------------------------------------------------
# Segments
# --------------------------------------------------------------------------------------
dem_ok = dem.available()
if not dem_ok:
    warnings.append("DEM tiles missing – no elevation profiles")

KIND_PRIO = {"marked": 0, "via_ferrata": 1, "unmarked": 2, "restricted": 3, "climb": 4, "abandoned": 5, "track": 6, "road": 7, "street": 8}
segments = []
seg_lines_xy = []
for seq, members in chains:
    a0 = pieces[members[0]]["a"]
    sac = max(pieces[m]["a"]["sac"] for m in members)
    vis = max(pieces[m]["a"]["vis"] for m in members)
    routes = sorted({r for m in members for r in pieces[m]["a"]["routes"]})
    hws = sorted({pieces[m]["a"]["hw"] for m in members})
    wnames = sorted({pieces[m]["a"]["name"] for m in members if pieces[m]["a"]["name"]})
    wids = sorted({w for m in members for w in pieces[m]["ways"]})
    pts = [coord[n] for n in seq]
    length = line_length(pts)
    if length < 1.0:
        continue
    a, b = seq[0], seq[-1]
    if a > b or (a == b and seq[1] > seq[-2]):
        canon = seq[::-1]
    else:
        canon = seq
    h = hashlib.sha1(",".join(map(str, canon[1:-1])).encode()).hexdigest()[:6]
    sid = "s%d-%d-%s" % (min(a, b), max(a, b), h)

    xy = [to_xy(*p) for p in pts]
    ls = LineString(xy)
    simp = ls.simplify(1.5, preserve_topology=False)
    if simp.is_empty or len(simp.coords) < 2:
        simp = LineString([xy[0], xy[-1]])
    out_coords = [[round(c[0], 6), round(c[1], 6)] for c in (to_lonlat(x, y) for x, y in simp.coords)]
    # guarantee exact endpoints (shared with neighbours)
    out_coords[0] = [round(pts[0][0], 6), round(pts[0][1], 6)]
    out_coords[-1] = [round(pts[-1][0], 6), round(pts[-1][1], 6)]

    mx, my = ls.interpolate(0.5, normalized=True).coords[0]
    from_name = place_name(*pts[0])
    to_name = place_name(*pts[-1])

    props = {
        "id": sid, "kind": a0["kind"], "colors": list(a0["colors"]), "sac": sac, "vis": vis,
        "len": round(length), "from": a, "to": b, "hw": hws, "routes": routes[:4],
        "fromName": from_name, "toName": to_name, "wayName": wnames[0] if wnames else None,
        "country": country_of(mx, my), "ways": wids[:12],
        "nc": len(a0["colors"]),
    }
    for ci, c in enumerate(a0["colors"][:3]):
        props["c%d" % ci] = c
    if a0["aid"]:
        props["aid"] = 1
    if a0["cairns"]:
        props["cairns"] = 1
    if a0["hazard"]:
        props["hazard"] = a0["hazard"]
    if a0["closed"]:
        props["closed"] = a0["closed"]
    if a0["dogs"]:
        props["nodogs"] = 1
    if a0["src"]:
        props["src"] = a0["src"]
    if a0["aidText"]:
        props["aidText"] = a0["aidText"]
    if a0["closedNow"]:
        props["closedNow"] = a0["closedNow"]
    if a0["grade"]:
        props["grade"] = a0["grade"]
    if a0["informal"]:
        props["informal"] = 1
    if dem_ok:
        prof, up, down = dem.profile(pts, step=25.0)
        props["up"] = up
        props["down"] = down
        props["eleMin"] = int(min(prof)) if prof else None
        props["eleMax"] = int(max(prof)) if prof else None
        props["profile"] = [int(round(v)) for v in prof[::2]] + ([int(round(prof[-1]))] if len(prof) % 2 == 0 else [])
    segments.append({"type": "Feature", "geometry": {"type": "LineString", "coordinates": out_coords}, "properties": props})
    seg_lines_xy.append(ls)

# Deduplicate IDs (identical parallel duplicates)
seen = defaultdict(int)
for f in segments:
    sid = f["properties"]["id"]
    seen[sid] += 1
    if seen[sid] > 1:
        f["properties"]["id"] = "%s~%d" % (sid, seen[sid])

# --------------------------------------------------------------------------------------
# POI <-> trail relation, elevation from DEM, country
# --------------------------------------------------------------------------------------
seg_tree = STRtree(seg_lines_xy)
node_set = set(coord)
for p in pois:
    x, y = to_xy(p["lon"], p["lat"])
    p["country"] = country_of(x, y)
    pt = Point(x, y)
    if p.get("osm_node") in node_set:
        p["trail"] = 0
    else:
        best = None
        for idx in seg_tree.query(pt.buffer(200)):
            d = seg_lines_xy[int(idx)].distance(pt)
            if best is None or d < best:
                best = d
        p["trail"] = int(best) if best is not None else None
    if p["ele"] is None and dem_ok and p["type"] in ("peak", "saddle", "lake", "hut", "guidepost", "viewpoint"):
        e = dem.elevation(p["lon"], p["lat"])
        if e is not None:
            p["ele"] = round(e)
            p["eleEst"] = True

# --------------------------------------------------------------------------------------
# Peak importance (cartographic generalisation): isolation = distance to the nearest higher peak
# rank 1 = shown with name even when zoomed out, 2 = mid zoom, 3 = the rest
# --------------------------------------------------------------------------------------
FAMOUS = ["Gerlachovský štít", "Lomnický štít", "Ľadový štít", "Pyšný štít", "Kežmarský štít", "Vysoká", "Rysy",
          "Kriváň", "Slavkovský štít", "Świnica", "Svinica", "Kozi Wierch", "Mięguszowiecki Szczyt Wielki", "Bradavica",
          "Východná Vysoká", "Jahňací štít", "Havran", "Kôprovský štít", "Kasprowy Wierch", "Kościelec", "Ťažký štít",
          "Baranie rohy", "Kolový štít", "Malý Kežmarský štít", "Szpiglasowy Wierch", "Hlinská veža", "Satan",
          # Western Tatras
          "Bystrá", "Baníkov", "Baranec", "Salatín", "Sivý vrch", "Osobitá", "Ostrý Roháč", "Plačlivé",
          "Volovec", "Wołowiec", "Giewont", "Kondracka Kopa", "Krzesanica", "Starorobociański Wierch",
          "Jakubina", "Klin", "Hrubá kopa", "Tri kopy", "Brestová", "Kominiarski Wierch", "Ciemniak",
          "Małołączniak", "Jarząbczy Wierch", "Pachoľa", "Spálená", "Smrek", "Sivý vrch"]
famous_keys = {norm_name(n) for n in FAMOUS}
peak_list = [p for p in pois if p["type"] == "peak" and p["ele"]]
pxy = [(to_xy(p["lon"], p["lat"]), p) for p in peak_list]
for (xy, p) in pxy:
    iso = 1e9
    for (xy2, q) in pxy:
        if q is p or (q["ele"] or 0) <= (p["ele"] or 0):
            continue
        d = math.hypot(xy[0] - xy2[0], xy[1] - xy2[1])
        if d < iso:
            iso = d
    p["iso"] = iso
    names = [p["name"]] + list(p["names"].values())
    famous = any(norm_name(n) in famous_keys or any(k == norm_name(part.strip()) for part in n.split("/") for k in famous_keys) for n in names if n)
    if p["name"] and (famous or (iso >= 2500 and p["ele"] >= 2000)):
        p["rank"] = 1
    elif p["name"] and iso >= 800 and p["ele"] >= 1800:
        p["rank"] = 2
    else:
        p["rank"] = 3
# same-name summits (Rysy ×3, Vysoká ×2 …): only the highest keeps its rank
for (xy, p) in pxy:
    for (xy2, q) in pxy:
        if q is not p and q["name"] and norm_name(q["name"]) == norm_name(p["name"]) and \
                math.hypot(xy[0] - xy2[0], xy[1] - xy2[1]) < 1500 and \
                ((q["ele"] or 0) > (p["ele"] or 0) or ((q["ele"] or 0) == (p["ele"] or 0) and q["id"] < p["id"])):
            p["rank"] = 3
            break
log("peak ranks:", {r: sum(1 for p in peak_list if p.get("rank") == r) for r in (1, 2, 3)})

# Normal routes (facts from Wikipedia CC BY-SA + TANAP visitor rules) → peak details
nr_path = os.path.join(HERE, "normal_routes.json")
nr_hits = 0
if os.path.exists(nr_path):
    nr = load_json(nr_path)
    for r in nr["routes"]:
        key = norm_name(r["peak"])
        cands = [p for p in pois if p["type"] == "peak" and (norm_name(p["name"]) == key or
                 any(norm_name(part.strip()) == key for part in p["name"].split("/")) or
                 any(norm_name(v) == key for v in p["names"].values())) and (p["ele"] or 0) >= r.get("minEle", 0)]
        if not cands:
            warnings.append("normal route: peak not found – " + r["peak"])
            continue
        best = max(cands, key=lambda p: p["ele"] or 0)
        best["nr"] = {"route": r["route"], "grade": r["grade"], "access": nr["access"].get(r["access"], r["access"]), "src": r["src"]}
        nr_hits += 1
log("normal routes attached:", nr_hits)

# Photos: only freely licensed Commons files with known author + licence (fetch_photos.py)
ph_path = cache_path("photos.json")
if os.path.exists(ph_path):
    ph = load_json(ph_path)
    n_img = 0
    for p in pois:
        f = ph["byQid"].get(p.get("wikidata") or "") or p.get("image")
        meta = ph["files"].get(f) if f else None
        if meta and re.search(r"(\.svg$|\.tiff?$|\bmapa?\b|map\b|\bplan\b|location|locator|lokalizacja|herb\b|coat.of.arms|logo|schemat)", f, re.I):
            meta = None                   # maps, cave plans, coats of arms … are not photos
        if meta:
            p["image"], p["imgBy"], p["imgLic"] = f, meta["by"], meta["lic"]
            n_img += 1
        else:
            p.pop("image", None)          # no attribution known → don't show it
    log("photos with attribution:", n_img)
else:
    warnings.append("cache/photos.json missing – run fetch_photos.py (photos without attribution are dropped)")
    for p in pois:
        p.pop("image", None)

# Verified contacts (emergency numbers, staffed huts) – curated in contacts.json with sources
import shutil  # noqa: E402
shutil.copy(os.path.join(HERE, "contacts.json"), os.path.join(OUT_DIR, "contacts.json"))

# --------------------------------------------------------------------------------------
# Export
# --------------------------------------------------------------------------------------
# Only the Tatras: drop everything outside the outline (segments crossing it stay when mostly
# inside – the app masks the part beyond the edge)
from shapely.prepared import prep  # noqa: E402
_outline_p = prep(tatry_outline)


def _mostly_inside(f):
    line = LineString([to_xy(*c) for c in f["geometry"]["coordinates"]])
    if _outline_p.contains(line):
        return True
    return line.length > 0 and line.intersection(tatry_outline).length >= 0.5 * line.length


n_seg0, n_poi0 = len(segments), len(pois)
segments = [f for f in segments if _mostly_inside(f)]
pois = [p for p in pois if _outline_p.contains(Point(*to_xy(p["lon"], p["lat"])))]
log("outside the Tatras outline: dropped %d segments, %d POIs" % (n_seg0 - len(segments), n_poi0 - len(pois)))


def _ring_lonlat(ring):
    return [[round(x, 5), round(y, 5)] for x, y in (to_lonlat(*c) for c in ring.coords)]


from shapely.geometry.polygon import orient  # noqa: E402
_outline_polys = [orient(p, 1.0) for p in getattr(tatry_outline, "geoms", [tatry_outline])]  # exterior CCW
_world = [[17.5, 47.5], [22.5, 47.5], [22.5, 51.0], [17.5, 51.0], [17.5, 47.5]]
save_json(os.path.join(OUT_DIR, "outline.geojson"), {"type": "FeatureCollection", "features": [
    # mask = everything around the Tatras (a big rectangle with the Tatras cut out)
    {"type": "Feature", "properties": {"role": "mask"},
     "geometry": {"type": "Polygon", "coordinates": [_world] + [_ring_lonlat(p.exterior)[::-1] for p in _outline_polys]}},
    {"type": "Feature", "properties": {"role": "edge"},
     "geometry": {"type": "MultiLineString", "coordinates": [_ring_lonlat(p.exterior) for p in _outline_polys]}},
]})

# --------------------------------------------------------------------------------------
# Names: the Tatras are Slovak and Polish – every place gets its endonym (the name in the language
# of the country it lies in, official spelling from ZBGIS / PRNG) as the main name and the other
# language's name as the second one. Places on the state border carry both equally (the app puts the
# one in its own language first). Hungarian, German, English and Czech names are not used.
# --------------------------------------------------------------------------------------
PL_CHARS, SK_CHARS = set("łśżźćńęąŁŚŻŹĆŃĘĄ"), set("ľĺŕôäťďňĽĹŔÔÄŤĎŇ")
PL_WORDS = ("szczyt", "turnia", "przełęcz", "wierch", "wielki", "wielka", "mały", "mała", "wyżni", "niżni",
            "skrajn", "pośredn", "zadni", "staw", "żleb", "grań", "hala", "polana", "kocioł", "przełączka")
SK_WORDS = ("štít", "veža", "sedlo", "vrch", "veľk", "malý", "malá", "vyšn", "nižn", "predn", "prostredn",
            "zadn", "pleso", "žľab", "hrebeň", "poľana", "kotol", "štrbina", "lávka", "priechod")


def name_lang(s):
    """'pl' / 'sk' / None – which of the two languages a name is written in."""
    if not s:
        return None
    low = s.lower()
    pl = sum(ch in PL_CHARS for ch in s) * 2 + sum(w in low for w in PL_WORDS)
    sk = sum(ch in SK_CHARS for ch in s) * 2 + sum(w in low for w in SK_WORDS)
    return "pl" if pl > sk else "sk" if sk > pl else None


def fold(s):
    return norm_name(s or "")


name_changes, name_register_diff = [], []
for p in pois:
    osm_name = p["name"] or ""
    names = p.get("names") or {}
    official = p.get("official") or {}
    parts = [q.strip() for q in re.split(r"\s+/\s+", osm_name) if q.strip()] if osm_name else []
    by_lang = {"sk": None, "pl": None}
    for q in parts:
        lg = name_lang(q)
        if lg and not by_lang[lg]:
            by_lang[lg] = q
    country_lang = "pl" if p.get("country") == "PL" else "sk"
    if len(parts) == 1 and not by_lang["sk"] and not by_lang["pl"]:
        by_lang[country_lang] = parts[0]                  # a neutral single name ("Rysy") is the local one
    for lg in ("sk", "pl"):
        osm_lg = names.get(lg) or by_lang[lg]
        off = official.get(lg)
        if off and osm_lg and fold(off) != fold(osm_lg):
            if SequenceMatcher(None, fold(off), fold(osm_lg)).ratio() >= 0.8:
                name_changes.append((p["name"], lg, osm_lg, off))   # spelling fixed after the register
                osm_lg = off
            else:
                name_register_diff.append((p["name"], lg, osm_lg, off))
                p.setdefault("names", {}).setdefault("alt_name", off)
        by_lang[lg] = osm_lg or off
    if not by_lang["sk"] and not by_lang["pl"] and osm_name:
        by_lang[country_lang] = osm_name
    main_lang = country_lang if by_lang[country_lang] else ("pl" if country_lang == "sk" else "sk")
    main = by_lang[main_lang] or ""
    other = by_lang["pl" if main_lang == "sk" else "sk"]
    if other and fold(other) == fold(main):
        other = None
    near_border = border_line is not None and border_line.distance(Point(*to_xy(p["lon"], p["lat"]))) < 120
    p["name"] = main
    p["lang"] = main_lang
    if other:
        p["name2"] = other
    if near_border and other:
        p["border"] = 1
    keep = {k: v for k, v in names.items() if k in ("alt_name", "old_name", "loc_name") and v and fold(v) not in (fold(main), fold(other))}
    p["names"] = dict({"sk": by_lang["sk"], "pl": by_lang["pl"]}, **keep)
    p["names"] = {k: v for k, v in p["names"].items() if v}
    p.pop("official", None)
# The same summit / saddle mapped twice (by Slovak and Polish mappers, a few metres apart): merge.
# Real double summits (Rysy, Świnica: 40–80 m apart) stay separate.
def _all_names(p):
    return {fold(v) for v in [p["name"], p.get("name2")] + list(p["names"].values()) if v}


dup_dropped = []
for typ in ("peak", "saddle"):
    lst = [p for p in pois if p["type"] == typ]
    gone = set()
    for i, a in enumerate(lst):
        if id(a) in gone:
            continue
        for b in lst[i + 1:]:
            if id(b) in gone or not (_all_names(a) & _all_names(b)):
                continue
            if haversine(a["lat"], a["lon"], b["lat"], b["lon"]) > 25:
                continue
            keep, drop = (a, b) if (len(a["src"]), a["ele"] is not None) >= (len(b["src"]), b["ele"] is not None) else (b, a)
            for k in ("name2", "wikidata", "wikipedia", "image"):
                if not keep.get(k) and drop.get(k):
                    keep[k] = drop[k]
            keep["src"] = sorted(set(keep["src"]) | set(drop["src"]))
            gone.add(id(drop))
            dup_dropped.append((drop["name"], keep["name"]))
    pois = [p for p in pois if id(p) not in gone]
log("duplicate summits / saddles merged:", len(dup_dropped))

log("names: %d spellings taken from ZBGIS/PRNG, %d differ from the registers (kept, register name searchable)" %
    (len(name_changes), len(name_register_diff)))
with open(os.path.join(HERE, "names_report.md"), "w", encoding="utf-8") as f:
    f.write("# Názvy – kontrola proti ZBGIS (SK) a PRNG (PL)\n\n")
    f.write("Hlavní název = název v jazyce státu, kde místo leží (oficiální pravopis z rejstříku), vedlejší = název ve druhém jazyce.\n\n")
    f.write("## Pravopis opraven podle rejstříku (%d)\n\n| místo | jazyk | dřív (OSM) | rejstřík |\n|---|---|---|---|\n" % len(name_changes))
    for row in name_changes:
        f.write("| %s | %s | %s | %s |\n" % row)
    f.write("\n## Rejstřík uvádí jiný název (ponechán název z OSM, rejstříkový se dá vyhledat) (%d)\n\n| místo | jazyk | OSM | rejstřík |\n|---|---|---|---|\n" % len(name_register_diff))
    for row in name_register_diff:
        f.write("| %s | %s | %s | %s |\n" % row)

TYPE_ORDER = {"peak": 0, "saddle": 1, "lake": 2, "hut": 3, "viewpoint": 4, "waterfall": 5, "cave": 6, "cablecar": 7, "station": 8, "guidepost": 9, "spring": 10, "rescue": 11,
              "valley": 12, "gully": 13, "ridge": 14, "meadow": 15, "rock": 16, "stream": 17, "slope": 18}
pois.sort(key=lambda p: (TYPE_ORDER[p["type"]], -(p["ele"] or 0)))
poi_features = []
for p in pois:
    props = {k: v for k, v in p.items() if k not in ("lat", "lon", "osm_node", "iso") and v not in (None, [], {}, "")}
    props.setdefault("name", "")
    if p["ele"] is not None:
        props["ele"] = p["ele"]
        props["eleT"] = "%d m" % round(p["ele"])
    if p.get("trail") == 0 and p.get("osm_node"):
        props["node"] = p["osm_node"]
    props["label"] = props["name"] or (props.get("eleT") if p["type"] == "peak" else "")
    if p.get("border") and p.get("name2"):
        # both names on the map, the app's language first (Slovak order also for Czech)
        sk_first = p["name"] if p["lang"] == "sk" else p["name2"]
        pl_first = p["name"] if p["lang"] == "pl" else p["name2"]
        props["lblSK"] = "%s / %s" % (sk_first, pl_first)
        props["lblPL"] = "%s / %s" % (pl_first, sk_first)
    poi_features.append({
        "type": "Feature",
        "geometry": {"type": "Point", "coordinates": [round(p["lon"], 6), round(p["lat"], 6)]},
        "properties": props,
    })

os.makedirs(OUT_DIR, exist_ok=True)
save_json(os.path.join(OUT_DIR, "segments.geojson"), {"type": "FeatureCollection", "features": segments})
save_json(os.path.join(OUT_DIR, "pois.geojson"), {"type": "FeatureCollection", "features": poi_features})

kind_km = defaultdict(float)
kind_n = defaultdict(int)
for f in segments:
    kind_km[f["properties"]["kind"]] += f["properties"]["len"] / 1000
    kind_n[f["properties"]["kind"]] += 1
type_n = defaultdict(int)
for p in pois:
    type_n[p["type"]] += 1
src_n = defaultdict(int)
for p in pois:
    for s in p["src"]:
        src_n[s] += 1

meta = {
    "version": datetime.date.today().isoformat(),
    "bbox": list(BBOX),
    "segments": len(segments),
    "km": round(sum(kind_km.values()), 1),
    "kindKm": {k: round(v, 1) for k, v in kind_km.items()},
    "pois": dict(type_n),
    "sources": [
        {"name": "OpenStreetMap", "license": "ODbL 1.0", "attribution": "© OpenStreetMap contributors"},
    ] + ([{"name": "ZBGIS – Geografické názvy (GKÚ Bratislava)", "license": "CC BY 4.0", "attribution": "© GKÚ Bratislava, ZBGIS"}] if src_n.get("zbgis") else [])
      + ([{"name": "PRNG – Państwowy Rejestr Nazw Geograficznych (GUGiK)", "license": {"cs": "otevřená data", "sk": "otvorené dáta", "pl": "dane otwarte"}, "attribution": "© GUGiK"}] if src_n.get("prng") else [])
      + ([{"name": "Wikidata", "license": "CC0", "attribution": "Wikidata"}] if src_n.get("wikidata") else [])
      + ([{"name": {"cs": "ZBGIS – chodníky (GKÚ Bratislava)", "sk": "ZBGIS – chodníky (GKÚ Bratislava)", "pl": "ZBGIS – ścieżki (GKÚ Bratysława)"}, "license": "CC BY 4.0", "attribution": "© GKÚ Bratislava, ZBGIS"}] if any(a[3] == "zbgis" for a in zbgis_added) else [])
      + ([{"name": "BDOT10k – ścieżki (GUGiK)", "license": {"cs": "otevřená data, bez omezení", "sk": "otvorené dáta, bez obmedzení", "pl": "dane otwarte, bez ograniczeń"}, "attribution": "© GUGiK"}] if any(a[3] == "bdot" for a in zbgis_added) else [])
      + ([{"name": "TPN – taternickie dojścia do jaskiń, drogi hawiarskie", "license": {"cs": "Zarządzenie TPN 37/2022 – se zdrojem", "sk": "Zarządzenie TPN 37/2022 – so zdrojom", "pl": "Zarządzenie TPN 37/2022 – z podaniem źródła"}, "attribution": "Źródło: Tatrzański Park Narodowy"}] if any(a[3].startswith("tpn") for a in zbgis_added) else [])
      + ([{"name": {"cs": "Správa TANAP – značené chodníky (ověření barev a uzávěr)", "sk": "Správa TANAP – značené chodníky (overenie farieb a uzáver)", "pl": "Zarząd TANAP – szlaki znakowane (weryfikacja kolorów i zamknięć)"}, "license": {"cs": "veřejná mapová služba", "sk": "verejná mapová služba", "pl": "publiczny serwis mapowy"}, "attribution": "© Správa TANAP / ŠOP SR"}] if way_official else [])
      + ([{"name": "Tatrzański Park Narodowy – szlaki, ułatwienia, zamknięcia (stav %s)" % datetime.date.today().isoformat(), "license": {"cs": "Zarządzenie TPN 37/2022 – se zdrojem", "sk": "Zarządzenie TPN 37/2022 – so zdrojom", "pl": "Zarządzenie TPN 37/2022 – z podaniem źródła"}, "attribution": "Źródło: Tatrzański Park Narodowy"}] if (way_aid_official or way_closed_now) else [])
      + ([{"name": "Terrain Tiles (AWS Open Data, Mapzen)", "license": "open", "attribution": "Mapzen, SRTM, EU-DEM, …"}] if dem_ok else []),
}
save_json(os.path.join(OUT_DIR, "meta.json"), meta, pretty=True)

# --------------------------------------------------------------------------------------
# Report
# --------------------------------------------------------------------------------------
CHECK = ["Gerlachovský štít", "Lomnický štít", "Ľadový štít", "Rysy", "Kriváň", "Slavkovský štít",
         "Świnica", "Mięguszowiecki Szczyt Wielki", "Havran", "Kežmarský štít", "Kozi Wierch",
         "Kôprovský štít", "Východná Vysoká", "Jahňací štít", "Bradavica", "Vysoká", "Javorový štít",
         "Žabí kôň", "Satan", "Batizovský štít",
         "Bystrá", "Baníkov", "Baranec", "Salatín", "Sivý vrch", "Osobitá", "Ostrý Roháč", "Plačlivé",
         "Giewont", "Kondracka Kopa", "Krzesanica", "Starorobociański Wierch", "Jakubina", "Klin", "Tri kopy"]
lines = ["# Tatry dataset – report", "", "Generated: %s" % datetime.datetime.now().isoformat(timespec="seconds"), ""]
lines += ["## Segments", "", "| kind | count | km |", "|---|---:|---:|"]
for k in sorted(kind_km, key=lambda k: KIND_PRIO.get(k, 9)):
    lines.append("| %s | %d | %.1f |" % (k, kind_n[k], kind_km[k]))
lines += ["| **total** | %d | %.1f |" % (len(segments), sum(kind_km.values())), ""]
lines += ["Hiking route relations: %d" % route_count, ""]
lines += ["## POIs", "", "| type | count |", "|---|---:|"]
for t in sorted(type_n, key=lambda t: TYPE_ORDER[t]):
    lines.append("| %s | %d |" % (t, type_n[t]))
lines += ["", "POIs by source: " + ", ".join("%s=%d" % kv for kv in sorted(src_n.items())), ""]
lines += ["## Control peaks", ""]
peaks = [p for p in pois if p["type"] == "peak"]
for c in CHECK:
    hit = [p for p in peaks if norm_name(p["name"]) == norm_name(c) or any(norm_name(v) == norm_name(c) for v in p["names"].values())]
    if hit:
        p = max(hit, key=lambda p: p["ele"] or 0)
        lines.append("- ✅ %s — %s m, trail dist %s m, src %s" % (c, p["ele"], p.get("trail"), "+".join(p["src"])))
    else:
        lines.append("- ❌ %s — NOT FOUND" % c)
        warnings.append("control peak missing: " + c)
for src, lst in added_extra.items():
    lines += ["", "## Added from %s (%d)" % (src, len(lst)), ""]
    for p in sorted(lst, key=lambda p: -(p["ele"] or 0))[:300]:
        lines.append("- %s (%s) %s m" % (p["name"], p["type"], p["ele"]))
lines += ["", "## Trail colours added from official TANAP / TPN data (%d)" % len(tanap_fixes), ""]
for wid, col, src, cislo, usek, ln in tanap_fixes:
    lines.append("- [way %s](https://www.openstreetmap.org/way/%s) +%s — %s %s (%s), %d m" % (wid, wid, col, src, cislo, usek, ln))
lines += ["", "## Paths added from ZBGIS (%d pieces, %.1f km)" % (len(zbgis_added), sum(a[1] for a in zbgis_added) / 1000), ""]

# Unverified candidates: uncoloured ways whose both ends touch ways of one colour (NOT applied)
end_colors = defaultdict(lambda: defaultdict(int))
for wid, w in ways.items():
    for c in way_colors.get(wid, ()):
        for n in (w["nodes"][0], w["nodes"][-1]):
            end_colors[n][c] += 1
cands = []
for wid, w in ways.items():
    if way_colors.get(wid) or wid < 0:
        continue
    a, b = w["nodes"][0], w["nodes"][-1]
    common = set(end_colors[a]) & set(end_colors[b])
    if common:
        g = w["geometry"][len(w["geometry"]) // 2]
        cands.append((wid, sorted(common), w.get("tags", {}).get("name", ""), round(line_length([(q["lon"], q["lat"]) for q in w["geometry"]])), g["lat"], g["lon"]))
lines += ["", "## Unverified gap candidates – NOT applied (%d)" % len(cands), ""]
for wid, cols, name, ln, la, lo in sorted(cands, key=lambda c: -c[3]):
    lines.append("- [way %s](https://www.openstreetmap.org/way/%s) %s, %d m, %s @ %.5f,%.5f" % (wid, wid, "/".join(cols), ln, name or "-", la, lo))
save_json(os.path.join(CACHE, "gap_candidates.json"), [{"way": c[0], "colors": c[1], "name": c[2], "len": c[3], "lat": c[4], "lon": c[5]} for c in cands], pretty=True)

lines += ["", "## Verified fixes applied (%d)" % len(applied_fixes), ""]
for fx in applied_fixes:
    lines.append("- way %s +%s (%s) — %s" % (fx["way"], ",".join(fx.get("add_colors", [])), fx.get("route", ""), fx["evidence"]))
if warnings:
    lines += ["", "## Warnings", ""] + ["- " + w for w in warnings]
with open(os.path.join(HERE, "report.md"), "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

sz = lambda n: os.path.getsize(os.path.join(OUT_DIR, n)) / 1e6  # noqa: E731
log("segments.geojson %.1f MB, pois.geojson %.2f MB" % (sz("segments.geojson"), sz("pois.geojson")))
log("\n".join(lines[:40]))
