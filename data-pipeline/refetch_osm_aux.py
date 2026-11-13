"""Re-fetch the smaller OSM layers one by one with pauses (the main Overpass server rate-limits bursts).

Usage: .venv/bin/python -I -u refetch_osm_aux.py
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_osm as f  # noqa: E402
from common import log, overpass  # noqa: E402

for q, name in ((f.Q_ROUTES, "osm_routes.json"), (f.Q_EXTRA, "osm_extra.json"), (f.Q_ROCK, "osm_rock.json"),
                (f.Q_BORDER, "osm_border.json"), (f.Q_PARKS, "osm_parks.json")):
    for attempt in range(4):
        try:
            overpass(q, name, True, timeout=600)
            break
        except Exception as e:  # noqa
            log("retry %s in 60 s (%s)" % (name, str(e)[:100]))
            time.sleep(60)
    time.sleep(20)
