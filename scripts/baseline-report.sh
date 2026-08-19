#!/usr/bin/env bash
# Truthful, nonmutating Step 1 baseline. Payload content is never read or printed.
set -u -o pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
source "$SCRIPT_DIR/pf-env.sh" || exit $?
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/baseline" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?

PLANNING_COMMIT="02905cf"
NO_NETWORK=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --planning-commit) [[ $# -ge 2 ]] || { echo "usage: baseline-report.sh [--planning-commit SHA] [--no-network]" >&2; exit 2; }; PLANNING_COMMIT="$2"; shift 2 ;;
    --no-network) NO_NETWORK=1; shift ;;
    *) echo "usage: baseline-report.sh [--planning-commit SHA] [--no-network]" >&2; exit 2 ;;
  esac
done

TMPBASE="$(printenv TMPDIR 2>/dev/null || true)"
[[ -n "$TMPBASE" ]] || TMPBASE=/tmp
TMP_ROOT="$(mktemp -d "$TMPBASE/personal-flow-baseline.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT
OK_COUNT=0
FAIL_COUNT=0
PEND_COUNT=0

section() { printf '\n== %s ==\n' "$1"; }
ok() { printf 'OK %s\n' "$1"; OK_COUNT=$((OK_COUNT + 1)); }
fail() { printf 'FAIL %s\n' "$1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
pend() { printf 'PEND %s\n' "$1"; PEND_COUNT=$((PEND_COUNT + 1)); }
under_path() {
  case "$1" in
    "$2"|"$2"/*) return 0 ;;
    *) return 1 ;;
  esac
}

section "Repository"
printf 'root checkout: %s\n' "$PF_PROJECT_ROOT"
root_head="$(git -C "$PF_PROJECT_ROOT" rev-parse HEAD 2>/dev/null || true)"
root_short="$(git -C "$PF_PROJECT_ROOT" rev-parse --short HEAD 2>/dev/null || true)"
root_branch="$(git -C "$PF_PROJECT_ROOT" branch --show-current 2>/dev/null || true)"
printf 'root HEAD: %s %s\n' "$root_short" "$root_head"
printf 'root branch: %s\n' "$root_branch"
root_dirty="$(git -C "$PF_PROJECT_ROOT" status --porcelain 2>/dev/null || true)"
expected_head="$(git -C "$PF_PROJECT_ROOT" rev-parse "$PLANNING_COMMIT^{commit}" 2>/dev/null || true)"
if [[ -n "$root_head" && -n "$expected_head" && "$root_head" == "$expected_head" && -z "$root_dirty" ]]; then
  ok "root checkout is clean at planning commit $PLANNING_COMMIT"
else
  fail "root checkout HEAD or cleanliness differs from planning commit $PLANNING_COMMIT"
fi
printf 'worktree: %s\n' "$PF_ROOT"
printf 'worktree HEAD: %s %s\n' "$(git -C "$PF_ROOT" rev-parse --short HEAD 2>/dev/null || true)" "$(git -C "$PF_ROOT" rev-parse HEAD 2>/dev/null || true)"
printf 'worktree branch: %s\n' "$(git -C "$PF_ROOT" branch --show-current 2>/dev/null || true)"
printf 'worktree dirty file count: %s\n' "$(git -C "$PF_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
exclude_path="$(git -C "$PF_ROOT" rev-parse --git-path info/exclude 2>/dev/null || true)"
[[ "$exclude_path" == /* ]] || exclude_path="$PF_PROJECT_ROOT/$exclude_path"
if [[ -f "$exclude_path" ]] && grep -Fq '.worktrees/' "$exclude_path" && grep -Fq '.toolchains/' "$exclude_path"; then
  ok "root git info/exclude covers .worktrees/ and .toolchains/"
else
  fail "root git info/exclude is missing .worktrees/ or .toolchains/"
fi

section "Remote privacy"
remote_url="$(git -C "$PF_ROOT" remote get-url origin 2>/dev/null || true)"
remote_url="$(printf '%s\n' "$remote_url" | sed -E 's#(https?://)([^/@]+@)#\1#; s#(ssh://)([^/@]+@)#\1#')"
[[ -n "$remote_url" ]] || remote_url=unavailable
printf 'origin: %s\n' "$remote_url"
remote_repo=""
case "$remote_url" in
  https://github.com/*) remote_repo="${remote_url#https://github.com/}" ;;
  git@github.com:*) remote_repo="${remote_url#git@github.com:}" ;;
esac
remote_repo="${remote_repo%.git}"
if [[ "$NO_NETWORK" -eq 1 ]]; then
  fail "remote privacy not proven"
elif [[ -z "$remote_repo" ]]; then
  fail "remote privacy not proven: origin owner/repo cannot be derived"
else
  gh_bin="$(command -v gh 2>/dev/null || true)"
  [[ -x "$gh_bin" ]] || gh_bin="$HOME/.local/bin/gh"
  if [[ -x "$gh_bin" ]]; then
    privacy="$("$gh_bin" repo view "$remote_repo" --json isPrivate -q .isPrivate 2>/dev/null || true)"
    [[ "$privacy" == true ]] && ok "remote is private" || fail "remote privacy not proven"
  else
    fail "remote privacy not proven"
  fi
fi

section "Production daemon (read-only)"
if [[ -f "$PF_PROD_PLIST" ]]; then ok "production plist present"; else fail "production plist absent"; fi
launch_state="$(launchctl print "gui/$(id -u)/$PF_PROD_LABEL" 2>/dev/null || true)"
if [[ -n "$launch_state" ]]; then
  printf '%s\n' "$launch_state" | grep -E '^[[:space:]]*(state|pid) =' || true
  ok "production LaunchAgent state readable"
else
  pend "production LaunchAgent state: environment-limited"
fi
working_dir=""
program_arg=""
if [[ -r "$PF_PROD_PLIST" && -x /usr/libexec/PlistBuddy ]]; then
  working_dir="$(/usr/libexec/PlistBuddy -c 'Print :WorkingDirectory' "$PF_PROD_PLIST" 2>/dev/null || true)"
  program_arg="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$PF_PROD_PLIST" 2>/dev/null || true)"
fi
[[ -n "$working_dir" ]] || working_dir=unavailable
[[ -n "$program_arg" ]] || program_arg=unavailable
printf 'WorkingDirectory: %s\n' "$working_dir"
printf 'ProgramArguments[0]: %s\n' "$program_arg"
if [[ "$working_dir" == unavailable || "$program_arg" == unavailable ]]; then
  fail "production plist paths not readable"
elif [[ "$working_dir" != "$PF_PROJECT_ROOT/daemon" || "$program_arg" != "$PF_PROJECT_ROOT/daemon/.venv/bin/python" ]]; then
  fail "production LaunchAgent paths differ from canonical root daemon"
else
  ok "production LaunchAgent paths match canonical root daemon"
fi
for listener_port in 8825 8826 8827 8444 9444; do # lsof listener checks
  if ! command -v lsof >/dev/null 2>&1; then
    pend "listener $listener_port: environment-limited"
    continue
  fi
  listener_lines="$(lsof -nP -iTCP:"$listener_port" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $1, $2}')"
  if [[ -n "$listener_lines" ]]; then
    printf 'listener %s: %s\n' "$listener_port" "$listener_lines"
    ok "listener $listener_port reported"
  else
    printf 'listener %s: none\n' "$listener_port"
    ok "listener $listener_port is empty"
  fi
done
health_file="$TMP_ROOT/health.json"
if curl -fsS -m 5 http://127.0.0.1:8825/api/health >"$health_file" 2>/dev/null; then
  health_summary="$("$PF_PYTHON" - "$health_file" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as stream:
    health = json.load(stream)
print(f"health.ok={health.get('ok')}")
for key, model in sorted((health.get("models") or {}).items()):
    print(f"model {key} revision={model.get('revision')} present={model.get('present')}")
print(f"ffmpeg.exists={(health.get('ffmpeg') or {}).get('exists')}")
PY
  )" || health_summary=""
  if [[ -n "$health_summary" ]]; then printf '%s\n' "$health_summary"; ok "production health GET parsed without payload content"; else fail "production health response did not parse"; fi
else
  pend "production health GET: environment-limited"
fi
plane_log="$TMP_ROOT/plane.log"
if bash "$PF_ROOT/scripts/quality-parity-plane.sh" check --no-create >"$plane_log" 2>&1; then
  sed -n '1,220p' "$plane_log"
  ok "quality-parity Serve summary"
else
  sed -n '1,220p' "$plane_log"
  fail "quality-parity Serve summary not proven"
fi

section "Signing/profiles"
identity_output="$(security find-identity -v -p codesigning 2>/dev/null || true)"
identity_count="$(printf '%s\n' "$identity_output" | awk '/valid identities found/ {print $1; exit}')"
identity_print="$identity_count"
[[ -n "$identity_print" ]] || identity_print=0
printf 'valid signing identities: %s\n' "$identity_print"
identity_names="$(printf '%s\n' "$identity_output" | sed -n 's/^[[:space:]]*[0-9]*)[[:space:]]*[0-9A-Fa-f]\{40\}[[:space:]]*"\(.*\)"$/\1/p')"
if [[ "${identity_print:-0}" -gt 0 ]]; then
  printf 'identity: %s\n' "$identity_names"
  ok "codesigning identity names listed"
else
  fail "no valid codesigning identities"
fi
ios_signed_count=0
while IFS= read -r signed_bundle; do
  [[ -n "$signed_bundle" ]] || continue
  ios_signed_count=$((ios_signed_count + 1))
  if codesign --verify --strict --deep "$signed_bundle" >/dev/null 2>&1; then
    ok "iOS signature valid: $signed_bundle"
  else
    fail "iOS signature invalid: $signed_bundle"
  fi
done < <(find "$PF_ROOT/ios/.build-device" -type d \( -name '*.app' -o -name '*.appex' \) -print 2>/dev/null)
profile_count=0
profile_info() {
  security cms -D -i "$1" 2>/dev/null | "$PF_PYTHON" -c '
import plistlib, sys
profile = plistlib.load(sys.stdin.buffer)
expiration = profile["ExpirationDate"]
print(f"ExpirationDate={expiration.isoformat()}")
'
}
profile_paths="$(find "$PF_ROOT/ios/.build-device" -type f -name embedded.mobileprovision -print 2>/dev/null || true)"
while IFS= read -r profile; do
  [[ -n "$profile" ]] || continue
  profile_count=$((profile_count + 1))
  profile_line="$(profile_info "$profile" 2>/dev/null || true)"
  if [[ -z "$profile_line" ]]; then
    fail "profile decode failed: $profile"
    continue
  fi
  expiration="${profile_line#ExpirationDate=}"
  expiry_epoch="$(PROFILE_DATE="$expiration" "$PF_PYTHON" -c 'import os; from datetime import datetime; print(int(datetime.fromisoformat(os.environ["PROFILE_DATE"]).timestamp()))' 2>/dev/null || true)"
  printf 'profile %s %s\n' "$profile" "$profile_line"
  if [[ "$expiry_epoch" -lt "$(date +%s)" ]]; then fail "profile expired: $profile"; else ok "profile current: $profile"; fi
done <<< "$profile_paths"
[[ "$profile_count" -gt 0 ]] || fail "no current profile evidence"
newest_profile_evidence="$(find "$PF_ROOT/spikes/phase0b-evidence" -type f -name 'profiles-*.txt' -print 2>/dev/null | sort | sed -n '$p')"
if [[ -n "$newest_profile_evidence" ]]; then
  profile_dates="$(grep -E '^expires:' "$newest_profile_evidence" | sed -n 's/^expires:[[:space:]]*//p')"
  if [[ -z "$profile_dates" ]]; then
    pend "profile expiry evidence has no expires line"
  else
    while IFS= read -r profile_date; do
      [[ -n "$profile_date" ]] || continue
      printf 'profile evidence %s expires: %s\n' "$(basename "$newest_profile_evidence")" "$profile_date"
      profile_epoch="$(PROFILE_DATE="$profile_date" "$PF_PYTHON" -c '
import os
from datetime import datetime
value = os.environ["PROFILE_DATE"]
for fmt in ("%a %b %d %H:%M:%S %Z %Y", "%Y-%m-%dT%H:%M:%S%z"):
    try:
        print(int(datetime.strptime(value, fmt).timestamp()))
        break
    except ValueError:
        pass
else:
    raise SystemExit(1)
' 2>/dev/null || true)"
      if [[ -z "$profile_epoch" ]]; then pend "profile expiry evidence date not parseable"; elif [[ "$profile_epoch" -lt "$(date +%s)" ]]; then fail "profile expired: $newest_profile_evidence"; else ok "newest profile evidence is current"; fi
    done <<< "$profile_dates"
  fi
else
  pend "profile expiry text evidence: environment-limited"
fi
if [[ -d "/Applications/Personal Flow.app" ]]; then
  if codesign --verify --strict --deep "/Applications/Personal Flow.app" >/dev/null 2>&1; then ok "installed Mac app signature valid"; else fail "installed Mac app signature invalid"; fi
else
  fail "not installed: /Applications/Personal Flow.app"
fi

section "Data modes (names only)"
for data_path in \
  "$HOME/.personal-flow" \
  "$HOME/.personal-flow/personal-flow.db" \
  "$HOME/.personal-flow/personal-flow.db-wal" \
  "$HOME/.personal-flow/personal-flow.db-shm" \
  "$HOME/.personal-flow/recordings" \
  "$HOME/.personal-flow/logs" \
  "$HOME/.personal-flow/logs/daemon.log"; do
  if [[ -e "$data_path" ]]; then
    mode_owner="$(stat -f '%Lp %Su' "$data_path" 2>/dev/null || true)"
    printf '%s %s\n' "$mode_owner" "$data_path"
    mode="$(printf '%s\n' "$mode_owner" | awk '{print $1}')"
    [[ -d "$data_path" ]] && expected_mode=700 || expected_mode=600
    if [[ "$mode" == "$expected_mode" ]]; then ok "private mode: $data_path"; else fail "non-private mode: $data_path"; fi
  else
    printf 'absent %s\n' "$data_path"
  fi
done

section "Models"
model_log="$TMP_ROOT/models.log"
model_error="$TMP_ROOT/models.err"
if (cd "$PF_ROOT/daemon" && HF_HUB_OFFLINE=1 "$PF_PYTHON" - <<'PY' >"$model_log" 2>"$model_error"
from app.models import MODELS
from huggingface_hub import snapshot_download
for repo, revision in MODELS.values():
    try:
        snapshot_download(repo, revision=revision, local_files_only=True)
        state = "present"
    except Exception:
        state = "absent"
    print(f"{repo} {revision} {state}")
PY
); then
  sed -n '1,120p' "$model_log"
  if grep -q ' absent$' "$model_log"; then fail "one or more pinned models absent"; else ok "all pinned models resolve offline"; fi
else
  first_model_error="$(sed -n '1p' "$model_error")"
  [[ -n "$first_model_error" ]] || first_model_error="offline import unavailable"
  pend "models: environment-limited ($first_model_error)"
fi

section "Toolchain"
printf 'PF_PYTHON: %s\n' "$PF_PYTHON"
python_version="$("$PF_PYTHON" --version 2>&1 || true)"
if [[ -n "$python_version" ]]; then printf '%s\n' "$python_version"; ok "Python toolchain responds"; else fail "Python toolchain unavailable"; fi
import_log="$TMP_ROOT/import.log"
if pf_import_check >"$import_log" 2>&1; then printf 'app import: %s\n' "$(sed -n '1p' "$import_log")"; ok "app import resolves inside worktree"; else printf 'app import: %s\n' "$(sed -n '1p' "$import_log")"; fail "app import does not resolve inside worktree"; fi
freeze_file="$TMP_ROOT/freeze.txt"
lock_file="$TMP_ROOT/lock.txt"
if "$PF_PYTHON" -m pip freeze 2>/dev/null | sort >"$freeze_file" && sort "$PF_ROOT/daemon/requirements.lock" >"$lock_file" 2>/dev/null; then
  if cmp -s "$freeze_file" "$lock_file"; then ok "pip freeze matches requirements.lock"; else fail "pip freeze differs from requirements.lock"; fi
else
  fail "pip freeze comparison failed"
fi
lock_hash="$(shasum -a 256 "$PF_ROOT/daemon/requirements.lock" 2>/dev/null | awk '{print $1}')"
printf 'requirements.lock sha256: %s\n' "$lock_hash"
[[ -n "$lock_hash" ]] && ok "requirements.lock hash recorded" || fail "requirements.lock hash unavailable"

section "Test capabilities"
if command -v swift >/dev/null 2>&1; then printf 'swift: %s\n' "$(swift --version 2>&1 | grep -E 'swift-driver version|Swift version' | sed -n '1p')"; ok "swift present"; else pend "swift: unavailable"; fi
if command -v xcodebuild >/dev/null 2>&1; then printf 'xcodebuild: %s\n' "$(xcodebuild -version 2>&1 | sed -n '1p')"; ok "xcodebuild present"; else pend "xcodebuild: unavailable"; fi
if command -v xcrun >/dev/null 2>&1; then printf 'xcrun: %s\n' "$(xcrun --version 2>&1 | sed -n '1p')"; ok "xcrun present"; else pend "xcrun: unavailable"; fi
if command -v node >/dev/null 2>&1; then printf 'node: %s\n' "$(node --version 2>&1 | sed -n '1p')"; ok "node present"; else pend "node: unavailable"; fi
if command -v npm >/dev/null 2>&1; then printf 'npm: %s\n' "$(npm --version 2>&1 | sed -n '1p')"; ok "npm present"; else pend "npm: unavailable"; fi
if [[ -x "$PF_VENV_BIN/ffmpeg" ]]; then printf 'ffmpeg: %s\n' "$("$PF_VENV_BIN/ffmpeg" -version 2>&1 | sed -n '1p')"; ok "ffmpeg present"; elif command -v ffmpeg >/dev/null 2>&1; then printf 'ffmpeg: %s\n' "$(ffmpeg -version 2>&1 | sed -n '1p')"; ok "ffmpeg present"; else pend "ffmpeg: unavailable"; fi
gh_cap="$(command -v gh 2>/dev/null || true)"; [[ -x "$gh_cap" ]] || gh_cap="$HOME/.local/bin/gh"
if [[ -x "$gh_cap" ]]; then printf 'gh: %s\n' "$("$gh_cap" --version 2>&1 | sed -n '1p')"; ok "gh present"; else pend "gh: unavailable"; fi
if command -v shellcheck >/dev/null 2>&1; then printf 'shellcheck: %s\n' "$(shellcheck --version 2>&1 | sed -n '1p')"; ok "shellcheck present"; else pend "shellcheck: unavailable"; fi
sdk_path="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
printf 'iPhoneOS SDK: %s\n' "$sdk_path"
[[ -n "$sdk_path" ]] && ok "iPhoneOS SDK path resolved" || pend "iPhoneOS SDK: environment-limited"
printf 'PF_SCRATCH_ROOT: %s\n' "$PF_SCRATCH_ROOT"
scratch_abs="$(pf_guard_abs_path "$PF_SCRATCH_ROOT")"
if under_path "$scratch_abs" "$HOME/.personal-flow"; then fail "PF_SCRATCH_ROOT is inside ~/.personal-flow"; else ok "PF_SCRATCH_ROOT is outside ~/.personal-flow"; fi
if command -v timeout >/dev/null 2>&1; then
  device_output="$(timeout 10 xcrun devicectl list devices 2>/dev/null)"
  device_status=$?
  if [[ "$device_status" -eq 0 ]]; then
    iphone_count="$(printf '%s\n' "$device_output" | grep -ci iphone 2>/dev/null || true)"
    printf 'attached iPhone count: %s\n' "$iphone_count"
    ok "attached iPhone capability queried"
  else
    printf 'attached iPhone count: unknown\n'
    pend "attached iPhone: environment-limited"
  fi
else
  printf 'attached iPhone count: unknown\n'
  pend "attached iPhone: timeout unavailable"
fi

section "Stale artifacts"
ios_build="$PF_ROOT/ios/.build-device"
if [[ -d "$ios_build" ]]; then
  newest_app=""
  newest_mtime=0
  while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    candidate_mtime="$(stat -f '%m' "$candidate" 2>/dev/null || printf '0')"
    if [[ "$candidate_mtime" -gt "$newest_mtime" ]]; then newest_mtime="$candidate_mtime"; newest_app="$candidate"; fi
  done < <(find "$ios_build" -type d -name '*.app' -print 2>/dev/null)
  if [[ -n "$newest_app" ]]; then
    commit_mtime="$(git -C "$PF_ROOT" log -1 --format=%ct 2>/dev/null || printf '0')"
    printf 'ios/.build-device newest app: %s mtime=%s; HEAD commit=%s\n' "$newest_app" "$newest_mtime" "$commit_mtime"
    stale=0
    [[ "$newest_mtime" -lt "$commit_mtime" ]] && stale=1
    while IFS= read -r tracked_path; do
      [[ -n "$tracked_path" && -f "$PF_ROOT/$tracked_path" ]] || continue
      tracked_mtime="$(stat -f '%m' "$PF_ROOT/$tracked_path" 2>/dev/null || printf '0')"
      if [[ "$tracked_mtime" -gt "$newest_mtime" ]]; then
        stale=1
        printf 'tracked source newer than device artifact: %s\n' "$tracked_path"
      fi
    done < <(git -C "$PF_ROOT" ls-files -- ios shared)
    profile="$newest_app/embedded.mobileprovision"
    if [[ -f "$profile" ]]; then
      profile_line="$(profile_info "$profile" 2>/dev/null || true)"
      profile_date="${profile_line#ExpirationDate=}"
      profile_epoch="$(PROFILE_DATE="$profile_date" "$PF_PYTHON" -c 'import os; from datetime import datetime; print(int(datetime.fromisoformat(os.environ["PROFILE_DATE"]).timestamp()))' 2>/dev/null || true)"
      if [[ -z "$profile_line" || -z "$profile_epoch" ]]; then
        stale=1
        printf 'embedded profile: expired or unreadable\n'
      elif [[ "$profile_epoch" -lt "$(date +%s)" ]]; then
        stale=1
        printf 'embedded profile: expired or unreadable\n'
      else
        printf 'embedded profile: current\n'
      fi
    else
      stale=1
      printf 'embedded profile: absent\n'
    fi
    if [[ "$stale" -eq 1 ]]; then fail "stale device build artifact"; else ok "device build artifact is current"; fi
  else
    pend "ios/.build-device has no app bundle"
  fi
else
  printf 'ios/.build-device: absent\n'
fi
if [[ -d "$PF_ROOT/mac-app/.build" ]]; then
  printf 'mac-app/.build: present\n'
  mac_stale=0
  mac_build_mtime="$(stat -f '%m' "$PF_ROOT/mac-app/.build" 2>/dev/null || printf '0')"
  head_mtime="$(git -C "$PF_ROOT" log -1 --format=%ct 2>/dev/null || printf '0')"
  [[ "$mac_build_mtime" -lt "$head_mtime" ]] && mac_stale=1
  while IFS= read -r tracked_path; do
    [[ -n "$tracked_path" && -f "$PF_ROOT/$tracked_path" ]] || continue
    tracked_mtime="$(stat -f '%m' "$PF_ROOT/$tracked_path" 2>/dev/null || printf '0')"
    if [[ "$tracked_mtime" -gt "$mac_build_mtime" ]]; then
      mac_stale=1
      printf 'tracked source newer than Mac artifact: %s\n' "$tracked_path"
    fi
  done < <(git -C "$PF_ROOT" ls-files -- mac-app shared)
  [[ "$mac_stale" -eq 0 ]] && ok "Mac app build artifact is current" || fail "stale Mac app build artifact"
else
  printf 'mac-app/.build: absent\n'
fi
if [[ -d "/Applications/Personal Flow.app" ]]; then
  bundle_version="$(plutil -extract CFBundleVersion raw -o - "/Applications/Personal Flow.app/Contents/Info.plist" 2>/dev/null || true)"
  printf '/Applications/Personal Flow.app: present CFBundleVersion=%s\n' "$bundle_version"
  fail "installed Mac app provenance unverifiable (no embedded source commit)"
else
  printf '/Applications/Personal Flow.app: absent\n'
fi

section "Guard"
guard_log="$TMP_ROOT/guard.log"
if bash "$PF_ROOT/scripts/guard-live-targets.sh" --self-test >"$guard_log" 2>&1; then sed -n '1,120p' "$guard_log"; ok "live-target guard self-test"; else sed -n '1,120p' "$guard_log"; fail "live-target guard self-test"; fi

section "Open gates"
pend "Step 1A signed Mac+iPhone baseline"
pend "Rule 15 exclusive MLX/Metal tests (slow tier untested here)"
pend "Swift tests when environment-limited"
pend "Phase 3B/4 hardware walkthroughs never run"
pend "iPhone initiation prototypes (Step 10)"
pend "production confidential-readiness (Step 3 + 15A)"

if [[ "$FAIL_COUNT" -eq 0 ]]; then verdict=PASS; else verdict=FAIL; fi
printf '\n== baseline: %s (ok %d, fail %d, pending %d) ==\n' "$verdict" "$OK_COUNT" "$FAIL_COUNT" "$PEND_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
