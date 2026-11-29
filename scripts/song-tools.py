#!/usr/bin/env python3 -I
"""The tools headless Claude gets when the Chordy server runs /find-song and
/fetch-song: a tiny MCP server over stdio (newline-delimited JSON-RPC).

These are the only things those runs can do besides web search. None of them
writes anything: Claude replies with JSON and scripts/server.py does any
writing. fetch_page is GET-only and refuses non-public addresses, so a prompt
injection on a chord site can't use it to poke at this Mac or the tailnet.
"""
import html
import ipaddress
import json
import re
import socket
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import ug  # noqa: E402 — for its rate-limited get()
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/17.0 Safari/605.1.15")
MAX_PAGE = 3_000_000   # bytes read from a page
MAX_TEXT = 200_000     # characters returned to Claude


def run(script, *args, stdin=None):
    proc = subprocess.run([sys.executable, "-I", str(HERE / script), *args], input=stdin,
                          capture_output=True, text=True, timeout=120)
    if proc.returncode != 0:
        raise RuntimeError((proc.stderr or proc.stdout).strip()[-1000:])
    return proc.stdout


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


def fetch_page(url, raw_html=False):
    check_public(url)
    host = urllib.parse.urlsplit(url).hostname.lower()
    if host == "ultimate-guitar.com" or host.endswith(".ultimate-guitar.com"):
        body = ug.get(url)  # cached and throttled
    else:
        opener = urllib.request.build_opener(CheckedRedirect)
        req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en"})
        with opener.open(req, timeout=30) as r:
            body = r.read(MAX_PAGE).decode(r.headers.get_content_charset() or "utf-8", "replace")
    body = re.sub(r"(?is)<(script|style|svg|noscript)\b.*?</\1>|<!--.*?-->", "", body)
    if not raw_html:
        body = re.sub(r"(?i)<br\s*/?>|</(p|div|li|h\d|tr|pre)>", "\n", body)
        body = html.unescape(re.sub(r"<[^>]+>", "", body))
        body = re.sub(r"\n[ \t]*\n(\s*\n)+", "\n\n", body)
    return body[:MAX_TEXT]


def to_chordpro(sheet, title, artist, capo=None, source=None):
    args = ["--stdout", "--title", title, "--artist", artist]
    if capo:
        args += ["--capo", str(int(capo))]
    if source:
        args += ["--source", source]
    return run("to-chordpro.py", *args, stdin=sheet)


S = {"type": "string"}
TOOLS = {
    "ug_search": ("Search Ultimate Guitar for chord sheets. Returns JSON: title, artist, version, "
                  "rating, votes, url; most votes first.",
                  {"query": S}, ["query"], lambda a: run("ug.py", "search", a["query"])),
    "ug_sheet": ("An Ultimate Guitar chord sheet as plain chords-over-lyrics text.",
                 {"url": S}, ["url"], lambda a: run("ug.py", "sheet", a["url"])),
    "ug_meta": ("JSON title, artist, capo and tuning of an Ultimate Guitar sheet.",
                {"url": S}, ["url"], lambda a: run("ug.py", "meta", a["url"])),
    "fetch_page": ("GET a public web page. Returns its text (tags stripped, whitespace kept), or "
                   "the HTML minus scripts and styles if raw_html is true. Truncated at 200k chars.",
                   {"url": S, "raw_html": {"type": "boolean"}}, ["url"],
                   lambda a: fetch_page(a["url"], bool(a.get("raw_html")))),
    "to_chordpro": ("Convert a chords-over-lyrics sheet (chord lines above lyric lines, columns "
                    "exact, [Section] headings on their own lines) to ChordPro text. Writes nothing.",
                    {"sheet": S, "title": S, "artist": S, "capo": {"type": "integer"}, "source": S},
                    ["sheet", "title", "artist"],
                    lambda a: to_chordpro(a["sheet"], a["title"], a["artist"], a.get("capo"), a.get("source"))),
}


def handle(msg):
    method, params = msg.get("method"), msg.get("params") or {}
    if method == "initialize":
        return {"protocolVersion": params.get("protocolVersion", "2025-06-18"),
                "capabilities": {"tools": {}}, "serverInfo": {"name": "chordy", "version": "1"}}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [{"name": n, "description": d,
                           "inputSchema": {"type": "object", "properties": p, "required": r}}
                          for n, (d, p, r, _) in TOOLS.items()]}
    if method == "tools/call":
        tool = TOOLS.get(params.get("name"))
        if not tool:
            raise ValueError(f"unknown tool {params.get('name')}")
        try:
            return {"content": [{"type": "text", "text": tool[3](params.get("arguments") or {})}]}
        except Exception as e:  # noqa: BLE001 — reported to Claude as a tool error
            return {"content": [{"type": "text", "text": f"{type(e).__name__}: {e}"}], "isError": True}
    raise LookupError(method)


for line in sys.stdin:
    if not line.strip():
        continue
    msg = json.loads(line)
    if "id" not in msg:
        continue  # a notification
    try:
        reply = {"jsonrpc": "2.0", "id": msg["id"], "result": handle(msg)}
    except LookupError as e:
        reply = {"jsonrpc": "2.0", "id": msg["id"], "error": {"code": -32601, "message": f"no method {e}"}}
    except Exception as e:  # noqa: BLE001
        reply = {"jsonrpc": "2.0", "id": msg["id"], "error": {"code": -32603, "message": str(e)}}
    sys.stdout.write(json.dumps(reply) + "\n")
    sys.stdout.flush()
