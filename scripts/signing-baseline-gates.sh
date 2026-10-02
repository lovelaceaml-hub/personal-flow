#!/usr/bin/env bash
# Every-5-day signing lifecycle check for the Rule-11 quality-parity device build.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$BASH_SOURCE")" && pwd -P)"
source "$SCRIPT_DIR/pf-env.sh" || exit $?
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/phone" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?

json_mode=0
for arg in "$@"; do
  case "$arg" in
    --json) json_mode=1 ;;
    *) echo "usage: scripts/signing-baseline-gates.sh [--json]" >&2; exit 2 ;;
  esac
done

repo="$PF_ROOT"
app="$repo/ios/.build-device/Build/Products/Debug-iphoneos/Personal Flow.app"
appex="$app/PlugIns/PersonalFlowKeyboard.appex"
evidence="$PF_STATE_ROOT/phone-evidence"
reinstall_command="bash $repo/scripts/phone-gates.sh --reinstall"
mkdir -p -m 700 "$evidence"
chmod 700 "$evidence"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
report_file="$evidence/signing-status-$stamp.txt"
: >"$report_file"
report_lines="$report_file"
warn_count=0
pend_count=0
blocked_count=0
first_warn_action=""
first_pend_action=""
first_blocked_action=""
first_fail_action=""
emit() {
  local line="$1"
  if [[ "$line" == FAIL\ * ]]; then
    case "$line" in
      *"rebuild:"*|*"run:"*|*"Anthony:"*) ;;
      *) line="$line — rebuild: $reinstall_command" ;;
    esac
    failure=1
    [[ -n "$first_fail_action" ]] || first_fail_action="${line#FAIL }"
  elif [[ "$line" == WARN\ * ]]; then
    warn_count=$((warn_count + 1))
    [[ -n "$first_warn_action" ]] || first_warn_action="${line#WARN }"
  elif [[ "$line" == PEND\ * ]]; then
    pend_count=$((pend_count + 1))
    [[ -n "$first_pend_action" ]] || first_pend_action="${line#PEND }"
  elif [[ "$line" == BLOCKED\ * ]]; then
    blocked_count=$((blocked_count + 1))
    [[ -n "$first_blocked_action" ]] || first_blocked_action="${line#BLOCKED }"
  fi
  printf '%s\n' "$line" | tee -a "$report_file"
}

identity_blocked=0
no_build=0
expired_blocked=0
failure=0
head_commit="$(git -C "$repo" rev-parse HEAD)"

identity_output="$(security find-identity -v -p codesigning 2>/dev/null || true)"
certificate_subject="$(security find-certificate -c "Apple Development" -p 2>/dev/null \
  | openssl x509 -noout -subject 2>/dev/null || true)"
if grep -q "Apple Development" <<<"$identity_output" &&
   grep -Eq 'OU[[:space:]]*=[[:space:]]*U68DJQ225F' <<<"$certificate_subject"; then
  emit "OK Apple Development identity for team U68DJQ225F"
else
  emit "BLOCKED no Apple Development identity for team U68DJQ225F — Anthony: open Xcode → Settings → Accounts and sign in (free team), then re-run"
  identity_blocked=1
fi

if [[ ! -d "$app" ]]; then
  emit "BLOCKED no quality-parity device build — run: bash $repo/scripts/phone-gates.sh --reinstall"
  no_build=1
else
  if codesign --verify --strict --deep "$app" >/dev/null 2>&1; then
    emit "OK codesign strict verification"
  else
    emit "FAIL codesign strict verification"
    failure=1
  fi

  plist_value() {
    plutil -extract "$2" raw -o - "$1" 2>/dev/null
  }
  check_info() {
    local plist="$1" expected_id="$2" bundle_id display profile commit dirty
    bundle_id="$(plist_value "$plist" CFBundleIdentifier)" || return 1
    display="$(plist_value "$plist" CFBundleDisplayName)" || return 1
    profile="$(plist_value "$plist" PFIdentityProfile)" || return 1
    commit="$(plist_value "$plist" PFSourceCommit)" || return 1
    dirty="$(plist_value "$plist" PFSourceDirty)" || return 1
    [[ "$bundle_id" == "$expected_id" ]] &&
      [[ "$display" == "Personal Flow Quality Parity" ]] &&
      [[ "$profile" == "qualityparity" ]] &&
      [[ "$dirty" == "0" ]] &&
      [[ "$commit" == "$head_commit" ]]
  }
  info_failure_detail() {
    local plist="$1" expected_id="$2" key expected actual check
    local checks=(
      "CFBundleIdentifier|$expected_id"
      "CFBundleDisplayName|Personal Flow Quality Parity"
      "PFIdentityProfile|qualityparity"
      "PFSourceDirty|0"
      "PFSourceCommit|$head_commit"
    )
    for check in "${checks[@]}"; do
      key="${check%%|*}"
      expected="${check#*|}"
      actual="$(plist_value "$plist" "$key" 2>/dev/null || true)"
      if [[ "$actual" != "$expected" ]]; then
        if [[ "$key" == "PFSourceDirty" && "$actual" == "1" ]]; then
          printf '%s=%s (build from a clean tree)' "$key" "$actual"
        else
          printf '%s=%s (expected %s)' "$key" "$actual" "$expected"
        fi
        return
      fi
    done
    printf 'unknown identity mismatch'
  }
  app_commit="$(plist_value "$app/Info.plist" PFSourceCommit 2>/dev/null || true)"
  if [[ "$app_commit" != "$head_commit" ]]; then
    built_short="$(printf '%s' "$app_commit" | cut -c1-7)"
    head_short="$(printf '%s' "$head_commit" | cut -c1-7)"
    [[ -n "$built_short" ]] || built_short=absent
    emit "FAIL source commit mismatch — built $built_short vs HEAD $head_short; rebuild: $reinstall_command"
    failure=1
  fi
  if check_info "$app/Info.plist" "com.anthony.personalflow.qualityparity" &&
     check_info "$appex/Info.plist" "com.anthony.personalflow.qualityparity.keyboard"; then
    emit "OK Info.plist identity keys"
  else
    emit "FAIL Info.plist identity keys: $(info_failure_detail "$app/Info.plist" "com.anthony.personalflow.qualityparity")"
    emit "FAIL Keyboard Info.plist identity keys: $(info_failure_detail "$appex/Info.plist" "com.anthony.personalflow.qualityparity.keyboard")"
    failure=1
  fi

  check_profile() {
    local bundle="$1" label="$2" expected_app_id="$3" profile decoded expires ttl decoded_plist details identity_result
    profile="$bundle/embedded.mobileprovision"
    if [[ ! -f "$profile" ]]; then
      emit "FAIL $label embedded profile missing"
      failure=1
      return
    fi
    decoded="$("$repo/scripts/decode-profile.sh" --summary "$bundle" 2>/dev/null || true)"
    if [[ -z "$decoded" ]]; then
      emit "FAIL $label profile could not be decoded"
      failure=1
      return
    fi
    expires="$(sed -n 's/^expires:[[:space:]]*//p' <<<"$decoded" | head -n 1)"
    ttl="$(sed -n 's/^ttl days:[[:space:]]*//p' <<<"$decoded" | head -n 1)"
    decoded_plist="$(mktemp -t pf-signing-profile.XXXXXX.plist)"
    security cms -D -i "$profile" >"$decoded_plist" 2>/dev/null
    if [[ "$?" -ne 0 ]]; then
      rm -f "$decoded_plist"
      emit "FAIL $label profile CMS decode"
      failure=1
      return
    fi
    details="$("$PF_PYTHON" - "$decoded_plist" <<'PY'
from datetime import datetime, timezone
import plistlib
import sys

data = plistlib.load(open(sys.argv[1], "rb"))
now = datetime.now(timezone.utc)
expires = data["ExpirationDate"]
if expires.tzinfo is None:
    expires = expires.replace(tzinfo=timezone.utc)
else:
    expires = expires.astimezone(timezone.utc)
seconds = (expires - now).total_seconds()
remaining = -1 if seconds <= 0 else max(1, int(seconds // 86400))
print(remaining, expires.strftime("%Y-%m-%d"))
PY
    )"
    status=$?
    if [[ "$status" -ne 0 || -z "$details" ]]; then
      rm -f "$decoded_plist"
      emit "FAIL $label profile date decode"
      failure=1
      return
    fi
    created_details="$("$PF_PYTHON" - "$decoded_plist" <<'PY'
from datetime import datetime, timezone
import plistlib
import sys

data = plistlib.load(open(sys.argv[1], "rb"))
created = data["CreationDate"]
if created.tzinfo is None:
    created = created.replace(tzinfo=timezone.utc)
else:
    created = created.astimezone(timezone.utc)
age = (datetime.now(timezone.utc) - created).total_seconds()
print(created.strftime("%Y-%m-%d"), "old" if age > 7 * 86400 else "current")
PY
    )"
    created_date="$(awk '{print $1}' <<<"$created_details")"
    created_old="$(awk '{print $2}' <<<"$created_details")"
    identity_result="$("$PF_PYTHON" - "$decoded_plist" "$expected_app_id" <<'PY'
from datetime import datetime, timezone
import plistlib
import sys

data = plistlib.load(open(sys.argv[1], "rb"))
expected_app_id = sys.argv[2]
now = datetime.now(timezone.utc)
errors = []
team_identifier = data.get("TeamIdentifier", [])
if isinstance(team_identifier, str):
    team_identifier = [team_identifier]
if "U68DJQ225F" not in team_identifier:
    errors.append("TeamIdentifier")
entitlements = data.get("Entitlements", {})
if entitlements.get("application-identifier") != expected_app_id:
    errors.append("Entitlements.application-identifier")
if entitlements.get("com.apple.security.application-groups") != [
    "group.com.anthony.personalflow.qualityparity"
]:
    errors.append("App Group entitlement")
created = data.get("CreationDate")
if not isinstance(created, datetime):
    errors.append("CreationDate")
else:
    if created.tzinfo is None:
        created = created.replace(tzinfo=timezone.utc)
    else:
        created = created.astimezone(timezone.utc)
    age = (now - created).total_seconds()
    if age < 0 or age > 7 * 86400:
        errors.append("CreationDate")
if entitlements.get("get-task-allow") is not True:
    errors.append("get-task-allow")
print("OK" if not errors else "FAIL " + ", ".join(errors))
PY
    )"
    if [[ "$created_old" == "old" ]]; then
      emit "BLOCKED $label profile is older than 7 days (created $created_date) — an expired free-team profile cannot be revived; rebuild and reinstall: $reinstall_command"
      expired_blocked=1
    elif [[ "$identity_result" == "OK" ]]; then
      emit "OK $label profile identity"
    else
      emit "FAIL $label profile identity: ${identity_result#FAIL }"
      failure=1
    fi
    rm -f "$decoded_plist"
    remaining="$(awk '{print $1}' <<<"$details")"
    expiry_date="$(awk '{print $2}' <<<"$details")"
    if [[ "$remaining" -lt 0 ]]; then
      emit "BLOCKED $label expires: $expires"
      emit "BLOCKED $label ttl days: $ttl"
      emit "BLOCKED expired on $expiry_date — an expired free-team app cannot be revived; rebuild and reinstall with a new valid profile: bash $repo/scripts/phone-gates.sh --reinstall"
      expired_blocked=1
    elif [[ "$remaining" -le 4 ]]; then
      emit "WARN expires in $remaining days ($expiry_date) — reinstall now or within $remaining days: $reinstall_command"
    else
      emit "OK $label expires: $expires"
      emit "OK $label ttl days: $ttl"
      emit "OK valid for $remaining days ($expiry_date)"
    fi
  }
  check_profile "$app" "container profile" "U68DJQ225F.com.anthony.personalflow.qualityparity"
  check_profile "$appex" "keyboard profile" "U68DJQ225F.com.anthony.personalflow.qualityparity.keyboard"

  build_stamp="$repo/ios/.build-device/.pf-build-stamp"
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
  app_mtime="$(stat -f %m "$app" 2>/dev/null || echo 0)"
  head_mtime="$(git -C "$repo" log -1 --format=%ct HEAD)"
  if [[ ! -f "$build_stamp" ]] || [[ "$app_mtime" -le "$(stat -f %m "$build_stamp")" ]] ||
     [[ "$app_mtime" -le "$head_mtime" ]] || [[ "$app_mtime" -le "$latest_source" ]]; then
    emit "FAIL stale build artifact"
    failure=1
  else
    emit "OK fresh build artifact"
  fi

  check_entitlements() {
    local bundle="$1" expected_app_id="$2" xml
    xml="$(mktemp -t pf-signing-entitlements.XXXXXX.plist)"
    if ! codesign -d --entitlements - --xml "$bundle" >"$xml" 2>/dev/null; then
      rm -f "$xml"
      return 1
    fi
    "$PF_PYTHON" - "$xml" "$expected_app_id" <<'PY'
import plistlib
import re
import sys

data = plistlib.load(open(sys.argv[1], "rb"))
expected = sys.argv[2]
if data.get("application-identifier") != expected:
    raise SystemExit(1)
if data.get("com.apple.security.application-groups") != ["group.com.anthony.personalflow.qualityparity"]:
    raise SystemExit(1)
if data.get("keychain-access-groups") != ["U68DJQ225F.com.anthony.personalflow.qualityparity.shared"]:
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
    status=$?
    rm -f "$xml"
    return "$status"
  }
  if check_entitlements "$app" "U68DJQ225F.com.anthony.personalflow.qualityparity" &&
     check_entitlements "$appex" "U68DJQ225F.com.anthony.personalflow.qualityparity.keyboard"; then
    emit "OK signed entitlements"
  else
    emit "FAIL signed entitlements"
    failure=1
  fi
fi

phone_devices_json="$(mktemp -t pf-signing-devices.XXXXXX.json)"
phone_apps_json="$(mktemp -t pf-signing-apps.XXXXXX.json)"
phone_udid=""
if phone_udid="$("$PF_PYTHON" - "$phone_devices_json" <<'PY'
import json
import subprocess
import sys

path = sys.argv[1]
try:
    subprocess.run(
        ["xcrun", "devicectl", "list", "devices", "--json-output", path],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10,
    )
    data = json.load(open(path, encoding="utf-8"))
except (OSError, subprocess.SubprocessError, ValueError, KeyError):
    raise SystemExit(1)
for device in data.get("result", {}).get("devices", []):
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    if hardware.get("platform") == "iOS" and connection.get("pairingState") == "paired":
        udid = hardware.get("udid")
        if isinstance(udid, str) and udid:
            print(udid)
            raise SystemExit(0)
raise SystemExit(1)
PY
)"; then
  phone_install="$("$PF_PYTHON" - "$phone_udid" "$phone_apps_json" <<'PY'
import json
import subprocess
import sys

udid, path = sys.argv[1:]
try:
    subprocess.run(
        ["xcrun", "devicectl", "device", "info", "apps", "--device", udid, "--json-output", path],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10,
    )
    data = json.load(open(path, encoding="utf-8"))
except (OSError, subprocess.SubprocessError, ValueError):
    raise SystemExit(1)

def walk(value):
    if isinstance(value, dict):
        identifiers = {str(value.get(key, "")) for key in ("bundleID", "bundleId", "bundleIdentifier")}
        if "com.anthony.personalflow.qualityparity" in identifiers:
            for key, child in value.items():
                if key.lower() in {"cfbundleversion", "bundleversion", "version"} and isinstance(child, (str, int)):
                    return str(child)
            return "unknown"
        for child in value.values():
            found = walk(child)
            if found is not None:
                return found
    elif isinstance(value, list):
        for child in value:
            found = walk(child)
            if found is not None:
                return found
    return None

version = walk(data)
print("yes|" + version if version is not None else "no")
PY
  )" || phone_install="unreachable"
else
  phone_install="unreachable"
fi
rm -f "$phone_devices_json" "$phone_apps_json"
case "$phone_install" in
  yes\|*) emit "INFO installed on phone: yes (version ${phone_install#yes|})" ;;
  no) emit "INFO installed on phone: no" ;;
  *) emit "INFO installed on phone: unreachable" ;;
esac

verdict_line() {
  if [[ "$blocked_count" -gt 0 ]]; then
    printf 'VERDICT: BLOCKED — %s' "${first_blocked_action:-profile status is blocked}"
  elif [[ "$failure" -ne 0 ]]; then
    printf 'VERDICT: FAIL — %s' "${first_fail_action:-rebuild and reinstall with $reinstall_command}"
  elif [[ "$warn_count" -gt 0 ]]; then
    printf 'VERDICT: WARN — %s' "${first_warn_action:-reinstall with $reinstall_command}"
  elif [[ "$pend_count" -gt 0 ]]; then
    printf 'VERDICT: WARN — %s' "${first_pend_action:-pending gate evidence}"
  else
    printf 'VERDICT: OK'
  fi
}
final_verdict="$(verdict_line)"

if [[ "$json_mode" -eq 1 ]]; then
  "$PF_PYTHON" - "$report_file" "$final_verdict" <<'PY'
import json
import sys
lines = [line.rstrip("\n") for line in open(sys.argv[1], encoding="utf-8")]
lines.append(sys.argv[2])
print(json.dumps({"report": lines}, separators=(",", ":")))
PY
fi
printf 'Signing report: %s\n' "$report_file"
printf '%s\n' "NOTE: this gate inspects the local build and the installed-on-phone presence; profile expiry on the phone follows the local build's embedded profile; there is no automatic alert — run it every 5 days (the free profile lasts 7; the gate warns at 4 days left) (Step 12 adds user-facing alerts)"
emit "$final_verdict"

if [[ "$no_build" -eq 1 ]]; then
  exit 2
elif [[ "$expired_blocked" -eq 1 || "$failure" -eq 1 || "$identity_blocked" -eq 1 ]]; then
  exit 1
fi
exit 0
