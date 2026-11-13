"""Download raw OSM data for the High + Belianske Tatras via Overpass.

Usage: .venv/bin/python -I fetch_osm.py [--refresh]
Writes cache/osm_paths.json, osm_routes.json, osm_pois.json, osm_border.json
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX_STR, overpass  # noqa: E402

REFRESH = "--refresh" in sys.argv

PATH_HW = "path|footway|track|steps|bridleway|via_ferrata|cycleway|pedestrian"

# Paths: everything path-like in the bbox (filtered to the national parks locally in
# build.py), plus every way that is a member of a hiking route (so marked trails continue
# down to the villages, even along roads).
Q_PATHS = f"""
[out:json][timeout:240];
relation["route"~"^(hiking|foot)$"]({BBOX_STR})->.routes;
(
  way["highway"~"^({PATH_HW})$"]({BBOX_STR});
  way(r.routes)["highway"]({BBOX_STR});
);
out body geom;
"""

# National park boundaries (TANAP, TPN) – used to drop village sidewalks etc.
Q_PARKS = f"""
[out:json][timeout:120];
relation["boundary"~"^(national_park|protected_area)$"]({BBOX_STR})["name"~"Tatransk|Tatrza"];
out geom;
"""

Q_ROUTES = f"""
[out:json][timeout:120];
relation["route"~"^(hiking|foot)$"]({BBOX_STR});
out body;
"""

Q_POIS = f"""
[out:json][timeout:180];
(
  node["natural"~"^(peak|saddle|rock|stone)$"]({BBOX_STR});
  node["mountain_pass"="yes"]({BBOX_STR});
  nwr["natural"="water"]["name"]({BBOX_STR});
  nwr["tourism"~"^(alpine_hut|wilderness_hut|chalet|hostel|hotel)$"]["name"]({BBOX_STR});
  nwr["amenity"="shelter"]["name"]({BBOX_STR});
  node["tourism"="viewpoint"]({BBOX_STR});
  node["tourism"="information"]["information"="guidepost"]({BBOX_STR});
  nwr["waterway"="waterfall"]({BBOX_STR});
  node["natural"="cave_entrance"]["name"]({BBOX_STR});
  nwr["aerialway"~"^(station)$"]({BBOX_STR});
  node["railway"~"^(station|halt)$"]({BBOX_STR});
  nwr["natural"="spring"]({BBOX_STR});
  nwr["amenity"="drinking_water"]({BBOX_STR});
  nwr["emergency"~"^(mountain_rescue|phone|defibrillator|rescue_station)$"]({BBOX_STR});
  nwr["amenity"~"^(mountain_rescue)$"]({BBOX_STR});
);
out center tags;
"""

# SK/PL state border ways inside the bbox (used to tag country)
Q_BORDER = f"""
[out:json][timeout:120];
relation["boundary"="administrative"]["admin_level"="2"]["ISO3166-1"="PL"];
way(r)({BBOX_STR});
out geom;
"""

# Rock / scree areas and cliffs (texture, flecks)
Q_ROCK = f"""
[out:json][timeout:200];
(
  way["natural"~"^(bare_rock|scree|shingle|rock|cliff)$"]({BBOX_STR});
  relation["natural"~"^(bare_rock|scree|shingle)$"]({BBOX_STR});
);
out geom;
"""

# Less-walked paths: abandoned / disused trails and climbing routes (lines + route=climbing relations)
Q_EXTRA = f"""
[out:json][timeout:200];
(
  way["abandoned:highway"]({BBOX_STR});
  way["disused:highway"]({BBOX_STR});
  way["was:highway"~"^(path|footway|steps)$"]({BBOX_STR});
  way["man_made"="gully"]({BBOX_STR});
  way["climbing"="route"]({BBOX_STR});
)->.a;
relation["route"="climbing"]({BBOX_STR})->.r;
way(r.r)->.rw;
(.a; .rw;);
out body geom;
.r out body;
"""

# Roads (to get from a parking lot / bus stop to the trail) – routing only, the base map draws them
Q_ROADS = f"""
[out:json][timeout:300];
way["highway"~"^(trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|road|track|path)$"]
   ["service"!~"^(parking_aisle|driveway|drive-through)$"]["access"!~"^(no|private)$"]({BBOX_STR});
out body geom;
"""

if __name__ == "__main__":
    from common import log
    # paths are essential: fetched in 3 longitude slices (the whole Tatras is too heavy for one query)
    import json, os
    from common import BBOX, cache_path, save_json
    S, W, N, E = BBOX
    cuts = [W, W + (E - W) / 3, W + 2 * (E - W) / 3, E]
    merged, stamps = {}, []
    for i in range(3):
        part = "{},{},{},{}".format(S, cuts[i], N, cuts[i + 1])
        q = Q_PATHS.replace(BBOX_STR, part).replace("[timeout:240]", "[timeout:600]")
        d = overpass(q, "osm_paths_part%d.json" % i, REFRESH, timeout=700)
        stamps.append((d.get("osm3s") or {}).get("timestamp_osm_base", ""))
        for el in d["elements"]:
            merged[(el["type"], el["id"])] = el
    save_json(cache_path("osm_paths.json"), {"osm3s": {"timestamp_osm_base": min(stamps)}, "elements": list(merged.values())})
    log("paths merged:", len(merged), "elements")
    for q, name in ((Q_ROUTES, "osm_routes.json"), (Q_POIS, "osm_pois.json"), (Q_BORDER, "osm_border.json"),
                    (Q_ROCK, "osm_rock.json"), (Q_EXTRA, "osm_extra.json"), (Q_PARKS, "osm_parks.json"),
                    (Q_ROADS, "osm_roads.json")):
        try:
            overpass(q, name, REFRESH)
        except Exception as e:  # noqa
            log("!! %s not refreshed (%s) – keeping the previous file" % (name, str(e)[:120]))
