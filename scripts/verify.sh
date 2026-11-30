#!/bin/bash
# Cumulative verification gate for Personal Flow v2.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FAIL=0

echo "### smoke + precommit + codesign"
bash "$ROOT/scripts/smoke.sh" || FAIL=1

echo
echo "===================================================="
echo " cumulative verification: $([ $FAIL -eq 0 ] && echo GREEN || echo RED)"
echo "===================================================="
exit $FAIL
