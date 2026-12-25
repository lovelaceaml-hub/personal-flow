#!/bin/bash
# Runs the keyboard self-test on the engine's branch, five times, and prints the checks that fail.
# $1 = a checkout of claude/late-host with its history, $2 = output folder. Every text in it is made up.
set -u; HERE=$(cd "$(dirname "$0")" && pwd); cd "$1"; OUT=$2; mkdir -p "$OUT"; ID=com.anthony.personalflow
U=$(xcrun simctl create PF-Follow com.apple.CoreSimulator.SimDeviceType.iPhone-17); trap 'xcrun simctl shutdown "$U"; xcrun simctl delete "$U"' EXIT
xcrun simctl boot "$U"; xcrun simctl bootstatus "$U" > /dev/null
for v in "engine origin/claude/typing-decoder"; do
  set -- $v; git checkout -qf "$2"; python3 -I "$HERE/follow-patch.py" "$1" || exit 1
  xcodebuild -project ios/PersonalFlow.xcodeproj -scheme PersonalFlow -configuration Debug -sdk iphonesimulator -destination "id=$U" \
    -derivedDataPath "$HERE/follow-build" CODE_SIGNING_ALLOWED=NO SWIFT_COMPILATION_MODE=wholemodule build > "$OUT/$1-build.log" 2>&1 ||
    { echo "$1: no build"; grep error: "$OUT/$1-build.log" | head -5; continue; }
  for n in 1 2 3 4 5; do
    xcrun simctl uninstall "$U" $ID; xcrun simctl install "$U" "$HERE/follow-build/Build/Products/Debug-iphonesimulator/Personal Flow.app"
    xcrun simctl launch --terminate-running-process --stderr="$OUT/$1-$n.trace" "$U" $ID -pfWebMicSelfTest > /dev/null
    R="$(xcrun simctl get_app_container "$U" $ID data)/Documents/webmic-selftest.json"
    for _ in $(seq 300); do [ -s "$R" ] && break; sleep 1; done; sleep 2; cp "$R" "$OUT/$1-$n.json" 2>/dev/null || { echo "$1 $n: no report"; continue; }
    python3 -I - "$OUT/$1-$n.json" "$1 $n" <<'P'
import json, sys
d = json.load(open(sys.argv[1]))
print(sys.argv[2], "| false:", sorted(k for k, v in d.items() if v is False and k != "interrupted"),
      "| quickTextPunctuation", d.get("quickTextPunctuation"), "| typedCallbacks", d.get("typedCallbacks"))
P
    grep -hE "^(Late app|Older text|Not reached|Swipe after)" "$OUT/$1-$n.trace"
    grep -hE -A12 "reciev|UNDO" "$OUT/$1-$n.trace" | cut -c1-330 | tail -60
  done
done
