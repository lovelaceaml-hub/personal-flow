#!/usr/bin/env bash
# Phase 0B — the device-dependent gates, in one command.
#
# Run this AFTER Anthony's ~10 minutes of setup (Developer Mode on, iPhone paired to Xcode,
# profile trusted). It builds and installs to the real phone, then decodes the profile Apple
# actually issued so the App Groups hard gate is answered by evidence, not by hope.
#
# Usage: scripts/phone-gates.sh [--reinstall]
#   --reinstall  rebuild and re-install (the 7-day reset proof)
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/phone" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
repo="$PF_ROOT"
proj="$repo/ios/PersonalFlow.xcodeproj"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
stamp_file="${TMPDIR:-/tmp}/personal-flow-phone-gates.$$.stamp"
touch "$stamp_file"

reinstall=0
allow_dirty=0
for arg in "$@"; do
  case "$arg" in
    --reinstall) reinstall=1 ;;
    --allow-dirty) allow_dirty=1 ;;
    *) echo "usage: scripts/phone-gates.sh [--reinstall] [--allow-dirty]" >&2; exit 2 ;;
  esac
done

if [[ "${PF_QP_IOS_IDENTITY_READY:-}" != 1 ]]; then
  echo "REFUSED: pre-release iPhone builds must use the isolated quality-parity identities (plan Rule 11); Step 1A sets PF_QP_IOS_IDENTITY_READY=1 after configuring them" >&2
  exit 3
fi

if bundle_ids="$(grep -hE '^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER[[:space:]]*=' "$repo"/ios/Config/*.xcconfig 2>/dev/null | sed -E 's/.*=[[:space:]]*//')"; then :; else bundle_ids=""; fi
if app_groups="$(grep -hoE 'group\.[A-Za-z0-9._-]+' "$repo"/ios/Config/*.entitlements 2>/dev/null | sort -u)"; then :; else app_groups=""; fi
identity_config_bad=0
[[ -n "$bundle_ids" && -n "$app_groups" ]] || identity_config_bad=1
while IFS= read -r bundle_id; do
  [[ "$bundle_id" == *".qualityparity"* ]] || identity_config_bad=1
done <<< "$bundle_ids"
while IFS= read -r app_group; do
  [[ "$app_group" == "group.com.anthony.personalflow.qualityparity" ]] || identity_config_bad=1
done <<< "$app_groups"
if [[ "$identity_config_bad" -ne 0 ]]; then
  echo "REFUSED: iOS configuration still declares production identifiers; Step 1A must configure the quality-parity bundle/App Group/Keychain identities first (plan Rule 11)" >&2
  exit 3
fi

if [[ "$allow_dirty" -ne 1 && -n "$(git -C "$repo" status --porcelain)" ]]; then
  echo "REFUSED: phone-gates requires a clean tree; use --allow-dirty for an explicitly reviewed run" >&2
  exit 3
fi

evidence="$PF_STATE_ROOT/phone-evidence"
mkdir -p -m 700 "$evidence"
chmod 700 "$evidence"

say() { printf '\n\033[1m== %s\033[0m\n' "$1"; }

say "1. Finding a paired iPhone"
devices_json="$(mktemp -t pf-devices)"
cleanup_temp() { rm -f "${devices_json:-}"; }
trap cleanup_temp EXIT
if ! xcrun devicectl list devices --json-output "$devices_json" >/dev/null 2>&1; then
  echo "Unable to query paired devices." >&2
fi
udid="$("$PF_PYTHON" - "$devices_json" <<'PY'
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
echo "device udid: ****${udid: -4}"

say "2. Building for the device (automatic provisioning)"
# -allowProvisioningUpdates lets Xcode register the App ID + fetch a profile for the free
# team. If App Groups is refused, this is where it says so.
{
  echo "commit: $(git -C "$repo" rev-parse HEAD)"
  echo "dirty files: $(git -C "$repo" status --porcelain | wc -l | tr -d ' ')"
} > "$evidence/build-$stamp.log"
set +e
xcodebuild build \
  -project "$proj" -scheme PersonalFlow -configuration Debug \
  -destination "platform=iOS,id=$udid" \
  -allowProvisioningUpdates \
  -derivedDataPath "$repo/ios/.build-device" \
  2>&1 | tee -a "$evidence/build-$stamp.log" | grep -iE "error|warning: .*entitle|App Group|BUILD"
build_status="${PIPESTATUS[0]}"
set -e
if [[ "$build_status" -ne 0 ]]; then
  echo "BUILD FAILED" >&2
  exit "$build_status"
fi

app="$repo/ios/.build-device/Build/Products/Debug-iphoneos/Personal Flow.app"
if [[ ! -d "$app" ]]; then
  echo "No built app at $app — the build failed; read $evidence/build-$stamp.log" >&2
  exit 1
fi
if [[ ! "$app" -nt "$stamp_file" ]]; then
  echo "stale artifact: $app is not newer than $stamp_file" >&2
  exit 1
fi

check_profile_expiry() {
  local profile="$1" expiry now
  [[ -f "$profile" ]] || { echo "expired profile: missing $profile" >&2; return 1; }
  expiry="$(security cms -D -i "$profile" 2>/dev/null | "$PF_PYTHON" -c \
    'import plistlib,sys; print(int(plistlib.load(sys.stdin.buffer)["ExpirationDate"].timestamp()))')" || {
    echo "expired profile: cannot decode $profile" >&2
    return 1
  }
  now="$(date +%s)"
  if [[ "$expiry" -lt "$now" ]]; then
    echo "expired profile: $profile" >&2
    return 1
  fi
  return 0
}

check_profile_expiry "$app/embedded.mobileprovision"
check_profile_expiry "$app/PlugIns/PersonalFlowKeyboard.appex/embedded.mobileprovision"

say "3. Decoding the profiles Apple issued (the hard gate)"
{
  echo "commit: $(git -C "$repo" rev-parse HEAD)"
  echo "dirty files: $(git -C "$repo" status --porcelain | wc -l | tr -d ' ')"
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
  if [[ "$granted" == "2" ]]; then
    echo "HARD GATE: PASS"
    verdict=0
  else
    echo "HARD GATE: PARTIAL — both app and keyboard must have it"
    verdict=1
  fi
else
  echo "App Groups: NOT GRANTED"
  echo "HARD GATE: FAIL — the keyboard architecture is dead on a free team; Anthony re-decides (\$99 revives it)."
  verdict=1
fi
echo
grep -E "^expires:|^ttl days:" "$evidence/profiles-$stamp.txt" | head -4
echo
echo "Evidence written to $evidence/"
exit "$verdict"
