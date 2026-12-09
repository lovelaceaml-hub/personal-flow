#!/bin/bash
# Fast gate for every pushed commit in Personal Flow v2 (pure native Swift).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
FAIL=0
ok()  { echo "  OK   $1"; }
bad() { echo "  FAIL $1"; FAIL=1; }

echo "== precommit =="

# 1. Privacy & secret scan on tracked files.
if git ls-files | grep -qE '(^data/|\.db$|\.sqlite|\.mobileprovision$|\.p12$|probe\.wav|spike-log|^daemon/)'; then
  bad "sensitive or retired file tracked in git"
else
  ok "no sensitive or retired files tracked"
fi

# 2. Swift unit test suites across shared contracts, Mac app, KeyboardCore, and AppCore.
for pkg in shared/PersonalFlowContracts mac-app ios/KeyboardCore ios/AppCore; do
  [ -d "$pkg" ] || continue
  name="$(basename "$pkg")"
  if (cd "$pkg" && pf_swift "$name" test >/tmp/pf-swift-"$name".log 2>&1); then
    ok "swift test: $pkg"
  else
    bad "swift test: $pkg"
    tail -25 /tmp/pf-swift-"$name".log
  fi
done

# 3. iOS SDK cross-compile & app extension API check.
IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
if [ -n "$IOS_SDK" ]; then
  if (
    swift build --package-path "$ROOT/shared/PersonalFlowContracts" --scratch-path /tmp/pf-swiftpm/ios-contracts --triple arm64-apple-ios26.0 --sdk "$IOS_SDK" >/tmp/pf-ios-build.log 2>&1 &&
    swift build --package-path "$ROOT/ios/KeyboardCore" --scratch-path /tmp/pf-swiftpm/ios-kb --triple arm64-apple-ios26.0 --sdk "$IOS_SDK" >>/tmp/pf-ios-build.log 2>&1 &&
    swift build --package-path "$ROOT/ios/AppCore" --scratch-path /tmp/pf-swiftpm/ios-app --triple arm64-apple-ios26.0 --sdk "$IOS_SDK" >>/tmp/pf-ios-build.log 2>&1
  ); then
    ok "ios arm64 cross-build (contracts, KeyboardCore, AppCore)"
  else
    bad "ios arm64 cross-build"
    tail -25 /tmp/pf-ios-build.log
  fi

  # SwiftPM's current Xcode build backend puts modules in debug; the native backend uses debug/Modules.
  app_modules=(-I /tmp/pf-swiftpm/ios-app/debug -I /tmp/pf-swiftpm/ios-app/debug/Modules)
  keyboard_modules=(-I /tmp/pf-swiftpm/ios-kb/debug -I /tmp/pf-swiftpm/ios-kb/debug/Modules)
  contract_modules=(-I /tmp/pf-swiftpm/ios-contracts/debug -I /tmp/pf-swiftpm/ios-contracts/debug/Modules)
  if (
    swiftc -typecheck -parse-as-library -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      "${app_modules[@]}" "${keyboard_modules[@]}" "${contract_modules[@]}" \
      "$ROOT/ios/App/PersonalFlowApp.swift" >/tmp/pf-ios-typecheck.log 2>&1 &&
    swiftc -typecheck -parse-as-library -application-extension -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      "${keyboard_modules[@]}" "${contract_modules[@]}" \
      "$ROOT/ios/Keyboard/KeyboardViewController.swift" >>/tmp/pf-ios-typecheck.log 2>&1 &&
    swiftc -typecheck -parse-as-library -application-extension -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      "${contract_modules[@]}" \
      "$ROOT/ios/Widgets/PersonalFlowWidgets.swift" >>/tmp/pf-ios-typecheck.log 2>&1
  ); then
    ok "ios target entry typecheck (App, Keyboard extension, Widgets extension)"
  else
    bad "ios target entry typecheck"
    tail -25 /tmp/pf-ios-typecheck.log
  fi

  if grep -rn "UIApplication\.shared" "$ROOT/ios/KeyboardCore" "$ROOT/ios/Keyboard" "$ROOT/ios/Widgets" >/dev/null 2>&1; then
    bad "UIApplication.shared found in app extension target"
  else
    ok "extension API safety (no UIApplication.shared)"
  fi

  # AVAudioSession / AVAudioEngine are refused inside keyboard extensions (AGENTS.md rule 6).
  # Comment lines are ignored. DictationRecorder.swift is app-only and is excluded until it moves to AppCore.
  avhits="$(grep -rnE 'AVAudio(Session|Engine|Recorder|Application)' "$ROOT/ios/Keyboard" "$ROOT/ios/KeyboardCore" "$ROOT/ios/Widgets" 2>/dev/null \
    | grep -v 'DictationRecorder\.swift' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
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
  ios/Config/Widgets-Info.plist; do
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

echo "== precommit: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
