#!/bin/bash
# Build and sign Personal Flow.app. Install and launch by default.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_SOURCE="$ROOT/mac-app"
BUNDLE_ID="com.anthony.personal-flow-menubar"
APP_NAME="Personal Flow"
EXECUTABLE="PersonalFlowMenuBar"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
case "${1:---install}" in
  --install|--build-only) MODE="${1:---install}" ;;
  *) echo "Usage: $0 [--install | --build-only]" >&2; exit 2 ;;
esac
SCRATCH="$(pf_scratch mac-release)"
STAGE_DIR="$(mktemp -d -t pf-mac-stage)"
STAGE="$STAGE_DIR/$APP_NAME.app"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -z "${IDENTITY:-}" ]; then
  echo "ERROR: no 'Apple Development' signing identity found."
  exit 1
fi
echo "Signing identity: $IDENTITY"

cd "$APP_SOURCE"
SDKROOT="$(xcrun --show-sdk-path)" pf_swift mac-release build -c release --product "$EXECUTABLE"

mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$SCRATCH/release/$EXECUTABLE" "$STAGE/Contents/MacOS/$APP_NAME"

if [ -f "$ROOT/scripts/make-icon.py" ]; then
  python3 "$ROOT/scripts/make-icon.py" "$STAGE/Contents/Resources/AppIcon.icns" >/dev/null 2>&1 || true
fi

cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Personal Flow records your voice while you hold the dictation key so it can be transcribed and cleaned up for you.</string>
  <key>NSAppleEventsUsageDescription</key><string>Personal Flow pastes dictated text into your active app.</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$STAGE/Contents/Info.plist" >/dev/null

ENTITLEMENTS="$STAGE_DIR/PersonalFlow.entitlements"
cat > "$ENTITLEMENTS" <<'ENTEOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.device.audio-input</key><true/>
</dict>
</plist>
ENTEOF

codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$STAGE"
codesign -d --entitlements - --xml "$STAGE" 2>/dev/null | plutil -p - 2>/dev/null | grep -q "com.apple.security.device.audio-input"

codesign --verify --deep --strict "$STAGE"
if [ "$MODE" = "--build-only" ]; then
  echo "Signed build: $STAGE"
  exit 0
fi

if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  pkill -x "$APP_NAME" || true
  sleep 1
fi

DEST="/Applications/$APP_NAME.app"
rm -rf "$DEST"
ditto "$STAGE" "$DEST"
echo "Installed: $DEST"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
fi

codesign -d -r- "$DEST" 2>&1 | tail -1
open "$DEST"
echo "Launched $DEST"
