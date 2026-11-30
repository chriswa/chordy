#!/bin/zsh
# Records the demo tour (Demo/Tour/DemoTour.swift) in the iPhone simulator:
# out/raw.mov, the whole screen, and out/marks.txt, when each moment came
# (Unix time; the recording's start is "record"). scripts/make-demo.py cuts
# them into the video.
#
# The simulator gets a profile of its own on the song server, with a few
# songs copied from the owner's library and the owner's favorite chords
# (Demo/favorites.json). The tour adds a song for real, so the server must
# be running.
#
#   scripts/record-demo.sh [out dir]     (default Demo/out)
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:-Demo/out}
SIM=${DEMO_SIM:-iPhone 18 Pro}
PROFILE=c4c83943-65b9-47e8-aeb4-6e618a01f665
SONGS=(van-morrison--brown-eyed-girl radiohead--creep pulp--common-people
       regina-spektor--on-the-radio soul-asylum--runaway-train)
APPEARANCE=${DEMO_APPEARANCE:-dark}
mkdir -p "$OUT"
OUT=${OUT:A}

# The demo profile's library: the seed songs, and not yet the one the tour adds.
OWNER=$(python3 -c 'import json; print(json.load(open("Songs/profiles.json"))["owner"])')
mkdir -p "Songs/$PROFILE"
rm -f "Songs/$PROFILE"/*.cho
for s in $SONGS; do cp "Songs/$OWNER/$s.cho" "Songs/$PROFILE/"; done

UDID=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
for rt, ds in json.load(sys.stdin)['devices'].items():
    for d in ds:
        if d['name'] == '$SIM': print(d['udid']); raise SystemExit")
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" >/dev/null
xcrun simctl ui "$UDID" appearance "$APPEARANCE"
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

xcodegen generate --quiet
xcodebuild -project Chordy.xcodeproj -scheme Chordy -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/sim -quiet build-for-testing

# A fresh install, set up as the demo profile (Profile.swift, -localProfile).
xcrun simctl uninstall "$UDID" com.chriswa.chordy 2>/dev/null || true
xcrun simctl install "$UDID" build/sim/Build/Products/Debug-iphonesimulator/Chordy.app
D=(xcrun simctl spawn "$UDID" defaults write com.chriswa.chordy)
$D profileID "$PROFILE"
$D autoListen -bool NO
$D songOrder -array $SONGS
$D instrument -data "$(xxd -p Demo/favorites.json | tr -d '\n')"

# Forget failed adds from earlier takes, which would show in the list.
TOKEN=$(sed -n 's/^ *CHORDY_TOKEN *= *//p' Local.xcconfig)
clear_jobs() {
  curl -s -H "X-Chordy-Token: $TOKEN" -H "X-Chordy-Profile: $PROFILE" localhost:8787/songs \
    | python3 -c 'import json, sys; [print(j["id"]) for j in json.load(sys.stdin)["jobs"]]' \
    | while read -r job; do
        curl -s -X DELETE -H "X-Chordy-Token: $TOKEN" -H "X-Chordy-Profile: $PROFILE" localhost:8787/jobs/$job >/dev/null
      done
}
clear_jobs

rm -f "$OUT/raw.mov" "$OUT/marks.txt"
xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/raw.mov" 2>"$OUT/record.log" &
REC=$!
until grep -q "Recording started" "$OUT/record.log" 2>/dev/null; do sleep 0.05; done
echo "record $(python3 -c 'import time; print(time.time())')" > "$OUT/marks-start.txt"

TEST_RUNNER_DEMO_MARKS="$OUT/marks-tour.txt" xcodebuild -project Chordy.xcodeproj -scheme Chordy \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/sim \
  -only-testing:ChordyDemo/DemoTour/testTour test-without-building -quiet || STATUS=$?

kill -INT $REC; wait $REC || true
cat "$OUT/marks-start.txt" "$OUT/marks-tour.txt" > "$OUT/marks.txt" 2>/dev/null || true
rm -f "$OUT/marks-start.txt" "$OUT/marks-tour.txt"
clear_jobs
echo "$OUT/raw.mov"
exit ${STATUS:-0}
