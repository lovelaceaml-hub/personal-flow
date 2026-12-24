#!/bin/bash
# Try every cleanup style that rewrites, released or not, on made-up dictations with the app's own saved key
# for Claude. Every dictation in the file goes through 7 styles, once each, and a long one through light
# cleanup too, so 40 of them are 280 short texts by Claude Sonnet 5.6, the only model that writes these styles, and up to
# 40 by Claude Haiku 5.5, which writes the light cleanup.
# No other service is asked, so Groq's allowance stays free for dictation. Expect about 2.30 USD for 40 and 3.40 USD for 60.
# It stops by itself at 0.40 USD or 1,500 requests. A full run costs more, so name another stop in US dollars, up to 5, as the
# third argument. When Claude is too busy, the check waits as long as it asks and tries the same sentence again. Keep the Mac awake.
# A style fails when one of these is so:
# - 5 in 100 or more were refused;
# - more than 2 wrong rewrites got past the check, or one with a wrong number, amount, day or name or a turned-around "not";
# - more than a quarter of its long dictations (40 words or more) came back nearly the same as light cleanup or as Precise. Nearly the same is 90 in
#   100 words in the same order, and for Email, Notes and AI prompt the same layout too. A refused one counts as light cleanup;
# - Short has more than 85 in 100 of the spoken words in more than half of its long ones.
# All of them fail when more than 3 in 100 rewrites over all styles are wrong.
# "Wrong" is here only what can be counted: the keep and avoid of a case, its numbers and its question mark. The check in the app
# lets changed meanings through, so somebody who did not make the styles reads every rewrite before one is released, and the same
# limits count for what they find.
# With fewer than 40 rewrites, 20 of them long and 10 of those also written by Precise, it is not measured. AI prompt is compared on its long requests to an AI tool
# instead (the kind "task"), at least 10 of them.
# The dictations come from a file outside the repository, so whoever works on the styles cannot fit them to it. It looks
# like scripts/style-cases.json. Before the keys are read or anything is sent, the check makes sure that the spoken words pass
# their own keep and avoid, and says for each style whether there are enough cases for a result. If not, it stops there.
# If macOS would ask for a password to read the keys, it stops with one line. Do not run it again then.
# It reads no dictation, database or clipboard, and prints counts and waits.
# The report file holds the made-up sentences and what came back. It grows with every result, so a run that ends
# early leaves what it measured. It is never written over: choose a new name for each run.
# Before it reads the keys it makes sure every style is there with the instruction it ships with.
#
# It measures the instructions inside one app, and that must be the version of this checkout. A version is measured before it is
# installed, so build it without installing and name it:
#   bash scripts/build-macapp.sh --build-only
#   PF_APP="the path that prints" bash scripts/check-styles.sh REPORT.json CASES.json 4.50
# A file with "trial": true may hold a few known dictations, to see whether a change helps. A trial stops at 0.06 USD, which is
# only a few rewrites, or at the stop that is named, and always at 200 requests. It never passes a style.
# Without PF_APP it takes the installed app. The report holds the version and build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="${PF_APP:-/Applications/Personal Flow.app}"
APP="$BUNDLE/Contents/MacOS/Personal Flow"
REPORT="${1:?Usage: $0 REPORT.json CASES.json [STOP_USD]}"
CASES="${2:-$ROOT/scripts/style-cases.json}"
if [ ! -r "$CASES" ] || ! grep -q '"say"' "$CASES"; then
  echo "There are no dictations in $CASES. Give a file with new ones as the second argument. Nothing was sent." >&2
  exit 1
fi
# An app before 2.9 would open as a second Personal Flow. The one in 2.9 also asks Groq, and would use up the new sentences.
# Raise this number here and in build-macapp.sh whenever a report from an older check would not count.
from_app() { plutil -extract "$1" raw "$BUNDLE/Contents/Info.plist" 2>/dev/null || echo "none"; }
from_checkout() { sed -n "s/.*<key>$1<\/key><string>\(.*\)<\/string>.*/\1/p" "$ROOT/scripts/build-macapp.sh"; }
FOUND="$(from_app CFBundleShortVersionString) ($(from_app CFBundleVersion))"
WANTED="$(from_checkout CFBundleShortVersionString) ($(from_checkout CFBundleVersion))"
if [ "$(from_app PFStyleCheck)" != 6 ] || [ "$FOUND" != "$WANTED" ]; then
  echo "This checkout is Personal Flow $WANTED, and the app at $BUNDLE is $FOUND. Build it with scripts/build-macapp.sh --build-only and name that app in PF_APP. Nothing was sent." >&2
  exit 1
fi
echo "Measuring Personal Flow $FOUND."
"$APP" --check-styles "$CASES" "$REPORT" ${3:+"$3"}
