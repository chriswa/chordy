#!/bin/zsh
# Copy the session logs off the phone into logs/ (gitignored).
# Each song opening is one JSON-lines file: what the recognizer heard, what
# the follower decided and why, swipes/taps, and auto-scrolls.
set -euo pipefail
cd "$(dirname "$0")/.."
# The phone: $CHORDY_DEVICE, else CHORDY_DEVICE in Local.xcconfig.
DEVICE=${CHORDY_DEVICE:-$(sed -n 's/^ *CHORDY_DEVICE *= *//p' Local.xcconfig 2>/dev/null || true)}
[[ -n "$DEVICE" ]] || { echo "Set CHORDY_DEVICE in Local.xcconfig (see README.md)." >&2; exit 1; }
mkdir -p logs
xcrun devicectl device copy from --device "$DEVICE" \
  --domain-type appDataContainer --domain-identifier com.chriswa.chordy \
  --source Documents/logs --destination logs >/dev/null
ls -1t logs | head
