---
name: fetch-song
description: Turn a chord sheet URL into ChordPro text and reply with it as JSON. Run by the Chordy server (scripts/server.py) via claude -p; the server writes and commits the file.
disable-model-invocation: true
argument-hint: <url> (the app's title and artist)
---

Make a ChordPro chart for: $ARGUMENTS

You have no file or shell access: the tools here only read the web, and the
Chordy server saves whatever you reply with. (`/add-song` is the interactive
version of this; the cleanup rules are the same.)

1. For Ultimate Guitar, `ug_sheet` and `ug_meta` give the sheet and its
   title/artist/capo. Otherwise use `fetch_page` (try `raw_html` if the text
   loses the chord columns).
2. Pull out the chord sheet as **plain text in chords-over-lyrics form**: each
   chord line directly above its lyric line, columns preserved exactly. Sites
   differ (`<pre>`, spans, inline `[C]` ChordPro). Whatever the source,
   normalise to:
   - section headings as `[Verse 1]`, `[Chorus]`, … on their own line
   - chord lines containing only chords (and `x2`, `|`, `N.C.`)
   - no site chrome, ads, tab-notation blocks, or chord diagrams
   If the site already gives inline ChordPro, write the chart by hand instead.
   When a site has several versions of the song (`ug_search`), compare the
   best-rated few to decide which is correct and fix mistakes in the one you
   pick.
3. Convert it with `to_chordpro` (title, artist, capo if the page gives one,
   and the URL as `source`).
4. Check the result against the page: every chord kept, chords on the right
   syllables, sections in order, no stray junk lines. Fix the text by hand.

Clean up anything the app would mistake for lyrics or chords: credits and
headers, chord-fingering charts, playing notes after a heading (`[Chorus] (play
loud)` → `[Chorus (play loud)]`), repeat notes like
`(x3)` (write the repeat out), and footnote marks.

Reply with **only** this JSON, no prose or code fences:

{"title": "Creep", "artist": "Radiohead", "chordpro": "{title: Creep}\n{artist: Radiohead}\n…"}

or `{"error": "why"}` if it failed.
