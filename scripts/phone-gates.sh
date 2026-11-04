#!/usr/bin/env bash
# Rule 11 device gate: build, sign, install, and prove the isolated quality-parity iPhone.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$BASH_SOURCE")" && pwd -P)"
source "$SCRIPT_DIR/pf-env.sh" || exit $?
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/phone" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?

repo="$PF_ROOT"
proj="$repo/ios/PersonalFlow.xcodeproj"
evidence="$PF_STATE_ROOT/phone-evidence"
reinstall_command="bash $repo/scripts/phone-gates.sh --reinstall"
mkdir -p -m 700 "$evidence"
chmod 700 "$evidence"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
stamp_file="$(mktemp -t pf-phone-gate-stamp.XXXXXX)"
tmp_files="$stamp_file"
add_tmp() { tmp_files="$tmp_files $1"; }
cleanup() {
  for file in $tmp_files; do rm -f -- "$file"; done
}
trap cleanup EXIT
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

say() { printf '\n\033[1m== %s\033[0m\n' "$1"; }
refused() { echo "REFUSED: $1" >&2; exit 3; }
failed() { echo "$1" >&2; exit 1; }

say "1. Validating Rule-11 source identities"
if ! "$PF_PYTHON" - "$repo" <<'PY'
import plistlib
import re
import sys
from pathlib import Path

repo = Path(sys.argv[1])
config = repo / "ios" / "Config"

def values(path: Path, key: str):
    pattern = re.compile(r"^\s*" + re.escape(key) + r"\s*=\s*(.*?)\s*$")
    return [match.group(1) for line in path.read_text().splitlines() if (match := pattern.match(line))]

prefixes = values(config / "Shared.xcconfig", "PF_BUNDLE_ID_PREFIX")
profiles = values(config / "Shared.xcconfig", "PF_IDENTITY_PROFILE")
display_names = values(config / "Shared.xcconfig", "PF_DISPLAY_NAME")
groups = values(config / "Shared.xcconfig", "PF_APP_GROUP")
bad = []
if prefixes != ["com.anthony.personalflow.qualityparity"]:
    bad.append("PF_BUNDLE_ID_PREFIX")
if profiles != ["qualityparity"]:
    bad.append("PF_IDENTITY_PROFILE")
if display_names != ["Personal Flow Quality Parity"]:
    bad.append("PF_DISPLAY_NAME")
if groups != ["group.com.anthony.personalflow.qualityparity"]:
    bad.append("PF_APP_GROUP")

for path in sorted(config.glob("*.xcconfig")):
    for raw in values(path, "PRODUCT_BUNDLE_IDENTIFIER"):
        resolved = raw.replace("$(PF_BUNDLE_ID_PREFIX)", prefixes[0] if prefixes else "")
        expected = (
            "com.anthony.personalflow.qualityparity.keyboard"
            if path.name == "Keyboard.xcconfig"
            else "com.anthony.personalflow.qualityparity"
        )
        if resolved != expected:
            bad.append(f"{path.name}:PRODUCT_BUNDLE_IDENTIFIER={resolved}")

expected_group = ["group.com.anthony.personalflow.qualityparity"]
expected_keychain = ["$(AppIdentifierPrefix)com.anthony.personalflow.qualityparity.shared"]
for name in ("App.entitlements", "Keyboard.entitlements"):
    path = config / name
    try:
        data = plistlib.loads(path.read_bytes())
    except Exception:
        bad.append(f"{name}:unreadable")
        continue
    if data.get("com.apple.security.application-groups") != expected_group:
        bad.append(f"{name}:application-groups")
    if data.get("keychain-access-groups") != expected_keychain:
        bad.append(f"{name}:keychain-access-groups")

for name in ("App-Info.plist", "Keyboard-Info.plist"):
    path = config / name
    try:
        data = plistlib.loads(path.read_bytes())
    except Exception:
        bad.append(f"{name}:unreadable")
        continue
    if data.get("PFIdentityProfile") != "$(PF_IDENTITY_PROFILE)":
        bad.append(f"{name}:PFIdentityProfile")
    if data.get("CFBundleDisplayName") != "$(PF_DISPLAY_NAME)":
        bad.append(f"{name}:CFBundleDisplayName")

if bad:
    print("\n".join(bad), file=sys.stderr)
    raise SystemExit(1)
PY
then
  refused "iOS configuration is not an exact quality-parity Rule-11 identity"
fi

if [[ "$allow_dirty" -eq 1 ]]; then
  source_dirty=1
else
  if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
    refused "phone-gates requires a clean tree; use --allow-dirty for an explicitly reviewed run"
  fi
  source_dirty=0
fi
head_commit="$(git -C "$repo" rev-parse HEAD)"

devices_json="$(mktemp -t pf-phone-devices.XXXXXX.json)"
add_tmp "$devices_json"
say "2. Finding a paired iPhone"
if ! xcrun devicectl list devices --json-output "$devices_json" >/dev/null 2>&1; then
  echo "Unable to query paired devices." >&2
  exit 1
fi
udid="$("$PF_PYTHON" - "$devices_json" <<'PY'
import json
import sys

try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    raise SystemExit(0)
for device in data.get("result", {}).get("devices", []):
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    if hardware.get("platform") == "iOS" and connection.get("pairingState") == "paired":
        print(hardware.get("udid", ""))
        break
PY
)"
if [[ -z "$udid" ]]; then
  echo "No paired iPhone found." >&2
  exit 1
fi
masked_udid="$(printf '%s' "$udid" | tail -c 4)"
echo "device udid: ****$masked_udid"

list_bundle_ids() {
  "$PF_PYTHON" - "$1" <<'PY'
import json
import sys

prefix = "com.anthony.personalflow.qualityparity"
try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    raise SystemExit(1)
found = set()
def walk(value):
    if isinstance(value, dict):
        for key, child in value.items():
            if key.lower() in {"bundleidentifier", "bundleid", "bundle_id", "identifier"}:
                if isinstance(child, str) and child.startswith(prefix):
                    found.add(child)
            walk(child)
    elif isinstance(value, list):
        for child in value:
            walk(child)
walk(data)
for bundle_id in sorted(found):
    print(bundle_id)
PY
}

production_app_installed() {
  "$PF_PYTHON" - "$1" <<'PY'
import json
import sys

try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    raise SystemExit(1)
found = False
def walk(value):
    global found
    if isinstance(value, dict):
        for key, child in value.items():
            if key.lower() in {"bundleidentifier", "bundleid", "bundle_id", "identifier"}:
                if child == "com.anthony.personalflow":
                    found = True
            walk(child)
    elif isinstance(value, list):
        for child in value:
            walk(child)
walk(data)
print("yes" if found else "no")
PY
}

run_smoke() {
  local destination="$1"
  local smoke_nonce="$(uuidgen)"
  local raw_output launch_log fallback_output parse_status
  raw_output="$(mktemp -t pf-phone-smoke.XXXXXX.log)"
  launch_log="$(mktemp -t pf-phone-launch.XXXXXX.log)"
  add_tmp "$raw_output"
  add_tmp "$launch_log"
  set +e
  "$PF_PYTHON" - "$udid" "$raw_output" "$smoke_nonce" >"$launch_log" 2>&1 <<'PY'
import subprocess
import sys

udid, output_path, nonce = sys.argv[1:4]
command = [
    "xcrun", "devicectl", "device", "process", "launch", "--console",
    "--terminate-existing", "--device", udid,
    "com.anthony.personalflow.qualityparity", f"--pf-smoke={nonce}",
]
try:
    result = subprocess.run(command, capture_output=True, text=True, timeout=45)
    output = (result.stdout or "") + (result.stderr or "")
    status = result.returncode
except subprocess.TimeoutExpired as error:
    stdout = error.stdout or ""
    stderr = error.stderr or ""
    if isinstance(stdout, bytes):
        stdout = stdout.decode(errors="replace")
    if isinstance(stderr, bytes):
        stderr = stderr.decode(errors="replace")
    output = stdout + stderr
    status = 124
with open(output_path, "w", encoding="utf-8") as handle:
    handle.write(output)
raise SystemExit(status)
PY
  set -e

  set +e
  "$PF_PYTHON" - "$raw_output" "$destination" "$smoke_nonce" <<'PY'
import json
import sys

lines = [
    line.strip() for line in open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines()
    if line.strip().startswith("PF_SMOKE ")
]
if not lines:
    raise SystemExit(2)
if len(lines) != 1:
    raise SystemExit(1)
payload = json.loads(lines[0][len("PF_SMOKE "):])
if not isinstance(payload, dict) or payload.get("nonce") != sys.argv[3]:
    raise SystemExit(3)
with open(sys.argv[2], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, sort_keys=True, separators=(",", ":"))
    handle.write("\n")
PY
  parse_status=$?
  set -e
  if [[ "$parse_status" -eq 2 ]]; then
    fallback_output="$(mktemp -t pf-phone-smoke-fallback.XXXXXX.json)"
    add_tmp "$fallback_output"
    rm -f -- "$fallback_output"
    if ! xcrun devicectl device copy from --device "$udid" \
      --domain-type appDataContainer \
      --domain-identifier com.anthony.personalflow.qualityparity \
      --source Documents/pf-smoke.json --destination "$fallback_output" \
      >"$launch_log" 2>&1; then
      echo "smoke failed: no PF_SMOKE line and appDataContainer fallback failed" >&2
      return 1
    fi
    set +e
    "$PF_PYTHON" - "$fallback_output" "$destination" "$smoke_nonce" <<'PY'
import json
import sys

try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    raise SystemExit(1)
if not isinstance(data, dict) or data.get("nonce") != sys.argv[3]:
    raise SystemExit(1)
with open(sys.argv[2], "w", encoding="utf-8") as handle:
    json.dump(data, handle, sort_keys=True, separators=(",", ":"))
    handle.write("\n")
PY
    parse_status=$?
    set -e
    if [[ "$parse_status" -ne 0 ]]; then
      echo "smoke failed: stale or missing smoke payload" >&2
      return 1
    fi
  elif [[ "$parse_status" -ne 0 ]]; then
    echo "smoke failed: stale or missing smoke payload" >&2
    return 1
  fi
}

pre_smoke=""
pre_installed=0
pre_apps="$(mktemp -t pf-phone-pre-apps.XXXXXX.json)"
add_tmp "$pre_apps"
say "3. Checking the pre-install quality-parity app"
if ! xcrun devicectl device info apps --device "$udid" --json-output "$pre_apps" >/dev/null 2>&1; then
  failed "unable to query installed apps before install"
fi
pre_ids="$(list_bundle_ids "$pre_apps" || true)"
if grep -Fxq "com.anthony.personalflow.qualityparity" <<<"$pre_ids"; then
  pre_installed=1
  if [[ "$reinstall" -eq 1 ]]; then
    say "4. Capturing the pre-reinstall smoke marker"
    pre_smoke="$evidence/smoke-pre-$stamp.json"
    run_smoke "$pre_smoke" || failed "pre-reinstall smoke failed"
  fi
fi
# Always build from a clean derived-data tree: an incremental no-op rebuild leaves the
# previous .app untouched, which the stale-artifact check below must treat as stale.
rm -rf -- "$repo/ios/.build-device"

say "4. Building for the device with automatic provisioning (clean build)"
mkdir -p "$repo/ios/.build-device"
build_stamp="$repo/ios/.build-device/.pf-build-stamp"
touch "$build_stamp"
build_log="$(mktemp -t pf-phone-build.XXXXXX.log)"
add_tmp "$build_log"
set +e
xcodebuild build \
  -project "$proj" -scheme PersonalFlow -configuration Debug \
  -destination "platform=iOS,id=$udid" \
  -allowProvisioningUpdates \
  -derivedDataPath "$repo/ios/.build-device" \
  "PF_SOURCE_COMMIT=$head_commit" "PF_SOURCE_DIRTY=$source_dirty" \
  >"$build_log" 2>&1
build_status=$?
set -e
if [[ "$build_status" -ne 0 ]]; then
  echo "BUILD FAILED" >&2
  echo "-- error lines --" >&2
  sed "s/$udid/****$masked_udid/g" "$build_log" | grep -Ei "error|timed out|locked|failed" | sed -n '1,40p' >&2
  echo "-- last 40 lines --" >&2
  sed "s/$udid/****$masked_udid/g" "$build_log" | tail -n 40 >&2
  echo "If the error mentions 'Timed out waiting for destinations' or 'DeviceLocked': unlock the iPhone, keep it awake, and re-run this command." >&2
  exit 1
fi

app="$repo/ios/.build-device/Build/Products/Debug-iphoneos/Personal Flow.app"
appex="$app/PlugIns/PersonalFlowKeyboard.appex"
[[ -d "$app" ]] || failed "built app is missing"
[[ -d "$appex" ]] || failed "built keyboard extension is missing"

latest_source="$($PF_PYTHON - "$repo" <<'PY'
import os
import subprocess
import sys

repo = sys.argv[1]
paths = subprocess.check_output(["git", "-C", repo, "ls-files", "-z", "ios", "shared"])
mtimes = []
for raw in paths.split(b"\0"):
    if not raw:
        continue
    relative = os.fsdecode(raw)
    absolute = os.path.join(repo, relative)
    if os.path.exists(absolute):
        mtimes.append(int(os.stat(absolute).st_mtime))
print(max(mtimes) if mtimes else 0)
PY
)"
app_mtime="$(stat -f %m "$app")"
stamp_mtime="$(stat -f %m "$stamp_file")"
head_mtime="$(git -C "$repo" log -1 --format=%ct HEAD)"
tracked_mtime="$latest_source"
if [[ "$app_mtime" -le "$stamp_mtime" || "$app_mtime" -le "$head_mtime" || "$app_mtime" -le "$tracked_mtime" ]]; then
  failed "stale artifact"
fi

plist_value() {
  plutil -extract "$2" raw -o - "$1" 2>/dev/null
}
check_info() {
  local plist="$1" expected_id="$2" expected_dirty="$3"
  local bundle_id display profile commit dirty
  bundle_id="$(plist_value "$plist" CFBundleIdentifier)" || return 1
  display="$(plist_value "$plist" CFBundleDisplayName)" || return 1
  profile="$(plist_value "$plist" PFIdentityProfile)" || return 1
  commit="$(plist_value "$plist" PFSourceCommit)" || return 1
  dirty="$(plist_value "$plist" PFSourceDirty)" || return 1
  [[ "$bundle_id" == "$expected_id" ]] &&
    [[ "$display" == "Personal Flow Quality Parity" ]] &&
    [[ "$profile" == "qualityparity" ]] &&
    [[ "$commit" == "$head_commit" ]] &&
    { [[ "$expected_dirty" == 1 ]] || [[ "$dirty" == "0" ]]; }
}
check_info "$app/Info.plist" "com.anthony.personalflow.qualityparity" "$allow_dirty" ||
  failed "invalid built Info.plist"
check_info "$appex/Info.plist" "com.anthony.personalflow.qualityparity.keyboard" "$allow_dirty" ||
  failed "invalid built keyboard Info.plist"

check_entitlements() {
  local bundle="$1" expected_app_id="$2" plist="$3" built_keychain_group xml
  built_keychain_group="$(plist_value "$plist" PFKeychainAccessGroup)" || return 1
  xml="$(mktemp -t pf-entitlements.XXXXXX.plist)"
  add_tmp "$xml"
  if ! codesign -d --entitlements - --xml "$bundle" >"$xml" 2>/dev/null; then
    return 1
  fi
  "$PF_PYTHON" - "$xml" "$expected_app_id" "$built_keychain_group" <<'PY'
import plistlib
import re
import sys

data = plistlib.load(open(sys.argv[1], "rb"))
expected_app_id = sys.argv[2]
expected_keychain_group = sys.argv[3]
qp_group = "group.com.anthony.personalflow.qualityparity"
qp_keychain = "U68DJQ225F.com.anthony.personalflow.qualityparity.shared"
if data.get("application-identifier") != expected_app_id:
    raise SystemExit(1)
if data.get("com.apple.security.application-groups") != [qp_group]:
    raise SystemExit(1)
if data.get("keychain-access-groups") != [qp_keychain]:
    raise SystemExit(1)
if data.get("keychain-access-groups") != [expected_keychain_group]:
    raise SystemExit(1)
if data.get("get-task-allow") is not True:
    raise SystemExit(1)
production = re.compile(r"com\.anthony\.personalflow(?!\.qualityparity)")
def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for child in value.values():
            yield from strings(child)
    elif isinstance(value, list):
        for child in value:
            yield from strings(child)
if any(production.search(value) for value in strings(data)):
    raise SystemExit(1)
PY
}
check_entitlements "$app" "U68DJQ225F.com.anthony.personalflow.qualityparity" "$app/Info.plist" ||
  failed "invalid entitlements"
check_entitlements "$appex" "U68DJQ225F.com.anthony.personalflow.qualityparity.keyboard" "$appex/Info.plist" ||
  failed "invalid keyboard entitlements"

profile_evidence="$evidence/profiles-$stamp.txt"
profile_granted=0
profile_dates() {
  local profile="$1" decoded dates_status
  decoded="$(mktemp -t pf-profile-dates.XXXXXX.plist)"
  if ! security cms -D -i "$profile" >"$decoded" 2>/dev/null; then
    rm -f -- "$decoded"
    return 1
  fi
  set +e
  "$PF_PYTHON" - "$decoded" <<'PY'
import plistlib
import sys
from datetime import datetime

try:
    with open(sys.argv[1], "rb") as stream:
        data = plistlib.load(stream)
    created = data["CreationDate"]
    expires = data["ExpirationDate"]
    if not isinstance(created, datetime) or not isinstance(expires, datetime):
        raise ValueError
    print(f"{created:%Y-%m-%d}|{expires:%Y-%m-%d}")
except (KeyError, OSError, TypeError, ValueError):
    raise SystemExit(1)
PY
  dates_status=$?
  set -e
  rm -f -- "$decoded"
  return "$dates_status"
}
profile_failure() {
  local bundle="$1" label="$2" dates created expires
  dates="$(profile_dates "$bundle/embedded.mobileprovision" 2>/dev/null || true)"
  if [[ "$dates" == *'|'* ]]; then
    created="${dates%%|*}"
    expires="${dates#*|}"
    failed "invalid or stale $label profile — created $created, expires $expires; an expired free-team profile cannot be revived: rebuild and reinstall with $reinstall_command"
  else
    failed "invalid or stale $label profile — dates undecodable; an expired free-team profile cannot be revived: rebuild and reinstall with $reinstall_command"
  fi
}
validate_profile() {
  local bundle="$1" expected_app_id="$2" label="$3" profile decoded profile_payload_markers
  profile="$bundle/embedded.mobileprovision"
  [[ -f "$profile" ]] || return 1
  decoded="$("$repo/scripts/decode-profile.sh" --summary "$bundle")" || return 1
  profile_payload_markers="Developer""Certificates|DER-""Encoded-Profile"
  if grep -Eiq "(^|[[:space:]])UUID([[:space:]]*[:=]|[[:space:]]*$)|$profile_payload_markers" <<<"$decoded"; then
    return 1
  fi
  {
    echo "### $label"
    printf '%s\n' "$decoded"
    echo
  } >>"$profile_evidence"
  local decoded_plist
  decoded_plist="$(mktemp -t pf-decoded-profile.XXXXXX.plist)"
  add_tmp "$decoded_plist"
  security cms -D -i "$profile" >"$decoded_plist" 2>/dev/null || return 1
  "$PF_PYTHON" - "$decoded_plist" "$expected_app_id" <<'PY'
from datetime import datetime, timezone
import plistlib
import sys

data = plistlib.load(open(sys.argv[1], "rb"))
expected_app_id = sys.argv[2]
now = datetime.now(timezone.utc)
def utc(value):
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)
created = utc(data["CreationDate"])
expires = utc(data["ExpirationDate"])
if expires <= now or created > now or (now - created).total_seconds() > 7 * 86400:
    raise SystemExit(1)
teams = data.get("TeamIdentifier", [])
if "U68DJQ225F" not in teams:
    raise SystemExit(1)
entitlements = data.get("Entitlements", {})
if entitlements.get("application-identifier") != expected_app_id:
    raise SystemExit(1)
if entitlements.get("com.apple.security.application-groups") != [
    "group.com.anthony.personalflow.qualityparity"
]:
    raise SystemExit(1)
PY
  profile_granted=$((profile_granted + 1))
}
: >"$profile_evidence"
validate_profile "$app" "U68DJQ225F.com.anthony.personalflow.qualityparity" "container app" ||
  profile_failure "$app" "container app"
validate_profile "$appex" "U68DJQ225F.com.anthony.personalflow.qualityparity.keyboard" "keyboard extension" ||
  profile_failure "$appex" "keyboard extension"

say "5. Installing the signed quality-parity app"
install_raw="$(mktemp -t pf-phone-install.XXXXXX.json)"
add_tmp "$install_raw"
install_json="$evidence/install-$stamp.json"
if ! xcrun devicectl device install app --device "$udid" "$app" --json-output "$install_raw" \
  >/dev/null 2>&1; then
  failed "install failed"
fi
"$PF_PYTHON" - "$install_raw" "$install_json" <<'PY'
import json
import os
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
result = data.get("result", data)
apps = result.get("installedApplications", []) if isinstance(result, dict) else []
if isinstance(apps, dict):
    apps = [apps]
bundle_ids = []
installation_urls = []
for app in apps:
    if not isinstance(app, dict):
        continue
    bundle_id = app.get("bundleID") or app.get("bundleIdentifier")
    if isinstance(bundle_id, str):
        bundle_ids.append(bundle_id)
    url = app.get("installationURL")
    if isinstance(url, str):
        installation_urls.append(os.path.basename(url.rstrip("/")))
success = result.get("success", data.get("success", bool(bundle_ids))) if isinstance(result, dict) else False
if isinstance(success, str):
    success = success.lower() == "true"
outcome = {
    "success": bool(success),
    "installed_bundle_ids": bundle_ids,
    "installation_url_basenames": installation_urls,
}
with open(sys.argv[2], "w", encoding="utf-8") as handle:
    json.dump(outcome, handle, sort_keys=True, separators=(",", ":"))
    handle.write("\n")
PY
rm -f -- "$install_raw"

say "6. Running the synthetic device smoke"
smoke_json="$evidence/smoke-$stamp.json"
run_smoke "$smoke_json" || failed "device smoke failed"
"$PF_PYTHON" - "$smoke_json" "$head_commit" "$allow_dirty" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
required = {
    "nonce", "profile", "app_bundle_id", "display_name", "identity_configured",
    "app_group", "app_group_probe", "marker_generation", "marker_first_seen",
    "keychain_service", "keychain_access_group", "keychain_roundtrip",
    "keyboard_ack_seen", "source_commit", "source_dirty",
}
if set(data) != required:
    raise SystemExit(1)
if data["app_bundle_id"] != "com.anthony.personalflow.qualityparity":
    raise SystemExit(1)
if data["source_commit"] != sys.argv[2]:
    raise SystemExit(1)
if sys.argv[3] == "0" and data["source_dirty"] != "0":
    raise SystemExit(1)
PY

data_result="n/a"
if [[ "$reinstall" -eq 1 && "$pre_installed" -eq 1 ]]; then
  data_result="$("$PF_PYTHON" - "$pre_smoke" "$smoke_json" <<'PY'
import json
import sys
before = json.load(open(sys.argv[1], encoding="utf-8"))
after = json.load(open(sys.argv[2], encoding="utf-8"))
ok = (
    before.get("marker_first_seen", "") == after.get("marker_first_seen", "")
    and int(after.get("marker_generation", 0)) > int(before.get("marker_generation", 0))
)
print("yes" if ok else "no")
raise SystemExit(0 if ok else 1)
PY
  )" || data_result="no"
  echo "DATA PRESERVED: $data_result"
elif [[ "$reinstall" -eq 1 ]]; then
  echo "DATA PRESERVED: n/a (no prior quality-parity install found)"
else
  echo "DATA PRESERVED: n/a (first install)"
fi

apps_after="$(mktemp -t pf-phone-apps-after.XXXXXX.json)"
add_tmp "$apps_after"
if ! xcrun devicectl device info apps --device "$udid" --json-output "$apps_after" >/dev/null 2>&1; then
  failed "unable to query installed apps for production isolation"
fi
installed_ids="$(list_bundle_ids "$apps_after")"
production_present="$(production_app_installed "$apps_after")"
rm -f -- "$apps_after"
echo "installed bundle ids (quality-parity prefix only):"
if [[ -n "$installed_ids" ]]; then
  printf '  %s\n' "$installed_ids"
fi
echo "production app still installed: $production_present"

read -r smoke_probe smoke_keychain smoke_identity smoke_ack < <("$PF_PYTHON" - "$smoke_json" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
print(data["app_group_probe"], data["keychain_roundtrip"], str(data["identity_configured"]).lower(), str(data["keyboard_ack_seen"]).lower())
PY
)

unsafe_evidence="$("$PF_PYTHON" - "$evidence" "$stamp" "$udid" <<'PY'
import re
import sys
from pathlib import Path

evidence, stamp, udid = sys.argv[1:]
full_udid = re.compile(re.escape(udid))
uuid_line = re.compile(r"^\s*UUID\b", re.IGNORECASE)
payload = re.compile("Developer" + "Certificates|DER-" + "Encoded-Profile", re.IGNORECASE)
base64_run = re.compile(r"[A-Za-z0-9+/]{200,}={0,2}")
for path in sorted(Path(evidence).glob(f"*{stamp}*")):
    if not path.is_file():
        continue
    for number, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        reason = None
        if full_udid.search(line):
            reason = "full UDID"
        elif uuid_line.search(line):
            reason = "profile UUID line"
        elif payload.search(line):
            reason = "profile payload marker"
        elif base64_run.search(line):
            reason = "base64 payload"
        if reason:
            print(f"{path}:{number}:{reason}")
PY
)"
if [[ -n "$unsafe_evidence" ]]; then
  printf '%s\n' "$unsafe_evidence" >&2
  failed "evidence contains a full device/profile payload"
fi

missing=()
[[ "$profile_granted" -eq 2 ]] || missing+=("both profiles GRANTED")
[[ "$smoke_probe" == "ok" ]] || missing+=("app_group_probe == ok")
[[ "$smoke_keychain" == "ok" ]] || missing+=("keychain_roundtrip == ok")
[[ "$smoke_identity" == "true" ]] || missing+=("identity_configured == true")
[[ "$smoke_ack" == "true" ]] || missing+=("keyboard_ack_seen == true (nonce matched)")
[[ "$production_present" == "yes" ]] || missing+=("production app still installed: yes")
if [[ "$reinstall" -eq 1 ]]; then
  [[ "$data_result" == "yes" ]] || missing+=("DATA PRESERVED: yes")
elif [[ "$pre_installed" -eq 1 ]]; then
  missing+=("reinstall proof: run with --reinstall")
fi

if [[ "$profile_granted" -eq 2 ]]; then
  app_groups_line="App Groups: GRANTED on both profiles"
else
  app_groups_line="App Groups: GRANTED on $profile_granted of 2 profiles"
fi
echo "$app_groups_line"
if [[ "$smoke_ack" == "true" ]]; then
  keyboard_ack_line="keyboard ack: seen (nonce matched)"
else
  if [[ "$allow_dirty" -eq 1 ]]; then
    ack_rerun_option="--allow-dirty"
  else
    ack_rerun_option="--reinstall"
  fi
  keyboard_ack_line="keyboard ack: not yet (open the Personal Flow Quality Parity keyboard once in any app, then re-run: bash $repo/scripts/phone-gates.sh $ack_rerun_option)"
fi
echo "$keyboard_ack_line"

if [[ "$source_dirty" -eq 1 ]]; then
  hard_gate_line="HARD GATE: PROVISIONAL (dirty tree — rerun from a clean commit for acceptance evidence)"
  echo "$hard_gate_line"
  verdict=2
elif [[ "${#missing[@]}" -eq 0 ]]; then
  if [[ "$pre_installed" -eq 0 ]]; then
    hard_gate_line="HARD GATE: PASS (first install — reinstall proof pending: run again with --reinstall)"
    echo "$hard_gate_line"
  else
    hard_gate_line="HARD GATE: PASS"
    echo "$hard_gate_line"
  fi
  verdict=0
else
  missing_text="$(IFS=', '; echo "${missing[*]}")"
  hard_gate_line="HARD GATE: INCOMPLETE — missing: $missing_text"
  echo "$hard_gate_line"
  verdict=1
fi
echo "Evidence written to $evidence/"
if [[ "$allow_dirty" -eq 1 ]]; then
  gate_mode="allow-dirty"
elif [[ "$reinstall" -eq 1 ]]; then
  gate_mode="reinstall"
else
  gate_mode="first-install"
fi
if [[ "$reinstall" -eq 1 && "$pre_installed" -eq 1 ]]; then
  data_preserved_line="DATA PRESERVED: $data_result"
elif [[ "$reinstall" -eq 1 ]]; then
  data_preserved_line="DATA PRESERVED: n/a (no prior quality-parity install found)"
else
  data_preserved_line="DATA PRESERVED: n/a (first install)"
fi
gate_file="$evidence/gate-$stamp.txt"
printf '%s\n' \
  "source commit: $head_commit" \
  "source dirty: $source_dirty" \
  "mode: $gate_mode" \
  "$app_groups_line" \
  "production app still installed: $production_present" \
  "$keyboard_ack_line" \
  "$data_preserved_line" \
  "$hard_gate_line" >"$gate_file"
chmod 600 "$gate_file"
exit "$verdict"
