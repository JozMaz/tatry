"""Fetch official Slovak trail data used to verify / complement OSM.

- ZBGIS (ÚGKK SR / GKÚ Bratislava, CC BY 4.0): layer 23 "Chodník" (footpaths) – extra path geometry
- TANAP (Správa TANAP, ŠOP SR) ArcGIS: official marked trail segments (colour, number, closure) –
  used ONLY as evidence to verify trail colours/closures on OSM ways (no geometry copied)

Usage: .venv/bin/python -I fetch_official.py [--refresh]
Writes cache/zbgis_paths/all.geojson, cache/tanap/trails.geojson
"""
import json
import os
import sys
import time
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, CACHE, http_get, log  # noqa: E402

REFRESH = "--refresh" in sys.argv
UA = {"User-Agent": "Mozilla/5.0 (compatible; tatry-trail-prototype)"}

ZBGIS = "https://zbgis.skgeodesy.sk/zbgis/rest/services/ZBGIS/MapServer/23/query"
TANAP = "https://services-eu1.arcgis.com/q1lAdGMhv53om9qO/arcgis/rest/services/NP_TANAP_4258/FeatureServer/0/query"


def get_json(url, tries=4):
    for i in range(tries):
        try:
            return json.loads(http_get(url, timeout=120, headers=UA))
        except Exception as e:  # noqa
            log("  retry", i + 1, str(e)[:80])
            time.sleep(3 + 3 * i)
    raise RuntimeError("failed: " + url[:120])


def zbgis():
    out = os.path.join(CACHE, "zbgis_paths", "all.geojson")
    if os.path.exists(out) and not REFRESH:
        return
    os.makedirs(os.path.dirname(out), exist_ok=True)
    S, W, N, E = BBOX
    step = 0.04
    feats = {}
    lat = S
    while lat < N:
        lon = W
        while lon < E:
            q = {"geometry": "%f,%f,%f,%f" % (lon, lat, min(lon + step, E), min(lat + step, N)),
                 "geometryType": "esriGeometryEnvelope", "inSR": 4326, "outSR": 4326,
                 "spatialRel": "esriSpatialRelIntersects", "outFields": "OBJECTID,USE,TXT,SOI,ACH,DOW", "f": "geojson"}
            d = get_json(ZBGIS + "?" + urllib.parse.urlencode(q))
            fs = d.get("features", [])
            if len(fs) >= 1000:
                log("  WARNING tile hit 1000-record limit", lat, lon)
            for f in fs:
                feats[f["properties"]["OBJECTID"]] = f
            lon += step
        lat += step
    with open(out, "w") as f:
        json.dump({"type": "FeatureCollection", "features": list(feats.values())}, f)
    log("zbgis footpaths:", len(feats))


def tanap():
    out = os.path.join(CACHE, "tanap", "trails.geojson")
    if os.path.exists(out) and not REFRESH:
        return
    os.makedirs(os.path.dirname(out), exist_ok=True)
    q = {"where": "1=1", "outFields": "*", "outSR": 4326, "f": "geojson", "resultRecordCount": 2000}
    d = get_json(TANAP + "?" + urllib.parse.urlencode(q))
    with open(out, "w") as f:
        json.dump(d, f)
    log("tanap marked trail segments:", len(d.get("features", [])))


TPN = "https://gis.tpn.pl/server/rest/services/"
TPN_LAYERS = {
    "trails": "Topografia___wektor_MIL1/MapServer/9",                                      # marked trails (KOLOR_1 …)
    "aids": "INFORMACJA_TURYSTYCZNA/Informacja_turystyczna_end2/MapServer/23",              # chains, clamps, ladders
    "closures": "INFORMACJA_TURYSTYCZNA/Zamknięcia_i_utrudnienia__end2/MapServer/7",        # closed trails (live)
    "caves": "Topografia___wektor_MIL1/MapServer/11",                                       # climbing approaches to caves
    "hist": "SIPTPN/Dziedzictwo_kulturowe/MapServer/15",                                    # historic miners' paths (drogi hawiarskie)
}


def tpn():
    """Tatrzański Park Narodowy GIS (publication allowed with credit 'Tatrzański Park Narodowy')."""
    os.makedirs(os.path.join(CACHE, "tpn"), exist_ok=True)
    for name, layer in TPN_LAYERS.items():
        out = os.path.join(CACHE, "tpn", name + ".geojson")
        if os.path.exists(out) and not REFRESH:
            continue
        q = {"where": "1=1", "outFields": "*", "outSR": 4326, "f": "geojson"}
        url = TPN + urllib.parse.quote(layer) + "/query?" + urllib.parse.urlencode(q)
        d = get_json(url)
        with open(out, "w") as f:
            json.dump(d, f)
        log("tpn %s: %d features" % (name, len(d.get("features", []))))


if __name__ == "__main__":
    zbgis()
    tanap()
    tpn()
