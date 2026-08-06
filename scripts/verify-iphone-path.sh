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

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture="${1:-$repo/bench/real-voice-wav/mac-short.wav}"
expected="${2:-Sounds good. See you at seven.}"

say() { printf '\n\033[1m== %s\033[0m\n' "$1"; }

[[ -f "$fixture" ]] || { echo "no fixture at $fixture" >&2; exit 1; }

say "0. Finding the phone URL the daemon actually serves"
# Loopback: minting a pairing code is deliberately loopback-only, so a stolen phone token
# can never mint another one.
endpoint="$(curl -fsS http://127.0.0.1:8825/api/pairing \
  | python3 -c 'import json,sys; s=json.load(sys.stdin).get("serve") or {}; print(s.get("url") or "")')"
if [[ -z "$endpoint" ]]; then
  echo "The daemon does not report a tailnet URL." >&2
  echo "Run scripts/serve-phone.sh first (Phase 2), then try again." >&2
  exit 1
fi
endpoint="${endpoint%/phone}"
echo "endpoint: $endpoint"

say "1. Minting a single-use pairing code"
code="$(curl -fsS -X POST http://127.0.0.1:8825/api/pairing/code \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["code"]["code"])')"
echo "code minted (not printed to the log)"

cleanup() {
  if [[ -n "${device_id:-}" ]]; then
    curl -fsS -X DELETE "http://127.0.0.1:8825/api/devices/$device_id" >/dev/null 2>&1 \
      && echo "revoked the verification device"
  fi
  if [[ -n "${history_id:-}" ]]; then
    curl -fsS -X DELETE "http://127.0.0.1:8825/api/history/$history_id" >/dev/null 2>&1 \
      && echo "deleted the verification dictation"
  fi
  curl -fsS -X DELETE http://127.0.0.1:8825/api/pairing/code >/dev/null 2>&1 || true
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
