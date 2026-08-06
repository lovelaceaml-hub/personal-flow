#!/bin/bash
# Fast gate for every pushed commit. Target: well under a minute.
#
# PLAN.md: "every pushed commit green via precommit.sh (fast pytest tier + swift build/test
# where changed + plutil -lint + contracts test + no-framework grep on daemon/web + the
# real smoke-dictate whenever daemon/app changed in later phases — the 'never break
# Phase 1' tripwire)".
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
FAIL=0
ok()  { echo "  OK   $1"; }
bad() { echo "  FAIL $1"; FAIL=1; }

CHANGED=$(git diff --name-only HEAD 2>/dev/null; git diff --cached --name-only 2>/dev/null)
changed_in() { echo "$CHANGED" | grep -q "^$1" && return 0 || return 1; }

echo "== precommit =="

# 1. Fast pytest tier (model-free).
if (cd daemon && .venv/bin/python -m pytest -q -m "not slow" >/tmp/pf-pytest.log 2>&1); then
  ok "pytest fast tier ($(grep -Eo '[0-9]+ passed' /tmp/pf-pytest.log | tail -1))"
else
  bad "pytest fast tier"; tail -25 /tmp/pf-pytest.log
fi

# 2. Swift: the contract canon and both app packages.
for pkg in shared/PersonalFlowContracts ios/KeyboardCore ios/AppCore mac-app; do
  [ -d "$pkg" ] || continue
  name="$(basename "$pkg")"
  if (cd "$pkg" && pf_swift "$name" build >/dev/null 2>&1 \
        && pf_swift "$name" test >/tmp/pf-swift.log 2>&1); then
    ok "swift test: $pkg"
  else
    bad "swift test: $pkg"; tail -20 /tmp/pf-swift.log
  fi
done

# 3. plists lint.
for plist in ios/PersonalFlow.xcodeproj/project.pbxproj "$HOME/Library/LaunchAgents/com.anthony.personal-flow.plist"; do
  [ -f "$plist" ] || continue
  plutil -lint "$plist" >/dev/null 2>&1 && ok "plutil: $(basename "$plist")" || bad "plutil: $plist"
done

# 4. No web framework may creep into the vanilla UI.
if ls daemon/web/package.json >/dev/null 2>&1 || grep -rqiE '\b(react|vite|tailwind|webpack)\b' daemon/web 2>/dev/null; then
  bad "a build step or framework appeared in daemon/web — that goes back to Anthony first"
else
  ok "daemon/web is still framework-free"
fi

# 5. Privacy: nothing sensitive may be tracked.
if git ls-files | grep -qE '(^data/|\.db$|\.sqlite|\.mobileprovision$|\.p12$|probe\.wav|spike-log)'; then
  bad "a sensitive file is tracked in git"
else
  ok "no sensitive files tracked"
fi

# 6. The "never break Phase 1" tripwire: if the daemon changed, prove a REAL dictation
#    still works against the installed daemon before this commit can be pushed.
if changed_in "daemon/app"; then
  if curl -fsS -m 5 http://127.0.0.1:8825/api/health >/dev/null 2>&1; then
    RESP=$(curl -fsS -m 120 -F "audio=@daemon/tests/fixtures/audio/mac-short.wav" \
                 -F "request_id=$(uuidgen)" -F "source=mac" \
                 http://127.0.0.1:8825/api/dictate 2>/dev/null)
    echo "$RESP" | grep -q '"text"' && ok "smoke dictate against the live daemon" \
      || bad "smoke dictate FAILED after a daemon/app change: $RESP"
  else
    bad "daemon/app changed but the live daemon is not answering — install it and re-run"
  fi
fi

echo "== precommit: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
