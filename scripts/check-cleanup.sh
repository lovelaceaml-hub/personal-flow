#!/bin/bash
# See what Automatic makes of made-up dictations, with the app's own saved key for Groq, which writes it first.
# The report is for a person to read: it holds what was said, what came back, what would be pasted and why an answer was not used.
# Groq's allowance for a day is shared with dictation, so this sends one text every 40 seconds, at most 40 in a run, and stops
# when 40 or fewer requests are left today or when Groq turns one away. No other service is asked. Keep the Mac awake.
# CASES.json is {"texts": ["um so the ...", ...]}. Use made-up words only, and keep the file outside the repository.
# If macOS would ask for a password to read the key, it stops with one line. Do not run it again then.
# It measures one app, so build this checkout without installing it and name that app:
#   bash scripts/build-macapp.sh --build-only
#   PF_APP="the path that prints" bash scripts/check-cleanup.sh REPORT.json CASES.json
set -euo pipefail
REPORT="${1:?Usage: $0 REPORT.json CASES.json}"
CASES="${2:?Usage: $0 REPORT.json CASES.json}"
"${PF_APP:-/Applications/Personal Flow.app}/Contents/MacOS/Personal Flow" --check-cleanup "$CASES" "$REPORT"
