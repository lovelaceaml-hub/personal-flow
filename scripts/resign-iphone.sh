#!/bin/bash
# Build, verify, and install Personal Flow on the paired iPhone.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_DIR="$HOME/.personal-flow"
STATUS_FILE="$STATUS_DIR/iphone-signing-status.json"
DERIVED="${PF_IOS_DERIVED_DATA:-/tmp/pf-ios-device}"
MODE="${1:---auto}"
case "$MODE" in
  --auto|--force|--build-only) ;;
  *) echo "Usage: $0 [--auto | --force | --build-only]" >&2; exit 2 ;;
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

# A staged release can be installed with the current valid profile. Normal
# renewal still requires a later expiry and keeps its existing schedule.
TARGET_BUILD="$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
TARGET_VERSION="$(awk '$1 == "MARKETING_VERSION" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
[[ "$TARGET_BUILD" =~ ^[0-9]+$ && "$TARGET_VERSION" =~ ^[0-9]+[.][0-9]+$ ]] || exit 1
TARGET_BUNDLE="$(awk '$1 == "PF_BUNDLE_ID_PREFIX" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
[[ "$TARGET_BUNDLE" =~ ^[a-zA-Z0-9]+([.][a-zA-Z0-9-]+)+$ ]] || exit 1
export TARGET_BUNDLE
PENDING="$STATUS_DIR/Pending-$TARGET_BUILD/Personal Flow.app"
UPGRADE=0
if [ "$MODE" = "--auto" ] && [ -d "$PENDING" ] && [ -f "$STATUS_FILE" ]; then
  if python3 - "$STATUS_FILE" "$TARGET_BUILD" "$TARGET_VERSION" <<'PYUP'
import json, sys
from datetime import datetime, timezone
from pathlib import Path
state = json.loads(Path(sys.argv[1]).read_text())
old = str(state.get("build", ""))
try:
    expires = datetime.fromisoformat(state["expires_at"].replace("Z", "+00:00"))
    valid = (expires - datetime.now(timezone.utc)).total_seconds() > 12 * 3600
except (KeyError, TypeError, ValueError):
    valid = False
ok = (valid and bool(state.get("device_id")) and old.isdigit()
      and int(old) < int(sys.argv[2]) and state.get("version") == sys.argv[3])
sys.exit(0 if ok else 1)
PYUP
  then
    UPGRADE=1
  fi
fi

if [ "$MODE" = "--auto" ] && [ "$UPGRADE" = 0 ] && [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -ge 72 ]; then
  echo "Provisioning has $REMAINING_HOURS hours remaining."
  exit 0
fi

DEV_JSON="$(mktemp -t pf-iphone-devices)"
XCODE_LOG="$(mktemp -t pf-iphone-build)"
WARNING="Renewal failed. Keep your iPhone unlocked on Wi-Fi or plug it in. See ~/.personal-flow/logs/iphone-signer.log."
# An expired profile stops the app and keyboard from opening, so every scheduled
# failure inside the renewal window is shown with the time left.
finish() {
  local status=$?
  rm -f "$DEV_JSON" "$XCODE_LOG"
  if [ "$MODE" = "--auto" ] && [ -n "$WARNING" ] && [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -lt 72 ]; then
    osascript -e "display notification \"$WARNING\" with title \"Personal Flow stops opening in $REMAINING_HOURS hours\"" >/dev/null 2>&1 || true
  fi
  exit "$status"
}
trap finish EXIT
xcrun devicectl list devices --timeout 20 --json-output "$DEV_JSON" > /dev/null

if [ "$UPGRADE" = 1 ] && [ -n "${PF_IOS_DEVICE:-}" ]; then
  python3 - "$STATUS_FILE" "$PF_IOS_DEVICE" <<'PYID'
import json, sys
from pathlib import Path
if json.loads(Path(sys.argv[1]).read_text()).get("device_id") != sys.argv[2]:
    sys.exit("Staged update requires the pinned owner device.")
PYID
fi
DEVICE_ID="$(python3 - "$DEV_JSON" "$STATUS_FILE" "${PF_IOS_DEVICE:-}" <<'PY'
import json
import sys
from pathlib import Path

preferred = sys.argv[3]
if not preferred:
    try:
        preferred = json.loads(Path(sys.argv[2]).read_text()).get("device_id", "")
    except (OSError, ValueError):
        pass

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
if preferred:
    for device in eligible:
        if preferred in (device["identifier"], device.get("hardwareProperties", {}).get("udid")):
            print(device["identifier"])
            break
elif len(eligible) == 1:
    print(eligible[0]["identifier"])
elif len(eligible) > 1:
    sys.exit("More than one iPhone is paired. Set PF_IOS_DEVICE to the intended phone’s identifier.")
PY
)"
# Test only the selected phone. A disconnected phone can have a stale wired label.
if [ "$MODE" != "--build-only" ] && { [ -z "$DEVICE_ID" ] ||
    ! xcrun devicectl device info apps --device "$DEVICE_ID" --bundle-id com.anthony.personalflow \
        --timeout 15 > /dev/null 2>&1; }; then
  echo "The paired iPhone is unreachable over Wi-Fi or USB." >&2
  if [ "$MODE" = "--auto" ]; then
    WARNING="Unlock your iPhone on Wi-Fi or plug it in."
    if [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -gt 0 ]; then exit 0; fi
  fi
  exit 1
fi

if [ "$UPGRADE" = 1 ]; then
  # Recheck the actual installed version before using a staged release.
  xcrun devicectl device info apps --device "$DEVICE_ID" --bundle-id "$TARGET_BUNDLE" \
    --timeout 20 --json-output "$DEV_JSON" >"$XCODE_LOG" 2>&1
  python3 - "$DEV_JSON" "$STATUS_FILE" "$DEVICE_ID" "$TARGET_BUILD" "$TARGET_VERSION" <<'PYINST'
import json, os, sys
from pathlib import Path
apps = json.loads(Path(sys.argv[1]).read_text())["result"]["apps"]
state = json.loads(Path(sys.argv[2]).read_text())
if state.get("device_id") != sys.argv[3]:
    sys.exit("Unexpected device.")
matches = [a for a in apps if a.get("bundleIdentifier") == os.environ["TARGET_BUNDLE"]]
if len(matches) != 1:
    sys.exit("Owner app is missing or ambiguous. Staged update stopped.")
app = matches[0]
if (app.get("version"), str(app.get("bundleVersion"))) != (state["version"], str(state["build"])):
    sys.exit("Installed version differs from the signing receipt. Staged update stopped.")
if app["version"] != sys.argv[5] or int(app["bundleVersion"]) >= int(sys.argv[4]):
    sys.exit("Staged update would downgrade the app.")
PYINST
  APP="$PENDING"
else
  echo "Building and signing Personal Flow..."
  TEAM="$(awk '$1 == "DEVELOPMENT_TEAM" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
  [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo "Missing signing team." >&2; exit 1; }
  if ! python3 "$ROOT/scripts/refresh_profiles.py" "$TEAM" "$TARGET_BUNDLE" \
    xcodebuild build -project "$ROOT/ios/PersonalFlow.xcodeproj" -scheme PersonalFlow \
    -configuration Release -destination "generic/platform=iOS" -derivedDataPath "$DERIVED" \
    -jobs 2 -allowProvisioningUpdates >"$XCODE_LOG" 2>&1; then
    echo "Personal Flow release build failed. Check signing and provisioning in Xcode." >&2
    grep -m 5 'error:' "$XCODE_LOG" >&2 || true
    exit 1
  fi

  APP="$DERIVED/Build/Products/Release-iphoneos/Personal Flow.app"
fi
codesign --verify --deep --strict "$APP"

EXPIRES_AT="$(python3 - "$APP" "$ROOT" "$UPGRADE" "$TARGET_BUILD" "$TARGET_VERSION" <<'PY'
import fnmatch
import os
import plistlib
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

app, root = map(Path, sys.argv[1:3])
upgrade, target_build, target_version = sys.argv[3:]
expires_at = []
for bundle, config in (
    (app, "App"),
    (app / "PlugIns/PersonalFlowKeyboard.appex", "Keyboard"),
    (app / "PlugIns/PersonalFlowWidgets.appex", "Widgets"),
):
    profile = bundle / "embedded.mobileprovision"
    granted = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile]))
    requires = plistlib.loads((root / f"ios/Config/{config}.entitlements").read_bytes())
    signed = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", "--xml", bundle], stderr=subprocess.DEVNULL
    ))
    if upgrade == "1":
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        suffix = {"App": "", "Keyboard": ".keyboard", "Widgets": ".widgets"}[config]
        bid = os.environ["TARGET_BUNDLE"] + suffix
        prefix = granted["ApplicationIdentifierPrefix"][0] + "."
        if (info.get("CFBundleIdentifier"), str(info.get("CFBundleVersion")), info.get("CFBundleShortVersionString")) != (bid, target_build, target_version):
            sys.exit("Unexpected staged product or version.")
        if signed.get("application-identifier") != prefix + bid or granted["Entitlements"].get("application-identifier") != prefix + bid:
            sys.exit("Staged signing identity mismatch.")
        if signed.get("com.apple.developer.team-identifier") != granted["Entitlements"].get("com.apple.developer.team-identifier"):
            sys.exit("Staged signing team mismatch.")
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
)"

if [ "$MODE" = "--build-only" ]; then
  echo "Signed release verified. Earliest profile expiry: $EXPIRES_AT."
  exit 0
fi

# Reinstalling a cached profile does not renew it. Leave the last verified date
# intact, report failure to the scheduled job and retry on the next check.
if [ "$MODE" = "--auto" ] && [ "$UPGRADE" = 0 ] && [ "$REMAINING_HOURS" != "unknown" ]; then
  if ! python3 - "$STATUS_FILE" "$EXPIRES_AT" <<'PY'
import json
import sys
from datetime import datetime
from pathlib import Path

old = json.loads(Path(sys.argv[1]).read_text())["expires_at"]
def parse(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))
sys.exit(0 if parse(sys.argv[2]) > parse(old) else 1)
PY
  then
    echo "Xcode did not extend the profile. No reinstall performed. Next check will retry." >&2
    exit 1
  fi
fi

if [ "$UPGRADE" = 1 ]; then
  python3 - "$STATUS_FILE" "$EXPIRES_AT" <<'PYEXP'
import json, sys
from datetime import datetime
from pathlib import Path
old = json.loads(Path(sys.argv[1]).read_text())["expires_at"]
def parse(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))
if parse(sys.argv[2]) < parse(old):
    sys.exit("Staged update would shorten the current profile.")
PYEXP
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
  python3 - "$PENDING" <<'PYCLEAN'
import shutil, sys
from pathlib import Path
app = Path(sys.argv[1])
if app.name == "Personal Flow.app" and not app.is_symlink():
    shutil.rmtree(app)
PYCLEAN
fi
WARNING=
echo "Installed. Earliest profile expiry: $EXPIRES_AT."
