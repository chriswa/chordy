#!/usr/bin/env python3 -I
"""Ultimate Guitar helper for the find-song and add-song skills.

  scripts/ug.py search QUERY     JSON list of chord sheets, best-rated first
  scripts/ug.py sheet URL        the sheet as plain chords-over-lyrics text
  scripts/ug.py meta URL         JSON: title, artist, capo, tuning

UG pages embed their data as JSON in .js-store[data-content]; this reads
that rather than the rendered page.
"""
import html
import json
import re
import sys
import urllib.parse
import urllib.request

UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/17.0 Safari/605.1.15")


def page_data(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        page = r.read().decode("utf-8", "replace")
    m = re.search(r'class="js-store" data-content="([^"]*)"', page)
    if not m:
        sys.exit(f"no UG data at {url}")
    return json.loads(html.unescape(m.group(1)))["store"]["page"]["data"]


def search(query):
    q = urllib.parse.quote(query)
    data = page_data(f"https://www.ultimate-guitar.com/search.php?search_type=title&value={q}")
    out = [{"title": r["song_name"], "artist": r["artist_name"], "version": r.get("version"),
            "rating": round(r.get("rating") or 0, 2), "votes": r.get("votes") or 0, "url": r["tab_url"]}
           for r in data.get("results", []) if r.get("type") == "Chords"]
    out.sort(key=lambda r: -r["votes"])
    print(json.dumps(out, indent=1))


def sheet(url):
    content = page_data(url)["tab_view"]["wiki_tab"]["content"]
    print(re.sub(r"\[/?(ch|tab)\]", "", content.replace("\r", "")))


def meta(url):
    data = page_data(url)
    t, v = data["tab"], data["tab_view"]
    m = v.get("meta") or {}
    print(json.dumps({"title": t["song_name"], "artist": t["artist_name"], "capo": m.get("capo"),
                      "tuning": (m.get("tuning") or {}).get("value")}))


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("search", "sheet", "meta"):
        sys.exit(__doc__)
    {"search": search, "sheet": sheet, "meta": meta}[sys.argv[1]](sys.argv[2])
