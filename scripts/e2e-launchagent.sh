#!/bin/bash
# End-to-end proof that the daemon works UNDER LAUNCHD, not just under a shell.
#
# Renders a SEPARATE LaunchAgent (com.anthony.personal-flow.e2e) on port 8826 with its own
# temp data directory, so this never touches the live daemon, the live port, or Anthony's
# real history. Every step is checked exactly the way PLAN.md specifies:
#
#   bootstrap -> PID stable across a resample (the 8,000-restart lesson)
#             -> health shows pinned revisions + the real resolved ffmpeg path
#             -> real inference on a WAV *and* an m4a
#             -> token 401/200
#             -> kill the daemon, verify launchd restarts it and the queue recovers
#             -> grep stderr for tracebacks
#             -> bootout
#
# Run: scripts/e2e-launchagent.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.anthony.personal-flow.e2e"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
VENV="$ROOT/daemon/.venv"
PY="$VENV/bin/python"
PORT=8826
DATA_DIR=$(mktemp -d /tmp/personal-flow-e2e.XXXXXX)
BASE="http://127.0.0.1:$PORT"
FAIL=0

ok()   { echo "  OK   $1"; }
bad()  { echo "  FAIL $1"; FAIL=1; }

cleanup() {
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  rm -rf "$DATA_DIR"
}
trap cleanup EXIT

echo "== Personal Flow e2e (launchd, port $PORT, data $DATA_DIR) =="

if lsof -nP -iTCP:$PORT -sTCP:LISTEN >/dev/null 2>&1; then
  echo "ERROR: port $PORT busy — stop dev-daemon.sh first."
  exit 1
fi

mkdir -p "$DATA_DIR/logs"
ln -sf "$("$PY" -c 'import imageio_ffmpeg,sys; sys.stdout.write(imageio_ffmpeg.get_ffmpeg_exe())')" "$VENV/bin/ffmpeg"

cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$PY</string><string>-m</string><string>app.main</string></array>
  <key>WorkingDirectory</key><string>$ROOT/daemon</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$VENV/bin:/usr/bin:/bin</string>
    <key>HF_HUB_OFFLINE</key><string>1</string>
    <key>PYTHONUNBUFFERED</key><string>1</string>
    <key>PF_DATA_DIR</key><string>$DATA_DIR</string>
    <key>PF_PORT</key><string>$PORT</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>StandardOutPath</key><string>$DATA_DIR/logs/e2e.log</string>
  <key>StandardErrorPath</key><string>$DATA_DIR/logs/e2e.log</string>
</dict>
</plist>
PLISTEOF
plutil -lint "$PLIST" >/dev/null && ok "plist lints"

# bootout is asynchronous — bootstrapping too soon fails with "5: Input/output error".
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
for _ in $(seq 1 40); do
  launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || break
  sleep 0.25
done
launchctl bootstrap "gui/$(id -u)" "$PLIST" && ok "bootstrapped"

echo -n "  waiting for health"
for _ in $(seq 1 90); do
  curl -fsS -m 3 "$BASE/api/health" >/dev/null 2>&1 && break
  echo -n "."; sleep 1
done
echo
curl -fsS -m 5 "$BASE/api/health" >/dev/null 2>&1 && ok "health answers" || { bad "health never answered"; tail -40 "$DATA_DIR/logs/e2e.log"; exit 1; }

# PID stability across a resample.
PID1=$(launchctl print "gui/$(id -u)/$LABEL" | awk '/pid =/{print $3; exit}')
sleep 6
PID2=$(launchctl print "gui/$(id -u)/$LABEL" | awk '/pid =/{print $3; exit}')
[ -n "$PID1" ] && [ "$PID1" = "$PID2" ] && ok "PID stable ($PID1)" || bad "restart loop ($PID1 -> $PID2)"

# Health content: pinned revisions match the code registry, ffmpeg resolves to a real file.
# `python -` would consume the pipe as its script; the script goes in via -c instead.
curl -fsS "$BASE/api/health" | (cd "$ROOT" && "$PY" -c "$(cat <<'PY'
import json, sys, pathlib
sys.path.insert(0, "daemon")
from app.models import MODELS
h = json.load(sys.stdin)
assert h["ffmpeg"]["exists"], f"ffmpeg missing: {h['ffmpeg']}"
assert pathlib.Path(h["ffmpeg"]["path"]).exists()
for key, (repo, sha) in MODELS.items():
    entry = h["models"][key]
    assert entry["revision"] == sha, f"{key} revision drift"
    assert entry["present"], f"{key} not downloaded"
print(f"       ffmpeg: {h['ffmpeg']['path']}")
PY
)") && ok "health: pins match registry, ffmpeg resolves" || bad "health content wrong"

# Real inference: a WAV and an m4a, through the whole queue+model path.
run_dictation() {
  local file="$1" label="$2"
  local rid; rid=$(uuidgen)
  local body; body=$(curl -fsS -m 300 -F "audio=@$file" -F "request_id=$rid" -F "source=mac" "$BASE/api/dictate")
  echo "$body" | PF_LABEL="$label" "$PY" -c "$(cat <<'PY'
import json, os, sys
b = json.load(sys.stdin)
assert b["text"].strip(), "empty transcript"
assert b["asr_model"], "no asr model reported"
t = b["timings_ms"]
print("       {}: {}ms asr, {}ms total, polished={} -> {!r}".format(
    os.environ["PF_LABEL"], t["asr"], t["total"], b["polished"], b["text"][:60]))
PY
)"
}
run_dictation "$ROOT/daemon/tests/fixtures/audio/mac-short.wav" "wav" && ok "real dictation (wav)" || bad "wav dictation failed"
run_dictation "$ROOT/bench/synthetic/SYNTHETIC-short.m4a" "m4a" && ok "real dictation (m4a, via ffmpeg)" || bad "m4a dictation failed"

# Auth: a forwarded request (as tailscale serve sends) must be rejected without a token.
CODE=$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 100.64.0.9' "$BASE/api/settings")
[ "$CODE" = "401" ] && ok "forwarded request without a token -> 401" || bad "expected 401, got $CODE"

TOKEN="e2e-token-$$"
"$PY" - "$DATA_DIR" "$TOKEN" <<'PY'
import hashlib, sqlite3, sys, time
db = sqlite3.connect(f"{sys.argv[1]}/personal-flow.db")
db.execute("INSERT INTO devices(name, token_hash, created_at) VALUES (?,?,?)",
           ("e2e", hashlib.sha256(sys.argv[2].encode()).hexdigest(), time.time()))
db.commit()
PY
CODE=$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 100.64.0.9' -H "X-Device-Token: $TOKEN" "$BASE/api/settings")
[ "$CODE" = "200" ] && ok "forwarded request with a paired token -> 200" || bad "expected 200, got $CODE"

CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/settings")
[ "$CODE" = "200" ] && ok "loopback stays exempt" || bad "loopback rejected ($CODE)"

# Crash recovery: kill -9 the daemon and prove launchd brings it back and it still serves.
kill -9 "$PID2" 2>/dev/null
sleep 8
for _ in $(seq 1 60); do
  curl -fsS -m 3 "$BASE/api/health" >/dev/null 2>&1 && break
  sleep 1
done
PID3=$(launchctl print "gui/$(id -u)/$LABEL" | awk '/pid =/{print $3; exit}')
if [ -n "$PID3" ] && [ "$PID3" != "$PID2" ] && curl -fsS -m 5 "$BASE/api/health" >/dev/null; then
  ok "kill -9 -> launchd restarted it (pid $PID2 -> $PID3)"
else
  bad "daemon did not come back after kill -9"
fi
run_dictation "$ROOT/daemon/tests/fixtures/audio/mac-short.wav" "post-restart" && ok "dictation works after the restart" || bad "post-restart dictation failed"

# History survived the restart — the queue and history are on disk, not in memory.
COUNT=$(curl -fsS "$BASE/api/history" | "$PY" -c 'import json,sys; print(len(json.load(sys.stdin)["items"]))' )
[ "$COUNT" -ge 3 ] && ok "history survived the restart ($COUNT dictations)" || bad "history lost (found $COUNT)"

# Nothing may have thrown. A traceback in the log means an unhandled path.
if grep -q "Traceback" "$DATA_DIR/logs/e2e.log"; then
  bad "traceback in the daemon log:"
  grep -A6 "Traceback" "$DATA_DIR/logs/e2e.log" | head -30
else
  ok "no tracebacks in the daemon log"
fi

# Logs must never contain transcript text (privacy rule). Checks every content word from
# the fixtures this run dictated, not one phrase — a single hardcoded string would let a
# leak of any other dictation through while still reporting green.
if grep -qiE "see you at seven|sounds good|projector|budget numbers|Wednesday" "$DATA_DIR/logs/e2e.log"; then
  bad "TRANSCRIPT TEXT LEAKED INTO THE LOG"
  grep -inE "see you at seven|sounds good|projector|budget numbers|Wednesday" "$DATA_DIR/logs/e2e.log" | head -5
else
  ok "no transcript text in the log"
fi

echo "== e2e: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
