#!/bin/bash
# Run the daemon in the foreground for quality-parity development: port 8827, isolated state.
#
# Plan port hygiene: dev only via this script (8827, isolated state), nothing but launchd
# binds 8825. This script cannot touch the live database or the live port,
# so a development run can never lose a real dictation. Ctrl-C to stop.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
export PF_PORT="${PF_PORT:-$PF_QP_PORT}"
export PF_DATA_DIR="${PF_DATA_DIR:-$PF_STATE_ROOT/daemon}"
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_DATA_DIR" --port "$PF_PORT" \
  --base-url "http://127.0.0.1:$PF_PORT" --label "$PF_QP_LABEL" || exit $?
mkdir -p -m 700 "$PF_DATA_DIR"
chmod 700 "$PF_DATA_DIR"
cd "$PF_ROOT/daemon"

unset PF_DEV
export HF_HUB_OFFLINE=1
export PATH="$PF_VENV_BIN:$PATH"

if lsof -nP -iTCP:"$PF_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "ERROR: port $PF_PORT is already in use:"
  lsof -nP -iTCP:"$PF_PORT" -sTCP:LISTEN
  exit 1
fi

echo "dev daemon: http://127.0.0.1:$PF_PORT/   data: $PF_DATA_DIR"
exec "$PF_PYTHON" -m app.main
