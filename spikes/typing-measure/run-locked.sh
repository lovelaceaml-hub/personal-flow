#!/bin/bash
# One turn: build, boot PF-Typing, type the trials, save results, shut the simulator down (also on failure).
# Start:  MAC_BUILD_LOCKED=1 lockf -k ~/.mac-build.lock nice -n 10 bash run-locked.sh [trials.json]
# Settings (environment): PFT_INTERVAL_MS=150 PFT_CONTACT_MS=50 PFT_QUIET_MS=300 PFT_NOLEARN=0
#   PFT_PROOF=0 skips the proof sets, PFT_BUILD=0 reuses the last build, PFT_ERASE=1 erases PF-Typing first (forgets all learning).
set -u
HERE=$(cd "$(dirname "$0")" && pwd); cd "$HERE" || exit 1
MINE=${1:-}
if [ -n "$MINE" ]; then case $MINE in /*) ;; *) MINE=$OLDPWD/$MINE;; esac; [ -f "$MINE" ] || { echo "no such trials file: $MINE"; exit 2; }; fi
U=$(cat device.txt); STAMP=$(date +%Y%m%d-%H%M%S); OUT=$HERE/out/$STAMP; SHOTS=$OUT/shots; mkdir -p "$SHOTS" state
DEV=$HOME/Library/Developer/CoreSimulator/Devices/$U; CHILD=; BOOTED=0; START=$(date '+%Y-%m-%d %H:%M:%S')
say() { echo "$(date +%H:%M:%S) $*" | tee -a "$OUT/summary.txt"; }

cleanup() {
  rc=$?; trap - EXIT INT TERM HUP
  if [ -n "$CHILD" ]; then kill "$CHILD" 2>/dev/null; wait "$CHILD" 2>/dev/null; fi
  if [ $BOOTED = 1 ]; then say "shutting PF-Typing down"; xcrun simctl shutdown "$U" >/dev/null 2>&1; fi
  xcrun simctl list devices | grep -F "$U" | tee -a "$OUT/summary.txt"
  say "exit $rc, results in $OUT"; exit $rc
}
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM HUP

# limit SECONDS LOGFILE command...: stops the command after the limit; a signal to this script stops it at once.
limit() {
  local s=$1 log=$2; shift 2
  perl -e 'alarm shift; exec @ARGV or exit 127' "$s" "$@" >>"$log" 2>&1 & CHILD=$!
  wait $CHILD; local rc=$?; CHILD=; return $rc
}

type_file() { # name trials.json out.jsonl
  local t0=$SECONDS
  export TEST_RUNNER_PFT_DIR=$HERE/state TEST_RUNNER_PFT_IN=$2 TEST_RUNNER_PFT_OUT=$3 TEST_RUNNER_PFT_SHOTS=$SHOTS TEST_RUNNER_PFT_LOG=1
  export TEST_RUNNER_PFT_INTERVAL_MS=${PFT_INTERVAL_MS:-150} TEST_RUNNER_PFT_CONTACT_MS=${PFT_CONTACT_MS:-50}
  export TEST_RUNNER_PFT_QUIET_MS=${PFT_QUIET_MS:-300} TEST_RUNNER_PFT_NOLEARN=${PFT_NOLEARN:-0}
  rm -f state/ack.json state/cmd.json
  limit 5400 "$OUT/$1.log" xcodebuild test-without-building -xctestrun "$RUNFILE" -destination "id=$U" \
    -parallel-testing-enabled NO -collect-test-diagnostics never -resultBundlePath "$OUT/$1.xcresult"
  local rc=$?
  say "$1: exit $rc, $( [ -f "$3" ] && wc -l < "$3" | tr -d ' ' || echo 0 ) lines, $((SECONDS - t0)) s"
  grep -E "error:|Restarting after|\*\* TEST" "$OUT/$1.log" | sort | uniq -c | head -8 | tee -a "$OUT/summary.txt"
  [ $rc = 0 ] || FAILED=1
}

# 1. Build. Nothing is booted before this has succeeded.
if [ "${PFT_BUILD:-1}" = 1 ]; then
  say "building"
  limit 1800 "$OUT/build.log" xcodebuild build-for-testing -project TypeHost.xcodeproj -scheme Typer -jobs 3 \
    -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64 CODE_SIGNING_ALLOWED=NO
  rc=$?; if [ $rc != 0 ] || ! grep -q "TEST BUILD SUCCEEDED" "$OUT/build.log"; then
    say "build failed ($rc)"; grep -E "error:" "$OUT/build.log" | head -20 | tee -a "$OUT/summary.txt"; exit 1; fi
fi
RUNFILE=$(ls -t build/Build/Products/*.xctestrun 2>/dev/null | head -1)
[ -n "$RUNFILE" ] || { say "no built test found"; exit 1; }
RUNFILE=$HERE/$RUNFILE

# 2. Boot.
if [ "${PFT_ERASE:-0}" = 1 ]; then say "erasing PF-Typing"; xcrun simctl shutdown "$U" >/dev/null 2>&1; xcrun simctl erase "$U" || exit 1; fi
say "booting PF-Typing"; BOOTED=1
xcrun simctl boot "$U" >>"$OUT/boot.log" 2>&1
limit 900 "$OUT/boot.log" xcrun simctl bootstatus "$U" || { say "the simulator did not boot"; exit 1; }
# Settings of this device only: no first-use tip for slide to type.
xcrun simctl spawn "$U" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true

# 3. Type.
FAILED=0
learned() { (cd "$DEV/data/Library/Keyboard" 2>/dev/null && find . -type f -exec shasum {} + | sort -k2) > "$OUT/keyboard-files-$1.txt"; }
if [ "${PFT_PROOF:-1}" = 1 ]; then
  learned before
  python3 - "$OUT/all-proof.json" trials/{proof,offset,speed,later,noisy,look}.json <<'P'
import json, sys
json.dump([t for f in sys.argv[2:] for t in json.load(open(f))], open(sys.argv[1], "w"))
P
  type_file proof "$OUT/all-proof.json" "$OUT/proof.jsonl"
  if [ ! -s "$OUT/proof.jsonl" ]; then say "nothing was typed, stopping"; exit 1; fi
  type_file noisy-again "$HERE/trials/noisy.json" "$OUT/noisy-again.jsonl"
fi
[ -n "$MINE" ] && type_file mine "$MINE" "$OUT/mine.jsonl"
if [ "${PFT_PROOF:-1}" = 1 ]; then # last, because it tries to teach the keyboard
  type_file learn "$HERE/trials/learn.json" "$OUT/learn.jsonl"; learned after
  diff "$OUT/keyboard-files-before.txt" "$OUT/keyboard-files-after.txt" > "$OUT/keyboard-files.diff" && say "keyboard files: unchanged" || say "keyboard files: changed (keyboard-files.diff)"
  python3 check.py "$OUT" | tee -a "$OUT/summary.txt"
fi
# What the keyboard said about its language files.
limit 180 "$OUT/keyboard.log" xcrun simctl spawn "$U" log show --style compact --start "$START" \
  --predicate '(subsystem CONTAINS[c] "TextInput" OR subsystem CONTAINS[c] "LinguisticData" OR subsystem CONTAINS[c] "keyboard" OR process == "kbd") AND (eventMessage CONTAINS[c] "asset" OR eventMessage CONTAINS[c] "missing" OR eventMessage CONTAINS[c] "fail" OR eventMessage CONTAINS[c] "model" OR eventMessage CONTAINS[c] "unilm")'
exit $FAILED
