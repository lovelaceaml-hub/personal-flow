#!/bin/bash
# Build and sign Personal Flow.app. Install and launch by default.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_SOURCE="$ROOT/mac-app"
BUNDLE_ID="com.anthony.personal-flow-menubar"
APP_NAME="Personal Flow"
EXECUTABLE="PersonalFlowMenuBar"
MCP_EXECUTABLE="PersonalFlowMCP"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
# shellcheck source=scripts/previous-apps.sh
source "$ROOT/scripts/previous-apps.sh"
# shellcheck source=scripts/database-copies.sh
source "$ROOT/scripts/database-copies.sh"
case "${1:---install}" in
  --install|--build-only) MODE="${1:---install}" ;;
  *) echo "Usage: $0 [--install | --build-only]" >&2; exit 2 ;;
esac
SCRATCH="$(pf_scratch mac-release)"
STAGE_DIR="$(mktemp -d -t pf-mac-stage)"
trap 'rm -rf "$STAGE_DIR"' EXIT
STAGE="$STAGE_DIR/$APP_NAME.app"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -z "${IDENTITY:-}" ]; then
  echo "ERROR: no 'Apple Development' signing identity found."
  exit 1
fi

cd "$APP_SOURCE"
if [ -n "${PF_MAC_EXECUTABLE:-}" ]; then
  # Only use the private release run after checking its logged digest.
  if [ -z "${PF_MAC_SHA256:-}" ] || [ "$(shasum -a 256 "$PF_MAC_EXECUTABLE" | awk '{print $1}')" != "$PF_MAC_SHA256" ]; then
    echo "Release executable checksum mismatch." >&2
    exit 1
  fi
  BINARY="$PF_MAC_EXECUTABLE"
  MCP_BINARY="${PF_MCP_EXECUTABLE:-$(dirname "$BINARY")/$MCP_EXECUTABLE}"
  if [ ! -f "$MCP_BINARY" ] || [ -z "${PF_MCP_SHA256:-}" ] || [ "$(shasum -a 256 "$MCP_BINARY" | awk '{print $1}')" != "$PF_MCP_SHA256" ]; then
    echo "Matching, verified MCP helper required for this release." >&2
    exit 1
  fi
else
  SDKROOT="$(xcrun --show-sdk-path)" pf_swift mac-release build -c release --product "$EXECUTABLE"
  SDKROOT="$(xcrun --show-sdk-path)" pf_swift mac-release build -c release --product "$MCP_EXECUTABLE"
  BINARY="$SCRATCH/release/$EXECUTABLE"
  MCP_BINARY="$SCRATCH/release/$MCP_EXECUTABLE"
fi

mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
install -m 755 "$BINARY" "$STAGE/Contents/MacOS/$APP_NAME"
install -m 755 "$MCP_BINARY" "$STAGE/Contents/MacOS/$MCP_EXECUTABLE"
codesign --force --options runtime --sign "$IDENTITY" "$STAGE/Contents/MacOS/$MCP_EXECUTABLE"
codesign --verify --strict "$STAGE/Contents/MacOS/$MCP_EXECUTABLE"

mkdir -p "$STAGE/Contents/Resources/FamilyCloud"
for file in deploy.py worker.mjs wrangler.toml; do
  install -m 644 "$ROOT/family/worker/$file" "$STAGE/Contents/Resources/FamilyCloud/$file"
done

cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.22</string>
  <key>CFBundleVersion</key><string>37</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>PFStyleCheck</key><integer>4</integer>
  <key>NSMicrophoneUsageDescription</key><string>Personal Flow uses the microphone to transcribe dictations, voice edits, notes and meetings you start.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Show upcoming meetings from calendars on this Mac when you enable calendar access.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Show your incomplete reminders when you enable reminders in Connections.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Include other speakers in a meeting when you choose to capture system audio.</string>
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
  # Beside this checkout's build files, so the next build replaces it and clean-worktree.sh removes it.
  STAGED="$PF_SCRATCH_ROOT/staged"
  rm -rf "$STAGED"
  mkdir -p "$STAGED"
  mv "$STAGE" "$STAGED/"
  codesign --verify --deep --strict "$STAGED/$APP_NAME.app"
  echo "Signed build: $STAGED/$APP_NAME.app"
  exit 0
fi

# Before anything is replaced, so a failed copy leaves the running app as it is.
NEW_VERSION="$(plutil -extract CFBundleShortVersionString raw "$STAGE/Contents/Info.plist")"
NEW_BUILD="$(plutil -extract CFBundleVersion raw "$STAGE/Contents/Info.plist")"
if ! pf_copy_database "$NEW_VERSION-build-$NEW_BUILD"; then
  echo "The library could not be copied. Nothing was installed." >&2
  exit 1
fi

DEST="/Applications/$APP_NAME.app"
# Stage on the destination volume. Do not remove the working copy until its
# replacement is complete, signed and ready to launch.
SWAP="$(mktemp -d "/Applications/.personal-flow-install.XXXXXX")"
ditto "$STAGE" "$SWAP/new.app"
codesign --verify --deep --strict "$SWAP/new.app"
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  pkill -x "$APP_NAME" || true
  for _ in {1..30}; do
    pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
    sleep 0.1
  done
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "Personal Flow is still running. Installation cancelled." >&2
    exit 1
  fi
fi
if [ -d "$DEST" ]; then mv "$DEST" "$SWAP/previous.app"; fi
restore_previous() {
  if [ -d "$DEST" ]; then mv "$DEST" "$SWAP/failed.app"; fi
  if [ -d "$SWAP/previous.app" ]; then
    mv "$SWAP/previous.app" "$DEST"
    open "$DEST"
  fi
  echo "The replacement did not launch. Check the signed build." >&2
  exit 1
}
mv "$SWAP/new.app" "$DEST" || restore_previous
codesign --verify --deep --strict "$DEST" || restore_previous
echo "Installed: $DEST"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
fi

open "$DEST" || restore_previous
sleep 2
pgrep -x "$APP_NAME" > /dev/null || restore_previous
echo "Launched $DEST"
echo "Now update the installed table in docs/HANDOFF.md (G-28)."
if [ -d "$SWAP/previous.app" ]; then
  # The new app is already running, so a failed copy only leaves the old one where it is.
  if pf_keep_previous "$SWAP/previous.app"; then
    rm -rf "$SWAP/previous.app"
  else
    echo "The replaced app could not be kept. It is still at $SWAP/previous.app" >&2
    exit 0
  fi
fi
rmdir "$SWAP"
