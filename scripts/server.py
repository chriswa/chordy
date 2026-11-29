#!/usr/bin/env python3 -I
"""Chordy's song server. The app reaches it over the tailnet through
`tailscale serve` (https://<this mac>.ts.net:8443 → 127.0.0.1:8787).

  GET    /songs        {"songs": [{id, title, artist, added}], "jobs": [...]}, newest first
  GET    /songs/<id>   the song's ChordPro text
  POST   /search       {"query": "..."} → {"results": [...]}  (runs /find-song; ~1 min)
  POST   /add          {"title", "artist", "url"} → {"job": {...}}  (queues /fetch-song)
  DELETE /songs/<id>   delete a song (and commit the deletion)
  DELETE /jobs/<id>    forget a failed add

Searches and adds run a locked-down `claude -p` in this repo (see claude()):
Claude replies with JSON and this server does the writing. Adds run one at a time,
since each commits to git. Jobs live in memory: a restart forgets them.
"""
import json
import os
import re
import subprocess
import sys
import threading
import time
import unicodedata
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Queue

ROOT = Path(__file__).resolve().parent.parent
SONGS = ROOT / "Songs"
PORT = int(os.environ.get("CHORDY_PORT", "8787"))
CLAUDE = os.environ.get("CHORDY_CLAUDE", "/opt/homebrew/bin/claude")
ID = re.compile(r"^[a-z0-9-]+$")

jobs: dict[str, dict] = {}
jobs_lock = threading.Lock()
queue: Queue = Queue()


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, file=sys.stderr, flush=True)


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


def song_ids() -> set:
    return {p.stem for p in SONGS.glob("*.cho")}


def list_songs() -> dict:
    with jobs_lock:
        pending = sorted(jobs.values(), key=lambda j: -j["started"])
        # A song written by an add that hasn't finished stays hidden: the job's
        # row stands for it until then, so the list never shows both.
        hidden = set()
        for j in pending:
            if j["status"] == "adding":
                hidden |= song_ids() - j["before"]
    songs = sorted((song_summary(p) for p in SONGS.glob("*.cho") if p.stem not in hidden),
                   key=lambda s: -s["added"])
    public = [{k: v for k, v in j.items() if k != "before"} for j in pending]
    return {"songs": songs, "jobs": public}


git_lock = threading.Lock()


def delete_song(song_id: str):
    path = SONGS / f"{song_id}.cho"
    with git_lock:
        tracked = subprocess.run(["git", "ls-files", "--error-unmatch", str(path)], cwd=ROOT,
                                 capture_output=True).returncode == 0
        path.unlink()
        if tracked:
            rel = str(path.relative_to(ROOT))
            subprocess.run(["git", "rm", "-q", "--cached", rel], cwd=ROOT, check=True)
            subprocess.run(["git", "commit", "-q", "-m", f"Delete {song_id} (from the app)", "--", rel],
                           cwd=ROOT, check=True)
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


def claude(prompt: str, tools: list, timeout: int) -> str:
    """Runs a locked-down headless Claude Code turn in the repo and returns its reply."""
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("CLAUDE", "ANTHROPIC")) and k not in {"CLAUDECODE", "AI_AGENT"}}
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    builtin = ",".join(t for t in tools if not t.startswith("mcp__"))
    cmd = [CLAUDE, "-p", prompt, "--output-format", "json", "--permission-mode", "dontAsk",
           "--strict-mcp-config", "--mcp-config", MCP, "--settings", SETTINGS, "--tools", builtin,
           "--allowedTools", ",".join(tools)]
    log("claude:", prompt)
    started = time.time()
    proc = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, text=True, timeout=timeout,
                          stdin=subprocess.DEVNULL)
    log(f"claude done in {time.time() - started:.0f}s, exit {proc.returncode}")
    if proc.returncode != 0:
        raise RuntimeError((proc.stderr or proc.stdout).strip()[-500:] or f"claude exited {proc.returncode}")
    out = json.loads(proc.stdout)
    for d in out.get("permission_denials") or []:
        log("denied:", json.dumps(d)[:300])
    if out.get("is_error"):
        raise RuntimeError(str(out.get("result"))[-500:])
    return out.get("result") or ""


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


def library() -> str:
    """The library as prompt text, for /find-song to mark what's already in it."""
    rows = [f"{s['title']} — {s['artist']}" for s in list_songs()["songs"]]
    return "; ".join(rows) or "(empty)"


# MARK: adds

def slug(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")


def save_song(reply: dict) -> str:
    """Writes and commits the ChordPro text /fetch-song replied with; returns its id."""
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
    path = SONGS / f"{song_id}.cho"
    with git_lock:
        if path.exists():
            return song_id  # already in the library
        path.write_text(text.rstrip() + "\n", encoding="utf-8")
        rel = str(path.relative_to(ROOT))
        subprocess.run(["git", "add", "--", rel], cwd=ROOT, check=True)
        subprocess.run(["git", "commit", "-q", "-m", f"Add {title} ({artist}) (from the app)", "--", rel],
                       cwd=ROOT, check=True)
    return song_id


def worker():
    while True:
        job_id = queue.get()
        with jobs_lock:
            job = jobs.get(job_id)
            if not job:
                continue
            job["status"] = "adding"
            job["before"] = song_ids()
        try:
            reply = last_json(claude(
                f"/fetch-song {job['url']}  (the app listed it as \"{job['title']}\" by {job['artist']})",
                FETCH_TOOLS, timeout=900))
            log("added", save_song(reply))
            with jobs_lock:
                jobs.pop(job_id, None)
        except Exception as e:  # noqa: BLE001 — any failure is shown on the job
            log("add failed:", e)
            with jobs_lock:
                job["status"] = "failed"
                job["error"] = str(e)[:300]
                job["before"] = song_ids()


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

    def body(self) -> dict:
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        if self.path == "/songs":
            return self.reply(200, list_songs())
        m = re.match(r"^/songs/([a-z0-9-]+)$", self.path)
        if m and (SONGS / f"{m.group(1)}.cho").exists():
            return self.reply(200, (SONGS / f"{m.group(1)}.cho").read_bytes(), "text/plain; charset=utf-8")
        self.reply(404, {"error": "not found"})

    def do_POST(self):
        try:
            body = self.body()
        except ValueError:
            return self.reply(400, {"error": "bad JSON"})
        if self.path == "/search":
            query = str(body.get("query", "")).strip()[:200]
            if not query:
                return self.reply(400, {"error": "empty query"})
            try:
                return self.reply(200, last_json(claude(f"/find-song {query}\n\nAlready in the library: {library()}", FIND_TOOLS, timeout=300)))
            except Exception as e:  # noqa: BLE001
                log("search failed:", e)
                return self.reply(502, {"error": str(e)[:300]})
        if self.path == "/add":
            url = str(body.get("url", "")).strip()
            if not url.startswith(("http://", "https://")):
                return self.reply(400, {"error": "bad url"})
            job = {"id": uuid.uuid4().hex[:12], "title": str(body.get("title", ""))[:200],
                   "artist": str(body.get("artist", ""))[:200], "url": url,
                   "status": "queued", "error": None, "started": time.time(), "before": set()}
            with jobs_lock:
                jobs[job["id"]] = job
            queue.put(job["id"])
            return self.reply(200, {"job": {k: v for k, v in job.items() if k != "before"}})
        self.reply(404, {"error": "not found"})

    def do_DELETE(self):
        m = re.match(r"^/songs/([a-z0-9-]+)$", self.path)
        if m:
            if not (SONGS / f"{m.group(1)}.cho").exists():
                return self.reply(404, {"error": "not found"})
            try:
                delete_song(m.group(1))
                return self.reply(200, {})
            except Exception as e:  # noqa: BLE001
                log("delete failed:", e)
                return self.reply(500, {"error": str(e)[:300]})
        m = re.match(r"^/jobs/([a-f0-9]+)$", self.path)
        with jobs_lock:
            if m and jobs.get(m.group(1), {}).get("status") == "failed":
                jobs.pop(m.group(1))
                return self.reply(200, {})
        self.reply(404, {"error": "not found"})


if __name__ == "__main__":
    threading.Thread(target=worker, daemon=True).start()
    log(f"chordy server on 127.0.0.1:{PORT}, songs in {SONGS}")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
