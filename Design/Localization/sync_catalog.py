#!/usr/bin/env python3
"""Sync SimpleLedger/Localizable.xcstrings with the strings the compiler extracted.

Xcode updates the catalog by itself when you build in the Xcode app; a
command-line build (xcodebuild) does not. After such a build, run:

    python3 Design/Localization/sync_catalog.py <DerivedDataPath>

- New keys are added with no translation (state "new" in Xcode).
- Keys no longer in the code are marked "stale" (translations are kept).
- Existing translations and manual entries are never changed.
"""
import glob
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CATALOG = os.path.join(ROOT, "SimpleLedger", "Localizable.xcstrings")


def extracted_keys(derived_data):
    pattern = os.path.join(derived_data, "Build", "Intermediates.noindex", "SimpleLedger.build",
                           "*-iphonesimulator", "SimpleLedger.build", "Objects-normal", "*", "*.stringsdata")
    keys = {}
    files = glob.glob(pattern)
    if not files:
        sys.exit(f"No .stringsdata files under {derived_data}; build the app first.")
    for path in files:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        for table, entries in data.get("tables", {}).items():
            if table != "Localizable":
                continue
            for entry in entries:
                keys.setdefault(entry["key"], entry.get("comment") or "")
    return keys


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    keys = extracted_keys(sys.argv[1])
    with open(CATALOG, encoding="utf-8") as f:
        catalog = json.load(f)
    strings = catalog.setdefault("strings", {})
    added = stale = revived = 0
    for key, comment in keys.items():
        entry = strings.get(key)
        if entry is None:
            strings[key] = {"comment": comment} if comment else {}
            added += 1
        elif entry.get("extractionState") == "stale":
            del entry["extractionState"]
            revived += 1
    for key, entry in strings.items():
        if key not in keys and entry.get("extractionState") not in ("manual", "stale"):
            entry["extractionState"] = "stale"
            stale += 1
    catalog["strings"] = dict(sorted(strings.items()))
    with open(CATALOG, "w", encoding="utf-8") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, separators=(",", " : "))
        f.write("\n")
    print(f"{len(keys)} keys in code; added {added}, marked stale {stale}, revived {revived}; "
          f"catalog now {len(strings)} entries.")


if __name__ == "__main__":
    main()
