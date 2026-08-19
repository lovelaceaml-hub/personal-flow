#!/usr/bin/env bash
# Phase 3 — prove the iPhone's networking path against the REAL daemon.
#
# Everything between "audio is on disk" and "text came back" runs here through the same
# Swift code the phone runs: pairing, the token header, the multipart body, the error
# mapping, the durable spool, and the idempotent retry. It goes over the real
# `tailscale serve` proxy, not loopback, so the token gate is genuinely exercised.
#
# What it CANNOT cover, because it needs the phone: the microphone, the App Group, and the
# keyboard. Those are the manual checks in docs/CHECKLISTS.md → "Phase 3".
#
# Cleans up after itself: the test device is revoked and the test dictation is deleted from
# Anthony's live history.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
repo="$PF_ROOT"
BASE="${PF_BASE_URL:-http://127.0.0.1:$PF_QP_PORT}"
port="$(printf '%s\n' "$BASE" | sed -nE 's#^[[:alpha:]][[:alnum:]+.-]*://[^/:?#]+:([0-9]+).*#\1#p')"
port="${port:-$PF_QP_PORT}"
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/verify-iphone-path" \
  --port "$port" --base-url "$BASE" --label "$PF_QP_LABEL" || exit $?
export PF_PYTHON
fixture="${1:-$repo/bench/real-voice-wav/mac-short.wav}"
expected="${2:-Sounds good. See you at seven.}"

say() { printf '\n\033[1m== %s\033[0m\n' "$1"; }

[[ -f "$fixture" ]] || { echo "no fixture at $fixture" >&2; exit 1; }

say "0. Finding the phone URL the daemon actually serves"
# Loopback: minting a pairing code is deliberately loopback-only, so a stolen phone token
# can never mint another one.
endpoint="$(curl -fsS "$BASE/api/pairing" \
  | "$PF_PYTHON" -c 'import json,sys; s=json.load(sys.stdin).get("serve") or {}; print(s.get("url") or "")')"
if [[ -z "$endpoint" ]]; then
  echo "The daemon does not report a tailnet URL." >&2
  echo "Run scripts/serve-phone.sh first (Phase 2), then try again." >&2
  exit 1
fi
endpoint="${endpoint%/phone}"
echo "endpoint: $endpoint"
pf_guard_live_targets --base-url "$endpoint" || exit $?

say "1. Minting a single-use pairing code"
code="$(curl -fsS -X POST "$BASE/api/pairing/code" \
  | "$PF_PYTHON" -c 'import json,sys; print(json.load(sys.stdin)["code"]["code"])')"
echo "code minted (not printed to the log)"

cleanup() {
  if [[ -n "${device_id:-}" ]]; then
    curl -fsS -X DELETE "$BASE/api/devices/$device_id" >/dev/null 2>&1 \
      && echo "revoked the verification device"
  fi
  if [[ -n "${history_id:-}" ]]; then
    curl -fsS -X DELETE "$BASE/api/history/$history_id" >/dev/null 2>&1 \
      && echo "deleted the verification dictation"
  fi
  curl -fsS -X DELETE "$BASE/api/pairing/code" >/dev/null 2>&1 || true
}
trap cleanup EXIT

say "2. Running the shipping client"
output="$(cd "$repo/ios/AppCore" && swift run -q VerifyPhonePath \
  "$code" "$endpoint" "$fixture" $expected 2>&1)" || {
  echo "$output"
  exit 1
}
echo "$output"

device_id="$(printf '%s\n' "$output" | sed -n 's/.*DEVICE_ID=\([0-9]*\).*/\1/p' | tail -1)"
history_id="$(printf '%s\n' "$output" | sed -n 's/.*HISTORY_ID=\([0-9]*\).*/\1/p' | tail -1)"

say "3. Result"
if printf '%s\n' "$output" | grep -q "^OK —"; then
  echo "GREEN — the iPhone's upload path works against the real daemon."
else
  echo "RED" >&2
  exit 1
fi
