# Chordy

An iPhone app that shows a song's lyrics with chords and follows along as you
sing, using on-device speech recognition. Tap a chord to see how to play it on
guitar, ukulele or an instrument tuned your own way.

https://github.com/user-attachments/assets/5adc5d88-fdbe-4904-8245-a8524b4d92fd

<table>
  <tr>
    <td><img src="docs/screenshots/library.png" width="200" alt="The song list"></td>
    <td><img src="docs/screenshots/add-song.png" width="200" alt="Adding a song: search results from the Mac"></td>
    <td><img src="docs/screenshots/key.png" width="200" alt="The heart moves the song to the key that best fits your favorite chords"></td>
    <td><img src="docs/screenshots/singing.png" width="200" alt="Following along: sung words light up and the page scrolls"></td>
  </tr>
  <tr>
    <td align="center">Your songs</td>
    <td align="center">Add any song by name</td>
    <td align="center">One tap to a key with your favorite chords</td>
    <td align="center">Follows as you sing, and scrolls for you</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/chord.png" width="200" alt="G on guitar"></td>
    <td><img src="docs/screenshots/ukulele.png" width="200" alt="G on ukulele"></td>
    <td><img src="docs/screenshots/favorites.png" width="200" alt="Favorite chords"></td>
    <td><img src="docs/screenshots/build.png" width="200" alt="Building your own fingering of Cmaj7"></td>
  </tr>
  <tr>
    <td align="center">Tap a chord to see how to play it</td>
    <td align="center">Guitar or ukulele</td>
    <td align="center">Your favorite chords</td>
    <td align="center">Build your own fingerings</td>
  </tr>
</table>

Songs live on your Mac, not in the app: a small server on the Mac hands them
to the phone over [Tailscale](https://tailscale.com) or the local network,
and adding a song from the phone has
[Claude Code](https://claude.com/claude-code) on the Mac find a chord sheet on
the web and convert it.

Each Apple account is its own profile, with its own songs, favorite chords,
instrument and settings. Settings sync through that account's iCloud; songs
are kept per profile on the Mac.

This repo has no songs in it. Lyrics are copyrighted, so `Songs/` is
gitignored and your library stays on your Mac.

## What you need

- A Mac with Xcode (iOS 27 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  (`brew install xcodegen`)
- An iPhone on iOS 27, paired with the Mac for wireless install
  (Xcode → Window → Devices and Simulators)
- A paid Apple Developer Program membership (for iCloud, which keeps each
  Apple account's settings). People using the app don't need one.
- Tailscale on the Mac and the iPhone, on the same tailnet, with HTTPS
  certificates turned on (admin console → DNS → HTTPS Certificates).
  Optional: devices on the same Wi-Fi as the Mac reach it directly.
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
   - `CHORDY_LOCAL_HOST`: this Mac on the local network, its
     `scutil --get LocalHostName` plus `.local`.
   - `CHORDY_TOKEN`: a shared secret between the app and the server, since
     the server listens on the local network. `openssl rand -hex 16`.
   - `CHORDY_DEVICE`: your iPhone's identifier, from
     `xcrun devicectl list devices`.

   `Local.xcconfig` is gitignored. The bundle ID prefix is in `project.yml`
   (`bundleIdPrefix`); change it if signing complains that the ID is taken.

2. **The song server.** Run once (and again if you move the repo):

   ```sh
   scripts/install-server.sh
   ```

   It installs `scripts/server.py` as a launchd agent and publishes it on your
   tailnet with `tailscale serve` on port 8443; it also listens on the local
   network on port 8787 (allow incoming connections for python3 if macOS
   asks). It prints the address it's serving at; the host part should match
   `CHORDY_SERVER_HOST`. The log is
   `logs/server.log`.

3. **The app.** Build and install it on the phone over Wi-Fi:

   ```sh
   scripts/deploy.sh
   ```

   The first time, trust the developer profile on the phone (Settings →
   General → VPN & Device Management) and allow the microphone and speech
   recognition when asked.

## Another device or person

Install on any iPhone or iPad paired with the Mac:

1. Connect it to the Mac with a cable once, unlock it, and tap **Trust**.
2. Turn on Developer Mode: Settings → Privacy & Security → Developer Mode
   (it restarts).
3. In Xcode → Window → Devices and Simulators, select it and tick
   **Connect via network**, so later installs work over Wi-Fi.
4. `CHORDY_DEVICE=<its identifier> scripts/deploy.sh` (identifiers from
   `xcrun devicectl list devices`).
5. On the device, trust your developer certificate: Settings → General →
   VPN & Device Management.

It reaches the Mac over the tailnet if it's on it, or else over the local
network. Whoever is signed in to iCloud on it gets their own profile: their
own songs (starting empty) and settings. The first profile to connect to the
server (normally yours) takes over any songs from before profiles.

## Adding songs

- On the phone: **+ Add song**, search, pick a version. The Mac does the rest
  and the song shows up in the list in a minute or two.
- On the Mac, in Claude Code in this repo: `/add-song <url of a chord sheet>`.
- By hand: put a ChordPro file in a profile's folder, `Songs/<profile>/`,
  named `artist--title.cho`.
  `scripts/to-chordpro.py` converts chords-over-lyrics text.

## Development

- `swift test` runs the core tests on the Mac: ChordPro parsing, transposing,
  chord shapes, and the lyric follower. The follower tests sing through two
  songs from `Songs/` (`regina-spektor--on-the-radio`, `radiohead--creep`) and
  are skipped when those files aren't there.
- `CLAUDE.md` describes how the pieces fit together.
- The screenshots and demo video come from `scripts/record-demo.sh`, which
  taps through the app in the simulator (`Demo/Tour/DemoTour.swift`) while
  recording it, and `scripts/make-demo.py`, which cuts the recording to the
  storyboard in that script and adds narration.
- Chord shapes for guitar and ukulele come from
  [chords-db](https://github.com/tombatossals/chords-db) (MIT; see
  `Sources/ChordyCore/Resources/chords-db-LICENSE.txt`).
