#!/usr/bin/env python3
"""Converts chords-db (github.com/tombatossals/chords-db, MIT) into the
compact chord library ChordyCore bundles.

    npm pack @tombatossals/chords-db && tar xzf tombatossals-chords-db-*.tgz
    scripts/import-chords-db.py package/lib

Writes Sources/ChordyCore/Resources/chords.json:
    {"guitar": {"C": {"major": [{"f": [...], "g": [...], "b": [...]}, ...]}}}
`f` is each string's absolute fret, low string first (-1 = not played), `g`
the finger on it (0 = none), `b` the absolute frets barred.
"""
import json
import pathlib
import sys

src = pathlib.Path(sys.argv[1])
out = pathlib.Path(__file__).resolve().parent.parent / "Sources/ChordyCore/Resources/chords.json"

def absolute(fret, base):
    return fret if fret <= 0 else fret + base - 1

library = {}
for instrument in ("guitar", "ukulele"):
    db = json.loads((src / f"{instrument}.json").read_text())
    chords = {}
    for key, entries in db["chords"].items():
        for entry in entries:
            positions = []
            for p in entry["positions"]:
                base = p.get("baseFret", 1)
                positions.append({
                    "f": [absolute(f, base) for f in p["frets"]],
                    "g": p.get("fingers", [0] * len(p["frets"])),
                    "b": [absolute(b, base) for b in p.get("barres", [])],
                })
            chords.setdefault(key, {})[entry["suffix"]] = positions
    library[instrument] = chords

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(library, separators=(",", ":")))
print(f"wrote {out} ({out.stat().st_size // 1024} KB)")
