#!/usr/bin/env python3 -I
"""Ultimate Guitar helper for the find-song and add-song skills.

  scripts/ug.py search QUERY     JSON list of chord sheets, best-rated first
  scripts/ug.py sheet URL        the sheet as plain chords-over-lyrics text
  scripts/ug.py meta URL         JSON: title, artist, capo, tuning

UG pages embed their data as JSON in .js-store[data-content]; this reads
that rather than the rendered page.

Every request to UG goes through get(), which keeps us a polite visitor
whoever is calling (the skills, song-tools.py, several runs at once): pages
are cached for an hour, requests are spaced at least MIN_GAP seconds apart
across processes, and past MAX_PER_HOUR requests in an hour it refuses.
"""
import fcntl
import gzip
import hashlib
import html
import ipaddress
import json
import re
import socket
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/17.0 Safari/605.1.15")


STATE = Path(__file__).resolve().parent.parent / "logs" / "ug"
MIN_GAP = 3.0        # seconds between requests
MAX_PER_HOUR = 60
CACHE_TTL = 3600


# Redirects may only lead to public addresses (UG redirects only to itself:
# bare domain → www, http → https).
def check_public(url):
    u = urllib.parse.urlsplit(url)
    if u.scheme not in ("http", "https") or not u.hostname:
        raise ValueError(f"not an http(s) URL: {url}")
    for info in socket.getaddrinfo(u.hostname, u.port or (443 if u.scheme == "https" else 80)):
        ip = ipaddress.ip_address(info[4][0])
        if not ip.is_global:
            raise ValueError(f"{u.hostname} is not a public address")


class CheckedRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        check_public(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def get(url):
    """A UG page's text: from the cache, or fetched within the rate limits."""
    STATE.mkdir(parents=True, exist_ok=True)
    cached = STATE / (hashlib.sha256(url.encode()).hexdigest()[:24] + ".html")
    if cached.exists() and time.time() - cached.stat().st_mtime < CACHE_TTL:
        return cached.read_text(encoding="utf-8")
    with open(STATE / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)  # one request at a time, across processes
        log = STATE / "requests.json"
        now = time.time()
        try:
            stamps = [t for t in json.loads(log.read_text()) if now - t < 3600]
        except (OSError, ValueError):
            stamps = []
        if len(stamps) >= MAX_PER_HOUR:
            raise RuntimeError(f"Ultimate Guitar budget used ({MAX_PER_HOUR} requests an hour); "
                               f"try again in {int(3600 - (now - stamps[0])) // 60 + 1} min")
        if stamps:
            time.sleep(max(0.0, stamps[-1] + MIN_GAP - now))
        log.write_text(json.dumps(stamps + [time.time()]))
        req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Encoding": "gzip"})
        with urllib.request.build_opener(CheckedRedirect).open(req, timeout=30) as r:
            body = r.read()
            if r.headers.get("Content-Encoding") == "gzip":
                body = gzip.decompress(body)
    page = body.decode("utf-8", "replace")
    for old in STATE.glob("*.html"):
        if time.time() - old.stat().st_mtime > CACHE_TTL:
            old.unlink(missing_ok=True)
    cached.write_text(page, encoding="utf-8")
    return page


def page_data(url):
    try:
        page = get(url)
    except RuntimeError as e:
        sys.exit(str(e))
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
