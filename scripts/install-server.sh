#!/bin/zsh
# Installs scripts/server.py as a launchd agent (starts at login, restarts if
# it dies) and publishes it on the tailnet with `tailscale serve`:
#   https://my-mac.tailnet-name.ts.net:8443  →  127.0.0.1:8787
# Logs: logs/server.log. Re-run after moving the repo.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LABEL=com.chriswa.chordy-server
PLIST=~/Library/LaunchAgents/$LABEL.plist
mkdir -p "$ROOT/logs"
cat > $PLIST <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/usr/bin/python3</string><string>-I</string><string>$ROOT/scripts/server.py</string></array>
  <key>WorkingDirectory</key><string>$ROOT</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$ROOT/logs/server.log</string>
  <key>StandardErrorPath</key><string>$ROOT/logs/server.log</string>
</dict>
</plist>
PLIST
launchctl bootout gui/$(id -u)/$LABEL 2>/dev/null || true
launchctl bootstrap gui/$(id -u) $PLIST
tailscale serve --bg --https=8443 http://127.0.0.1:8787 >/dev/null
echo "Serving at https://$(tailscale status --self --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))'):8443"
