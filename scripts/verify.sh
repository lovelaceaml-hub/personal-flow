#!/bin/bash
# Local and CI verification. Each run writes its own diagnostics.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
LOG_DIR="$(mktemp -d -t pf-verify)" || exit 1
SIMULATOR_TO_SHUT_DOWN=
cleanup() {
  if [ -n "$SIMULATOR_TO_SHUT_DOWN" ]; then
    perl -e 'alarm 15; exec @ARGV' xcrun simctl shutdown "$SIMULATOR_TO_SHUT_DOWN" >/dev/null 2>&1 || true
  fi
  rm -rf "$LOG_DIR"
}
trap cleanup EXIT

case "${1:-}" in
  "") SIMULATOR= ;;
  --simulator)
    if [ "$#" -ne 2 ]; then echo "Usage: $0 [--simulator UDID]" >&2; exit 2; fi
    SIMULATOR="$2" ;;
  *) echo "Usage: $0 [--simulator UDID]" >&2; exit 2 ;;
esac
FAIL=0
ok()  { echo "  OK   $1"; }
bad() { echo "  FAIL $1"; FAIL=1; }

echo "== Personal Flow verification =="

# 1. Privacy & secret scan on tracked files.
if ! git ls-files > "$LOG_DIR/tracked"; then
  bad "could not list tracked files"
elif grep -Eq '((^|/)data/|\.(db|sqlite|sqlite3|mobileprovision|p12|cer|ipa)$|probe\.wav|spike-log|^daemon/)' "$LOG_DIR/tracked"; then
  bad "sensitive or retired file tracked in git"
else
  ok "no sensitive or retired files tracked"
fi

# 2. Swift unit test suites across shared contracts, Mac app, KeyboardCore, and AppCore.
for pkg in shared/PersonalFlowContracts mac-app ios/KeyboardCore ios/AppCore; do
  name="$(basename "$pkg")"
  if (cd "$pkg" && pf_swift "$name" test >"$LOG_DIR/$name.log" 2>&1); then
    count="$(sed -nE 's/.*Test run with ([0-9]+) tests? in .* passed.*/\1/p' "$LOG_DIR/$name.log" | tail -1)"
    ok "swift test: $pkg${count:+ ($count passed)}"
  else
    bad "swift test: $pkg"
    tail -25 "$LOG_DIR/$name.log"
  fi
done

# 3. Build the real app and embedded extensions using the iPhone SDK.
build_iphone() {
  local sdk="$1" destination="$2" output="$3"
  xcodebuild -project ios/PersonalFlow.xcodeproj -scheme PersonalFlow -configuration Debug \
    -sdk "$sdk" -destination "$destination" -derivedDataPath "$output" \
    -jobs "${PF_SWIFT_JOBS:-2}" CODE_SIGNING_ALLOWED=NO SWIFT_COMPILATION_MODE=wholemodule build
}

if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  device_build="$(pf_scratch ios-device)"
  device_app="$device_build/Build/Products/Debug-iphoneos/Personal Flow.app"
  if build_iphone iphoneos 'generic/platform=iOS' "$device_build" >"$LOG_DIR/ios-build.log" 2>&1 &&
     [ -d "$device_app/PlugIns/PersonalFlowKeyboard.appex" ] &&
     [ -d "$device_app/PlugIns/PersonalFlowWidgets.appex" ]; then
    ok "iOS app and both embedded extensions linked"
    du -sk "$device_app" "$device_app/PlugIns/"*.appex
  else
    bad "iOS app build or extension embedding"
    tail -25 "$LOG_DIR/ios-build.log" | cut -c1-300
  fi

  if grep -rn "UIApplication\.shared" "$ROOT/ios/KeyboardCore" "$ROOT/ios/Keyboard" "$ROOT/ios/Widgets" >/dev/null 2>&1; then
    bad "UIApplication.shared found in app extension target"
  else
    ok "extension API safety (no UIApplication.shared)"
  fi

  # AVAudioSession / AVAudioEngine are refused inside keyboard extensions (AGENTS.md rule 6).
  # Comment lines are ignored. The in-app recorder lives in AppCore.
  avhits="$(grep -rnE 'AVAudio(Session|Engine|Recorder|Application)' "$ROOT/ios/Keyboard" "$ROOT/ios/KeyboardCore" "$ROOT/ios/Widgets" 2>/dev/null \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
  if [ -n "$avhits" ]; then
    bad "AVAudioSession/AVAudioEngine used in an app extension target"
    printf '%s\n' "$avhits" | head -5
  else
    ok "extension audio safety (no AVAudioSession/AVAudioEngine in extension targets)"
  fi
elif [ "${PF_SKIP_IOS:-0}" = "1" ]; then
  ok "iphoneos SDK skipped (PF_SKIP_IOS=1)"
else
  bad "iphoneos SDK not present (required for release verification)"
fi

# Run only on a designated test simulator. This uses a generated tone and no provider.
verify_simulator() {
  local sim_build app data report
  sim_build="$(pf_scratch ios-sim)"
  app="$sim_build/Build/Products/Debug-iphonesimulator/Personal Flow.app"
  build_iphone iphonesimulator "id=$SIMULATOR" "$sim_build" >"$LOG_DIR/sim-build.log" 2>&1 || return
  if xcrun simctl boot "$SIMULATOR" >/dev/null 2>&1; then
    SIMULATOR_TO_SHUT_DOWN="$SIMULATOR"
  fi
  perl -e 'alarm 50; exec @ARGV' xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null &&
    perl -e 'alarm 30; exec @ARGV' xcrun simctl install "$SIMULATOR" "$app" || return
  data="$(perl -e 'alarm 10; exec @ARGV' xcrun simctl get_app_container "$SIMULATOR" com.anthony.personalflow data)" || return
  report="$data/Documents/webmic-selftest.json"
  touch "$LOG_DIR/sim-start" || return
  perl -e 'alarm 30; exec @ARGV' xcrun simctl launch --terminate-running-process "$SIMULATOR" \
    com.anthony.personalflow -pfWebMicSelfTest || return

  local deadline=$((SECONDS + 55))
  while [ ! "$report" -nt "$LOG_DIR/sim-start" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 1; done
  [ "$report" -nt "$LOG_DIR/sim-start" ] || return 1
  python3 - "$report" <<'PYTHON'
import json
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
flags = ("done", "complete", "wavHeaderOK", "restartComplete", "secondFinishIsNil")
passed = (
    all(report.get(flag) is True for flag in flags)
    and report.get("interrupted") is False
    and .95 <= report.get("coverage", 0) <= 1.05
    and abs(report.get("toneHz", 0) - 440) <= 2
)
print("Simulator recorder:", json.dumps(report, sort_keys=True))
raise SystemExit(0 if passed else 1)
PYTHON
}

if [ -n "$SIMULATOR" ]; then
  if verify_simulator; then
    ok "iOS Simulator capture, WAV, and cancel/restart"
  else
    bad "iOS Simulator recorder smoke"
    if [ -f "$LOG_DIR/sim-build.log" ]; then tail -12 "$LOG_DIR/sim-build.log" | cut -c1-300; fi
  fi
fi

# 4. Plists & Xcode project lint (repo plists are required).
for plist in \
  ios/PersonalFlow.xcodeproj/project.pbxproj \
  ios/Config/App-Info.plist \
  ios/Config/Keyboard-Info.plist \
  ios/Config/Widgets-Info.plist \
  ios/Config/App.entitlements \
  ios/Config/Keyboard.entitlements \
  ios/Config/Widgets.entitlements; do
  if [ ! -f "$plist" ]; then
    bad "missing required plist/project: $plist"
  else
    plutil -lint "$plist" >/dev/null 2>&1 && ok "plutil: $(basename "$plist")" || bad "plutil: $plist"
  fi
done
if [ -f "$HOME/Library/LaunchAgents/com.anthony.personal-flow-signer.plist" ]; then
  plutil -lint "$HOME/Library/LaunchAgents/com.anthony.personal-flow-signer.plist" >/dev/null 2>&1 \
    && ok "plutil: com.anthony.personal-flow-signer.plist" \
    || bad "plutil: com.anthony.personal-flow-signer.plist"
fi

if [ -d "/Applications/Personal Flow.app" ]; then
  if codesign --verify --deep --strict "/Applications/Personal Flow.app" >/dev/null 2>&1; then
    ok "/Applications/Personal Flow.app codesign valid"
  else
    bad "/Applications/Personal Flow.app codesign invalid"
  fi
fi

echo "== Personal Flow verification: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
