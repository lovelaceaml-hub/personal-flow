#!/bin/bash
# Try every cleanup style on made-up dictations with the installed app and its own saved keys.
# This sends about 126 short requests to the writing service, so it costs a few cents.
# It reads no dictation, database or clipboard, and prints counts and waits.
# The report file holds the made-up sentences and what came back.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${PF_APP:-/Applications/Personal Flow.app}/Contents/MacOS/Personal Flow"
REPORT="${1:?Usage: $0 REPORT.json}"
"$APP" --check-styles "$ROOT/scripts/style-cases.json" "$REPORT"
