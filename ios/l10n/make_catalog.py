"""Build Tatry/Resources/Localizable.xcstrings (Apple String Catalog – the iOS way of i18n).

Source language Czech; Slovak + Polish from translations.py. The keys are the ones the Swift
compiler extracted (build with SWIFT_EMIT_LOC_STRINGS=YES → *.stringsdata in DerivedData).

Usage: python3 l10n/make_catalog.py <DerivedData>/Build/Intermediates.noindex/Tatry.build/<config>/Tatry.build
Reports keys without a translation and translations whose key is not used in the code.
"""
import glob
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from translations import PLURALS, SAME, T  # noqa: E402

build_dir = sys.argv[1]
keys = set()
for f in glob.glob(os.path.join(build_dir, "Objects-normal", "*", "*.stringsdata")):
    for entries in json.load(open(f)).get("tables", {}).values():
        keys.update(e["key"] for e in entries)

strings = {}
missing = []
for k in sorted(keys):
    if k in PLURALS:
        strings[k] = {"localizations": {lang: {"variations": {"plural": {
            form: {"stringUnit": {"state": "translated", "value": v}} for form, v in forms.items()}}}
            for lang, forms in PLURALS[k].items()}}
        continue
    if k in SAME or not any(ch.isalpha() for ch in k):
        strings[k] = {"shouldTranslate": False}
        continue
    if k not in T:
        missing.append(k)
        strings[k] = {}
        continue
    sk, pl = T[k]
    strings[k] = {"localizations": {
        "sk": {"stringUnit": {"state": "translated", "value": sk}},
        "pl": {"stringUnit": {"state": "translated", "value": pl}},
    }}

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tatry", "Resources", "Localizable.xcstrings")
with open(out, "w", encoding="utf-8") as f:
    json.dump({"sourceLanguage": "cs", "strings": strings, "version": "1.0"}, f, ensure_ascii=False, indent=2, sort_keys=True)
print("catalog: %d keys, %d without translation" % (len(strings), len(missing)))
for k in missing:
    print("  MISSING:", repr(k))
unused = sorted(set(T) - keys)
if unused:
    print("translations not used in code (literal not marked for localization?):")
    for k in unused:
        print("  UNUSED:", repr(k))
