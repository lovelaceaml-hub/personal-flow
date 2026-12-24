#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
here="$PWD"
label="app.personalflow.family.renew"
file="$HOME/Library/LaunchAgents/$label.plist"
if [[ "$here" == *"/Downloads/"* || "$here" == *"/Desktop/"* || "$here" == *"/Documents/"* ]]; then
   echo "Move the entire Personal Flow Family folder to Projects in your home folder first."
   exit 1
fi
if [[ ! -f "$here/ios/PersonalFlow.xcodeproj/project.pbxproj" ]]; then echo 'Keep the entire project together.'; exit 1; fi
echo "Looking for the phone that already has this family build installed."
/bin/bash "$here/family/iphone/renew.sh" --force
mkdir -p "$HOME/Library/LaunchAgents"
python3 - "$file" "$label" "$here" <<'PY'
from pathlib import Path
import plistlib,sys
f,label,here=sys.argv[1:]
file=Path(f)
if file.exists() and plistlib.loads(file.read_bytes()).get("Label")!=label:sys.exit("An unrelated service occupies the renewal location.")
file.write_bytes(plistlib.dumps(dict(Label=label,ProgramArguments=['/bin/bash',here+'/family/iphone/renew.sh','--auto'],
  StartCalendarInterval=[dict(Hour=8,Minute=5),dict(Hour=23,Minute=35)],ProcessType="Background",Nice=19)))
PY
launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$file"
launchctl print "gui/$(id -u)/$label" >/dev/null
echo "Automatic family renewal is enabled. Keep this folder here and the signing Mac near the phone."
