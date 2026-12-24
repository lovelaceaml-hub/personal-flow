#!/bin/bash
# Build, verify, and install Personal Flow on the paired iPhone.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
STATUS_DIR="$HOME/Library/Application Support/Personal Flow Family Renewal"
STATUS_FILE="$STATUS_DIR/iphone-signing-status.json"
DERIVED="$HOME/Library/Caches/Personal Flow Family Renewal"
MODE="${1:---auto}"
case "$MODE" in
  --auto|--force) ;;
  *) echo "Usage: $0 [--auto | --force]" >&2; exit 2 ;;
esac

umask 077
mkdir -p "$STATUS_DIR"
if [ "${PF_SIGNER_LOCKED:-}" != "1" ]; then
  status=0
  PF_SIGNER_LOCKED=1 lockf -t 0 "$STATUS_DIR/.iphone-signing.lock" /bin/bash "$0" "$MODE" || status=$?
  if [ "$status" -eq 75 ]; then
    echo "An iPhone signing run is already in progress."
    if [ "$MODE" = "--auto" ]; then exit 0; fi
  fi
  exit "$status"
fi

TARGET_BUILD="$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
TARGET_VERSION="$(awk '$1 == "MARKETING_VERSION" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
[[ "$TARGET_BUILD" =~ ^[0-9]+$ && "$TARGET_VERSION" =~ ^[0-9]+[.][0-9]+$ ]] || exit 1
TARGET_BUNDLE="$(awk '$1 == "PF_BUNDLE_ID_PREFIX" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
[[ "$TARGET_BUNDLE" =~ ^app[.]personalflow[.][a-z0-9]+$ ]] || exit 1
export TARGET_BUILD TARGET_VERSION TARGET_BUNDLE
PENDING="$STATUS_DIR/Pending-$TARGET_BUILD/Personal Flow.app"

REMAINING_HOURS="$(python3 - "$STATUS_FILE" <<'PY'
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

try:
    expires = json.loads(Path(sys.argv[1]).read_text())["expires_at"]
    delta = datetime.fromisoformat(expires.replace("Z", "+00:00")) - datetime.now(timezone.utc)
    print(int(delta.total_seconds() // 3600))
except (KeyError, OSError, TypeError, ValueError):
    print("unknown")
PY
)"

# Only an existing pinned install can receive the staged, signed update.
# Its profile may have the same expiry. A renewal still needs a later expiry.
UPGRADE=0
if [ -d "$PENDING" ] && [ -f "$STATUS_FILE" ] && python3 - "$STATUS_FILE" <<'PY'
import json, os, sys
from pathlib import Path
old = json.loads(Path(sys.argv[1]).read_text())
previous = str(old.get("build", ""))
upgrade = old.get("device_id") and previous.isdecimal() and int(previous) < int(os.environ["TARGET_BUILD"])
sys.exit(0 if upgrade else 1)
PY
then
  UPGRADE=1
fi
# Two checks a day and a 168 hour profile, so this renews about every other day.
if [ "$MODE" = "--auto" ] && [ "$UPGRADE" = 0 ] && [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -ge 126 ]; then
  echo "Provisioning has $REMAINING_HOURS hours remaining."
  exit 0
fi

DEV_JSON="$(mktemp -t pf-iphone-devices)"
XCODE_LOG="$(mktemp -t pf-iphone-build)"
cleanup() {
  python3 - "$DEV_JSON" "$XCODE_LOG" <<'CLEAN'
import sys, pathlib
for name in sys.argv[1:]:
    p=pathlib.Path(name)
    if p.name.startswith(("pf-iphone-devices","pf-iphone-build")): p.unlink(missing_ok=True)
CLEAN
}
trap cleanup EXIT
xcrun devicectl list devices --timeout 20 --json-output "$DEV_JSON" > /dev/null

DEVICE_ID="$(python3 - "$DEV_JSON" "$STATUS_FILE" "$MODE" <<'PY'
import json
import sys
from pathlib import Path

import os, subprocess
status_path=Path(sys.argv[2])
preferred=None
if status_path.exists():
    state=json.loads(status_path.read_text())
    preferred=state["device_id"]
    if not preferred: sys.exit("Missing paired iPhone identifier.")
elif sys.argv[3]=="--auto":
    sys.exit("Enable family renewal after the first successful Xcode install.")
owner=Path.home()/".personal-flow/iphone-signing-status.json"
owner_id=json.loads(owner.read_text()).get("device_id") if owner.exists() else None
bundle=os.environ["TARGET_BUNDLE"]
eligible = []
for device in json.loads(Path(sys.argv[1]).read_text())["result"]["devices"]:
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    if hardware.get("reality") == "simulated":
        continue
    if not any(hardware.get(key, "").startswith("iPhone") for key in ("marketingName", "productType")):
        continue
    if connection.get("pairingState") == "paired" and (
        connection.get("tunnelState") in ("connected", "available")
        or (connection.get("transportType") in ("wired", "localNetwork")
            and connection.get("tunnelState") != "unavailable")
    ):
        eligible.append(device)
matches=[]
for device in eligible:
    identifier=device["identifier"]
    if owner_id and owner_id in [identifier,device["hardwareProperties"].get("udid")]: continue
    if preferred and identifier != preferred: continue
    check=subprocess.run(["xcrun","devicectl","device","info","apps","--device",identifier,"--bundle-id",bundle,
                          "--timeout","12","--json-output","-"],capture_output=True)
    if check.returncode:continue
    apps=json.loads(check.stdout).get("result",{}).get("apps",[])
    accepted = {(os.environ["TARGET_VERSION"], os.environ["TARGET_BUILD"])}
    if preferred:
        previous = str(state.get("build", ""))
        if previous.isdecimal() and int(previous) < int(os.environ["TARGET_BUILD"]):
            accepted.add((state.get("version"), previous))
    if any(v.get("bundleIdentifier") == bundle and (v.get("version"), str(v.get("bundleVersion"))) in accepted
           for v in apps):
        matches.append(identifier)
if len(matches)>1: sys.exit("Connect only the family iPhone for first setup.")
if matches:print(matches[0])
PY
)"
# Test only the selected phone. A disconnected phone can have a stale wired label.
if [ -z "$DEVICE_ID" ]; then
  echo "Connect the unlocked iPhone with the matching Personal Flow Family installation." >&2
  if [ "$MODE" = "--auto" ]; then
    if [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -lt 48 ]; then
      osascript -e 'display notification "Unlock your iPhone on Wi-Fi or plug it in to refresh Personal Flow." with title "Personal Flow Family Renewal"' >/dev/null 2>&1 || true
    fi
    if [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -gt 0 ]; then exit 0; fi
  fi
  exit 1
fi

signed_expiry() {
codesign --verify --deep --strict "$1" || return

python3 - "$1" "$ROOT" <<'PY'
import fnmatch
import os
import plistlib
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

app, root = map(Path, sys.argv[1:])
expires_at = []
for bundle, config in (
    (app, "App"),
    (app / "PlugIns/PersonalFlowKeyboard.appex", "Keyboard"),
    (app / "PlugIns/PersonalFlowWidgets.appex", "Widgets"),
):
    profile = bundle / "embedded.mobileprovision"
    granted = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile]))
    installed=plistlib.loads((bundle/"Info.plist").read_bytes())
    if installed["CFBundleIdentifier"]!=os.environ["TARGET_BUNDLE"]+{"App":"","Keyboard":".keyboard","Widgets":".widgets"}[config]:
        sys.exit("Unexpected family product.")
    if (installed["CFBundleShortVersionString"], str(installed["CFBundleVersion"])) != (os.environ["TARGET_VERSION"], os.environ["TARGET_BUILD"]):
        sys.exit("Unexpected product or build. Stopping.")
    requires = plistlib.loads((root / f"ios/Config/{config}.entitlements").read_bytes())
    signed = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", "--xml", bundle], stderr=subprocess.DEVNULL
    ))
    expiry = granted["ExpirationDate"].replace(tzinfo=timezone.utc)
    if expiry <= datetime.now(timezone.utc):
        sys.exit(f"{config} provisioning profile is expired.")
    for entitlement in requires:
        rules = granted["Entitlements"].get(entitlement, [])
        values = signed.get(entitlement, [])
        expected = [value.replace("$(AppIdentifierPrefix)", granted["ApplicationIdentifierPrefix"][0] + ".")
                    for value in requires[entitlement]]
        if any(value not in values or not any(fnmatch.fnmatchcase(value, rule) for rule in rules)
               for value in expected):
            sys.exit(f"{config} is missing a required entitlement: {entitlement}")
    expires_at.append(expiry)
print(min(expires_at).strftime("%Y-%m-%dT%H:%M:%SZ"))
PY
}

extends_installed_profile() {
  python3 - "$STATUS_FILE" "$1" <<'PYDATE'
import json
import sys
from datetime import datetime
from pathlib import Path

old = json.loads(Path(sys.argv[1]).read_text())["expires_at"]
def parse(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))
sys.exit(0 if parse(sys.argv[2]) > parse(old) else 1)
PYDATE
}

APP="$DERIVED/Build/Products/Release-iphoneos/Personal Flow.app"
EXPIRES_AT=
if [ "$UPGRADE" = 1 ] && [ "$REMAINING_HOURS" != "unknown" ] && {
  [ "$REMAINING_HOURS" -ge 72 ] ||
    { candidate="$(signed_expiry "$PENDING" 2>/dev/null)" && extends_installed_profile "$candidate"; }
}; then
  APP="$PENDING"
  if [ "$REMAINING_HOURS" -lt 72 ]; then EXPIRES_AT="$candidate"; fi
else
  UPGRADE=0
  build=(taskpolicy -b nice -n 19 xcodebuild build -project "$ROOT/ios/PersonalFlow.xcodeproj" -scheme PersonalFlow
    -configuration Release -destination "generic/platform=iOS" -derivedDataPath "$DERIVED"
    -jobs 2 -allowProvisioningUpdates)
  if [ "$MODE" = "--auto" ] && [ "$REMAINING_HOURS" != "unknown" ]; then
    if candidate="$(signed_expiry "$APP" 2>/dev/null)" && extends_installed_profile "$candidate"; then
      EXPIRES_AT="$candidate"
      echo "Using the verified signed build with a later profile."
    else
      team="$(awk '$1 == "DEVELOPMENT_TEAM" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
      [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo "Missing family signing team." >&2; exit 1; }
      build=(python3 "$ROOT/family/iphone/refresh_profiles.py" "$team" "$TARGET_BUNDLE" "${build[@]}")
    fi
  fi
  if [ -z "$EXPIRES_AT" ]; then
    echo "Building and signing Personal Flow..."
    if ! "${build[@]}" >"$XCODE_LOG" 2>&1; then
      echo "Personal Flow release build failed. Check signing and provisioning in Xcode." >&2
      exit 1
    fi
  fi
fi
if [ -z "$EXPIRES_AT" ]; then
  EXPIRES_AT="$(signed_expiry "$APP")"
fi

# Reinstalling a cached profile does not renew it. Leave the last verified date
# intact, report failure to the scheduled job and retry on the next check.
if [ "$MODE" = "--auto" ] && [ "$UPGRADE" = 0 ] && [ "$REMAINING_HOURS" != "unknown" ]; then
  if ! extends_installed_profile "$EXPIRES_AT"; then
    echo "Xcode did not extend the profile. No reinstall performed. Next check will retry." >&2
    if [ "$REMAINING_HOURS" -lt 24 ]; then
      osascript -e 'display notification "Signing did not extend. Keep your iPhone connected for the next check." with title "Personal Flow Family Renewal"' >/dev/null 2>&1 || true
    fi
    exit 1
  fi
fi

if [ "$UPGRADE" = 1 ]; then
  python3 - "$STATUS_FILE" "$EXPIRES_AT" <<'PY'
import json, sys
from datetime import datetime
from pathlib import Path
old = json.loads(Path(sys.argv[1]).read_text())["expires_at"]
def parsed(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))
if parsed(sys.argv[2]) < parsed(old):
    sys.exit("Staged update would shorten the current profile. No changes made.")
PY
fi
if ! xcrun devicectl device install app --timeout 90 --device "$DEVICE_ID" "$APP" >"$XCODE_LOG" 2>&1; then
  echo "Installation failed. Unlock the paired iPhone and check its connection." >&2
  exit 1
fi
if ! xcrun devicectl device info apps --device "$DEVICE_ID" --bundle-id "$TARGET_BUNDLE" \
    --timeout 20 --json-output "$DEV_JSON" >"$XCODE_LOG" 2>&1; then
  echo "The iPhone did not confirm the installation. Signing status was not updated." >&2
  exit 1
fi
python3 - "$STATUS_FILE" "$DEVICE_ID" "$EXPIRES_AT" "$DEV_JSON" "$APP" <<'PY'
import json
import os
import plistlib
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

target = Path(sys.argv[1])
info = plistlib.loads((Path(sys.argv[5]) / "Info.plist").read_bytes())
apps = json.loads(Path(sys.argv[4]).read_text())["result"]["apps"]
if not any(app.get("bundleIdentifier") == info["CFBundleIdentifier"]
           and app.get("bundleVersion") == info["CFBundleVersion"]
           and app.get("version") == info["CFBundleShortVersionString"] for app in apps):
    sys.exit("Installed version did not match. Signing status was not updated.")
print(f'Verified Personal Flow {info["CFBundleShortVersionString"]} build {info["CFBundleVersion"]} on the iPhone.')
with tempfile.NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as output:
    json.dump({
        "device_id": sys.argv[2],
        "expires_at": sys.argv[3],
        "build": info["CFBundleVersion"],
        "version": info["CFBundleShortVersionString"],
        "refreshed_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }, output)
    output.write("\n")
os.replace(output.name, target)
PY
if [ "$UPGRADE" = 1 ]; then
  python3 - "$PENDING" <<'PY'
import shutil, sys
from pathlib import Path
app = Path(sys.argv[1])
if app.name == "Personal Flow.app" and not app.is_symlink():
    shutil.rmtree(app)
PY
fi
echo "Installed. Earliest profile expiry: $EXPIRES_AT."
