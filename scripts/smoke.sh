#!/bin/bash
# Cross-session integrity gate. Every fresh build session runs this FIRST.
# Red smoke => fixing it IS the first task; no feature work on a red smoke.
# Phase-aware: checks grow as phases land (daemon checks activate in Phase 1).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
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
if git ls-files | grep -qE '(^data/|\.db$|\.sqlite|probe\.wav|spike-log|\.mobileprovision$|\.p12$)'; then
  say_fail "sensitive file tracked in git!"
else say_ok "no sensitive files tracked"; fi

# 5. Swift side (Phase >= 0B) — the cross-language contract canon and the pure keyboard
#    logic. Fast, no simulator, no device: these are the tests that must never go red.
if [ -d shared/PersonalFlowContracts ]; then
  if (cd shared/PersonalFlowContracts && swift test) >/dev/null 2>&1; then
    say_ok "Swift contract tests pass (golden fixtures still match)"
  else say_fail "Swift contract tests FAIL — Swift has drifted from contracts/fixtures/"; fi
fi
if [ -d ios/KeyboardCore ]; then
  if (cd ios/KeyboardCore && swift test) >/dev/null 2>&1; then
    say_ok "KeyboardCore tests pass (auto-insert policy + layout)"
  else say_fail "KeyboardCore tests FAIL"; fi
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
    RESP=$(curl -fsS -m 30 -F "audio=@bench/synthetic/SYNTHETIC-short.wav" -F "request_id=$(uuidgen)" -F "source=mac" http://127.0.0.1:8825/api/dictate 2>/dev/null)
    echo "$RESP" | grep -q '"text"' && say_ok "real dictation round-trip" || say_fail "dictation POST failed: $RESP"
  else say_fail "health endpoint not answering on 8825"; fi
else
  echo "  --   daemon LaunchAgent not installed yet (expected before Phase 1 close) — daemon checks skipped"
fi

echo "== smoke: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
