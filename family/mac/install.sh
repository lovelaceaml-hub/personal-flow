#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
NODE="$(command -v node)"
PYTHON="$(command -v python3)"
"$PYTHON" -c 'import cryptography'
"$NODE" -e 'if(Number(process.versions.node.split(".")[0])<22)process.exit(1)'
app="/Applications/Personal Flow Family.app"
label=app.personalflow.family.local
plist="$HOME/Library/LaunchAgents/$label.plist"
if [[ -e "$app" || -e "$plist" ]]; then
    echo 'A previous installation exists. Check its identity before replacing it.'
    exit 1
fi
stage="$(mktemp -d -t pf-family)"
root="$stage/Personal Flow Family.app"
bin="$root/Contents/MacOS"
res="$root/Contents/Resources"
mkdir -p "$bin" "$res"
cp owner.mjs relay.mjs package.json package-lock.json cert.py "$res"
sed -e "s|__PYTHON__|$PYTHON|g" -e "s|__NODE__|$NODE|g" control.sh > "$res/control.sh"
(cd "$res" && npm ci --ignore-scripts --omit=dev --no-fund --no-audit)
taskpolicy -b nice -n 19 xcrun swiftc -swift-version 6 FamilyControl.swift -o "$bin/FamilyControl"
ln -s ../MacOS/FamilyControl "$res/FamilyControl"
"$PYTHON" - "$root" "$label" "$stage" "$app" <<'PY'
from pathlib import Path
import plistlib,sys
root,label,stage,app=sys.argv[1:]
Path(root,'Contents/Info.plist').write_bytes(plistlib.dumps(dict(
    CFBundleExecutable='FamilyControl',CFBundleIdentifier=label,CFBundleName='Personal Flow Family',
    CFBundleVersion='1',CFBundleShortVersionString='1.0',CFBundlePackageType='APPL',LSUIElement=True,
    LSMinimumSystemVersion='15.0',NSLocalNetworkUsageDescription='Connect a paired family iPhone on the same Wi-Fi.')))
Path(stage,label+'.plist').write_bytes(plistlib.dumps(dict(Label=label,
    ProgramArguments=['/bin/bash',app+'/Contents/Resources/control.sh','serve'],
    RunAtLoad=True,KeepAlive=dict(SuccessfulExit=False),ThrottleInterval=30,
    ProcessType='Interactive',LimitLoadToSessionType='Aqua')))
PY
identity="$(security find-identity -v -p codesigning|awk -F'"' '/Apple Development/ && !p {print $2;p=1}')"
test -n "$identity"
codesign --force --options runtime --sign "$identity" "$root" >/dev/null
codesign --verify --strict --deep "$root"
bash "$res/control.sh" preflight
ditto --norsrc --noextattr --noacl "$root" "$app"
codesign --verify --strict --deep "$app"
mkdir -p "$HOME/Library/LaunchAgents"
install -m 600 "$stage/$label.plist" "$plist"
launchctl bootstrap "gui/$(id -u)" "$plist"
sleep 2
bash "$app/Contents/Resources/control.sh" status
echo "Control installed and verified."
/usr/bin/trash "$stage"
