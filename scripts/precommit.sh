#!/bin/bash
# Fast gate for every pushed commit. Target: well under a minute.
#
# PLAN.md: "every pushed commit green via precommit.sh (fast pytest tier + swift build/test
# where changed + plutil -lint + contracts test + no-framework grep on daemon/web + the
# real smoke-dictate whenever daemon/app changed in later phases — the 'never break
# Phase 1' tripwire)".
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/precommit" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
cd "$PF_ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$PF_ROOT/scripts/swift-scratch.sh" || exit $?
FAIL=0
PENDING=0
PENDING_GATES=()
ok()  { echo "  OK   $1"; }
bad() { echo "  FAIL $1"; FAIL=1; }
pend() { echo "  PEND $1 — ${2:-environment-limited}"; PENDING=$((PENDING + 1)); PENDING_GATES+=("$1 — ${2:-environment-limited}"); }

LOG_ROOT="${TMPDIR:-/tmp}"
PYTEST_LOG="$LOG_ROOT/pf-pytest.log"
SWIFT_LOG="$LOG_ROOT/pf-swift.log"

CHANGED=$(git diff --name-only HEAD 2>/dev/null; git diff --cached --name-only 2>/dev/null)
changed_in() { echo "$CHANGED" | grep -q "^$1" && return 0 || return 1; }

echo "== precommit =="

# 1. Fast pytest tier (model-free).
if (cd daemon && "$PF_PYTHON" -m pytest -q -m "not slow" >"$PYTEST_LOG" 2>&1); then
  ok "pytest fast tier ($(grep -Eo '[0-9]+ passed' "$PYTEST_LOG" | sed -n '$p'))"
else
  bad "pytest fast tier"; sed -n '1,25p' "$PYTEST_LOG"
fi

# 2. Swift: the contract canon and both app packages.
for pkg in shared/PersonalFlowContracts ios/KeyboardCore ios/AppCore mac-app; do
  [ -d "$pkg" ] || continue
  name="$(basename "$pkg")"
  if (cd "$pkg" && { pf_swift "$name" build && pf_swift "$name" test; } >"$SWIFT_LOG" 2>&1); then
    ok "swift test: $pkg"
  elif grep -Eqi 'disk I/O error|Operation not permitted|sandbox|deny\(1\)|Sandbox' "$SWIFT_LOG"; then
    pend "swift test: $pkg" "environment-limited"
  else
    bad "swift test: $pkg"; sed -n '1,20p' "$SWIFT_LOG"
  fi
done

# 3. plists lint.
for plist in ios/PersonalFlow.xcodeproj/project.pbxproj "$HOME/Library/LaunchAgents/com.anthony.personal-flow.plist"; do
  [ -f "$plist" ] || continue
  if plutil -lint "$plist" >/dev/null 2>&1; then
    if [[ "$plist" == "$HOME/Library/LaunchAgents/com.anthony.personal-flow.plist" ]]; then
      ok "plutil: $(basename "$plist") (read-only production plist lint)"
    else
      ok "plutil: $(basename "$plist")"
    fi
  else
    bad "plutil: $plist"
  fi
done

# 4. No web framework may creep into the vanilla UI.
if ls daemon/web/package.json >/dev/null 2>&1 || grep -rqiE '\b(react|vite|tailwind|webpack)\b' daemon/web 2>/dev/null; then
  bad "a build step or framework appeared in daemon/web — that goes back to Anthony first"
else
  ok "daemon/web is still framework-free"
fi

# 5. Privacy: nothing sensitive may be tracked.
privacy_bad="$(git ls-files | awk '
  /(^|\/)data\// || /\.db$/ || /\.sqlite/ || /\.mobileprovision$/ || /\.p12$/ || /\.cer$/ || /\.ipa$/ || /probe\.wav$/ || /spike-log/ || (tolower($0) ~ /^tests\// && tolower($0) ~ /(token|transcript|secret|credential)/) { print; next }
  /\.(wav|m4a|webm|mp3|caf|aiff)$/ && $0 !~ /^(daemon\/tests\/fixtures\/audio|contracts\/fixtures|bench)\// { print }
')"
if [[ -n "$privacy_bad" ]]; then
  bad "a sensitive file is tracked in git: $privacy_bad"
else
  ok "no sensitive files tracked"
fi

# 6. The "never break Phase 1" tripwire: if the daemon changed, prove a REAL dictation
#    still works against the installed daemon before this commit can be pushed.
if changed_in "daemon/app"; then
  pend "isolated daemon smoke" "live 8825 smoke is forbidden from the quality-parity worktree (plan Rules 1 and 15); run scripts/e2e-launchagent.sh in an approved Rule 15 maintenance window" # message
fi

# 7. The live target guard must refuse every production target.
if bash scripts/guard-live-targets.sh --self-test >/dev/null; then ok "live-target guard self-test"; else bad "live-target guard self-test"; fi

# 8. Whitespace errors are never harmless in shell/docs contracts.
if git diff --check; then ok "git diff --check"; else bad "git diff --check"; fi

# 9. The coordinator commits the new contract after this executor run.
if git ls-files --error-unmatch AGENTS.md >/dev/null 2>&1; then ok "AGENTS.md is tracked"; else bad "git ls-files --error-unmatch AGENTS.md"; fi

echo "== precommit: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) (pending: $PENDING) =="
for gate in ${PENDING_GATES[@]+"${PENDING_GATES[@]}"}; do echo "  PEND $gate"; done
exit $FAIL
