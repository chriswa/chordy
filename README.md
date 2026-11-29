# Chordy

An iPhone app that shows a song's lyrics with chords and follows along as you
sing, using on-device speech recognition. Tap a chord to see how to play it on
guitar, ukulele or an instrument tuned your own way.

Songs live on your Mac, not in the app: a small server on the Mac hands them
to the phone over [Tailscale](https://tailscale.com), and adding a song from
the phone has [Claude Code](https://claude.com/claude-code) on the Mac find a
chord sheet on the web and convert it.

This repo has no songs in it. Lyrics are copyrighted, so `Songs/` is
gitignored and your library stays on your Mac.

## What you need

- A Mac with Xcode (iOS 27 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  (`brew install xcodegen`)
- An iPhone on iOS 27, paired with the Mac for wireless install
  (Xcode → Window → Devices and Simulators)
- An Apple Developer account (a free one works for development builds)
- Tailscale on both the Mac and the iPhone, on the same tailnet, with HTTPS
  certificates turned on (admin console → DNS → HTTPS Certificates)
- Claude Code, logged in, at `/opt/homebrew/bin/claude` (or set
  `CHORDY_CLAUDE` for the server). Only needed for adding songs from the phone.

## Setup

1. **Your settings.** Copy the example and fill it in:

   ```sh
   cp Local.xcconfig.example Local.xcconfig
   ```

   - `DEVELOPMENT_TEAM`: your Apple Developer Team ID (Xcode → Settings →
     Accounts, or developer.apple.com → Membership details).
   - `CHORDY_SERVER_HOST`: this Mac's Tailscale name, e.g.
     `my-mac.tailnet-name.ts.net` (`tailscale status --self` shows it). No
     `https://`, no port.
   - `CHORDY_DEVICE`: your iPhone's identifier, from
     `xcrun devicectl list devices`.

   `Local.xcconfig` is gitignored. The bundle ID prefix is in `project.yml`
   (`bundleIdPrefix`); change it if signing complains that the ID is taken.

2. **The song server.** Run once (and again if you move the repo):

   ```sh
   scripts/install-server.sh
   ```

   It installs `scripts/server.py` as a launchd agent and publishes it on your
   tailnet with `tailscale serve` on port 8443. It prints the address it's
   serving at; the host part should match `CHORDY_SERVER_HOST`. The log is
   `logs/server.log`.

3. **The app.** Build and install it on the phone over Wi-Fi:

   ```sh
   scripts/deploy.sh
   ```

   The first time, trust the developer profile on the phone (Settings →
   General → VPN & Device Management) and allow the microphone and speech
   recognition when asked.

## Adding songs

- On the phone: **+ Add song**, search, pick a version. The Mac does the rest
  and the song shows up in the list in a minute or two.
- On the Mac, in Claude Code in this repo: `/add-song <url of a chord sheet>`.
- By hand: put a ChordPro file in `Songs/`, named `artist--title.cho`.
  `scripts/to-chordpro.py` converts chords-over-lyrics text.

## Development

- `swift test` runs the core tests on the Mac: ChordPro parsing, transposing,
  chord shapes, and the lyric follower. The follower tests sing through two
  songs from `Songs/` (`regina-spektor--on-the-radio`, `radiohead--creep`) and
  are skipped when those files aren't there.
- `CLAUDE.md` describes how the pieces fit together.
- Chord shapes for guitar and ukulele come from
  [chords-db](https://github.com/tombatossals/chords-db) (MIT; see
  `Sources/ChordyCore/Resources/chords-db-LICENSE.txt`).
