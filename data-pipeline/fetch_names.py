"""Fetch supplementary place names (peaks, saddles, lakes) from state registers + Wikidata.

Sources
- SK: ZBGIS Geographical Names (INSPIRE WFS, GKÚ Bratislava, CC BY 4.0)
- PL: PRNG – Państwowy Rejestr Nazw Geograficznych (GUGiK WFS)
- Wikidata (CC0): labels in several languages, elevation, image

Usage: .venv/bin/python -I fetch_names.py [--refresh]
Writes cache/extra_pois.json (consumed by build.py)
"""
import html
import json
import os
import re
import sys
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import BBOX, cache_path, http_get, load_json, log, parse_ele, save_json  # noqa: E402

REFRESH = "--refresh" in sys.argv
S, W, N, E = BBOX


def cached_text(name, url, timeout=180, headers=None):
    p = cache_path(name)
    if os.path.exists(p) and not REFRESH:
        with open(p, encoding="utf-8") as f:
            return f.read()
    import time
    for attempt in range(4):
        log("GET", url[:120])
        try:
            text = http_get(url, timeout=timeout, headers=headers)
        except Exception as e:  # noqa
            text = "ExceptionReport " + str(e)
        if "ExceptionReport" not in text[:1500]:
            with open(p, "w", encoding="utf-8") as f:
                f.write(text)
            return text
        log("  server error, retrying:", text[:160].replace("\n", " "))
        time.sleep(10 * (attempt + 1))
    raise RuntimeError("service kept failing: " + url[:100])


def inside(lat, lon):
    return S <= lat <= N and W <= lon <= E


# --- ZBGIS (SK) ---------------------------------------------------------------------
ZBGIS_URL = ("https://inspirews.skgeodesy.sk/geoserver/gn/ows?service=WFS&version=1.1.0&request=GetFeature"
             "&typeName=gn:GN.GeographicalNames&maxFeatures=5000&srsName=EPSG:4326"
             "&bbox={w},{s},{e},{n},EPSG:4326").format(s=S, w=W, n=N, e=E)
ZBGIS_TYPES = {
    "Vrch": "peak",
    "Priesmyk, sedlo": "saddle",
    "Jazero, jazerá, pleso, plesá": "lake",
    "Vodopád": "waterfall",
    # named terrain – searchable, shown as map labels
    "Dolina": "valley", "Kotlina": "valley",
    "Roklina, strž, žľab": "gully",
    "Lúka, pasienok": "meadow",
    "Hrebeň, chrbát": "ridge",
    "Skala, skaly": "rock",
    "Vodný tok": "stream",
    "Svah": "slope",
}


def zbgis():
    # two halves – the whole Tatras in one request is too heavy for the service
    mid = (W + E) / 2
    xml = ""
    for i, (w_, e_) in enumerate(((W, mid), (mid, E))):
        url = ZBGIS_URL.replace("&bbox={w},{s},{e},{n},EPSG:4326".format(s=S, w=W, n=N, e=E),
                                "&bbox={w},{s},{e},{n},EPSG:4326".format(s=S, w=w_, n=N, e=e_))
        xml += cached_text("zbgis_gn_%d.xml" % i, url)
    out = []
    for m in re.finditer(r"<gn:NamedPlace .*?</gn:NamedPlace>", xml, re.S):
        block = m.group(0)
        g = re.search(r"<gn:geometry>POINT \(([-\d.]+) ([-\d.]+)\)</gn:geometry>", block)
        lt = re.search(r'<gmd:LocalisedCharacterString locale="sk-SK">([^<]*)<', block)
        names = re.findall(r"<gn:text>([^<]*)</gn:text>", block)
        if not (g and lt and names):
            continue
        typ = ZBGIS_TYPES.get(html.unescape(lt.group(1)))
        if not typ:
            continue
        lon, lat = float(g.group(1)), float(g.group(2))
        if not inside(lat, lon):
            continue
        name = html.unescape(names[0]).strip()
        out.append({"type": typ, "name": name, "lat": lat, "lon": lon, "src": "zbgis", "lang": "sk",
                    "names": {"alt_name": html.unescape(names[1])} if len(names) > 1 else {}})
    log("zbgis:", len(out))
    return out


# --- PRNG (PL) ----------------------------------------------------------------------
PRNG_LAYERS = ["O1_UrzedoweNazwyObiektowFizjograficznych", "O2_ZestandaryzowaneNazwyObiektowFizjograficznych",
               "O3_PozostaleNazwyObiektowFizjograficznych"]
PRNG_URL = ("https://mapy.geoportal.gov.pl/wss/service/PZGiK/PRNG/WFS/GeographicalNames?service=WFS&version=1.1.0"
            "&request=GetFeature&typeName=ms:{layer}&srsName=EPSG:4326&bbox={s},{w},{n},{e},EPSG:4326")
PRNG_TYPES = {
    "góra, szczyt": "peak", "turnia": "peak", "wzgórze, wzniesienie": "peak",
    "przełęcz": "saddle", "jezioro": "lake", "jeziora": "lake", "wodospad": "waterfall",
    # named terrain – searchable, shown as map labels
    "dolina": "valley", "kotlina": "valley", "cyrk lodowcowy": "valley", "zagłębienie": "valley",
    "żleb": "gully", "wąwóz": "gully",
    "polana": "meadow", "hala": "meadow", "łąka": "meadow", "łąki": "meadow",
    "grań": "ridge", "grzęda": "ridge",
    "skała": "rock", "skały": "rock", "urwisko": "rock",
    "potok": "stream",
    "zbocze, stok": "slope", "piarg": "slope",
}


def prng():
    out = []
    seen = set()
    for layer in PRNG_LAYERS:
        xml = cached_text("prng_%s.xml" % layer, PRNG_URL.format(layer=layer, s=S, w=W, n=N, e=E), timeout=300)
        for m in re.finditer(r"<gml:featureMember>(.*?)</gml:featureMember>", xml, re.S):
            block = m.group(1)
            pos = re.search(r"<gml:Point[^>]*>\s*<gml:pos>([-\d.]+) ([-\d.]+)</gml:pos>", block)
            kind = re.search(r"<ms:RODZAJOBIEKTU>([^<]*)<", block)
            name = re.search(r"<ms:NAZWAGLOWNA>([^<]*)<", block)
            pid = re.search(r"<ms:IDENTYFIKATORPRNG>([^<]*)<", block)
            if not (pos and kind and name):
                continue
            typ = PRNG_TYPES.get(html.unescape(kind.group(1)).strip())
            if not typ:
                continue
            lat, lon = float(pos.group(1)), float(pos.group(2))
            if not inside(lat, lon):
                continue
            key = pid.group(1) if pid else (name.group(1), lat, lon)
            if key in seen:
                continue
            seen.add(key)
            alt = re.search(r"<ms:NAZWYOBOCZNE>([^<]*)<", block)
            names = {}
            if alt and alt.group(1).strip():
                names["alt_name"] = html.unescape(alt.group(1)).strip()
            out.append({"type": typ, "name": html.unescape(name.group(1)).strip(), "lat": lat, "lon": lon,
                        "src": "prng", "lang": "pl", "names": names})
    log("prng:", len(out))
    return out


# --- Wikidata -----------------------------------------------------------------------
WD_QUERY = """
SELECT ?item ?coord ?inst ?ele ?image ?sk ?pl ?cs ?hu ?de ?en WHERE {
  SERVICE wikibase:box {
    ?item wdt:P625 ?coord .
    bd:serviceParam wikibase:cornerSouthWest "Point(%(w)s %(s)s)"^^geo:wktLiteral .
    bd:serviceParam wikibase:cornerNorthEast "Point(%(e)s %(n)s)"^^geo:wktLiteral .
  }
  ?item wdt:P31 ?inst .
  VALUES ?inst { wd:Q8502 wd:Q207326 wd:Q133056 wd:Q23397 wd:Q54050 wd:Q1437459 wd:Q3504248 wd:Q34763 wd:Q131681 wd:Q35666 wd:Q842402 }
  OPTIONAL { ?item wdt:P2044 ?ele }
  OPTIONAL { ?item wdt:P18 ?image }
  OPTIONAL { ?item rdfs:label ?sk FILTER(lang(?sk) = "sk") }
  OPTIONAL { ?item rdfs:label ?pl FILTER(lang(?pl) = "pl") }
  OPTIONAL { ?item rdfs:label ?cs FILTER(lang(?cs) = "cs") }
  OPTIONAL { ?item rdfs:label ?hu FILTER(lang(?hu) = "hu") }
  OPTIONAL { ?item rdfs:label ?de FILTER(lang(?de) = "de") }
  OPTIONAL { ?item rdfs:label ?en FILTER(lang(?en) = "en") }
}
"""
WD_TYPES = {
    "Q8502": "peak", "Q207326": "peak", "Q54050": "peak", "Q1437459": "peak", "Q3504248": "peak",  # mountain, summit, hill, …
    "Q133056": "saddle", "Q842402": "saddle",
    "Q23397": "lake", "Q131681": "lake",
    "Q34763": "peak", "Q35666": "peak",
}


def wikidata():
    q = WD_QUERY % {"s": S, "w": W, "n": N, "e": E}
    url = "https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(q)
    data = json.loads(cached_text("wikidata.json", url, headers={"Accept": "application/sparql-results+json"}))
    items = {}
    for b in data["results"]["bindings"]:
        qid = b["item"]["value"].rsplit("/", 1)[-1]
        typ = WD_TYPES.get(b["inst"]["value"].rsplit("/", 1)[-1])
        m = re.match(r"Point\(([-\d.]+) ([-\d.]+)\)", b["coord"]["value"])
        if not (typ and m):
            continue
        lon, lat = float(m.group(1)), float(m.group(2))
        if not inside(lat, lon):
            continue
        it = items.setdefault(qid, {"type": typ, "lat": lat, "lon": lon, "src": "wikidata", "wikidata": qid, "names": {}})
        for lang in ("sk", "pl", "cs", "hu", "de", "en"):
            if lang in b:
                it["names"][lang] = b[lang]["value"]
        if "ele" in b and not it.get("ele"):
            it["ele"] = parse_ele(b["ele"]["value"])
        if "image" in b and not it.get("image"):
            it["image"] = urllib.parse.unquote(b["image"]["value"].rsplit("/", 1)[-1])
    out = []
    for qid, it in items.items():
        n = it["names"]
        # local name: Slovak on SK side, Polish on PL side – we don't know the side here, prefer sk then pl
        it["name"] = n.get("sk") or n.get("pl") or n.get("cs") or n.get("en") or ""
        it["lang"] = "sk" if n.get("sk") else ("pl" if n.get("pl") else None)
        if it["name"] and re.match(r"^Q\d+$", it["name"]):
            continue
        out.append(it)
    log("wikidata:", len(out))
    return out


if __name__ == "__main__":
    allx = []
    for fn in (zbgis, prng, wikidata):
        try:
            allx += fn()
        except Exception as e:  # keep going – every source is optional
            log("!!", fn.__name__, "failed:", e)
    save_json(cache_path("extra_pois.json"), allx, pretty=True)
    log("extra pois total:", len(allx))
