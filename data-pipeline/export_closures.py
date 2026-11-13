"""Seasonal trail closures for the server's notifications (backend/src/closures.json).

The same closures the app shows (the `closed` property of the trail segments), as periods with the
number of segments per side – the server announces their start (the evening before) and end.
Usage: .venv/bin/python -I export_closures.py
"""
import collections
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
SEGMENTS = os.path.join(HERE, "..", "ios", "Tatry", "Resources", "segments.geojson")
OUT = os.path.join(HERE, "..", "backend", "src", "closures.json")
MONTHS = {m: i + 1 for i, m in enumerate(["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"])}
DAYS = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]


def md(text):
    """'Nov 01' → '11-01'; a day past the month's end (OSM 'Apr 31') → its last day"""
    m, d = text.strip().lower().split()
    month = MONTHS[m[:3]]
    return "%02d-%02d" % (month, min(int(d), DAYS[month - 1]))


def main():
    periods = collections.defaultdict(collections.Counter)
    skipped = collections.Counter()
    for f in json.load(open(SEGMENTS))["features"]:
        p = f["properties"]
        raw = p.get("closed")
        if not raw:
            continue
        parts = raw.split("-")
        try:
            key = (md(parts[0]), md(parts[1]))
        except (KeyError, ValueError, IndexError):
            skipped[raw] += 1          # 'winter', 'snow' … – no dates, nothing to announce
            continue
        periods[key][p.get("country") or "?"] += 1
    out = [{"start": s, "end": e, "segments": dict(c)} for (s, e), c in sorted(periods.items())]
    with open(OUT, "w") as fh:
        json.dump(out, fh, indent=1, ensure_ascii=False)
        fh.write("\n")
    print(OUT, len(out), "periods;", "without dates:", dict(skipped))
    for p in out:
        print("  %s – %s  %s" % (p["start"], p["end"], p["segments"]))


if __name__ == "__main__":
    main()
