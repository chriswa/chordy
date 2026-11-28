---
description: Import a chord sheet from a URL (any tab site) into Songs/
argument-hint: <url> [url ...]
---

Add these songs to Chordy: $ARGUMENTS

For each URL:

1. For Ultimate Guitar, `scripts/ug.py sheet URL` and `scripts/ug.py meta URL`
   give the sheet and its title/artist/capo. Otherwise fetch the page with `curl -sL` and a desktop Safari User-Agent, saved into a
   fresh directory in the scratchpad. If the site blocks curl, use the web-fetch
   agent or Claude in Chrome.
2. Pull out the chord sheet as **plain text in chords-over-lyrics form**: each
   chord line directly above its lyric line, columns preserved exactly. Sites
   differ (Ultimate Guitar embeds JSON in `.js-store[data-content]` with
   `[ch]`/`[tab]` markup; others use `<pre>`, spans, or inline `[C]` ChordPro).
   Whatever the source, normalise to:
   - section headings as `[Verse 1]`, `[Chorus]`, … on their own line
   - chord lines containing only chords (and `x2`, `|`, `N.C.`)
   - no site chrome, ads, tab-notation blocks, or chord diagrams
   If the site already gives inline ChordPro, write the `.cho` by hand instead.
   When a site has several versions of the song, fetch the best-rated few
   and compare them (chord vocabulary, sections, lyric variants) to decide
   which is correct; use the others to fix mistakes in the one you pick.
3. Pipe it through `scripts/to-chordpro.py --title … --artist … --source <url>`
   (add `--capo N` if the page says so). It writes `Songs/<artist>--<title>.cho`.
4. Read the result and check it against the page: every chord kept, chords on
   the right syllables, sections in order, no stray junk lines. Fix the `.cho`
   by hand if needed.

Clean up anything the app would mistake for lyrics or chords: credits and
headers, chord-fingering charts, playing notes after a heading (`[Chorus] (play
loud)` → `[Chorus (play loud)]`), repeat notes like `(x3)` (write the repeat
out), and footnote marks. Then commit the new `.cho` files (only those).

The app fetches songs from `scripts/server.py`, so there's nothing to deploy.
If a song is already in `Songs/`, don't re-import it.

This also runs headless from the Chordy server. End your reply with one line
of JSON naming each song's file (without `.cho`), e.g.
`{"ids": ["radiohead--creep"]}`, or `{"error": "why"}` if it failed.
