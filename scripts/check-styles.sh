#!/bin/bash
# Try every cleanup style on made-up dictations with the installed app and its own saved keys.
# It plans 160 short requests to the writing service. It stops by itself at 200 requests, retries
# included, or at 0.40 USD counted at the price of the dearest service, whichever comes first.
# A style fails when one wrong rewrite got past its guard, or when it refused more than 1 in 5.
# If macOS would ask for a password to read the keys, it stops with one line. Do not run it again then.
# It reads no dictation, database or clipboard, and prints counts and waits.
# The report file holds the made-up sentences and what came back.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${PF_APP:-/Applications/Personal Flow.app}/Contents/MacOS/Personal Flow"
REPORT="${1:?Usage: $0 REPORT.json}"
"$APP" --check-styles "$ROOT/scripts/style-cases.json" "$REPORT"
