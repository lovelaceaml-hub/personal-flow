#!/usr/bin/env bash
# Phase 0B — the device-dependent gates, in one command.
#
# Run this AFTER Anthony's ~10 minutes of setup (Developer Mode on, iPhone paired to Xcode,
# profile trusted). It builds and installs to the real phone, then decodes the profile Apple
# actually issued so the App Groups hard gate is answered by evidence, not by hope.
#
# Usage: scripts/phone-gates.sh [--reinstall]
#   --reinstall  skip the build, just re-install and re-decode (the 7-day reset proof)
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
proj="$repo/ios/PersonalFlow.xcodeproj"
evidence="$repo/spikes/phase0b-evidence"
mkdir -p "$evidence"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"

say() { printf '\n\033[1m== %s\033[0m\n' "$1"; }

say "1. Finding a paired iPhone"
devices_json="$(mktemp -t pf-devices)"
xcrun devicectl list devices --json-output "$devices_json" >/dev/null 2>&1 || true
udid="$(python3 - "$devices_json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
for d in data.get("result", {}).get("devices", []):
    props = d.get("hardwareProperties", {})
    if props.get("platform") != "iOS":
        continue
    conn = d.get("connectionProperties", {})
    # Only a paired+available device can be installed to.
    if conn.get("pairingState") == "paired":
        print(d.get("hardwareProperties", {}).get("udid", ""))
        break
PY
)"

if [[ -z "$udid" ]]; then
  echo "No paired iPhone found." >&2
  echo "Anthony's 10-minute setup is still pending — see docs/CHECKLISTS.md 'Phase 0B'." >&2
  exit 1
fi
echo "device udid: $udid"

if [[ "${1:-}" != "--reinstall" ]]; then
  say "2. Building for the device (automatic provisioning)"
  # -allowProvisioningUpdates lets Xcode register the App ID + fetch a profile for the free
  # team. If App Groups is refused, this is where it says so.
  xcodebuild build \
    -project "$proj" -scheme PersonalFlow -configuration Debug \
    -destination "platform=iOS,id=$udid" \
    -allowProvisioningUpdates \
    -derivedDataPath "$repo/ios/.build-device" \
    2>&1 | tee "$evidence/build-$stamp.log" | grep -iE "error|warning: .*entitle|App Group|BUILD" || true
else
  say "2. Skipping build (--reinstall)"
fi

app="$repo/ios/.build-device/Build/Products/Debug-iphoneos/Personal Flow.app"
if [[ ! -d "$app" ]]; then
  echo "No built app at $app — the build failed; read $evidence/build-$stamp.log" >&2
  exit 1
fi

say "3. Decoding the profiles Apple issued (the hard gate)"
{
  echo "### container app"
  "$repo/scripts/decode-profile.sh" "$app"
  echo
  echo "### keyboard extension"
  "$repo/scripts/decode-profile.sh" "$app/PlugIns/PersonalFlowKeyboard.appex"
} | tee "$evidence/profiles-$stamp.txt"

say "4. Installing to the phone over the current connection"
xcrun devicectl device install app --device "$udid" "$app" 2>&1 | tail -5

say "5. Verdicts"
if grep -q "VERDICT: GRANTED" "$evidence/profiles-$stamp.txt"; then
  granted="$(grep -c 'VERDICT: GRANTED' "$evidence/profiles-$stamp.txt")"
  echo "App Groups: GRANTED on $granted of 2 profiles"
  [[ "$granted" == "2" ]] && echo "HARD GATE: PASS" || echo "HARD GATE: PARTIAL — both app and keyboard must have it"
else
  echo "App Groups: NOT GRANTED"
  echo "HARD GATE: FAIL — the keyboard architecture is dead on a free team; Anthony re-decides (\$99 revives it)."
fi
echo
grep -E "^expires:|^ttl days:" "$evidence/profiles-$stamp.txt" | head -4
echo
echo "Evidence written to $evidence/"
