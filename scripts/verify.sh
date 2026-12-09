#!/bin/bash
# Local and CI verification. Each run writes its own diagnostics.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
LOG_DIR="$(mktemp -d -t pf-verify)" || exit 1
trap 'rm -rf "$LOG_DIR"' EXIT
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

# 3. iOS SDK cross-compile & app extension API check.
IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
if [ -n "$IOS_SDK" ]; then
  # AppCore depends on both KeyboardCore and PersonalFlowContracts. Build the graph once.
  if (cd "$ROOT/ios/AppCore" && pf_swift ios-app build --triple arm64-apple-ios26.0 --sdk "$IOS_SDK") >"$LOG_DIR/ios-build.log" 2>&1; then
    ok "ios arm64 cross-build (contracts, KeyboardCore, AppCore)"
  else
    bad "ios arm64 cross-build"
    tail -25 "$LOG_DIR/ios-build.log"
  fi

  # SwiftPM's Xcode backend places modules in debug; the native backend uses debug/Modules.
  ios_build="$(pf_scratch ios-app)/debug"
  ios_modules=(-I "$ios_build" -I "$ios_build/Modules")
  if (
    swiftc -typecheck -parse-as-library -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      "${ios_modules[@]}" \
      "$ROOT/ios/App/PersonalFlowApp.swift" >"$LOG_DIR/ios-typecheck.log" 2>&1 &&
    swiftc -typecheck -parse-as-library -application-extension -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      "${ios_modules[@]}" \
      "$ROOT/ios/Keyboard/KeyboardViewController.swift" >>"$LOG_DIR/ios-typecheck.log" 2>&1 &&
    swiftc -typecheck -parse-as-library -application-extension -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      "${ios_modules[@]}" \
      "$ROOT/ios/Widgets/PersonalFlowWidgets.swift" >>"$LOG_DIR/ios-typecheck.log" 2>&1
  ); then
    ok "ios target entry typecheck (App, Keyboard extension, Widgets extension)"
  else
    bad "ios target entry typecheck"
    tail -25 "$LOG_DIR/ios-typecheck.log"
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
