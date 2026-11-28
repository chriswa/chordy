#!/bin/zsh
# Build an optimized (Release) build and install it on the phone over Wi-Fi, then launch it.
# The phone must be paired with this Mac and on the same network.
# CHORDY_DEVICE overrides the device (name or UDID from `xcrun devicectl list devices`).
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE=${CHORDY_DEVICE:-YOUR_DEVICE_ID}

xcodegen generate --quiet
xcodebuild -project Chordy.xcodeproj -scheme Chordy -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/device \
  -allowProvisioningUpdates -quiet build
APP=build/device/Build/Products/Release-iphoneos/Chordy.app
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --terminate-existing --device "$DEVICE" com.chriswa.chordy >/dev/null 2>&1 \
  && echo "Launched." || echo "Installed. (Not launched: unlock the phone and open Chordy.)"
