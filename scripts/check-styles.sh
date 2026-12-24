#!/bin/bash
# Try every cleanup style that rewrites, released or not, on made-up dictations with the installed app and its
# own saved key for Claude. 40 sentences in 7 styles, once each: 280 short rewrites by Claude Haiku 5.5, the only
# model that writes these styles. No other service is asked, so Groq's allowance stays free for dictation.
# Expect less than 0.15 USD. It stops by itself at 0.40 USD or 1,500 requests. When Claude is too busy, the check
# waits as long as it asks and tries the same sentence again. Keep the Mac awake.
# A style fails when one wrong rewrite got past its guard, or when 15 in 100 or more were refused. With fewer than
# 40 rewrites it is not measured.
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
# An app before 2.9 would open as a second Personal Flow. The one in 2.9 also asks Groq, and would use up the new sentences.
# Raise this number here and in build-macapp.sh whenever a report from an older check would not count.
if [ "$(plutil -extract PFStyleCheck raw "$BUNDLE/Contents/Info.plist" 2>/dev/null)" != 2 ]; then
  VERSION="$(plutil -extract CFBundleShortVersionString raw "$BUNDLE/Contents/Info.plist" 2>/dev/null)" || VERSION="that is missing"
  echo "The installed Personal Flow $VERSION does not have this style check. Install 2.10 or later, then run this again. Nothing was sent." >&2
  exit 1
fi
"$APP" --check-styles "$ROOT/scripts/style-cases.json" "$REPORT"
