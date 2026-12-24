#!/bin/bash
# Try every cleanup style that rewrites, released or not, on made-up dictations with the installed app and its
# own saved keys. 30 sentences in 7 styles, once with each of the two services the app asks first: 420 short
# rewrites, half of them by Qwen on Groq. Expect about 0.24 USD. It stops by itself at 0.40 USD or 1,500 requests.
# Groq turns away more than a few requests a minute. Then the check waits as long as Groq asks and tries the same
# sentence again, so allow an hour or more and keep the Mac awake. If Groq's allowance for the day is used up, the
# rest runs without it and the styles count as not measured.
# A style fails when one wrong rewrite got past its guard, or when more than 15 in 100 were refused.
# If macOS would ask for a password to read the keys, it stops with one line. Do not run it again then.
# It reads no dictation, database or clipboard, and prints counts and waits.
# The report file holds the made-up sentences and what came back. It grows with every result, so a run that ends
# early leaves what it measured. It is never written over: choose a new name for each run.
# Before it reads the keys it makes sure every style is there with the instruction it ships with.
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
