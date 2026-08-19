#!/bin/bash
# Build + sign + install the Phase 0A Mac spike app.
# Pattern adapted from the-room/scripts/build-menubar.sh, but signed with the
# free Apple Development certificate (NOT ad-hoc) so TCC grants survive rebuilds
# — and under the FINAL bundle id so grants carry into the real Phase 1 app.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
if [[ "${PF_PRODUCTION_CUTOVER:-}" != 1 || "$PF_ROOT" == */.worktrees/* ]]; then
  echo "REFUSED: historical Phase 0A spike installs the production Mac bundle identity; never run from the quality-parity worktree (plan Rule 14)" >&2
  exit 3
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPIKE="$ROOT/spikes/macspike"
BUNDLE_ID="com.anthony.personal-flow-menubar"
APP_NAME="Personal Flow Spike"
STAGE="$SPIKE/.build/stage/$APP_NAME.app"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -z "${IDENTITY:-}" ]; then
  echo "ERROR: no 'Apple Development' signing identity found."
  echo "Fix (2 min): Xcode → Settings → Accounts → sign in with your Apple ID."
  exit 1
fi
echo "Signing identity: $IDENTITY"

cd "$SPIKE"
SDKROOT="$(xcrun --show-sdk-path)" swift build -c release

rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
cp "$SPIKE/.build/release/FlowSpike" "$STAGE/Contents/MacOS/$APP_NAME"

cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSMicrophoneUsageDescription</key><string>Personal Flow records your voice while you hold the dictation key so it can be typed for you. Audio never leaves this Mac.</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$STAGE/Contents/Info.plist"

codesign --force --options runtime --sign "$IDENTITY" "$STAGE"
codesign -dv "$STAGE" 2>&1 | grep -E 'Identifier|Authority' | head -4

DEST="/Applications/$APP_NAME.app"
rm -rf "$DEST"
if ! ditto "$STAGE" "$DEST" 2>/dev/null; then
  DEST="$HOME/Applications/$APP_NAME.app"
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  ditto "$STAGE" "$DEST"
fi
echo "Installed: $DEST"
echo "Designated requirement (stability check):"
codesign -d -r- "$DEST" 2>&1 | tail -1
