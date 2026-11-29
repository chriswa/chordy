#!/usr/bin/env python3 -I
"""Chordy's song server. The app reaches it over the tailnet through
`tailscale serve` (https://<this mac>.ts.net:8443 → 127.0.0.1:8787), or
directly on the local network at http://<this mac>.local:8787 from devices
that aren't on the tailnet. Every request carries CHORDY_TOKEN (from
Local.xcconfig) and the profile it's for.

Each profile (one per Apple account; see App/Profile.swift) has its own
folder of songs, Songs/<profile>/. The first profile to connect is the owner:
it takes over any songs from before profiles, and requests without a profile
(curl, scripts) mean the owner's.

  GET    /songs        {"songs": [{id, title, artist, added}], "jobs": [...]}, newest first
  GET    /songs/<id>   the song's ChordPro text
  POST   /search       {"query": "..."} → {"search": {id, status, step, progress}}  (runs /find-song)
  GET    /search/<id>  the same, with "results" once status is "done" (~1 min)
  POST   /add          {"title", "artist", "url"} → {"job": {...}}  (queues /fetch-song)
  DELETE /songs/<id>   delete a song
  DELETE /jobs/<id>    forget a failed add

Searches and adds run a locked-down `claude -p` in this repo (see claude()):
Claude replies with JSON and this server does the writing. Songs/ isn't in git
(the lyrics are copyrighted), so songs are just files there. Adds run one at a
time. Jobs live in memory: a restart forgets them.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import threading
import time
import unicodedata
import urllib.parse
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Queue

ROOT = Path(__file__).resolve().parent.parent
SONGS = ROOT / "Songs"
SONGS.mkdir(exist_ok=True)
PROFILES = SONGS / "profiles.json"
PORT = int(os.environ.get("CHORDY_PORT", "8787"))
HOST = os.environ.get("CHORDY_HOST", "0.0.0.0")


def xcconfig(key: str) -> str:
    try:
        text = (ROOT / "Local.xcconfig").read_text()
    except OSError:
        return ""
    m = re.search(r"^\s*" + key + r"\s*=\s*(\S*)", text, re.M)
    return m.group(1) if m else ""


TOKEN = os.environ.get("CHORDY_TOKEN") or xcconfig("CHORDY_TOKEN")
CLAUDE = os.environ.get("CHORDY_CLAUDE", "/opt/homebrew/bin/claude")
ID = re.compile(r"^[a-z0-9-]+$")
PROFILE = re.compile(r"^[a-z0-9-]{8,64}$")

jobs: dict[str, dict] = {}
jobs_lock = threading.Lock()
queue: Queue = Queue()
# Searches run in the background and the app polls them: GET /search/<id>.
searches: dict[str, dict] = {}
searches_lock = threading.Lock()


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, file=sys.stderr, flush=True)


# MARK: profiles

profiles_lock = threading.Lock()


def profile_dir(profile: str | None) -> Path:
    """The profile's song folder; no profile means the owner's."""
    with profiles_lock:
        try:
            data = json.loads(PROFILES.read_text())
        except (OSError, ValueError):
            data = {}
        profile = profile or data.get("owner")
        if not profile:
            return SONGS
        folder = SONGS / profile
        if not data.get("owner"):
            # The first profile ever: it gets the songs from before profiles.
            folder.mkdir(exist_ok=True)
            for p in SONGS.glob("*.cho"):
                p.rename(folder / p.name)
            PROFILES.write_text(json.dumps({"owner": profile}) + "\n")
            log("owner profile", profile)
        folder.mkdir(exist_ok=True)
        return folder


# MARK: songs

def song_summary(path: Path) -> dict:
    text = path.read_text(encoding="utf-8", errors="replace")
    def directive(*keys):
        for k in keys:
            m = re.search(r"^\{\s*" + k + r"\s*:\s*(.*?)\s*\}\s*$", text, re.M | re.I)
            if m:
                return m.group(1)
        return None
    st = path.stat()
    return {"id": path.stem, "title": directive("title", "t") or path.stem,
            "artist": directive("artist", "a") or "",
            "added": getattr(st, "st_birthtime", st.st_mtime)}


def song_ids(folder: Path) -> set:
    return {p.stem for p in folder.glob("*.cho")}


def public(job: dict) -> dict:
    return {k: v for k, v in job.items() if k not in ("before", "folder")}


def list_songs(folder: Path) -> dict:
    with jobs_lock:
        pending = sorted((j for j in jobs.values() if j["folder"] == folder),
                         key=lambda j: -j["started"])
        # A song written by an add that hasn't finished stays hidden: the job's
        # row stands for it until then, so the list never shows both.
        hidden = set()
        for j in pending:
            if j["status"] == "adding":
                hidden |= song_ids(folder) - j["before"]
    songs = sorted((song_summary(p) for p in folder.glob("*.cho") if p.stem not in hidden),
                   key=lambda s: -s["added"])
    return {"songs": songs, "jobs": [public(j) for j in pending]}


songs_lock = threading.Lock()


def delete_song(folder: Path, song_id: str):
    path = folder / f"{song_id}.cho"
    with songs_lock:
        path.unlink()
    log("deleted", song_id)


# MARK: claude -p

# Headless runs read arbitrary web pages, so a page could carry a prompt
# injection. They get no shell and no file access: only web search and the
# read-only tools in song-tools.py, and dontAsk refuses everything else. They
# reply with JSON, and this server does all the writing.
MCP = json.dumps({"mcpServers": {"chordy": {
    "command": "/usr/bin/python3", "args": ["-I", str(ROOT / "scripts/song-tools.py")]}}})
# Nor do they see the operator's own instructions or memory: only this
# repo's CLAUDE.md and skills.
SETTINGS = json.dumps({"claudeMdExcludes": [str(Path.home() / ".claude" / "CLAUDE.md")],
                       "autoMemoryEnabled": False})
FIND_TOOLS = ["WebSearch", "mcp__chordy__ug_search"]
FETCH_TOOLS = ["mcp__chordy__ug_search", "mcp__chordy__ug_sheet", "mcp__chordy__ug_meta",
               "mcp__chordy__fetch_page", "mcp__chordy__to_chordpro"]


def claude(prompt: str, tools: list, timeout: int, on_tool=None) -> str:
    """Runs a locked-down headless Claude Code turn in the repo and returns its
    reply. `on_tool(name, input)` hears about each tool call as it happens, so
    the app can show what's going on; `on_tool("", {})` means it's writing."""
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("CLAUDE", "ANTHROPIC")) and k not in {"CLAUDECODE", "AI_AGENT"}}
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    builtin = ",".join(t for t in tools if not t.startswith("mcp__"))
    cmd = [CLAUDE, "-p", prompt, "--output-format", "stream-json", "--verbose", "--permission-mode", "dontAsk",
           "--strict-mcp-config", "--mcp-config", MCP, "--settings", SETTINGS, "--tools", builtin,
           "--allowedTools", ",".join(tools)]
    log("claude:", prompt)
    started = time.time()
    proc = subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            text=True, stdin=subprocess.DEVNULL)
    killer = threading.Timer(timeout, proc.kill)
    killer.start()
    out, tail = None, []
    try:
        for line in proc.stdout:
            tail = (tail + [line])[-5:]
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("type") == "result":
                out = event
            elif event.get("type") == "assistant" and on_tool:
                for part in event.get("message", {}).get("content", []):
                    if part.get("type") == "tool_use":
                        on_tool(part.get("name", ""), part.get("input") or {})
                    elif part.get("type") == "text":
                        on_tool("", {})
        proc.wait()
    finally:
        killer.cancel()
    log(f"claude done in {time.time() - started:.0f}s, exit {proc.returncode}")
    if proc.returncode != 0 or out is None:
        err = (proc.stderr.read() if proc.stderr else "") or "".join(tail)
        raise RuntimeError(err.strip()[-500:] or f"claude exited {proc.returncode}")
    for d in out.get("permission_denials") or []:
        log("denied:", json.dumps(d)[:300])
    if out.get("is_error"):
        raise RuntimeError(str(out.get("result"))[-500:])
    return out.get("result") or ""


# MARK: progress

class Progress:
    """What a search or add is doing, for the app: a line of text and a
    rough fraction done. It only ever moves forward."""

    def __init__(self, record: dict, lock: threading.Lock, step: str):
        self.record, self.lock = record, lock
        self.set(step, 0.03)

    def set(self, step: str, progress: float):
        with self.lock:
            self.record["step"] = step
            self.record["progress"] = round(max(self.record.get("progress") or 0, min(progress, 0.97)), 3)

    def creep(self, step: str, ceiling: float):
        """Part of the way toward `ceiling`, for steps that may repeat."""
        p = self.record.get("progress") or 0
        self.set(step, p + (ceiling - p) * 0.35)


def host(url: str) -> str:
    return re.sub(r"^www\.", "", urllib.parse.urlsplit(str(url)).hostname or "the page")


def search_steps(progress: Progress):
    def on_tool(name: str, args: dict):
        q = str(args.get("query") or "")[:60]
        if name.endswith("ug_search"):
            progress.creep(f"Searching Ultimate Guitar for “{q}”…" if q else "Searching Ultimate Guitar…", 0.7)
        elif name == "WebSearch":
            progress.creep(f"Searching the web for “{q}”…" if q else "Searching the web…", 0.8)
        elif name == "":
            progress.set("Putting the list together…", 0.85)
    return on_tool


def fetch_steps(progress: Progress):
    def on_tool(name: str, args: dict):
        if name.endswith("ug_search"):
            progress.creep("Comparing versions of the song…", 0.3)
        elif name.endswith("ug_meta"):
            progress.creep("Reading the title, artist and capo…", 0.35)
        elif name.endswith("ug_sheet"):
            progress.creep("Reading the chord sheet…", 0.6)
        elif name.endswith("fetch_page"):
            progress.creep(f"Reading {host(args.get('url', ''))}…", 0.6)
        elif name.endswith("to_chordpro"):
            progress.set("Converting to ChordPro…", 0.75)
        elif name == "" and (progress.record.get("progress") or 0) >= 0.75:
            progress.set("Checking the chords against the sheet…", 0.85)
    return on_tool


def last_json(text: str) -> dict:
    """The reply's JSON: the whole reply, or the last line/block that parses."""
    t = re.sub(r"^```(?:json)?\s*|\s*```$", "", text.strip())
    try:
        return json.loads(t)
    except ValueError:
        pass
    for i in [m.start() for m in re.finditer(r"\{", t)][::-1]:
        try:
            v = json.loads(t[i:])
            if isinstance(v, dict):
                return v
        except ValueError:
            continue
    raise ValueError(f"no JSON in reply: {text[-300:]}")


def library(folder: Path) -> str:
    """The library as prompt text, for /find-song to mark what's already in it."""
    rows = [f"{s['title']} — {s['artist']}" for s in list_songs(folder)["songs"]]
    return "; ".join(rows) or "(empty)"


# MARK: adds

def slug(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")


def save_song(reply: dict, folder: Path) -> str:
    """Writes the ChordPro text /fetch-song replied with; returns its id."""
    if reply.get("error"):
        raise RuntimeError(reply["error"])
    title, artist, text = (reply.get(k) for k in ("title", "artist", "chordpro"))
    if not all(isinstance(v, str) and v.strip() for v in (title, artist, text)):
        raise RuntimeError("reply had no title, artist and chordpro")
    if len(text) > 200_000 or "{title:" not in text or not re.search(r"\[[A-G]", text):
        raise RuntimeError("reply doesn't look like a ChordPro chart")
    song_id = f"{slug(artist)}--{slug(title)}"
    if not ID.match(song_id) or len(song_id) > 120:
        raise RuntimeError(f"bad song id {song_id!r}")
    path = folder / f"{song_id}.cho"
    with songs_lock:
        if path.exists():
            return song_id  # already in the library
        path.write_text(text.rstrip() + "\n", encoding="utf-8")
    return song_id


def public_search(search: dict) -> dict:
    return {k: v for k, v in search.items() if k not in ("folder", "started")}


def start_search(query: str, folder: Path) -> dict:
    """Runs /find-song in the background; the record fills in as it goes."""
    search = {"id": uuid.uuid4().hex[:12], "status": "searching", "step": None, "progress": 0,
              "results": None, "error": None, "folder": folder, "started": time.time()}
    with searches_lock:
        # Forget searches nobody has asked about for a while.
        for k in [k for k, s in searches.items() if time.time() - s["started"] > 900]:
            searches.pop(k)
        searches[search["id"]] = search

    def run():
        progress = Progress(search, searches_lock, "Starting the search…")
        try:
            reply = last_json(claude(f"/find-song {query}\n\nAlready in the library: {library(folder)}",
                                     FIND_TOOLS, timeout=300, on_tool=search_steps(progress)))
            with searches_lock:
                search.update(status="done", results=reply.get("results") or [], progress=1, step=None)
        except Exception as e:  # noqa: BLE001
            log("search failed:", e)
            with searches_lock:
                search.update(status="failed", error=str(e)[:300])

    threading.Thread(target=run, daemon=True).start()
    return search


def worker():
    while True:
        job_id = queue.get()
        with jobs_lock:
            job = jobs.get(job_id)
            if not job:
                continue
            job["status"] = "adding"
            job["before"] = song_ids(job["folder"])
        progress = Progress(job, jobs_lock, "Starting…")
        try:
            reply = last_json(claude(
                f"/fetch-song {job['url']}  (the app listed it as \"{job['title']}\" by {job['artist']})",
                FETCH_TOOLS, timeout=900, on_tool=fetch_steps(progress)))
            progress.set("Saving…", 0.97)
            log("added", save_song(reply, job["folder"]))
            with jobs_lock:
                jobs.pop(job_id, None)
        except Exception as e:  # noqa: BLE001 — any failure is shown on the job
            log("add failed:", e)
            with jobs_lock:
                job["status"] = "failed"
                job["error"] = str(e)[:300]
                job["before"] = song_ids(job["folder"])


# MARK: HTTP

class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        log(self.address_string(), fmt % args)

    def reply(self, code: int, body, content_type="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def allowed(self) -> Path | None:
        """The request's song folder, or None (having replied) if it's refused."""
        if TOKEN and self.headers.get("X-Chordy-Token") != TOKEN:
            self.reply(401, {"error": "wrong or missing token (CHORDY_TOKEN in Local.xcconfig)"})
            return None
        profile = self.headers.get("X-Chordy-Profile") or None
        if profile and not PROFILE.match(profile):
            self.reply(400, {"error": "bad profile"})
            return None
        return profile_dir(profile)

    def body(self) -> dict:
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        folder = self.allowed()
        if folder is None:
            return
        if self.path == "/songs":
            return self.reply(200, list_songs(folder))
        m = re.match(r"^/search/([a-f0-9]+)$", self.path)
        if m:
            with searches_lock:
                search = searches.get(m.group(1))
                if search and search["folder"] == folder:
                    return self.reply(200, public_search(search))
            return self.reply(404, {"error": "no such search"})
        m = re.match(r"^/songs/([a-z0-9-]+)$", self.path)
        if m and (folder / f"{m.group(1)}.cho").exists():
            return self.reply(200, (folder / f"{m.group(1)}.cho").read_bytes(), "text/plain; charset=utf-8")
        self.reply(404, {"error": "not found"})

    def do_POST(self):
        folder = self.allowed()
        if folder is None:
            return
        try:
            body = self.body()
        except ValueError:
            return self.reply(400, {"error": "bad JSON"})
        if self.path == "/search":
            query = str(body.get("query", "")).strip()[:200]
            if not query:
                return self.reply(400, {"error": "empty query"})
            search = start_search(query, folder)
            return self.reply(200, {"search": public_search(search)})
        if self.path == "/add":
            url = str(body.get("url", "")).strip()
            if not url.startswith(("http://", "https://")):
                return self.reply(400, {"error": "bad url"})
            job = {"id": uuid.uuid4().hex[:12], "title": str(body.get("title", ""))[:200],
                   "artist": str(body.get("artist", ""))[:200], "url": url,
                   "status": "queued", "error": None, "started": time.time(), "before": set(),
                   "step": "Waiting for the song before it…", "progress": 0,
                   "folder": folder}
            with jobs_lock:
                jobs[job["id"]] = job
            queue.put(job["id"])
            return self.reply(200, {"job": public(job)})
        self.reply(404, {"error": "not found"})

    def do_DELETE(self):
        folder = self.allowed()
        if folder is None:
            return
        m = re.match(r"^/songs/([a-z0-9-]+)$", self.path)
        if m:
            if not (folder / f"{m.group(1)}.cho").exists():
                return self.reply(404, {"error": "not found"})
            try:
                delete_song(folder, m.group(1))
                return self.reply(200, {})
            except Exception as e:  # noqa: BLE001
                log("delete failed:", e)
                return self.reply(500, {"error": str(e)[:300]})
        m = re.match(r"^/jobs/([a-f0-9]+)$", self.path)
        with jobs_lock:
            if m and jobs.get(m.group(1), {}).get("status") == "failed" and jobs[m.group(1)]["folder"] == folder:
                jobs.pop(m.group(1))
                return self.reply(200, {})
        self.reply(404, {"error": "not found"})


if __name__ == "__main__":
    threading.Thread(target=worker, daemon=True).start()
    log(f"chordy server on {HOST}:{PORT}, songs in {SONGS}, token {'set' if TOKEN else 'NOT SET'}")
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
