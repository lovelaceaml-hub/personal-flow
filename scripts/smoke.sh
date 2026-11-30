#!/bin/bash
# Cross-session integrity gate for Personal Flow v2.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FAIL=0

echo "== Personal Flow smoke =="

bash "$ROOT/scripts/precommit.sh" || FAIL=1

if [ -d "/Applications/Personal Flow.app" ]; then
  if codesign --verify --deep --strict "/Applications/Personal Flow.app" >/dev/null 2>&1; then
    echo "  OK   /Applications/Personal Flow.app codesign valid"
  else
    echo "  FAIL /Applications/Personal Flow.app codesign invalid"
    FAIL=1
  fi
else
  echo "  --   /Applications/Personal Flow.app not installed yet (run scripts/build-macapp.sh)"
fi

echo "== smoke: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
