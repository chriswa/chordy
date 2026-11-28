---
name: find-song
description: Search the web for chord sheets matching a song query and reply with a JSON list. Run by the Chordy server (scripts/server.py) via claude -p.
disable-model-invocation: true
argument-hint: <song title, maybe with artist>
---

Find chord sheets for: $ARGUMENTS

The Chordy app shows your reply as a list to pick from, so the reply must be
**only** the JSON described below — no prose, no code fences.

1. Run `scripts/ug.py search "<query>"` (Ultimate Guitar, sorted by votes).
   If the query names an artist, also try the title alone, and title + artist.
2. If UG has nothing good (no results, or no plausible match), search the web
   for other chord sheet sites and include the best few.
3. Group versions of the same song by the same artist into one entry, using
   the best-rated version's URL (most votes, then rating). Different artists
   (covers) are separate entries. Put the original/most popular first, and
   drop entries that clearly aren't the song asked for. At most 12 entries.
4. Check `Songs/` for songs already in the library and mark them.

Reply with exactly:

{"results": [{"title": "Creep", "artist": "Radiohead", "url": "https://…", "source": "Ultimate Guitar", "votes": 45219, "versions": 7, "inLibrary": false}]}

`votes` and `versions` may be null for non-UG sites.
