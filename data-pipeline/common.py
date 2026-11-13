"""Shared helpers for the Tatry data pipeline."""
import json
import math
import os
import subprocess
import sys
import time
import unicodedata


HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache")
OUT_DIR = os.path.join(HERE, "..", "ios", "Tatry", "Resources")

# The whole Tatras – Western, High and Belianske, SK + PL (south, west, north, east)
BBOX = (49.09, 19.55, 49.32, 20.35)
BBOX_STR = "{},{},{},{}".format(*BBOX)

USER_AGENT = "tatry-trail-prototype/0.1 (personal research)"

MAX_AGE_H = 48

OVERPASS_ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]

os.makedirs(CACHE, exist_ok=True)


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def cache_path(name):
    return os.path.join(CACHE, name)


def load_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def save_json(path, data, pretty=False):
    with open(path, "w", encoding="utf-8") as f:
        if pretty:
            json.dump(data, f, ensure_ascii=False, indent=1)
        else:
            json.dump(data, f, ensure_ascii=False, separators=(",", ":"))


def overpass(query, name, refresh=False, timeout=300):
    """Run an Overpass query, caching the JSON result under cache/<name>."""
    path = cache_path(name)
    if os.path.exists(path) and not refresh:
        log("cache hit", name)
        return load_json(path)
    last = None
    for ep in OVERPASS_ENDPOINTS:
        for attempt in range(2):
            try:
                log("overpass", name, "->", ep)
                text = http_post(ep, {"data": query}, timeout=timeout)
                if text.lstrip().startswith("{"):
                    data = json.loads(text)
                    if data.get("remark") and "error" in data["remark"].lower():
                        raise RuntimeError(data["remark"])
                    stamp = (data.get("osm3s") or {}).get("timestamp_osm_base", "")
                    # some mirrors lag behind by days/weeks – only accept data fresher than MAX_AGE_H
                    if stamp and MAX_AGE_H:
                        import datetime as _dt
                        age = _dt.datetime.utcnow() - _dt.datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ")
                        if age.total_seconds() > MAX_AGE_H * 3600:
                            raise RuntimeError("stale mirror, data from %s" % stamp)
                    save_json(path, data)
                    log("  ok", len(data.get("elements", [])), "elements, OSM data as of", stamp)
                    return data
                last = text[:200]
            except Exception as e:  # noqa
                last = str(e)
            log("  failed:", last)
            time.sleep(5)
    raise RuntimeError("Overpass failed for %s: %s" % (name, last))


def http_post(url, form, timeout=300):
    """POST via system curl (macOS python3 ships LibreSSL that fails TLS on some hosts)."""
    args = ["curl", "-sS", "--fail", "--max-time", str(timeout), "-A", USER_AGENT, url]
    for k, v in form.items():
        args += ["--data-urlencode", "%s=%s" % (k, v)]
    return subprocess.run(args, capture_output=True, check=True, text=True).stdout


def http_get(url, timeout=120, headers=None, binary=False):
    args = ["curl", "-sS", "--fail", "-L", "--max-time", str(timeout), "-A", USER_AGENT]
    for k, v in (headers or {}).items():
        args += ["-H", "%s: %s" % (k, v)]
    args.append(url)
    r = subprocess.run(args, capture_output=True, check=True, text=not binary)
    return r.stdout


# --- geometry -------------------------------------------------------------

R_EARTH = 6371008.8


def haversine(lat1, lon1, lat2, lon2):
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R_EARTH * math.asin(math.sqrt(a))


LAT0 = (BBOX[0] + BBOX[2]) / 2
LON0 = (BBOX[1] + BBOX[3]) / 2
KX = math.cos(math.radians(LAT0)) * math.pi * R_EARTH / 180
KY = math.pi * R_EARTH / 180


def to_xy(lon, lat):
    """Local equirectangular projection in metres (good enough for ~40 km)."""
    return ((lon - LON0) * KX, (lat - LAT0) * KY)


def to_lonlat(x, y):
    return (x / KX + LON0, y / KY + LAT0)


def line_length(coords):
    """coords: list of (lon, lat)"""
    return sum(haversine(a[1], a[0], b[1], b[0]) for a, b in zip(coords, coords[1:]))


# --- text -----------------------------------------------------------------


def strip_accents(s):
    return "".join(c for c in unicodedata.normalize("NFKD", s) if not unicodedata.combining(c))


GENERIC_WORDS = {
    "stit", "szczyt", "vrch", "vrchol", "wierch", "turnia", "veza", "kopa", "kopka",
    "sedlo", "przelecz", "stity", "stitik", "hrb", "roh", "zub", "kotol", "velky", "maly",
    "wielki", "maly", "wielka", "mala", "velka", "mala", "zabi", "zabia",
}


def norm_name(s):
    if not s:
        return ""
    s = strip_accents(s.lower())
    s = s.replace("ł", "l").replace("-", " ").replace(".", " ").replace(",", " ")
    return " ".join(s.split())


def parse_ele(v):
    if v is None:
        return None
    s = str(v).replace(",", ".").replace("m", "").strip()
    try:
        x = float(s.split(";")[0].split()[0])
    except (ValueError, IndexError):
        return None
    if 300 < x < 2700:
        return round(x, 1)
    return None
