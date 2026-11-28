#!/bin/zsh
# Copy the session logs off the phone into logs/ (gitignored).
# Each song opening is one JSON-lines file: what the recognizer heard, what
# the follower decided and why, swipes/taps, and auto-scrolls.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE=${CHORDY_DEVICE:-YOUR_DEVICE_ID}
mkdir -p logs
xcrun devicectl device copy from --device "$DEVICE" \
  --domain-type appDataContainer --domain-identifier com.chriswa.chordy \
  --source Documents/logs --destination logs >/dev/null
ls -1t logs | head
