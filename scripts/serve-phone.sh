#!/bin/bash
# Publish the daemon to Anthony's tailnet so his iPhone can reach it — and nothing else can.
#
#   tailscale serve --bg --https=8444 http://127.0.0.1:8825
#
# What that does and does not do:
#   - `serve` (NOT `funnel`) is tailnet-only. Nothing is exposed to the internet.
#   - the daemon still binds 127.0.0.1 only; tailscale terminates TLS and proxies to it.
#   - `--bg` persists in tailscaled's state, so it survives reboots.
#
# Port 8444 is the plan's reservation: 443 is personal-plaud, 8443 is the-room, 10000 is
# taken. This script refuses to touch a port that is already serving something else.
#
# Run it once. It is idempotent, and `--off` undoes it.
set -euo pipefail

PORT=8444
TARGET_PORT=8825
TARGET="http://127.0.0.1:$TARGET_PORT"

TS=""
for candidate in "$HOME/.local/bin/tailscale" "/Applications/Tailscale.app/Contents/MacOS/Tailscale" "$(command -v tailscale || true)"; do
  [ -n "$candidate" ] && [ -x "$candidate" ] && { TS="$candidate"; break; }
done
[ -n "$TS" ] || { echo "ERROR: can't find the tailscale command."; exit 1; }

if [ "${1:-}" = "--off" ]; then
  "$TS" serve --https=$PORT off
  echo "Stopped sharing port $PORT."
  exit 0
fi

echo "== Personal Flow: share the daemon with your iPhone =="

# 1. The daemon has to be up, or we would publish a dead address.
if ! curl -fsS -m 5 "$TARGET/api/health" >/dev/null 2>&1; then
  echo "ERROR: the daemon isn't answering on $TARGET_PORT. Run scripts/install-daemon.sh first."
  exit 1
fi

# 2. Port hygiene: never steal a slot from another project.
EXISTING=$("$TS" serve status --json 2>/dev/null | /usr/bin/python3 -c "
import json, sys
try:
    status = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for hostport, entry in (status.get('Web') or {}).items():
    if hostport.endswith(':$PORT'):
        for handler in (entry.get('Handlers') or {}).values():
            print(handler.get('Proxy', ''))
" || true)

if [ -n "$EXISTING" ] && [ "${EXISTING%/}" != "$TARGET" ]; then
  echo "ERROR: port $PORT is already serving $EXISTING — that belongs to another project."
  echo "       Nothing was changed."
  exit 1
fi

# 3. Share it.
"$TS" serve --bg --https=$PORT "$TARGET"

# 4. Prove it, rather than announcing it. The URL below is the one to open on the iPhone.
URL=$("$TS" serve status --json 2>/dev/null | /usr/bin/python3 -c "
import json, sys
status = json.load(sys.stdin)
for hostport, entry in (status.get('Web') or {}).items():
    if hostport.endswith(':$PORT'):
        for handler in (entry.get('Handlers') or {}).values():
            if handler.get('Proxy', '').rstrip('/') == '$TARGET':
                print('https://' + hostport + '/phone')
                break
")

if [ -z "$URL" ]; then
  echo "ERROR: tailscale accepted the command but is not reporting the share. Check 'tailscale serve status'."
  exit 1
fi

echo
echo "  Open this on your iPhone:"
echo "    $URL"
echo
echo "  Then: Personal Flow -> Settings -> Phone -> Show pairing code, and type the six digits."
echo "  To undo: scripts/serve-phone.sh --off"
