#!/bin/bash
# Try every cleanup style that rewrites, released or not, on made-up dictations with the installed app and its
# own saved keys. It plans 185 short requests to the writing service: 70 rewrites, 70 questions whether a rewrite
# changed the meaning, and 45 such questions about pairs whose answer is known. It stops by itself at 200 requests,
# retries included, or at 0.40 USD counted at the price of the dearest service, whichever comes first.
# A style fails when one wrong rewrite got past its guard, or when it refused more than 1 in 5.
# If macOS would ask for a password to read the keys, it stops with one line. Do not run it again then.
# It reads no dictation, database or clipboard, and prints counts and waits.
# The report file holds the made-up sentences and what came back.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="${PF_APP:-/Applications/Personal Flow.app}"
APP="$BUNDLE/Contents/MacOS/Personal Flow"
REPORT="${1:?Usage: $0 REPORT.json}"
# An older app does not know this check and would open as a second Personal Flow.
if ! plutil -extract PFStyleCheck raw "$BUNDLE/Contents/Info.plist" >/dev/null 2>&1; then
  VERSION="$(plutil -extract CFBundleShortVersionString raw "$BUNDLE/Contents/Info.plist" 2>/dev/null)" || VERSION="that is missing"
  echo "The installed Personal Flow $VERSION does not have the style check. Install a version that does, then run this again." >&2
  exit 1
fi
"$APP" --check-styles "$ROOT/scripts/style-cases.json" "$REPORT"
