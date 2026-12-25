#!/bin/bash
# Runs the keyboard self-test ten times. $1 = the checkout, $2 = output folder. Every text in it is made up.
set -u; HERE=$(cd "$(dirname "$0")" && pwd); mkdir -p "$2"; OUT=$(cd "$2" && pwd); cd "$1"; ID=com.anthony.personalflow
U=$(xcrun simctl create PF-Mic com.apple.CoreSimulator.SimDeviceType.iPhone-17); trap 'xcrun simctl shutdown "$U"; xcrun simctl delete "$U"' EXIT
xcrun simctl boot "$U"; xcrun simctl bootstatus "$U" > /dev/null
python3 -I "$HERE/mic-patch.py" || exit 1
xcodebuild -project ios/PersonalFlow.xcodeproj -scheme PersonalFlow -configuration Debug -sdk iphonesimulator -destination "id=$U" \
  -derivedDataPath "$HERE/mic-build" CODE_SIGNING_ALLOWED=NO SWIFT_COMPILATION_MODE=wholemodule build > "$OUT/build.log" 2>&1 || { grep error: "$OUT/build.log" | head -5; exit 1; }
for n in $(seq "${RUNS:-10}"); do
  xcrun simctl uninstall "$U" $ID; xcrun simctl install "$U" "$HERE/mic-build/Build/Products/Debug-iphonesimulator/Personal Flow.app"
  xcrun simctl launch --terminate-running-process --stderr="$OUT/$n.trace" "$U" $ID -pfWebMicSelfTest > /dev/null
  R="$(xcrun simctl get_app_container "$U" $ID data)/Documents/webmic-selftest.json"
  for _ in $(seq 300); do [ -s "$R" ] && break; sleep 1; done; sleep 2; cp "$R" "$OUT/$n.json" 2>/dev/null || { echo "$n: no report"; continue; }
  python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1])); print("run", sys.argv[2], "| false:", sorted(k for k, v in d.items() if v is False and k != "interrupted"))' "$OUT/$n.json" $n
  grep "^MIC" "$OUT/$n.trace"
done
