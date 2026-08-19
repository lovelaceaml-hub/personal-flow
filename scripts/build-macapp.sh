#!/bin/bash
# Build + sign + install the Phase 1 Personal Flow menu-bar app.
#
# Adapted from scripts/build-macspike.sh, which proved the pattern in Phase 0A: signed with
# the free Apple Development certificate (NOT ad-hoc, per TN3127) so the TCC grants survive
# every rebuild, and under the SAME bundle id the spike used — deliberately, so the
# Accessibility and Microphone grants Anthony already gave carry straight over with no
# second round of prompts.
#
# Idempotent: safe to run again and again. Re-running quits a running copy, replaces the
# bundle in place, and prints the codesign designated requirement so a signing change that
# would cost the TCC grants is visible immediately.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
if [[ "$PF_ROOT" == */.worktrees/* ]]; then
  pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/macapp-check" --port "$PF_QP_PORT" \
    --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
fi
if [[ "${PF_PRODUCTION_CUTOVER:-}" != 1 || "$PF_ROOT" == */.worktrees/* ]]; then
  echo "REFUSED: this mutates production (LaunchAgent 8825 / Serve 8444 / /Applications/Personal Flow.app); only Step 15A's cutover may run it, with PF_PRODUCTION_CUTOVER=1 from the canonical root checkout" >&2
  exit 3
fi
ROOT="$PF_ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
APP_SOURCE="$ROOT/mac-app"
BUNDLE_ID="com.anthony.personal-flow-menubar"
APP_NAME="Personal Flow"
EXECUTABLE="PersonalFlowMenuBar"
SCRATCH="$(pf_scratch mac-app)"
STAGE="$SCRATCH/stage/$APP_NAME.app"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -z "${IDENTITY:-}" ]; then
  echo "ERROR: no 'Apple Development' signing identity found."
  echo "Fix (2 min): Xcode → Settings → Accounts → sign in with your Apple ID."
  exit 1
fi
echo "Signing identity: $IDENTITY"

cd "$APP_SOURCE"
mkdir -p "$SCRATCH"
SDKROOT="$(xcrun --show-sdk-path)" swift build -c release --product "$EXECUTABLE" \
  --scratch-path "$SCRATCH"

rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
cp "$SCRATCH/release/$EXECUTABLE" "$STAGE/Contents/MacOS/$APP_NAME"

# GENERATE_INFOPLIST_FILE has no equivalent in SwiftPM, so every identity key is spelled out
# here — a missing CFBundleIdentifier is the classic "installs fine, then macOS refuses to
# grant it anything" failure (docs/HANDOFF.md, Phase 0B).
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
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <!-- Agent app: lives in the menu bar, never in the Dock or the app switcher. -->
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Personal Flow records your voice while you hold the dictation key so it can be typed for you. Audio never leaves this Mac.</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$STAGE/Contents/Info.plist"

# Entitlements. `--options runtime` (the hardened runtime) is required for a stable TCC
# identity, but it also HARD-DENIES the microphone unless the app carries
# com.apple.security.device.audio-input. Without it macOS does not prompt, does not record
# a decision, and therefore never lists the app under Privacy & Security > Microphone —
# leaving a "denied" the user has no way to reach. Diagnosed 2026-08-05 after the app
# reported denied while BOTH TCC databases held no microphone row for it at all.
ENTITLEMENTS="$STAGE/../PersonalFlow.entitlements"
cat > "$ENTITLEMENTS" <<'ENTEOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.device.audio-input</key><true/>
</dict>
</plist>
ENTEOF
plutil -lint "$ENTITLEMENTS" >/dev/null

codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$STAGE"
codesign -dv "$STAGE" 2>&1 | grep -E 'Identifier|Authority' | head -4

# Prove the entitlement actually made it into the signature — a silent omission here is
# exactly the failure this block exists to prevent.
if codesign -d --entitlements - --xml "$STAGE" 2>/dev/null | plutil -p - 2>/dev/null \
     | grep -q "com.apple.security.device.audio-input"; then
  echo "Microphone entitlement: present"
else
  echo "ERROR: the audio-input entitlement is missing from the signature."
  exit 1
fi

# A running copy holds its own binary open; quitting first is what makes a re-run idempotent.
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  echo "Quitting the running copy…"
  pkill -x "$APP_NAME" || true
  sleep 1
fi

DEST="/Applications/$APP_NAME.app"
rm -rf "$DEST"
if ! ditto "$STAGE" "$DEST" 2>/dev/null; then
  DEST="$HOME/Applications/$APP_NAME.app"
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  ditto "$STAGE" "$DEST"
fi
echo "Installed: $DEST"

# Re-register with Launch Services. The install replaces the whole bundle, which can leave
# Launch Services holding a stale record — and when that happens `SMAppService.mainApp`
# reports `.notFound`, so "Start at Login" is dead with no explanation (hit 2026-08-05).
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$DEST" && echo "Launch Services: re-registered"
fi

SPIKE_APP="/Applications/Personal Flow Spike.app"
if [ -d "$SPIKE_APP" ]; then
  echo
  echo "NOTE: the Phase 0A spike is still installed at:"
  echo "  $SPIKE_APP"
  echo "It carries the SAME bundle id ($BUNDLE_ID), which can confuse macOS about which"
  echo "app owns the Accessibility and Microphone grants. Remove it when you are ready:"
  echo "  rm -rf \"$SPIKE_APP\""
fi

echo
echo "Designated requirement (TCC stability check — this string must not change between builds):"
codesign -d -r- "$DEST" 2>&1 | tail -1
echo
echo "Open it with:  open \"$DEST\""
