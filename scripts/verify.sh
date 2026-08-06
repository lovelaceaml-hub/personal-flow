#!/bin/bash
# Cumulative verification, run before closing a phase. Everything precommit checks, plus
# the slow tiers that are too expensive per-commit: real model inference on the real
# fixtures, and the full launchd end-to-end.
#
# This is the script that decides whether a phase may be tagged phase-N-good.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FAIL=0

section() { echo; echo "### $1"; }

section "smoke (cross-session integrity)"
bash scripts/smoke.sh || FAIL=1

section "precommit (fast gates)"
bash scripts/precommit.sh || FAIL=1

section "real inference on the real fixtures (slow tier)"
if (cd daemon && HF_HUB_OFFLINE=1 PATH="$ROOT/daemon/.venv/bin:$PATH" \
      .venv/bin/python -m pytest -q -m slow); then
  echo "  OK   slow tier"
else
  echo "  FAIL slow tier"; FAIL=1
fi

section "end-to-end under launchd"
bash scripts/e2e-launchagent.sh || FAIL=1

echo
echo "===================================================="
echo " cumulative verification: $([ $FAIL -eq 0 ] && echo GREEN || echo RED)"
echo "===================================================="
exit $FAIL
