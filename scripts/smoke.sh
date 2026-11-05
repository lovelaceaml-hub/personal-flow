#!/bin/bash
# Cross-session integrity gate. Every fresh build session runs this FIRST.
# Red smoke => fixing it IS the first task; no feature work on a red smoke.
# Phase-aware: checks grow as phases land (daemon checks activate in Phase 1).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
FAIL=0
say_ok()   { echo "  OK   $1"; }
say_fail() { echo "  FAIL $1"; FAIL=1; }

echo "== Personal Flow smoke =="

# 1. Repo state
if [ -z "$(git status --porcelain)" ]; then say_ok "working tree clean"; else say_fail "working tree NOT clean — commit or explain before working"; fi
BRANCH=$(git rev-parse --abbrev-ref HEAD)
echo "  --   branch: $BRANCH; last good tag: $(git describe --tags --match 'phase-*-good' --abbrev=0 2>/dev/null || echo '<none yet>')"

# 2. Venv + pinned models resolve offline
if [ -x daemon/.venv/bin/python ]; then
  if HF_HUB_OFFLINE=1 daemon/.venv/bin/python - <<'PY' >/dev/null 2>&1
import sys; sys.path.insert(0, "daemon")
from huggingface_hub import snapshot_download
from app.models import MODELS
for repo, sha in MODELS.values():
    snapshot_download(repo, revision=sha, local_files_only=True)
PY
  then say_ok "all pinned models resolve offline"; else say_fail "pinned models do NOT resolve offline (run scripts/fetch-models.sh)"; fi
else
  say_fail "daemon/.venv missing"
fi

# 3. ffmpeg shim
if [ -x daemon/.venv/bin/ffmpeg ]; then say_ok "ffmpeg shim present"; else say_fail "ffmpeg shim missing (symlink daemon/.venv/bin/ffmpeg)"; fi

# 4. Privacy: nothing sensitive tracked
if git ls-files | grep -qE '(^data/|\.db$|\.sqlite|probe\.wav|spike-log|\.mobileprovision$|\.p12$|^ios/\.build-(sim|device)/|/DerivedData/)'; then
  say_fail "sensitive file or build output tracked in git!"
else say_ok "no sensitive files tracked"; fi

# 5. Swift side (Phase >= 0B) — the cross-language contract canon and the pure keyboard
#    logic. Fast, no simulator, no device: these are the tests that must never go red.
if [ -d shared/PersonalFlowContracts ]; then
  if (cd shared/PersonalFlowContracts && pf_swift PersonalFlowContracts test) >/dev/null 2>&1; then
    say_ok "Swift contract tests pass (golden fixtures still match)"
  else say_fail "Swift contract tests FAIL — Swift has drifted from contracts/fixtures/"; fi
fi
if [ -d ios/KeyboardCore ]; then
  if (cd ios/KeyboardCore && pf_swift KeyboardCore test) >/dev/null 2>&1; then
    say_ok "KeyboardCore tests pass (insert policy, layout, typing rules)"
  else say_fail "KeyboardCore tests FAIL"; fi
fi
# Phase >= 3: the container app's pure logic — credentials, endpoint, spool, HTTP client
# against a stub, and the recording format the daemon's hot path depends on.
if [ -d ios/AppCore ]; then
  if (cd ios/AppCore && pf_swift AppCore test) >/dev/null 2>&1; then
    say_ok "AppCore tests pass (credentials, spool, client, audio format)"
  else say_fail "AppCore tests FAIL"; fi
fi
# Phase >= 1: the Mac app's pure logic — state machine, clipboard policy, contract decoding.
if [ -d mac-app ]; then
  if (cd mac-app && pf_swift mac-app test) >/dev/null 2>&1; then
    say_ok "Mac app tests pass (state machine, clipboard policy, contracts)"
  else say_fail "Mac app tests FAIL"; fi
fi
# Phase >= 1: the daemon's fast, model-free tier. Red here means the queue, the
# deterministic passes, or the API contract has drifted.
if [ -x daemon/.venv/bin/python ]; then
  if (cd daemon && .venv/bin/python -m pytest -q -m "not slow") >/tmp/pf-smoke-pytest.log 2>&1; then
    say_ok "daemon tests pass ($(grep -Eo '[0-9]+ passed' /tmp/pf-smoke-pytest.log | tail -1))"
  else say_fail "daemon tests FAIL — see /tmp/pf-smoke-pytest.log"; fi
fi

# 6. iOS project integrity (Phase >= 0B). The pbxproj is frozen; if it stops parsing or the
#    scheme disappears, every later iOS phase is blocked.
if [ -f ios/PersonalFlow.xcodeproj/project.pbxproj ]; then
  if plutil -lint ios/PersonalFlow.xcodeproj/project.pbxproj >/dev/null 2>&1 \
     && xcodebuild -list -project ios/PersonalFlow.xcodeproj 2>/dev/null | grep -q PersonalFlowKeyboard; then
    say_ok "iOS project parses; both targets present"
  else say_fail "ios/PersonalFlow.xcodeproj is damaged or a target is missing"; fi
  # Signing lives ONLY in the xcconfig — a team id appearing in the pbxproj means someone
  # edited the frozen project in Xcode's UI.
  if grep -q "DEVELOPMENT_TEAM" ios/PersonalFlow.xcodeproj/project.pbxproj; then
    say_fail "DEVELOPMENT_TEAM leaked into the pbxproj — signing belongs in ios/Config/Shared.xcconfig"
  else say_ok "pbxproj still free of signing settings"; fi
fi

# 7. Daemon (Phase >= 1 only — activates when the LaunchAgent exists)
if launchctl print "gui/$(id -u)/com.anthony.personal-flow" >/dev/null 2>&1; then
  OWNER=$(lsof -nP -iTCP:8825 -sTCP:LISTEN 2>/dev/null | tail -1 | awk '{print $1}')
  PID1=$(launchctl print "gui/$(id -u)/com.anthony.personal-flow" 2>/dev/null | awk '/pid =/{print $3; exit}')
  sleep 3
  PID2=$(launchctl print "gui/$(id -u)/com.anthony.personal-flow" 2>/dev/null | awk '/pid =/{print $3; exit}')
  [ -n "$PID1" ] && [ "$PID1" = "$PID2" ] && say_ok "daemon PID stable ($PID1)" || say_fail "daemon PID unstable/missing ($PID1 -> $PID2) — restart loop?"
  if curl -fsS -m 10 http://127.0.0.1:8825/api/health >/dev/null 2>&1; then
    say_ok "health endpoint answers"
    # One real dictation POST proves models+queue+ffmpeg in one shot.
    RESP=$(curl -fsS -m 120 -F "audio=@daemon/tests/fixtures/audio/mac-short.wav" -F "request_id=$(uuidgen)" -F "source=mac" http://127.0.0.1:8825/api/dictate 2>/dev/null)
    if echo "$RESP" | grep -q '"text"'; then
      say_ok "real dictation round-trip: $(echo "$RESP" | sed -n 's/.*"total": *\([0-9]*\).*/\1ms total/p')"
    else say_fail "dictation POST failed: $RESP"; fi
    # The models the daemon actually resolved must be the ones pinned in code.
    if curl -fsS -m 10 http://127.0.0.1:8825/api/health | daemon/.venv/bin/python -c '
import json, sys
sys.path.insert(0, "daemon")
from app.models import MODELS
h = json.load(sys.stdin)
for key, (repo, sha) in MODELS.items():
    assert h["models"][key]["revision"] == sha, key
assert h["ffmpeg"]["exists"], "ffmpeg"
' 2>/dev/null; then
      say_ok "health revisions match the code registry; ffmpeg resolves"
    else say_fail "health revisions or ffmpeg path do not match the registry"; fi
  else say_fail "health endpoint not answering on 8825"; fi
else
  echo "  --   daemon LaunchAgent not installed yet (expected before Phase 1 close) — daemon checks skipped"
fi

# 8. Phone door (Phase >= 2). The daemon must be reachable from the tailnet AND shut to
#    anything without a token. Both halves matter: a share that stopped working means no
#    phone dictation, and a share that answers without a token would be a hole.
PHONE_URL=$(curl -fsS -m 8 http://127.0.0.1:8825/api/pairing 2>/dev/null \
  | daemon/.venv/bin/python -c 'import json,sys; print((json.load(sys.stdin)["serve"] or {}).get("url") or "")' 2>/dev/null)
if [ -n "$PHONE_URL" ]; then
  BASE_URL=${PHONE_URL%/phone}
  [ "$(curl -s -o /dev/null -w '%{http_code}' -m 15 "$PHONE_URL")" = "200" ] \
    && say_ok "phone page reachable over the tailnet" \
    || say_fail "phone page NOT reachable at $PHONE_URL"
  [ "$(curl -s -o /dev/null -w '%{http_code}' -m 15 "$BASE_URL/api/history")" = "401" ] \
    && say_ok "tailnet requests without a token are refused (401)" \
    || say_fail "the tailnet door is OPEN without a token — check require_device"
  # The loopback-only routes, checked through the REAL proxy rather than a hand-set header:
  # these are what stop a phone minting itself another token or unpairing his other devices.
  [ "$(curl -s -o /dev/null -w '%{http_code}' -m 15 "$BASE_URL/api/pairing")" = "401" ] \
    && say_ok "pairing management is refused over the tailnet (401)" \
    || say_fail "pairing management answered over the tailnet — check require_local"
else
  echo "  --   tailscale serve not set up yet (run scripts/serve-phone.sh) — phone checks skipped"
fi

echo "== smoke: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
