#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
# shellcheck source=scripts/swift-scratch.sh
source "$SCRIPT_DIR/swift-scratch.sh" || exit $?

pf_guard_live_targets \
  --source-root "$PF_ROOT" \
  --data-dir "$PF_STATE_ROOT/mac-client" \
  --port "$PF_QP_PORT" \
  --base-url "http://127.0.0.1:$PF_QP_PORT" \
  --label "$PF_QP_LABEL" || exit $?

refuse() {
    echo "REFUSED: $*" >&2
    exit 3
}

case "$PF_ROOT" in
    */.worktrees/*) ;;
    *) refuse "quality-parity signing gates require a .worktrees source root" ;;
esac
if [[ -n "${PF_DATA_DIR:-}" && "$PF_DATA_DIR" == *".personal-flow"* ]]; then
    refuse "PF_DATA_DIR contains the production data root"
fi

APP_NAME="Personal Flow Quality Parity"
BUNDLE_ID="com.anthony.personal-flow-menubar.quality-parity"
DEST="/Applications/Personal Flow Quality Parity.app"
STATE_ROOT="$PF_STATE_ROOT/mac-client"
BASE_URL="http://127.0.0.1:8827"
PRODUCTION_DEST="/Applications/Personal Flow.app"
INSTALL_CMD="bash $SCRIPT_DIR/qp-macapp.sh install"
PHONE_REINSTALL_CMD="bash $PF_ROOT/scripts/phone-gates.sh --reinstall"

[[ "$APP_NAME" == "Personal Flow Quality Parity" ]] || refuse "APP_NAME drifted from the quality-parity identity"
[[ "$BUNDLE_ID" == "com.anthony.personal-flow-menubar.quality-parity" ]] || refuse "BUNDLE_ID drifted from the quality-parity identity"
[[ "$DEST" == "/Applications/Personal Flow Quality Parity.app" ]] || refuse "DEST drifted from the quality-parity install path"
[[ "$STATE_ROOT" == "$PF_STATE_ROOT/mac-client" ]] || refuse "STATE_ROOT drifted from the quality-parity state root"
[[ "$BASE_URL" == "http://127.0.0.1:8827" ]] || refuse "BASE_URL drifted from the quality-parity endpoint"

JSON_MODE=0
ALLOW_ARMED=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --json) JSON_MODE=1 ;;
        --allow-armed) ALLOW_ARMED=1 ;;
        *) echo "usage: bash $SCRIPT_DIR/mac-signing-baseline-gates.sh [--json] [--allow-armed]" >&2; exit 2 ;;
    esac
    shift
done

NON_REACTION_SEQUENCE="production non-reaction unproven — sequence: bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh snapshot-live; bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh launch --arm-chords; press ⌃⌥⌘D once in any text field; bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh quit; bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/mac-signing-baseline-gates.sh"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
EVIDENCE_DIR="$STATE_ROOT/mac-evidence"
mkdir -p -m 700 "$STATE_ROOT" "$EVIDENCE_DIR"
chmod 700 "$STATE_ROOT" "$EVIDENCE_DIR"
REPORT="$EVIDENCE_DIR/mac-signing-$STAMP.txt"
touch "$REPORT"
chmod 600 "$REPORT"
exec > >(tee "$REPORT") 2>&1
trap 'chmod 600 "$REPORT" 2>/dev/null || true' EXIT

FAIL_COUNT=0
BLOCKED_COUNT=0
WARN_COUNT=0
PEND_COUNT=0
FIRST_WARN_ACTION=""
FIRST_PEND_ACTION=""
FIRST_FAIL_ACTION=""
FIRST_BLOCKED_ACTION=""
ok() { printf 'OK %s\n' "$*"; }
warn() {
    local message="$*"
    printf 'WARN %s\n' "$message"
    WARN_COUNT=$((WARN_COUNT + 1))
    [[ -n "$FIRST_WARN_ACTION" ]] || FIRST_WARN_ACTION="$message"
}
pend() {
    local message="$*"
    printf 'PEND %s\n' "$message"
    PEND_COUNT=$((PEND_COUNT + 1))
    [[ -n "$FIRST_PEND_ACTION" ]] || FIRST_PEND_ACTION="$message"
}
fail() {
    local message="$*"
    case "$message" in
        *"rebuild:"*|*"run:"*|*"Anthony:"*) ;;
        *) message="$message — rebuild: $INSTALL_CMD" ;;
    esac
    printf 'FAIL %s\n' "$message"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    [[ -n "$FIRST_FAIL_ACTION" ]] || FIRST_FAIL_ACTION="$message"
}
blocked() {
    local message="$*"
    printf 'BLOCKED %s\n' "$message"
    BLOCKED_COUNT=$((BLOCKED_COUNT + 1))
    [[ -n "$FIRST_BLOCKED_ACTION" ]] || FIRST_BLOCKED_ACTION="$message"
}

status_value() {
    local key="$1"
    "$PF_PYTHON" - "$STATE_ROOT/status.json" "$key" <<'PY'
import json
import sys
path, key = sys.argv[1:]
with open(path, encoding="utf-8") as stream:
    value = json.load(stream).get(key)
if isinstance(value, bool):
    print("true" if value else "false")
elif value is None:
    print("null")
else:
    print(value)
PY
}

status_smoke() {
    "$PF_PYTHON" - "$STATE_ROOT/status.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as stream:
    smoke = json.load(stream).get("smoke_capture")
if not isinstance(smoke, dict):
    print("none 0")
else:
    error = smoke.get("error") or ""
    print(f"{str(smoke.get('ok', False)).lower()} {int(smoke.get('bytes') or 0)} {error}")
PY
}

installed_plist="$DEST/Contents/Info.plist"
installed_source_commit="$(plutil -extract PFSourceCommit raw -o - "$installed_plist" 2>/dev/null || true)"
installed_source_dirty="$(plutil -extract PFSourceDirty raw -o - "$installed_plist" 2>/dev/null || true)"
[[ -n "$installed_source_commit" ]] || installed_source_commit=absent
[[ -n "$installed_source_dirty" ]] || installed_source_dirty=absent
echo "== mac-signing-baseline-gates =="
echo "source: $installed_source_commit dirty=$installed_source_dirty"

identity_subject="$(security find-certificate -c "Apple Development" -p 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null || true)"
if grep -Fq 'OU=U68DJQ225F' <<< "$identity_subject"; then
    ok "Apple Development identity for team U68DJQ225F present"
else
    blocked "Apple Development identity for team U68DJQ225F absent — Anthony: open Xcode → Settings → Accounts and sign in"
fi

if [[ -d "$DEST" ]]; then
    ok "quality-parity Mac app installed"
else
    blocked "quality-parity Mac app not installed"
    blocked "run: $INSTALL_CMD"
    pend "$NON_REACTION_SEQUENCE"
    printf 'report: %s\n' "$REPORT"
    exit 2
fi

if codesign --verify --strict --deep "$DEST" >/dev/null 2>&1; then
    ok "quality-parity Mac app signature valid"
else
    fail "quality-parity Mac app signature invalid"
fi
codesign_details="$(codesign -dvvv "$DEST" 2>&1 || true)"
if grep -Fq 'TeamIdentifier=U68DJQ225F' <<< "$codesign_details"; then
    ok "TeamIdentifier=U68DJQ225F"
else
    fail "TeamIdentifier is not U68DJQ225F"
fi
if grep -Fq "Identifier=$BUNDLE_ID" <<< "$codesign_details"; then
    ok "Identifier=$BUNDLE_ID"
else
    fail "Identifier is not $BUNDLE_ID"
fi

plist="$DEST/Contents/Info.plist"
check_plist() {
    local key="$1" expected="$2" actual
    actual="$(plutil -extract "$key" raw -o - "$plist" 2>/dev/null || true)"
    if [[ "$actual" == "$expected" ]]; then
        ok "Info.plist $key=$expected"
    else
        fail "Info.plist $key expected $expected (found ${actual:-absent})"
    fi
}
check_plist PFClientProfile quality-parity
check_plist PFStateRoot "$STATE_ROOT"
check_plist PFBaseURL "$BASE_URL"
check_plist CFBundleExecutable "$APP_NAME"
check_plist LSUIElement true

head_commit="$(git -C "$PF_ROOT" rev-parse HEAD)"
installed_commit="$(plutil -extract PFSourceCommit raw -o - "$plist" 2>/dev/null || true)"
if [[ -n "$installed_commit" && "$installed_commit" == "$head_commit" ]]; then
    ok "source commit matches HEAD"
else
    installed_short="${installed_commit:0:7}"
    head_short="${head_commit:0:7}"
    fail "source commit mismatch (built ${installed_short:-absent} vs HEAD $head_short) — run: $INSTALL_CMD"
fi
installed_dirty="$(plutil -extract PFSourceDirty raw -o - "$plist" 2>/dev/null || true)"
if [[ "$installed_dirty" == 0 ]]; then
    ok "source dirty flag is 0"
else
    fail "source dirty flag is ${installed_dirty:-absent}"
fi

signed_entitlements="$(codesign -d --entitlements :- "$DEST" 2>&1 || true)"
if grep -Fq '<key>com.apple.security.device.audio-input</key>' <<< "$signed_entitlements" &&
   grep -Fq '<true/>' <<< "$signed_entitlements"; then
    ok "signed entitlements audio-input=true"
else
    fail "signed entitlements lack com.apple.security.device.audio-input=true"
fi

binary="$DEST/Contents/MacOS/$APP_NAME"
stale=0
if [[ ! -f "$binary" ]]; then
    fail "stale artifact check: executable absent"
else
    binary_mtime="$(stat -f '%m' "$binary" 2>/dev/null || printf '0')"
    head_mtime="$(git -C "$PF_ROOT" log -1 --format=%ct 2>/dev/null || printf '0')"
    if (( binary_mtime <= head_mtime )); then stale=1; fi
    while IFS= read -r -d '' tracked; do
        [[ -f "$PF_ROOT/$tracked" ]] || continue
        tracked_mtime="$(stat -f '%m' "$PF_ROOT/$tracked" 2>/dev/null || printf '0')"
        if (( binary_mtime <= tracked_mtime )); then
            stale=1
            printf 'stale source: %s\n' "$tracked"
        fi
    done < <(
        git -C "$PF_ROOT" ls-files -z -- mac-app
        git -C "$PF_ROOT" ls-files -z --others --exclude-standard -- mac-app
    )
    if (( stale == 0 )); then
        ok "quality-parity executable is newer than HEAD and every tracked mac-app file"
    else
        fail "stale quality-parity Mac artifact — run: $INSTALL_CMD"
    fi
fi

if [[ -d "$STATE_ROOT" ]]; then
    state_mode="$(stat -f '%Lp' "$STATE_ROOT" 2>/dev/null || true)"
    case "$STATE_ROOT" in
        *"/.quality-parity-state"/*) ;;
        *) state_mode="wrong-root" ;;
    esac
    if [[ "$state_mode" == 700 ]]; then
        ok "quality-parity state root exists with mode 0700"
    else
        fail "quality-parity state root must be under .quality-parity-state with mode 0700"
    fi
else
    fail "quality-parity state root is absent"
fi

status_file="$STATE_ROOT/status.json"
status_fresh=0
if [[ -f "$status_file" ]]; then
    if "$PF_PYTHON" -m json.tool "$status_file" >/dev/null 2>&1; then
        unexpected_status_keys="$("$PF_PYTHON" - "$status_file" <<'PY'
import json
import sys

allowed = {
    "profile", "bundle_id", "display_name", "base_url", "state_root",
    "source_commit", "source_dirty", "trigger_mode", "armed_once",
    "login_item_status", "microphone", "accessibility", "last_chord",
    "last_chord_at", "chord_count", "smoke_capture", "last_error", "pid",
    "updated_at",
}
with open(sys.argv[1], encoding="utf-8") as stream:
    value = json.load(stream)
if isinstance(value, dict):
    print(" ".join(sorted(set(value) - allowed)))
else:
    print("<top-level-is-not-an-object>")
PY
        )"
        if [[ -n "$unexpected_status_keys" ]]; then
            fail "status.json contains unexpected keys: $unexpected_status_keys"
        else
            ok "status.json keys accepted"
        fi
        status_pid="$(status_value pid 2>/dev/null || true)"
        status_comm=""
        if [[ "$status_pid" =~ ^[0-9]+$ ]]; then
            status_comm="$(ps -o comm= -p "$status_pid" 2>/dev/null | sed -n '1p' | sed 's/^[[:space:]]*//' || true)"
        fi
        if [[ "$status_comm" == "$DEST/"* ]]; then
            status_fresh=1
        else
            status_pid_display="${status_pid:-absent}"
            fail "status.json is stale (pid $status_pid_display not running from the installed app) — run: bash $SCRIPT_DIR/qp-macapp.sh launch"
        fi
        status_source_commit="$(status_value source_commit 2>/dev/null || true)"
        if [[ "$installed_source_commit" != absent && "$status_source_commit" == "$installed_source_commit" ]]; then
            ok "status source_commit matches installed PFSourceCommit"
        else
            fail "status source_commit $status_source_commit != installed $installed_source_commit — run: bash $SCRIPT_DIR/qp-macapp.sh launch"
        fi
        check_status() {
            local key="$1" expected="$2" actual
            actual="$(status_value "$key" 2>/dev/null || true)"
            if [[ "$actual" == "$expected" ]]; then
                ok "status $key=$expected"
            else
                fail "status $key expected $expected (found ${actual:-absent})"
            fi
        }
        check_status profile quality-parity
        check_status base_url "$BASE_URL"
        check_status state_root "$STATE_ROOT"
        login_status="$(status_value login_item_status 2>/dev/null || true)"
        case "$login_status" in
            notFound|notRegistered|unregistered_at_launch) ok "status login_item_status=$login_status" ;;
            enabled|requiresApproval) fail "status login_item_status must not be enabled or requiresApproval (found $login_status)" ;;
            *) pend "status login_item_status is unrecognized (found ${login_status:-absent})" ;;
        esac
        trigger_mode="$(status_value trigger_mode 2>/dev/null || true)"
        if (( status_fresh )); then
            case "$trigger_mode" in
                disabled) ok "listeners disabled" ;;
                reserved_test_chords)
                    if (( ALLOW_ARMED )); then
                        warn "listeners armed (chord-test window)"
                    else
                        fail "listeners armed — run: bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh quit"
                    fi
                    ;;
                production_modifiers) fail "production_modifiers listeners active" ;;
                *) fail "unknown trigger_mode ${trigger_mode:-absent}" ;
            esac
        else
            pend "listeners check skipped because status.json is stale"
        fi
        microphone="$(status_value microphone 2>/dev/null || true)"
        if (( status_fresh )); then
            case "$microphone" in
                authorized) ok "authorized" ;;
                notDetermined) pend "microphone not yet requested (no prompt has been shown) — Anthony: click the QP menu-bar item → Microphone… → Allow" ;;
                denied|restricted) pend "microphone denied (deny path observed) — Anthony: System Settings → Privacy & Security → Microphone → enable Personal Flow Quality Parity" ;;
                *) pend "microphone status unknown (${microphone:-absent})" ;;
            esac
        else
            pend "microphone check skipped because status.json is stale"
        fi
        accessibility="$(status_value accessibility 2>/dev/null || true)"
        if (( status_fresh )); then
            if [[ "$accessibility" == true ]]; then
                ok "accessibility"
            else
                pend "false — Anthony: System Settings → Privacy & Security → Accessibility → enable Personal Flow Quality Parity"
            fi
        else
            pend "accessibility check skipped because status.json is stale"
        fi
        smoke_state="$(status_smoke 2>/dev/null || printf 'none 0')"
        smoke_ok="${smoke_state%% *}"
        smoke_rest="${smoke_state#* }"
        smoke_bytes="${smoke_rest%% *}"
        smoke_error=""
        if [[ "$smoke_rest" != "$smoke_bytes" ]]; then
            smoke_error="${smoke_rest#"$smoke_bytes"}"
            smoke_error="${smoke_error# }"
        fi
        if (( ! status_fresh )); then
            pend "smoke capture check skipped because status.json is stale"
        elif [[ "$smoke_ok" == true && "$smoke_bytes" -gt 0 ]]; then
            ok "smoke capture"
        elif [[ "$smoke_ok" == false && "$smoke_error" == microphone_notDetermined ]]; then
            pend "smoke capture skipped: microphone not yet requested — Anthony: click the QP menu-bar item → Microphone… → Allow, then run: bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh launch --smoke-capture"
        elif [[ "$smoke_ok" == false && ("$smoke_error" == microphone_denied || "$smoke_error" == microphone_restricted) ]]; then
            pend "smoke capture skipped: microphone denied — Anthony: System Settings → Privacy & Security → Microphone → enable Personal Flow Quality Parity, then run: bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh launch --smoke-capture"
        elif [[ "$smoke_ok" == none ]]; then
            pend "smoke capture not run — bash $SCRIPT_DIR/qp-macapp.sh launch --smoke-capture"
        else
            pend "smoke capture failed — bash $SCRIPT_DIR/qp-macapp.sh launch --smoke-capture"
        fi
        last_chord="$(status_value last_chord 2>/dev/null || true)"
        chord_count="$(status_value chord_count 2>/dev/null || true)"
        printf 'INFO last_chord=%s chord_count=%s\n' "$last_chord" "$chord_count"
        if grep -Eq '/\.personal-flow(/|"|$)|127\.0\.0\.1:8825|localhost:8825|:8825"' "$status_file"; then
            fail "status.json contains production state or endpoint text"
        else
            ok "status.json contains no production state or endpoint text"
        fi
    else
        fail "status.json is not valid JSON"
    fi
else
    pend "status.json absent — launch the app once: $SCRIPT_DIR/qp-macapp.sh launch"
fi

if [[ -d "$PRODUCTION_DEST" ]]; then
    printf 'INFO production app present: yes\n'
else
    printf 'INFO production app present: no\n'
fi
if [[ -n "$(pgrep -x "Personal Flow" 2>/dev/null || true)" ]]; then
    printf 'INFO production process running: yes\n'
else
    printf 'INFO production process running: no\n'
fi

latest_snapshot="$(find "$EVIDENCE_DIR" -type f -name 'live-snapshot-*.txt' -print 2>/dev/null | sort | tail -1 || true)"
production_non_reaction_ok=0
if (( status_fresh )) && [[ -n "$latest_snapshot" ]]; then
    # qp-macapp.sh compare-live owns the NSStatusItem* layout-key exclusion and hash.
    if bash "$SCRIPT_DIR/qp-macapp.sh" compare-live "$latest_snapshot"; then
        last_chord_at="$(status_value last_chord_at 2>/dev/null || true)"
        chord_count="$(status_value chord_count 2>/dev/null || true)"
        snapshot_stamp="${latest_snapshot##*/live-snapshot-}"
        snapshot_stamp="${snapshot_stamp%.txt}"
        if [[ "$chord_count" =~ ^[0-9]+$ ]] && (( chord_count >= 1 )) &&
           "$PF_PYTHON" - "$last_chord_at" "$snapshot_stamp" <<'PY'
from datetime import datetime, timezone
import sys

last_chord_at, snapshot_stamp = sys.argv[1:]
try:
    last = datetime.fromisoformat(last_chord_at.replace("Z", "+00:00"))
    snapshot = datetime.strptime(snapshot_stamp, "%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc)
except ValueError:
    raise SystemExit(1)
raise SystemExit(0 if last > snapshot else 1)
PY
        then
            ok "production non-reaction (chord_count=$chord_count, last_chord_at=$last_chord_at after snapshot $snapshot_stamp; live unchanged)"
            production_non_reaction_ok=1
        fi
    fi
fi
if (( production_non_reaction_ok == 0 )); then
    pend "$NON_REACTION_SEQUENCE"
fi

printf 'report: %s\n' "$REPORT"
if (( BLOCKED_COUNT > 0 )); then
    exit 2
elif (( FAIL_COUNT > 0 )); then
    exit 1
else
    exit 0
fi
