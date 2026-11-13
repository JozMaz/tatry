"""Photos for places (peaks, lakes, saddles, huts …) – only freely licensed images from
Wikimedia Commons, always with author + licence (needed for attribution in the app).

1. Wikidata P18 (image) of every place that has a Wikidata ID (OSM tag `wikidata` or Wikidata itself)
2. if there is none: the lead image of its Wikipedia article (sk, pl, cs, en, de, hu – `pilicense=free`)
3. author + licence of each file from the Commons API (extmetadata); files not on Commons are dropped

Usage: .venv/bin/python -I fetch_photos.py [--refresh]
Writes cache/photos.json: {"byQid": {Q…: file}, "files": {file: {"by": …, "lic": …}}}
"""
import html
import json
import os
import re
import sys
import time
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import cache_path, http_get, load_json, log, save_json  # noqa: E402

REFRESH = "--refresh" in sys.argv
WIKIS = ["sk", "pl", "cs", "en", "de", "hu"]


def api(url, params):
    q = urllib.parse.urlencode(dict(params, format="json", formatversion=2))
    for attempt in range(8):
        try:
            return json.loads(http_get(url + "?" + q, timeout=90))
        except Exception as e:  # noqa
            log("  retry", attempt + 1, str(e)[-100:])
            time.sleep(20 * (attempt + 1))
    raise RuntimeError("API failed: " + url)


def chunks(xs, n=50):
    xs = list(xs)
    for i in range(0, len(xs), n):
        yield xs[i:i + n]


def qids():
    out = set()
    for el in load_json(cache_path("osm_pois.json"))["elements"]:
        q = el.get("tags", {}).get("wikidata", "")
        if re.match(r"^Q\d+$", q):
            out.add(q)
    for x in load_json(cache_path("extra_pois.json")):
        if x.get("wikidata"):
            out.add(x["wikidata"])
    return sorted(out)


def strip_html(s):
    s = re.sub(r"<[^>]+>", "", s or "")
    return re.sub(r"\s+", " ", html.unescape(s)).strip()


def main():
    out_path = cache_path("photos.json")
    if os.path.exists(out_path) and not REFRESH:
        log("photos: cached")
        return
    ids = qids()
    log("wikidata items:", len(ids))
    by_qid, sitelinks = {}, {}
    # P18 via SPARQL GET (light; POST gets refused), sitelinks via wbgetentities (only sitelinks, only our wikis)
    for batch in chunks(ids, 100):
        q = "SELECT ?item ?img WHERE { VALUES ?item { %s } ?item wdt:P18 ?img }" % " ".join("wd:" + x for x in batch)
        d = None
        for attempt in range(8):
            try:
                d = json.loads(http_get("https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(q), timeout=90))
                break
            except Exception as e:  # noqa
                log("  retry", attempt + 1, str(e)[-80:])
                time.sleep(30 * (attempt + 1))
        if d is None:
            raise RuntimeError("SPARQL failed")
        for b in d["results"]["bindings"]:
            qid = b["item"]["value"].rsplit("/", 1)[-1]
            by_qid.setdefault(qid, urllib.parse.unquote(b["img"]["value"].rsplit("/", 1)[-1]).replace("_", " "))
        time.sleep(2)
    for batch in chunks([q for q in ids if q not in by_qid]):
        d = api("https://www.wikidata.org/w/api.php", {"action": "wbgetentities", "ids": "|".join(batch), "props": "sitelinks",
                                                      "sitefilter": "|".join(w + "wiki" for w in WIKIS)})
        for q, ent in (d.get("entities") or {}).items():
            sl = ent.get("sitelinks") or {}
            sitelinks[q] = {w: sl[w + "wiki"]["title"] for w in WIKIS if w + "wiki" in sl}
        time.sleep(1.5)
    log("P18 images:", len(by_qid))

    # Wikipedia lead images (free licences only) for the rest
    lead = 0
    for w in WIKIS:
        todo = {t: q for q, s in sitelinks.items() if q not in by_qid and w in s for t in [s[w]]}
        for batch in chunks(todo):
            d = api("https://%s.wikipedia.org/w/api.php" % w, {"action": "query", "prop": "pageimages", "piprop": "name",
                                                              "pilicense": "free", "titles": "|".join(batch), "redirects": 1})
            norm = {n["to"]: n["from"] for n in (d.get("query", {}).get("normalized") or [])}
            redir = {r["to"]: r["from"] for r in (d.get("query", {}).get("redirects") or [])}
            for page in d.get("query", {}).get("pages", []):
                name = page.get("pageimage")
                t = page.get("title")
                t = redir.get(t, t)
                t = norm.get(t, t)
                if name and t in todo and todo[t] not in by_qid:
                    by_qid[todo[t]] = name.replace("_", " ")
                    lead += 1
            time.sleep(0.5)
    log("Wikipedia lead images:", lead)

    # author + licence from Commons (drops files that are not on Commons, e.g. local non-free uploads)
    files = {}
    for batch in chunks(sorted(set(by_qid.values()))):
        d = api("https://commons.wikimedia.org/w/api.php", {
            "action": "query", "prop": "imageinfo", "iiprop": "extmetadata",
            "iiextmetadatafilter": "Artist|LicenseShortName|Credit", "titles": "|".join("File:" + f for f in batch)})
        norm = {n["to"]: n["from"] for n in (d.get("query", {}).get("normalized") or [])}
        for page in d.get("query", {}).get("pages", []):
            if page.get("missing") or not page.get("imageinfo"):
                continue
            meta = page["imageinfo"][0].get("extmetadata", {})
            lic = strip_html(meta.get("LicenseShortName", {}).get("value"))
            if not lic:
                continue
            title = norm.get(page["title"], page["title"])
            files[title[5:]] = {"by": strip_html(meta.get("Artist", {}).get("value"))[:120] or "neznámý autor", "lic": lic}
        time.sleep(0.5)
    by_qid = {q: f for q, f in by_qid.items() if f in files}
    save_json(out_path, {"byQid": by_qid, "files": files}, pretty=True)
    log("photos with author + licence:", len(by_qid), "(files %d)" % len(files))


if __name__ == "__main__":
    main()
