#!/bin/bash
# Types plain slips on this repository's own keyboard, at several speeds, in a fresh simulator. $1 = output folder,
# $2 = the checkout to build the keyboard from, when it is not this one.
set -u; SPEEDS=${SPEEDS:-300}; LIMIT=${LIMIT:-50}; HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd); OUT=$1; mkdir -p "$OUT/shots" "$HERE/state"; OUT=$(cd "$OUT" && pwd)
ID=com.anthony.personalflow
U=$(xcrun simctl create PF-Ours com.apple.CoreSimulator.SimDeviceType.iPhone-17); trap 'xcrun simctl shutdown "$U"; xcrun simctl delete "$U"' EXIT
cd "${2:-$ROOT}" && xcodebuild -project ios/PersonalFlow.xcodeproj -scheme PersonalFlow -configuration Release -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$HERE/ours" ARCHS=arm64 \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  SWIFT_COMPILATION_MODE=wholemodule build > "$OUT/build-app.log" 2>&1 || { grep error: "$OUT/build-app.log" | head; exit 1; }
cd "$HERE" && xcodebuild build-for-testing -project TypeHost.xcodeproj -scheme Typer -destination "generic/platform=iOS Simulator" \
  -derivedDataPath build ARCHS=arm64 CODE_SIGNING_ALLOWED=NO > "$OUT/build-host.log" 2>&1 || { grep error: "$OUT/build-host.log" | head; exit 1; }
xcrun simctl boot "$U"; xcrun simctl bootstatus "$U" >/dev/null
xcrun simctl install "$U" "$HERE/ours/Build/Products/Release-iphonesimulator/Personal Flow.app" || exit 1
xcrun simctl spawn "$U" defaults write .GlobalPreferences AppleKeyboards -array $ID.keyboard 'en_US@sw=QWERTY;hw=Automatic'
xcrun simctl spawn "$U" defaults write .GlobalPreferences AppleKeyboardsExpanded -int 1
xcrun simctl shutdown "$U"; xcrun simctl boot "$U"; xcrun simctl bootstatus "$U" >/dev/null
xcrun simctl spawn "$U" defaults read .GlobalPreferences AppleKeyboards
xcrun simctl spawn "$U" pluginkit -m -v -p com.apple.keyboard-service || true
codesign -dv "$HERE/ours/Build/Products/Release-iphonesimulator/Personal Flow.app/PlugIns/PersonalFlowKeyboard.appex" 2>&1 | head -5
RUN=$(ls -t build/Build/Products/*.xctestrun | head -1)
export TEST_RUNNER_PFT_OURS=1 TEST_RUNNER_PFT_DIR=$HERE/state TEST_RUNNER_PFT_SHOTS=$OUT/shots TEST_RUNNER_PFT_LOG=1 TEST_RUNNER_PFT_QUIET_MS=500 TEST_RUNNER_PFT_LETTERS_ONLY=1
python3 - "$ROOT" "$HERE/slips.json" "$LIMIT" <<'P'
import importlib, json, sys
sys.path.insert(0, sys.argv[1] + "/scripts"); m = importlib.import_module("typing-simulation")
json.dump([dict(id=t["id"], taps=t["taps"]) for t in m.trials("tune", ["normal"], int(sys.argv[3])) if t["kind"] == "slip"], open(sys.argv[2], "w"))
P
# The keyboard's own process: what iOS counts against it, once a second, while it types.
( while :; do P=$(pgrep -f PersonalFlowKeyboard.appex | head -1); [ -n "$P" ] && echo "$P $(cat "$OUT"/ours-*.jsonl 2>/dev/null | wc -l) $(footprint "$P" 2>/dev/null | grep -E "phys_footprint" | tr '\n' ' ')"; sleep 1; done ) > "$OUT/memory.txt" 2>/dev/null & WATCH=$!
trap 'kill $WATCH; xcrun simctl shutdown "$U"; xcrun simctl delete "$U"' EXIT
for ms in $SPEEDS; do
  export TEST_RUNNER_PFT_INTERVAL_MS=$ms TEST_RUNNER_PFT_CONTACT_MS=50 TEST_RUNNER_PFT_IN=$HERE/slips.json TEST_RUNNER_PFT_OUT=$OUT/ours-$ms.jsonl
  rm -f state/ack.json state/cmd.json
  perl -e 'alarm shift; exec @ARGV' 2400 xcodebuild test-without-building -xctestrun "$RUN" -destination "id=$U" -parallel-testing-enabled NO \
    -collect-test-diagnostics never > "$OUT/test-$ms.log" 2>&1; echo "$ms ms: exit $?"
  grep -E "error:" "$OUT/test-$ms.log" | head -3
  [ -s "$OUT/ours-$ms.jsonl" ] || { echo "nothing typed"; exit 1; }
  grep -qv '"text":""' "$OUT/ours-$ms.jsonl" || { echo "every text is empty: the taps missed the keyboard"; exit 1; }
  grep -o "warm after.*" "$OUT/test-$ms.log" | head -1
  python3 -I - "$OUT/ours-$ms.jsonl" <<'P'
import json, statistics, sys
gaps = [b[0] - a[0] for l in open(sys.argv[1]) for a, b in zip(json.loads(l)["log"], json.loads(l)["log"][1:])]
print("measured time between letters: median", statistics.median(gaps), "ms")
P
  python3 "$ROOT/scripts/typing-simulation.py" score "$OUT/ours-$ms.jsonl" --speed normal --limit $LIMIT | grep -A8 "One plain"
done
# What is still alive in the keyboard's process. After one field at a time, there should be one keyboard.
P=$(pgrep -f PersonalFlowKeyboard.appex | head -1)
heap "$P" > "$OUT/heap.txt" 2>&1; footprint "$P" > "$OUT/footprint.txt" 2>&1; leaks --groupByType "$P" > "$OUT/leaks.txt" 2>&1
grep -E "KeyboardViewController|KeyboardDictation|UIHostingController|WebMicRecorder|WKWebView|TouchView|DictationDatabase|DatabaseQueue|Tree|UITextChecker" "$OUT/heap.txt" | head -30; head -30 "$OUT/footprint.txt"; grep -E "leaks for|total leaked" "$OUT/leaks.txt"
python3 -I - "$OUT/memory.txt" <<'P'
import re, sys
rows = [(m[1], int(m[2]), float(m[3]), m[4]) for m in re.finditer(r"^(\d+) +(\d+) .*?phys_footprint: ([\d.]+) (\w+)", open(sys.argv[1]).read(), re.M)]
for pid in dict.fromkeys(r[0] for r in rows):
    mine = [r for r in rows if r[0] == pid]
    print("process", pid, "memory after each message:", {n: [r for r in mine if r[1] == n][-1][2] for n in sorted({r[1] for r in mine})}, mine[0][3])
P
xcrun simctl spawn "$U" log show --last 90m --style compact --predicate 'eventMessage CONTAINS "PFOPEN"' > "$OUT/opens.txt" 2>/dev/null
xcrun simctl spawn "$U" log show --last 90m --style compact --predicate 'eventMessage CONTAINS "PFSHOW"' > "$OUT/shows.txt" 2>/dev/null
python3 -I - "$OUT/shows.txt" <<'P'
import collections, re, sys
rows = [(m[1], *map(int, m.group(2, 3, 4)), float(m[5])) for m in re.finditer(r"PFSHOW (\w+) (\d+) (\d+) (\d+) ([\d.]+)", open(sys.argv[1]).read())]
at_once, delays, back, top, waiting = collections.Counter(), [], 0, 0, []
for kind, size, was, now, when in rows:
    if kind == "insert":
        at_once["shown at once" if now == was + size else "older text" if now == was else "other"] += 1
        top = was + size
        waiting.append((top, when))
    else:
        delays += [when - t for goal, t in waiting if goal <= now]
        waiting = [(goal, t) for goal, t in waiting if goal > now]
        back += now < top and top - now < 4
print("right after an insertion:", dict(at_once), "| reports that show older text:", back, "of", sum(r[0] == "report" for r in rows))
if delays:
    delays.sort()
    print(f"until a report shows it: median {delays[len(delays) // 2] * 1000:.0f} ms, 95% {delays[int(len(delays) * .95)] * 1000:.0f} ms, longest {delays[-1] * 1000:.0f} ms")
P
