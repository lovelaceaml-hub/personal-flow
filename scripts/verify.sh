#!/bin/bash
# Cumulative verification, run before closing a phase. Everything precommit checks, plus
# the slow tiers that are too expensive per-commit: real model inference on the real
# fixtures, and the full launchd end-to-end.
#
# This is the script that decides whether a phase may be tagged phase-N-good.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/verify" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
cd "$PF_ROOT"
FAIL=0
RULE15_SKIPPED=0

section() { echo; echo "### $1"; }

section "smoke (cross-session integrity)"
bash scripts/smoke.sh || FAIL=1

section "precommit (fast gates)"
bash scripts/precommit.sh || FAIL=1

RULE15_READY=0
if [[ "${PF_RULE15_MAINTENANCE_APPROVED:-}" == 1 ]] && \
   ! launchctl print "gui/$(id -u)/$PF_PROD_LABEL" >/dev/null 2>&1; then
  RULE15_READY=1
fi

section "real inference on the real fixtures (slow tier)"
if [[ "$RULE15_READY" -eq 1 ]]; then
  if (cd daemon && HF_HUB_OFFLINE=1 PATH="$PF_VENV_BIN:$PATH" \
        "$PF_PYTHON" -m pytest -q -m slow); then
    echo "  OK   slow tier"
  else
    echo "  FAIL slow tier"; FAIL=1
  fi
else
  echo "  PEND slow tier — Rule 15 maintenance approval and booted-out production agent required"
  RULE15_SKIPPED=1
fi

section "end-to-end under launchd"
if [[ "$RULE15_READY" -eq 1 ]]; then
  bash scripts/e2e-launchagent.sh || FAIL=1
else
  echo "  PEND e2e under launchd — Rule 15 maintenance approval and booted-out production agent required"
  RULE15_SKIPPED=1
fi

echo
echo "===================================================="
if [[ "$RULE15_SKIPPED" -eq 1 ]]; then
  echo " cumulative verification: PENDING (Rule 15 tiers not run)"
  echo "===================================================="
  exit 2
fi
echo "Rule 15: restore the production LaunchAgent from its snapshot and verify PID/listener/health before this section may complete."
echo " cumulative verification: $([ $FAIL -eq 0 ] && echo GREEN || echo RED)"
echo "===================================================="
exit $FAIL
