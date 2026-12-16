#!/bin/bash
set -eu
label="app.personalflow.family.renew"
file="$HOME/Library/LaunchAgents/$label.plist"
if [ -e "$file" ]; then
  test "$(plutil -extract Label raw -o - "$file")" = "$label"
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  /usr/bin/trash "$file"
fi
echo "Automatic family renewal is off. The app and its local data have been kept."
