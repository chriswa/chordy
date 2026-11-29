#!/usr/bin/env python3 -I
"""Convert a plain-text chord sheet (chords on their own line above the
lyrics) into a ChordPro file in Songs/.

usage: scripts/to-chordpro.py --title T --artist A [--capo N] [--source URL] < sheet.txt

Getting the sheet off a website is the fuzzy part and isn't done here (see
.claude/commands/add-song.md). This script does only the column arithmetic:
each chord line is merged into the lyric line below it as inline [Chord]
markers, so the app keeps each chord over its syllable however it wraps.

Input conventions:
  [Verse 1]            a section heading, on its own line
  C   G    Am          a chord line: every token is a chord (or x2, |, -, N.C.)
  lyrics               anything else
"""
import argparse
import json
import os
import re
import sys
import unicodedata

SONGS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Songs")
CHORD = re.compile(
    r"^\(?[A-G][#b]?(m|maj|min|dim|aug|sus|add|M|\+|-|°|ø|\d|\(|\)|#|b)*"
    r"(/[A-G][#b]?)?\)?$")
FILLER = re.compile(r"^(x\d+|\d+x|\||-+|/|N\.?C\.?|\(|\)|\.+)$", re.I)
SECTION = re.compile(r"^\s*\[([^\]]+)\]\s*$")


def is_chord_line(line):
    tokens = line.split()
    return bool(tokens) and all(CHORD.match(t) or FILLER.match(t) for t in tokens) \
        and any(CHORD.match(t) for t in tokens)


def chords_of(line):
    """[(column, chord)] for each chord token; filler tokens are dropped."""
    return [(m.start(), m.group()) for m in re.finditer(r"\S+", line) if CHORD.match(m.group())]


def merge(chords, lyric):
    lyric = lyric.rstrip().ljust(max(c for c, _ in chords))
    for col, chord in sorted(chords, reverse=True):
        lyric = lyric[:col] + f"[{chord}]" + lyric[col:]
    return lyric.strip()


def convert(lines):
    out, i = [], 0
    def gap():
        if out and out[-1] != "":
            out.append("")
    while i < len(lines):
        line = lines[i].rstrip().expandtabs(8)
        nxt = lines[i + 1].rstrip().expandtabs(8) if i + 1 < len(lines) else ""
        if not line.strip():
            gap()
        elif SECTION.match(line):
            gap()
            out.append("{comment: %s}" % SECTION.match(line).group(1).strip())
        elif is_chord_line(line):
            if nxt.strip() and not is_chord_line(nxt) and not SECTION.match(nxt):
                out.append(merge(chords_of(line), nxt))
                i += 1
            else:
                out.append("  ".join(f"[{c}]" for _, c in chords_of(line)))
        else:
            out.append(line.strip())
        i += 1
    while out and out[-1] == "":
        out.pop()
    while out and out[0] == "":
        out.pop(0)
    return out


def slug(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--title", required=True)
    ap.add_argument("--artist", required=True)
    ap.add_argument("--capo", type=int)
    ap.add_argument("--source")
    ap.add_argument("--stdout", action="store_true", help="print instead of writing Songs/")
    a = ap.parse_args()
    header = [f"{{title: {a.title}}}", f"{{artist: {a.artist}}}"]
    if a.capo:
        header.append(f"{{capo: {a.capo}}}")
    if a.source:
        header.append(f"{{source: {a.source}}}")
    text = "\n".join(header + [""] + convert(sys.stdin.read().replace("\r", "").split("\n"))) + "\n"
    if a.stdout:
        sys.stdout.write(text)
        return
    # Into the owner profile's folder once there are profiles (see server.py).
    folder = SONGS
    try:
        with open(os.path.join(SONGS, "profiles.json")) as f:
            folder = os.path.join(SONGS, json.load(f)["owner"])
    except (OSError, ValueError, KeyError):
        pass
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, f"{slug(a.artist)}--{slug(a.title)}.cho")
    with open(path, "w") as f:
        f.write(text)
    print(os.path.relpath(path))


if __name__ == "__main__":
    main()
