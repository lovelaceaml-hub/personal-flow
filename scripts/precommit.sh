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

  if (
    swiftc -typecheck -parse-as-library -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      -I /tmp/pf-swiftpm/ios-app/arm64-apple-ios/debug/Modules \
      -I /tmp/pf-swiftpm/ios-kb/arm64-apple-ios/debug/Modules \
      -I /tmp/pf-swiftpm/ios-contracts/arm64-apple-ios/debug/Modules \
      "$ROOT/ios/App/PersonalFlowApp.swift" >/tmp/pf-ios-typecheck.log 2>&1 &&
    swiftc -typecheck -parse-as-library -application-extension -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      -I /tmp/pf-swiftpm/ios-kb/arm64-apple-ios/debug/Modules \
      -I /tmp/pf-swiftpm/ios-contracts/arm64-apple-ios/debug/Modules \
      "$ROOT/ios/Keyboard/KeyboardViewController.swift" >>/tmp/pf-ios-typecheck.log 2>&1 &&
    swiftc -typecheck -parse-as-library -application-extension -target arm64-apple-ios26.0 -sdk "$IOS_SDK" \
      -I /tmp/pf-swiftpm/ios-contracts/arm64-apple-ios/debug/Modules \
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
else
  ok "iphoneos SDK not present (cross-build skipped)"
fi

# 4. Plists & Xcode project lint.
for plist in \
  ios/PersonalFlow.xcodeproj/project.pbxproj \
  ios/Config/App-Info.plist \
  ios/Config/Keyboard-Info.plist \
  ios/Config/Widgets-Info.plist \
  "$HOME/Library/LaunchAgents/com.anthony.personal-flow-signer.plist"; do
  [ -f "$plist" ] || continue
  plutil -lint "$plist" >/dev/null 2>&1 && ok "plutil: $(basename "$plist")" || bad "plutil: $plist"
done

echo "== precommit: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
