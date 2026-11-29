#!/bin/zsh
# Build an optimized (Release) build and install it on the phone over Wi-Fi, then launch it.
# The phone must be paired with this Mac and on the same network.
# Needs Local.xcconfig (copy Local.xcconfig.example). CHORDY_DEVICE in the
# environment overrides its device (name or UDID from `xcrun devicectl list devices`).
set -euo pipefail
cd "$(dirname "$0")/.."
# The phone: $CHORDY_DEVICE, else CHORDY_DEVICE in Local.xcconfig.
DEVICE=${CHORDY_DEVICE:-$(sed -n 's/^ *CHORDY_DEVICE *= *//p' Local.xcconfig 2>/dev/null || true)}
[[ -n "$DEVICE" ]] || { echo "Set CHORDY_DEVICE in Local.xcconfig (see README.md)." >&2; exit 1; }

xcodegen generate --quiet
xcodebuild -project Chordy.xcodeproj -scheme Chordy -configuration Release \
  -destination "platform=iOS,id=$DEVICE" -derivedDataPath build/device \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet build
APP=build/device/Build/Products/Release-iphoneos/Chordy.app
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --terminate-existing --device "$DEVICE" com.chriswa.chordy >/dev/null 2>&1 \
  && echo "Launched." || echo "Installed. (Not launched: unlock the phone and open Chordy.)"
