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
    *) refuse "quality-parity Mac packaging requires a .worktrees source root" ;;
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
LIVE_LABELS=("production cdhash" "production pids" "production defaults sha256" "production plist sha256" "production metadata sha256")

[[ "$APP_NAME" == "Personal Flow Quality Parity" ]] || refuse "APP_NAME drifted from the quality-parity identity"
[[ "$BUNDLE_ID" == "com.anthony.personal-flow-menubar.quality-parity" ]] || refuse "BUNDLE_ID drifted from the quality-parity identity"
[[ "$DEST" == "/Applications/Personal Flow Quality Parity.app" ]] || refuse "DEST drifted from the quality-parity install path"
[[ "$STATE_ROOT" == "$PF_STATE_ROOT/mac-client" ]] || refuse "STATE_ROOT drifted from the quality-parity state root"
[[ "$BASE_URL" == "http://127.0.0.1:8827" ]] || refuse "BASE_URL drifted from the quality-parity endpoint"

usage() {
    echo "usage: bash $SCRIPT_DIR/qp-macapp.sh {build|install|launch [--arm-chords] [--smoke-capture]|quit|disarm|status|uninstall|snapshot-live|compare-live SNAPSHOT}" >&2
}

SUBCOMMAND="${1:-}"
if [[ -z "$SUBCOMMAND" ]]; then
    usage
    exit 2
fi
case "$SUBCOMMAND" in
    build|install|launch|quit|disarm|status|uninstall|snapshot-live|compare-live) ;;
    *) usage; exit 2 ;;
esac

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
EVIDENCE_DIR="$STATE_ROOT/mac-evidence"
mkdir -p -m 700 "$STATE_ROOT" "$EVIDENCE_DIR"
chmod 700 "$STATE_ROOT" "$EVIDENCE_DIR"
TRANSCRIPT="$EVIDENCE_DIR/$SUBCOMMAND-$STAMP.log"
touch "$TRANSCRIPT"
chmod 600 "$TRANSCRIPT"
exec > >(tee "$TRANSCRIPT") 2>&1
trap 'chmod 600 "$TRANSCRIPT" 2>/dev/null || true' EXIT
printf '== %s ==\n' "$SUBCOMMAND"

START_STAMP="$(mktemp "${TMPDIR:-/private/tmp}/pf-qp-start.XXXXXX")"
trap 'rm -f "$START_STAMP" 2>/dev/null || true; chmod 600 "$TRANSCRIPT" 2>/dev/null || true' EXIT

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

plist_raw() {
    local key="$1" plist="$2"
    plutil -extract "$key" raw -o - "$plist" 2>/dev/null || true
}

production_cdhash() {
    local value
    if [[ ! -d "$PRODUCTION_DEST" ]]; then
        printf 'absent'
        return 0
    fi
    value="$(codesign -dvvv "$PRODUCTION_DEST" 2>&1 | sed -n 's/^CDHash=//p' | sed -n '1p' || true)"
    [[ -n "$value" ]] && printf '%s' "$value" || printf 'unavailable'
}

production_pids() {
    local value
    value="$(pgrep -x "Personal Flow" 2>/dev/null | sort -n | tr '\n' ' ' | sed -e 's/[[:space:]]*$//' || true)"
    [[ -n "$value" ]] && printf '%s' "$value" || printf 'absent'
}

quit_quality_parity() {
    local pids pid deadline
    pids="$(pgrep -x "$APP_NAME" 2>/dev/null || true)"
    [[ -n "$pids" ]] || return 0
    while IFS= read -r pid; do
        [[ -n "$pid" ]] || continue
        kill -TERM "$pid" 2>/dev/null || true
    done <<< "$pids"
    deadline=$((SECONDS + 5))
    while (( SECONDS < deadline )); do
        if [[ -z "$(pgrep -x "$APP_NAME" 2>/dev/null || true)" ]]; then
            return 0
        fi
        sleep 0.1
    done
    refuse "Personal Flow Quality Parity did not quit within 5 seconds"
}

delete_one_shot_keys() {
    local key
    for key in PFArmTestChordsOnce PFSmokeCaptureOnLaunch; do
        if defaults read "$BUNDLE_ID" "$key" >/dev/null 2>&1; then
            defaults delete "$BUNDLE_ID" "$key"
        fi
    done
}

find_signing_identity() {
    local identity_name subject
    while IFS= read -r identity_name; do
        [[ -n "$identity_name" ]] || continue
        subject="$(security find-certificate -c "$identity_name" -p 2>/dev/null \
            | openssl x509 -noout -subject 2>/dev/null || true)"
        if [[ "$subject" == *"OU=U68DJQ225F"* ]]; then
            printf '%s\n' "$identity_name"
            return 0
        fi
    done < <(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F '"' '/Apple Development/ { print $2 }')
    return 1
}

build_bundle() {
    local scratch binary stage entitlements identity source_commit source_dirty
    local version built_at binary_mtime start_mtime signed_entitlements
    scratch="$(pf_scratch mac-app)"
    mkdir -p "$scratch"
    (
        cd "$PF_ROOT/mac-app"
        swift build -c release --product PersonalFlowMenuBar --scratch-path "$scratch"
    )
    binary="$scratch/release/PersonalFlowMenuBar"
    [[ -x "$binary" ]] || refuse "Swift release binary was not produced"

    stage="$scratch/qp-stage/$APP_NAME.app"
    rm -rf "$scratch/qp-stage"
    mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
    cp -p "$binary" "$stage/Contents/MacOS/$APP_NAME"
    binary_mtime="$(stat -f '%m' "$stage/Contents/MacOS/$APP_NAME")"
    start_mtime="$(stat -f '%m' "$START_STAMP")"
    (( binary_mtime > start_mtime )) || refuse "staged binary is stale relative to the build-start stamp"

    source_commit="$(git -C "$PF_ROOT" rev-parse HEAD)"
    if git -C "$PF_ROOT" diff --quiet HEAD -- mac-app && [[ -z "$(git -C "$PF_ROOT" status --porcelain --untracked-files=all -- mac-app)" ]]; then
        source_dirty=0
    else
        source_dirty=1
    fi
    version="$(date -u +%Y%m%d%H%M%S)"
    built_at="$(now_iso)"
    cat >"$stage/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.2-qp</string>
    <key>CFBundleVersion</key>
    <string>$version</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Personal Flow Quality Parity (test build) records a short microphone smoke check into its isolated state folder. Audio never leaves this Mac.</string>
    <key>PFClientProfile</key>
    <string>quality-parity</string>
    <key>PFStateRoot</key>
    <string>$STATE_ROOT</string>
    <key>PFBaseURL</key>
    <string>$BASE_URL</string>
    <key>PFSourceCommit</key>
    <string>$source_commit</string>
    <key>PFSourceDirty</key>
    <string>$source_dirty</string>
    <key>PFBuiltAt</key>
    <string>$built_at</string>
</dict>
</plist>
PLIST
    plutil -lint "$stage/Contents/Info.plist"

    entitlements="$scratch/qp-stage/quality-parity.entitlements"
    cat >"$entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.audio-input</key>
    <true/>
</dict>
</plist>
PLIST
    plutil -lint "$entitlements"
    identity="$(find_signing_identity || true)"
    [[ -n "$identity" ]] || refuse "Apple Development identity for team U68DJQ225F is unavailable"
    codesign --force --options runtime --entitlements "$entitlements" --sign "$identity" "$stage"
    codesign --verify --strict --deep "$stage"
    signed_entitlements="$(codesign -d --entitlements :- "$stage" 2>&1 || true)"
    printf '%s\n' "$signed_entitlements" | grep -Fq '<key>com.apple.security.device.audio-input</key>' \
        || refuse "signed entitlements do not contain audio-input"
    printf '%s\n' "$signed_entitlements" | grep -Fq '<true/>' \
        || refuse "signed entitlements do not contain audio-input=true"
    printf 'staged bundle: %s\n' "$stage"
    printf 'source commit: %s\n' "$source_commit"
    printf 'source dirty: %s\n' "$source_dirty"
    STAGED_APP="$stage"
}

status_updated_at() {
    [[ -f "$STATE_ROOT/status.json" ]] || return 0
    "$PF_PYTHON" - "$STATE_ROOT/status.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as stream:
    print(json.load(stream).get("updated_at", ""))
PY
}

status_source_commit() {
    [[ -f "$STATE_ROOT/status.json" ]] || return 0
    "$PF_PYTHON" - "$STATE_ROOT/status.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as stream:
    print(json.load(stream).get("source_commit", ""))
PY
}

filtered_defaults_hash() {
    local plist="$1"
    "$PF_PYTHON" - "$plist" <<'PY'
import hashlib
import plistlib
import sys

with open(sys.argv[1], "rb") as stream:
    exported = plistlib.load(stream)
if not isinstance(exported, dict):
    raise ValueError("production preferences export is not a dictionary")
filtered = {
    key: value
    for key, value in exported.items()
    if not (isinstance(key, str) and key.startswith("NSStatusItem"))
}
payload = plistlib.dumps(filtered, sort_keys=True)
print(hashlib.sha256(payload).hexdigest())
PY
}

write_live_snapshot() {
    local output="$1" defaults_tmp metadata_tmp defaults_hash plist_hash metadata_hash
    defaults_hash="absent"
    defaults_tmp="$(mktemp "${TMPDIR:-/private/tmp}/pf-live-defaults.XXXXXX")"
    if defaults export com.anthony.personal-flow-menubar - >"$defaults_tmp" 2>/dev/null; then
        defaults_hash="$(filtered_defaults_hash "$defaults_tmp" 2>/dev/null || true)"
        [[ -n "$defaults_hash" ]] || defaults_hash="unavailable"
    fi
    rm -f "$defaults_tmp"

    plist_hash="absent"
    if [[ -f "$PF_PROD_PLIST" ]]; then
        plist_hash="$(shasum -a 256 "$PF_PROD_PLIST" | awk '{print $1}')"
    fi

    metadata_hash="absent"
    if [[ -d "$HOME/.personal-flow" ]]; then
        metadata_tmp="$(mktemp "${TMPDIR:-/private/tmp}/pf-live-metadata.XXXXXX")"
        find "$HOME/.personal-flow" -not -path "*/logs*" -exec stat -f "%N %m %z" {} + \
            | sort >"$metadata_tmp"
        metadata_hash="$(shasum -a 256 "$metadata_tmp" | awk '{print $1}')"
        rm -f "$metadata_tmp"
    fi

    {
        printf '# metadata only: cdhash, pids, hashed preference export with NSStatusItem* removed, hashed plist, hashed stat listing excluding logs — no file contents read\n'
        printf 'production cdhash: %s\n' "$(production_cdhash)"
        printf 'production pids: %s\n' "$(production_pids)"
        printf 'production defaults sha256: %s\n' "$defaults_hash"
        printf 'production plist sha256: %s\n' "$plist_hash"
        printf 'production metadata sha256: %s\n' "$metadata_hash"
    } >"$output"
    chmod 600 "$output"
}

strip_snapshot_comments() {
    local input="$1" output="$2"
    awk '!/^[[:space:]]*#/ { print }' "$input" >"$output"
}

validate_snapshot_lines() {
    local candidate="$1" line_count old_line expected_label i
    line_count="$(wc -l <"$candidate" | tr -d '[:space:]')"
    [[ "$line_count" == 5 ]] || return 1
    for i in 1 2 3 4 5; do
        old_line="$(sed -n "${i}p" "$candidate")"
        expected_label="${LIVE_LABELS[$((i - 1))]}: "
        [[ -n "$old_line" && "$old_line" == "$expected_label"* && -n "${old_line#"$expected_label"}" ]] || return 1
    done
}

case "$SUBCOMMAND" in
    build)
        build_bundle
        ;;

    install)
        build_bundle
        quit_quality_parity
        [[ -d /Applications && -w /Applications ]] || refuse "/Applications is not writable; no ~/Applications fallback is allowed"
        [[ -d "$PRODUCTION_DEST" ]] || refuse "production app is absent; cannot assert production preservation"
        production_hash_before="$(production_cdhash)"
        production_pids_before="$(production_pids)"
        [[ "$production_hash_before" != absent && "$production_hash_before" != unavailable ]] \
            || refuse "could not read the production app CDHash before install"
        [[ "$DEST" == "/Applications/Personal Flow Quality Parity.app" ]] \
            || refuse "refusing to remove an unexpected install target"
        if [[ -e "$DEST" ]]; then
            [[ -f "$DEST/Contents/Info.plist" ]] \
                || refuse "existing quality-parity target has no Info.plist"
            installed_bundle_id="$(plist_raw CFBundleIdentifier "$DEST/Contents/Info.plist")"
            [[ "$installed_bundle_id" == "$BUNDLE_ID" ]] \
                || refuse "refusing to replace a bundle with identifier $installed_bundle_id"
            rm -rf "$DEST"
        fi
        ditto "$STAGED_APP" "$DEST"
        lsregister="$(command -v lsregister 2>/dev/null || true)"
        [[ -x "$lsregister" ]] || lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        [[ -x "$lsregister" ]] || refuse "lsregister is unavailable"
        "$lsregister" -f "$DEST"
        if ! codesign --verify --strict --deep "$DEST"; then
            refuse "installed quality-parity bundle failed codesign verification"
        fi
        mkdir -p -m 700 "$STATE_ROOT" "$STATE_ROOT/logs" "$STATE_ROOT/recordings"
        chmod 700 "$STATE_ROOT" "$STATE_ROOT/logs" "$STATE_ROOT/recordings"
        codesign -d -r- "$DEST" 2>&1
        production_hash_after="$(production_cdhash)"
        production_pids_after="$(production_pids)"
        [[ "$production_hash_before" == "$production_hash_after" ]] || refuse "production CDHash changed during install"
        [[ "$production_pids_before" == "$production_pids_after" ]] || refuse "production PID set changed during install"
        printf 'production untouched: yes\n'
        ;;

    launch)
        delete_one_shot_keys
        arm_chords=0
        smoke_capture=0
        shift
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --arm-chords) arm_chords=1 ;;
                --smoke-capture) smoke_capture=1 ;;
                *) usage; exit 2 ;;
            esac
            shift
        done
        quit_quality_parity
        before_updated="$(status_updated_at || true)"
        if (( arm_chords )); then defaults write "$BUNDLE_ID" PFArmTestChordsOnce -bool true; fi
        if (( smoke_capture )); then defaults write "$BUNDLE_ID" PFSmokeCaptureOnLaunch -bool true; fi
        if (( arm_chords )); then
            printf 'ARMED for this process only — run: bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh disarm when the test is done\n'
        fi
        open -n "$DEST"
        for _ in {1..150}; do
            after_updated="$(status_updated_at || true)"
            if [[ -n "$after_updated" && "$after_updated" != "$before_updated" ]]; then
                installed_source_commit="$(plist_raw PFSourceCommit "$DEST/Contents/Info.plist")"
                updated_source_commit="$(status_source_commit || true)"
                [[ "$updated_source_commit" == "$installed_source_commit" ]] ||
                    refuse "quality-parity status source_commit $updated_source_commit does not match installed PFSourceCommit $installed_source_commit"
                "$PF_PYTHON" -m json.tool "$STATE_ROOT/status.json"
                exit 0
            fi
            sleep 0.1
        done
        delete_one_shot_keys
        refuse "quality-parity status.json did not update within 15 seconds"
        ;;

    quit)
        quit_quality_parity
        delete_one_shot_keys
        ;;

    disarm)
        quit_quality_parity
        delete_one_shot_keys
        printf 'listeners disarmed\n'
        ;;

    status)
        if [[ -f "$STATE_ROOT/status.json" ]]; then
            "$PF_PYTHON" -m json.tool "$STATE_ROOT/status.json"
        else
            printf 'status.json: absent\n'
        fi
        if [[ -f "$DEST/Contents/Info.plist" ]]; then
            printf 'installed PFClientProfile: %s\n' "$(plist_raw PFClientProfile "$DEST/Contents/Info.plist")"
            printf 'installed PFSourceCommit: %s\n' "$(plist_raw PFSourceCommit "$DEST/Contents/Info.plist")"
            printf 'installed PFSourceDirty: %s\n' "$(plist_raw PFSourceDirty "$DEST/Contents/Info.plist")"
        else
            printf 'installed bundle: absent\n'
        fi
        if [[ -d "$DEST" ]]; then
            codesign -dvvv "$DEST" 2>&1 | grep -E '^(Identifier|TeamIdentifier)=' || true
        fi
        if [[ -d "$PRODUCTION_DEST" ]]; then
            printf 'production app present: yes\n'
        else
            printf 'production app present: no\n'
        fi
        if [[ -n "$(pgrep -x "Personal Flow" 2>/dev/null || true)" ]]; then
            printf 'production process running: yes\n'
        else
            printf 'production process running: no\n'
        fi
        printf 'production cdhash: %s\n' "$(production_cdhash)"
        ;;

    uninstall)
        [[ -d "$DEST" ]] || { printf 'quality-parity app: absent\n'; exit 0; }
        installed_bundle_id="$(plist_raw CFBundleIdentifier "$DEST/Contents/Info.plist")"
        [[ "$installed_bundle_id" == "$BUNDLE_ID" ]] || refuse "refusing to remove a bundle with identifier $installed_bundle_id"
        rm -rf "$DEST"
        printf 'removed: %s\n' "$DEST"
        ;;

    snapshot-live)
        snapshot="$EVIDENCE_DIR/live-snapshot-$STAMP.txt"
        write_live_snapshot "$snapshot"
        printf 'snapshot: %s\n' "$snapshot"
        ;;

    compare-live)
        shift
        [[ $# -eq 1 ]] || { usage; exit 2; }
        snapshot="$1"
        [[ -f "$snapshot" ]] || refuse "snapshot file does not exist: $snapshot"
        normalized_snapshot="$(mktemp "${TMPDIR:-/private/tmp}/pf-live-snapshot.XXXXXX")"
        current="$(mktemp "${TMPDIR:-/private/tmp}/pf-live-current.XXXXXX")"
        normalized_current="$(mktemp "${TMPDIR:-/private/tmp}/pf-live-normalized.XXXXXX")"
        trap 'rm -f "$current" "$normalized_snapshot" "$normalized_current" "$START_STAMP" 2>/dev/null || true; chmod 600 "$TRANSCRIPT" 2>/dev/null || true' EXIT
        strip_snapshot_comments "$snapshot" "$normalized_snapshot"
        if ! validate_snapshot_lines "$normalized_snapshot"; then
            printf 'LIVE CHANGED: unreadable\n'
            exit 1
        fi
        snapshot_cdhash="$(sed -n '1s/^production cdhash: //p' "$normalized_snapshot")"
        case "$snapshot_cdhash" in
            absent|unavailable)
                printf 'LIVE CHANGED: unreadable\n'
                exit 1
                ;;
        esac
        write_live_snapshot "$current"
        strip_snapshot_comments "$current" "$normalized_current"
        if ! validate_snapshot_lines "$normalized_current"; then
            printf 'LIVE CHANGED: unreadable\n'
            exit 1
        fi
        current_cdhash="$(sed -n '1s/^production cdhash: //p' "$normalized_current")"
        case "$current_cdhash" in
            absent|unavailable)
                printf 'LIVE CHANGED: unreadable\n'
                exit 1
                ;;
        esac
        changed=0
        for i in 1 2 3 4 5; do
            old_line="$(sed -n "${i}p" "$normalized_snapshot")"
            new_line="$(sed -n "${i}p" "$normalized_current")"
            if [[ "$old_line" != "$new_line" ]]; then
                printf 'LIVE CHANGED: %s\n' "${LIVE_LABELS[$((i - 1))]}"
                changed=1
                break
            fi
        done
        if (( changed )); then exit 1; fi
        printf 'LIVE UNCHANGED\n'
        ;;
esac
