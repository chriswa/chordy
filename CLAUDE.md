# Chordy

iPhone app that shows lyrics with chords and follows along as you sing, using
on-device speech recognition. Dev builds only, installed over Wi-Fi.

- `ChordyCore` (Swift package at the repo root): ChordPro parsing, chord
  transposition, and `LyricFollower`, which aligns noisy transcripts to the
  lyrics. `swift test` runs on the Mac; the follower tests simulate a sloppy
  singer and are the place to tune matching.
- `App/`: SwiftUI app (XcodeGen, `project.yml`). Speech is `SpeechAnalyzer` +
  `SpeechTranscriber` (iOS 26+), mic converted with `AnalyzerInputConverter`.
- `Songs/<profile>/*.cho`: each profile's song library (a profile is an
  Apple account; `App/Profile.swift`). ChordPro with inline chords; each chord
  sits before the lyric character its left edge was over. Add songs with
  `/add-song <url>`; `scripts/to-chordpro.py` converts chords-over-lyrics text.
  Not in git (gitignored; the lyrics are copyrighted): a fresh clone starts
  with none, and the tests that need them are skipped.
- `scripts/server.py`: serves `Songs/` to the app over the tailnet (launchd
  agent + `tailscale serve` on :8443, set up by `scripts/install-server.sh`;
  log in `logs/server.log`), or on the local network at :8787 for devices
  off the tailnet. Requests need `CHORDY_TOKEN` from `Local.xcconfig`. The app's Add Song screen calls it, and it runs
  `claude -p "/find-song …"` and `claude -p "/fetch-song …"` here. Songs aren't
  bundled into the app; it caches what it fetches.
- `scripts/deploy.sh`: build and install on the phone. Debug builds also
  accept `-open <song id> -simulate` to open a song and fake singing, which is
  how to check scrolling in the simulator.
- Tapping near a chord opens `ChordView`: chord charts from chords-db
  (`Sources/ChordyCore/Resources/chords.json`, rebuilt by
  `scripts/import-chords-db.py`), `VoicingFinder` for custom tunings, and
  custom fingerings saved on the phone (`InstrumentSettings`). Debug builds
  take `-chord <name>`, `-instrument`, `-fingering`, `-editing` and
  `-tap x,y` to get there without touching the simulator.
- `ScrollPosition.scrollTo(y:)` takes a raw content offset: subtract the top
  inset from a visible-top position.

## Rules

- Always commit after every change.
