#!/bin/bash
# Automated 7-day Free Apple ID iPhone re-signer and installer.
# Usage: resign-iphone.sh [--force | --auto]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_FILE="$HOME/.personal-flow/iphone-signing-status.json"
DERIVED="/tmp/pf-ios-device"
MODE="${1:---auto}"

mkdir -p "$HOME/.personal-flow"
chmod 700 "$HOME/.personal-flow"

# In --auto mode, skip if >= 72 hours remain on the current profile.
if [ "$MODE" = "--auto" ] && [ -f "$STATUS_FILE" ]; then
  REMAINING_HOURS=$(python3 -c '
import json, sys
from datetime import datetime, timezone
try:
    d = json.load(open(sys.argv[1]))
    exp = datetime.fromisoformat(d["expires_at"].replace("Z", "+00:00"))
    print((exp - datetime.now(timezone.utc)).total_seconds() / 3600.0)
except Exception:
    print(0)
' "$STATUS_FILE")
  if python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) >= 72 else 1)" "$REMAINING_HOURS"; then
    echo "Profile still has ${REMAINING_HOURS%.*}h remaining (>=72h). Skipping."
    exit 0
  fi
fi

# Find Anthony's paired iPhone via devicectl
DEV_JSON="/tmp/pf-devices.json"
xcrun devicectl list devices --json-output "$DEV_JSON" >/dev/null 2>&1 || true

DEVICE_ID=$(python3 -c '
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    for d in data.get("result", {}).get("devices", []):
        hw = d.get("hardwareProperties", {})
        props = d.get("deviceProperties", {})
        conn = d.get("connectionProperties", {})
        is_ios = (hw.get("platform") == "iOS") or (props.get("platform") == "iOS") or ("iPhone" in hw.get("marketingName", ""))
        reachable = conn.get("tunnelState") in ("connected", "available") or (
            conn.get("pairingState") == "paired" and conn.get("transportType") in ("wired", "localNetwork") and conn.get("tunnelState") != "unavailable"
        )
        if is_ios and reachable:
            print(d["identifier"])
            break
except Exception:
    pass
' "$DEV_JSON" 2>/dev/null || true)

if [ -z "${DEVICE_ID:-}" ]; then
  echo "iPhone is currently unreachable over Wi-Fi or USB."
  if [ -f "$STATUS_FILE" ]; then
    HOURS_LEFT=$(python3 -c '
import json, sys
from datetime import datetime, timezone
try:
    d = json.load(open(sys.argv[1]))
    exp = datetime.fromisoformat(d["expires_at"].replace("Z", "+00:00"))
    print(int((exp - datetime.now(timezone.utc)).total_seconds() / 3600))
except Exception:
    print(999)
' "$STATUS_FILE")
    if [ "$HOURS_LEFT" -lt 48 ]; then
      osascript -e "display notification \"Unlock your iPhone on Wi-Fi or plug it in to refresh Personal Flow (${HOURS_LEFT}h left).\" with title \"Personal Flow iPhone Signing\"" >/dev/null 2>&1 || true
    fi
  fi
  exit 0
fi

echo "Building & signing PersonalFlow for device $DEVICE_ID..."
XCODE_LOG="/tmp/pf-xcodebuild.log"
if ! xcodebuild \
  -project "$ROOT/ios/PersonalFlow.xcodeproj" \
  -scheme PersonalFlow \
  -destination "id=$DEVICE_ID" \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  build >"$XCODE_LOG" 2>&1; then
  cat "$XCODE_LOG"
  if grep -q "is not installed. Please download and install the platform" "$XCODE_LOG"; then
    echo "Run: xcodebuild -downloadPlatform iOS (or install iOS in Xcode > Settings > Components)"
    exit 0
  fi
  exit 1
fi
cat "$XCODE_LOG"

APP_PATH="$DERIVED/Build/Products/Debug-iphoneos/Personal Flow.app"
[ -d "$APP_PATH" ] || APP_PATH="$DERIVED/Build/Products/Release-iphoneos/Personal Flow.app"
if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: Built Personal Flow.app not found under $DERIVED."
  exit 1
fi

PROFILE="$APP_PATH/embedded.mobileprovision"
if [ ! -f "$PROFILE" ]; then
  echo "ERROR: embedded.mobileprovision missing from built app."
  exit 1
fi

EXPIRES_AT=$(python3 -c '
import plistlib, subprocess, sys
raw = subprocess.check_output(["security", "cms", "-D", "-i", sys.argv[1]])
p = plistlib.loads(raw)
print(p["ExpirationDate"].strftime("%Y-%m-%dT%H:%M:%SZ"))
' "$PROFILE")

echo "Installing onto iPhone ($DEVICE_ID), profile expires $EXPIRES_AT..."
xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH"

cat > "$STATUS_FILE" <<JSON
{
  "device_id": "$DEVICE_ID",
  "expires_at": "$EXPIRES_AT",
  "refreshed_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON
chmod 600 "$STATUS_FILE"
echo "Done. Profile expires $EXPIRES_AT."
