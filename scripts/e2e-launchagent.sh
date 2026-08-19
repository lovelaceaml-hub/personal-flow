#!/bin/bash
# End-to-end proof that the daemon works UNDER LAUNCHD, not just under a shell.
#
# Renders a SEPARATE quality-parity LaunchAgent on port 8827 with its own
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

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?

if [[ "${PF_RULE15_MAINTENANCE_APPROVED:-}" != 1 ]] || \
   launchctl print "gui/$(id -u)/$PF_PROD_LABEL" >/dev/null 2>&1; then
  echo "REFUSED: loading a second model daemon needs Anthony's explicit Rule 15 maintenance approval and a booted-out production LaunchAgent" >&2
  exit 3
fi

# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/e2e-state-check" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
mkdir -p -m 700 "$PF_STATE_ROOT"
chmod 700 "$PF_STATE_ROOT"
LABEL="$PF_QP_LABEL"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
VENV_BIN="$PF_VENV_BIN"
PY="$PF_PYTHON"
PORT="$PF_QP_PORT"
DATA_DIR=$(mktemp -d "$PF_STATE_ROOT/e2e.XXXXXX")
BASE="http://127.0.0.1:$PORT"
FAIL=0

pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$DATA_DIR" --port "$PORT" \
  --base-url "$BASE" --label "$LABEL" || exit $?

ok()   { echo "  OK   $1"; }
bad()  { echo "  FAIL $1"; FAIL=1; }

cleanup() {
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  rm -rf "$DATA_DIR"
  echo "Rule 15: restore the production LaunchAgent from its snapshot and verify PID/listener/health before this section may complete."
}
trap cleanup EXIT

echo "== Personal Flow quality-parity e2e (launchd, port $PORT, data $DATA_DIR) =="

if lsof -nP -iTCP:$PORT -sTCP:LISTEN >/dev/null 2>&1; then
  echo "ERROR: port $PORT busy — stop dev-daemon.sh first."
  exit 1
fi

mkdir -p "$DATA_DIR/logs"
[ -x "$VENV_BIN/ffmpeg" ] || { echo "ERROR: ffmpeg shim missing at $VENV_BIN/ffmpeg"; exit 1; }

cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$PY</string><string>-m</string><string>app.main</string></array>
  <key>WorkingDirectory</key><string>$PF_ROOT/daemon</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$VENV_BIN:/usr/bin:/bin</string>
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
curl -fsS "$BASE/api/health" | (cd "$PF_ROOT" && "$PY" -c "$(cat <<'PY'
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
run_dictation "$PF_ROOT/daemon/tests/fixtures/audio/mac-short.wav" "wav" && ok "real dictation (wav)" || bad "wav dictation failed"
run_dictation "$PF_ROOT/bench/synthetic/SYNTHETIC-short.m4a" "m4a" && ok "real dictation (m4a, via ffmpeg)" || bad "m4a dictation failed"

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

# Phase 2. The pairing door, exercised the way a real phone uses it: the Mac issues a code
# on loopback, the "phone" (a forwarded request) trades it for a token, and that token then
# works where it should and nowhere it shouldn't.
PAIR_CODE=$(curl -fsS -X POST "$BASE/api/pairing/code" | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["code"]["code"])')
[ ${#PAIR_CODE} -eq 6 ] && ok "pairing code issued ($PAIR_CODE)" || bad "no pairing code issued"

CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'X-Forwarded-For: 100.64.0.9' \
  -H 'Content-Type: application/json' -d '{"code":"000000","device_name":"wrong"}' "$BASE/api/pairing/claim")
[ "$CODE" = "401" ] && ok "wrong pairing code -> 401" || bad "wrong code accepted ($CODE)"

PHONE_TOKEN=$(curl -fsS -X POST -H 'X-Forwarded-For: 100.64.0.9' -H 'Content-Type: application/json' \
  -d "{\"code\":\"$PAIR_CODE\",\"device_name\":\"e2e phone\"}" "$BASE/api/pairing/claim" \
  | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["token"])')
[ ${#PHONE_TOKEN} -ge 32 ] && ok "phone claimed a token over the proxy" || bad "claim failed"

CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'X-Forwarded-For: 100.64.0.9' \
  -H 'Content-Type: application/json' -d "{\"code\":\"$PAIR_CODE\",\"device_name\":\"again\"}" "$BASE/api/pairing/claim")
[ "$CODE" = "401" ] && ok "a claimed code cannot be reused -> 401" || bad "code was reusable ($CODE)"

CODE=$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 100.64.0.9' \
  -H "X-Device-Token: $PHONE_TOKEN" "$BASE/api/history")
[ "$CODE" = "200" ] && ok "paired phone reads history" || bad "paired phone refused ($CODE)"

# A phone token must NOT be able to mint another token or unpair anything.
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'X-Forwarded-For: 100.64.0.9' \
  -H "X-Device-Token: $PHONE_TOKEN" "$BASE/api/pairing/code")
[ "$CODE" = "401" ] && ok "phone cannot mint a pairing code -> 401" || bad "phone minted a code ($CODE)"

CODE=$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 100.64.0.9' "$BASE/phone")
[ "$CODE" = "200" ] && ok "phone page loads with no token (it has to)" || bad "phone page unreachable ($CODE)"

# A real phone-shaped dictation: m4a, source=web, over the proxy, with the token.
RID=$(uuidgen)
curl -fsS -m 300 -H 'X-Forwarded-For: 100.64.0.9' -H "X-Device-Token: $PHONE_TOKEN" \
  -F "audio=@$PF_ROOT/bench/synthetic/SYNTHETIC-short.m4a" -F "request_id=$RID" -F "source=web" \
  -F "polish_deadline_ms=0" "$BASE/api/dictate" \
  | "$PY" -c 'import json,sys; b=json.load(sys.stdin); assert b["text"].strip(); print("       phone dictation: {}ms total -> {!r}".format(b["timings_ms"]["total"], b["text"][:50]))' \
  && ok "phone dictation over the proxy" || bad "phone dictation failed"

# Revoking must bite immediately.
DEV_ID=$(curl -fsS "$BASE/api/pairing" | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["devices"][-1]["id"])')
curl -fsS -X DELETE "$BASE/api/devices/$DEV_ID" >/dev/null
CODE=$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 100.64.0.9' \
  -H "X-Device-Token: $PHONE_TOKEN" "$BASE/api/history")
[ "$CODE" = "401" ] && ok "revoked phone stops working at once -> 401" || bad "revoked token still works ($CODE)"

# Snippets expand deterministically, and the token never appears in a log line.
curl -fsS -X POST -H 'Content-Type: application/json' \
  -d '{"trigger_phrase":"e2e snippet phrase","expansion":"EXPANDED-VERBATIM"}' "$BASE/api/snippets" >/dev/null \
  && ok "snippet saved" || bad "snippet save failed"
(cd "$PF_ROOT" && "$PY" -c "$(cat <<'PY'
import sys
sys.path.insert(0, "daemon")
from app.vocab import Snippet, apply_snippets
out = apply_snippets("please write e2e snippet phrase here", [Snippet("e2e snippet phrase", "EXPANDED-VERBATIM")])
assert out == "please write EXPANDED-VERBATIM here", out
PY
)") && ok "snippet expansion is deterministic" || bad "snippet expansion wrong"

# Command Mode (Phase 4), through the real long-tier model on the real LaunchAgent.
# A typed instruction: this leg is about the queue stage, the guards and the history
# ordering, and adding ASR would only re-test what run_dictation already proved.
CMD_SELECTION="we need to reschedule the meeting cause half the team is out on friday"
CMD_RID=$(uuidgen)
CMD_BODY=$(curl -fsS -m 300 -F "request_id=$CMD_RID" -F "source=mac" \
  -F "selection_text=$CMD_SELECTION" \
  -F "instruction_text=rewrite this as one short, formal sentence" "$BASE/api/command" || echo '')
echo "$CMD_BODY" | "$PY" -c "$(cat <<'PY'
import json, sys
b = json.load(sys.stdin)
assert b["rewritten_text"].strip(), "empty rewrite"
assert b["command"] == {"slug": "adhoc", "name": "Spoken instruction"}, b["command"]
assert b["unchanged"] is False
print("       command: {}ms -> {!r}".format(b["timings_ms"]["total"], b["rewritten_text"][:60]))
PY
)" && ok "real command rewrite (long tier)" || bad "command rewrite failed"

# THE Phase 4 promise: his original selection is in history beside the rewrite.
CMD_HID=$(echo "$CMD_BODY" | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["history_id"])' 2>/dev/null || echo '')
curl -fsS "$BASE/api/history" | PF_HID="$CMD_HID" PF_SEL="$CMD_SELECTION" "$PY" -c "$(cat <<'PY'
import json, os, sys
row = next(i for i in json.load(sys.stdin)["items"] if i["id"] == int(os.environ["PF_HID"]))
assert row["kind"] == "command", row["kind"]
kinds = {v["kind"]: v["text"] for v in row["variants"]}
assert kinds["command_selection"] == os.environ["PF_SEL"], "the ORIGINAL SELECTION is missing"
assert kinds["command_result"] == row["delivered_text"]
PY
)" && ok "the original selection is stored beside the rewrite" || bad "command history is wrong"

CODE=$(curl -s -o /dev/null -w '%{http_code}' -F "request_id=$(uuidgen)" -F "source=mac" \
  -F "selection_text=   " -F "instruction_text=make this formal" "$BASE/api/command")
[ "$CODE" = "400" ] && ok "a command with nothing selected is refused (400)" || bad "empty selection gave $CODE"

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
run_dictation "$PF_ROOT/daemon/tests/fixtures/audio/mac-short.wav" "post-restart" && ok "dictation works after the restart" || bad "post-restart dictation failed"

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
# "reschedule" and "double booked" are Command Mode's: a selection is Anthony's own text
# and must be no more loggable than a transcript.
if grep -qiE "see you at seven|sounds good|projector|budget numbers|Wednesday|reschedule|half the team" "$DATA_DIR/logs/e2e.log"; then
  bad "TRANSCRIPT TEXT LEAKED INTO THE LOG"
  grep -inE "see you at seven|sounds good|projector|budget numbers|Wednesday|reschedule|half the team" "$DATA_DIR/logs/e2e.log" | head -5
else
  ok "no transcript text in the log"
fi

# Phase 2 privacy rule: a device token is a credential and must never be written down.
# Both the token itself and any pairing code.
# `-e` is load-bearing: a url-safe base64 token can begin with "-", which grep would then
# read as an option. Without it the check died with "grep: Invalid argument" and the ||
# chain reported OK — a leak detector that cannot fail is worse than none.
if grep -qF -e "$PHONE_TOKEN" "$DATA_DIR/logs/e2e.log" || grep -qF -e "$TOKEN" "$DATA_DIR/logs/e2e.log" \
   || grep -qE -e "(^|[^0-9])$PAIR_CODE([^0-9]|$)" "$DATA_DIR/logs/e2e.log"; then
  bad "A DEVICE TOKEN OR PAIRING CODE LEAKED INTO THE LOG"
else
  ok "no tokens or pairing codes in the log"
fi

echo "== e2e: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
