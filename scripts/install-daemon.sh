#!/bin/bash
# Install (or reinstall) the Personal Flow daemon as a user LaunchAgent on port 8825.
#
# Everything here is idempotent: run it as often as you like. It re-verifies the two
# Phase 0A findings that break the daemon under launchd if they regress —
#   1. the ffmpeg shim (pip does not create it; parakeet-mlx shells out to `ffmpeg`)
#   2. that the pinned models resolve with HF_HUB_OFFLINE=1
# — and refuses to install if port 8825 is held by something that is not us.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
if [[ "$PF_ROOT" == */.worktrees/* ]]; then
  pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/install-check" --port "$PF_QP_PORT" \
    --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
fi
if [[ "${PF_PRODUCTION_CUTOVER:-}" != 1 || "$PF_ROOT" == */.worktrees/* ]]; then
  echo "REFUSED: this mutates production (LaunchAgent 8825 / Serve 8444 / /Applications/Personal Flow.app); only Step 15A's cutover may run it, with PF_PRODUCTION_CUTOVER=1 from the canonical root checkout" >&2
  exit 3
fi
ROOT="$PF_ROOT"
LABEL="com.anthony.personal-flow"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
VENV="$ROOT/daemon/.venv"
PY="$VENV/bin/python"
DATA_DIR="${PF_DATA_DIR:-$HOME/.personal-flow}"
PORT=8825 # PROD cutover target

echo "== Personal Flow daemon install =="

[ -x "$PY" ] || { echo "ERROR: $PY missing. Create the venv first."; exit 1; }

# 1. Port hygiene. Only launchd may own 8825; anything else is a mistake we must not paper over.
OWNER_PID=$(lsof -nP -iTCP:$PORT -sTCP:LISTEN -t 2>/dev/null | head -1 || true)
if [ -n "$OWNER_PID" ]; then
  if launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null | grep -q "pid = $OWNER_PID"; then
    echo "  port $PORT held by our own daemon (pid $OWNER_PID) — will be replaced"
  else
    echo "ERROR: port $PORT is held by pid $OWNER_PID, which is not our LaunchAgent:"
    ps -p "$OWNER_PID" -o pid,comm= || true
    exit 1
  fi
fi

# 2. ffmpeg shim. imageio-ffmpeg ships a versioned binary name, so shutil.which("ffmpeg")
#    never finds it without this symlink (bench/RESULTS-0A.md finding 1).
FFMPEG_BIN=$("$PY" - <<'PY'
import imageio_ffmpeg, sys
sys.stdout.write(imageio_ffmpeg.get_ffmpeg_exe())
PY
)
ln -sf "$FFMPEG_BIN" "$VENV/bin/ffmpeg"
echo "  ffmpeg shim -> $("$VENV/bin/ffmpeg" -version 2>/dev/null | head -1)"

# 3. Pinned models resolve offline.
HF_HUB_OFFLINE=1 "$PY" - <<'PY'
import sys
sys.path.insert(0, "daemon")
from huggingface_hub import snapshot_download
from app.models import MODELS
for key, (repo, sha) in MODELS.items():
    snapshot_download(repo, revision=sha, local_files_only=True)
print("  all pinned models resolve offline")
PY

mkdir -p "$DATA_DIR/logs" "$DATA_DIR/recordings" "$HOME/Library/LaunchAgents"

# 4. Render the plist with ABSOLUTE paths and a minimal environment. The daemon inherits
#    almost nothing from a login shell, which is why the PATH below is explicit.
cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PY</string>
    <string>-m</string>
    <string>app.main</string>
  </array>
  <key>WorkingDirectory</key><string>$ROOT/daemon</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$VENV/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>HF_HUB_OFFLINE</key><string>1</string>
    <key>PYTHONUNBUFFERED</key><string>1</string>
    <key>PF_DATA_DIR</key><string>$DATA_DIR</string>
    <key>TOKENIZERS_PARALLELISM</key><string>false</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <!-- The daemon deliberately exits when an ASR job wedges; launchd restarting it is the
       recovery path. ThrottleInterval keeps a genuine crash-loop from spinning thousands
       of times a minute. -->
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$DATA_DIR/logs/daemon.log</string>
  <key>StandardErrorPath</key><string>$DATA_DIR/logs/daemon.log</string>
</dict>
</plist>
PLISTEOF
plutil -lint "$PLIST" >/dev/null

# bootout is asynchronous: bootstrapping again before the old job has fully gone gives
# "Bootstrap failed: 5: Input/output error". Wait for it to actually disappear.
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
for _ in $(seq 1 40); do
  launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || break
  sleep 0.25
done
launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl enable "gui/$(id -u)/$LABEL" 2>/dev/null || true

# 5. Prove it actually answers before claiming success.
echo -n "  waiting for health"
for _ in $(seq 1 60); do
  if curl -fsS -m 3 "http://127.0.0.1:$PORT/api/health" >/dev/null 2>&1; then
    echo " — up"
    break
  fi
  echo -n "."
  sleep 1
done

if ! curl -fsS -m 5 "http://127.0.0.1:$PORT/api/health" >/dev/null 2>&1; then
  echo
  echo "ERROR: the daemon did not come up. Last log lines:"
  tail -30 "$DATA_DIR/logs/daemon.log" 2>/dev/null || true
  exit 1
fi

# 6. PID stability — the 8,000-restart lesson. A daemon that answers once but is being
#    respawned every second is broken, not installed.
PID1=$(launchctl print "gui/$(id -u)/$LABEL" | awk '/pid =/{print $3; exit}')
sleep 5
PID2=$(launchctl print "gui/$(id -u)/$LABEL" | awk '/pid =/{print $3; exit}')
if [ "$PID1" != "$PID2" ]; then
  echo "ERROR: restart loop detected ($PID1 -> $PID2). Log:"
  tail -30 "$DATA_DIR/logs/daemon.log"
  exit 1
fi

echo "  daemon running, pid $PID1, stable"
# `python -` reads its SCRIPT from stdin, so it cannot also read piped data there.
# The script goes in as a -c argument and stdin stays free for curl's output.
curl -fsS "http://127.0.0.1:$PORT/api/health" | "$PY" -c "$(cat <<'PY'
import json, sys
h = json.load(sys.stdin)
print("  health: ok={} ffmpeg={}".format(h["ok"], h["ffmpeg"]["path"]))
for key, m in h["models"].items():
    print("    {:14} {}  present={}".format(key, m["revision"][:12], m["present"]))
PY
)"
echo "== installed: http://127.0.0.1:$PORT/ =="
