#!/bin/bash
# Measure the second reader (P-7 in docs/intelligence) with the installed app and its own saved key for Claude. The reader gets
# what was dictated and what Claude made of it, and says "same" or "different". It is not connected to dictation.
# JUDGED.json holds rewrites of made-up dictations that independent readers already judged, as a list of
# {id, style, said, wrote, src, guard, final}. The reader is asked about the original rewrites (src "raw") that the check did not accept
# whole, and about every planted mistake (src "control"). One pair for each request, one after the other.
# It passes when it catches every changed meaning and at least 34 of 36 planted mistakes, turns away at most 5 in 100 good ones,
# and takes at most 1.5 seconds typically and 2.5 seconds in 9 of 10 on dictations of 40 words or more. An answer that is late
# or unreadable counts against it. One the service turned away or lost is asked again, and the output says how often.
# The waits are those of one request right after another. The first dictation after a quiet spell can take longer. These numbers were fixed before the first run. Passing connects nothing and
# releases no style, because the texts are known by then.
# Only Claude is asked, never Groq. Expect 0.25 to 0.40 USD for 257 pairs, which is a guess until the first run. It stops by itself at
# 0.40 USD. The arguable ones are asked last and decide nothing, so a result is possible without them. Keep the Mac awake.
# If macOS would ask for a password to read the keys, it stops with one line. Do not run it again then.
# The report can quote the texts, so keep both files outside the repository. It is never written over: choose a new name for each run.
set -euo pipefail
BUNDLE="${PF_APP:-/Applications/Personal Flow.app}"
REPORT="${1:?Usage: $0 REPORT.json JUDGED.json}"
JUDGED="${2:?Usage: $0 REPORT.json JUDGED.json}"
if [ ! -r "$JUDGED" ]; then
  echo "There is no file $JUDGED. Nothing was sent." >&2
  exit 1
fi
# An app without this check could open as a second Personal Flow.
if [ "$(plutil -extract PFReaderCheck raw "$BUNDLE/Contents/Info.plist" 2>/dev/null)" != 1 ]; then
  VERSION="$(plutil -extract CFBundleShortVersionString raw "$BUNDLE/Contents/Info.plist" 2>/dev/null)" || VERSION="that is missing"
  echo "The installed Personal Flow $VERSION does not have this check. Install 2.13 or later, then run this again. Nothing was sent." >&2
  exit 1
fi
"$BUNDLE/Contents/MacOS/Personal Flow" --check-reader "$JUDGED" "$REPORT"
