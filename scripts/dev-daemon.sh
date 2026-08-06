#!/bin/bash
# Run the daemon in the foreground for development: port 8826, data dir ~/.personal-flow-dev.
#
# PLAN.md port hygiene: "dev only via dev-daemon.sh (8826, ~/.personal-flow-dev), nothing
# but launchd binds 8825". This script cannot touch the live database or the live port,
# so a development run can never lose a real dictation. Ctrl-C to stop.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/daemon"

export PF_DEV=1
export PF_DATA_DIR="${PF_DATA_DIR:-$HOME/.personal-flow-dev}"
export HF_HUB_OFFLINE=1
export PATH="$ROOT/daemon/.venv/bin:$PATH"

if lsof -nP -iTCP:8826 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "ERROR: port 8826 is already in use:"
  lsof -nP -iTCP:8826 -sTCP:LISTEN
  exit 1
fi

echo "dev daemon: http://127.0.0.1:8826/   data: $PF_DATA_DIR"
exec .venv/bin/python -m app.main
