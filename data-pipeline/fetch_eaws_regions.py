"""Avalanche warning regions of the Tatras (EAWS, CC0): which bulletin applies where.

HZS (Slovakia) issues SK-01 Vysoké Tatry – východ, SK-02 Vysoké Tatry – západ, SK-03 Západné Tatry;
TOPR (Poland) PL-12. Source: gitlab.com/eaws/eaws-regions (public/micro-regions), licence CC0 1.0.
Usage: .venv/bin/python -I fetch_eaws_regions.py [--refresh]  →  cache/eaws/<file>
"""
import os
import sys

import requests

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import CACHE, log  # noqa: E402

BASE = "https://gitlab.com/eaws/eaws-regions/-/raw/master/public/micro-regions/"
FILES = ["SK_micro-regions.geojson.json", "PL-12_micro-regions.geojson.json"]
DIR = os.path.join(CACHE, "eaws")
UA = {"User-Agent": "tatry-trail-prototype/0.1 (personal research)"}


def main():
    os.makedirs(DIR, exist_ok=True)
    for f in FILES:
        path = os.path.join(DIR, f)
        if os.path.exists(path) and "--refresh" not in sys.argv:
            continue
        r = requests.get(BASE + f, headers=UA, timeout=60)
        r.raise_for_status()
        with open(path, "wb") as fh:
            fh.write(r.content)
        log(f"{f}: {len(r.content)} bytes")


if __name__ == "__main__":
    main()
