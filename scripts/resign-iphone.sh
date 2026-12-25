#!/bin/bash
# Build, verify, and install Personal Flow on every iPhone: the owner's first, then each family phone on the private list
# in ~/.personal-flow/phones.json. One that fails does not stop the others. PF_PHONE=owner or PF_PHONE=ID does only that
# one. add-family-phone.sh fills the list.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_DIR="$HOME/.personal-flow"
PHONES="$STATUS_DIR/phones.json"
MODE="${1:---auto}"
ALLOW_OLDER="${2:-}"
case "$#:$MODE $ALLOW_OLDER" in
  "0:--auto "|"1:--auto "|"1:--force "|"1:--build-only "|"2:--force --allow-older") ;;
  *) echo "Usage: $0 [--auto | --force [--allow-older] | --build-only]" >&2; exit 2 ;;
esac

umask 077
mkdir -p "$STATUS_DIR"
decide() { python3 -B "$ROOT/scripts/iphone_signing.py" "$@"; }

if [ -z "${PF_PHONE:-}" ]; then
  status=0
  PF_PHONE=owner /bin/bash "$0" "$@" || status=$?
  if ! family="$(decide phones "$PHONES")"; then
    echo "The list of family phones could not be read." >&2
    exit 1
  fi
  for id in $family; do
    echo "Family phone $id:"
    PF_PHONE="$id" /bin/bash "$0" "$@" || status=$?
  done
  exit "$status"
fi

config() { awk -v name="$1" '$1 == name {print $3}' "$ROOT/ios/Config/Shared.xcconfig"; }
if [ "$PF_PHONE" = owner ]; then
  STATUS_FILE="$STATUS_DIR/iphone-signing-status.json"
  IPHONE="your iPhone"
  THE_IPHONE="Your iPhone"
  DEVICE="${PF_IOS_DEVICE:-}"
  TEAM="$(config DEVELOPMENT_TEAM)"
  TARGET_BUNDLE="$(config PF_BUNDLE_ID_PREFIX)"
  TARGET_GROUP="$(config PF_APP_GROUP)"
  DERIVED="${PF_IOS_DERIVED_DATA:-/tmp/pf-ios-device}"
else
  mkdir -p "$STATUS_DIR/phones"
  STATUS_FILE="$STATUS_DIR/phones/$PF_PHONE.json"
  IPHONE="a family iPhone"
  THE_IPHONE="A family iPhone"
  ids="$(decide phone "$PHONES" "$PF_PHONE")" || exit 1
  read -r DEVICE TEAM TARGET_BUNDLE TARGET_GROUP <<<"$ids"
  # Family phones have the same ids, so they share this folder and a build takes less time after the first.
  DERIVED="${PF_IOS_DERIVED_DATA:-/tmp/pf-ios-device}-family"
fi
REMAINING_HOURS="$(decide hours "$STATUS_FILE")"
# Checks run at 8:00 AM and 11:30 PM. A new profile lasts 168 hours, so this renews every other day.
RENEW_BELOW=126
below() { [ "$REMAINING_HOURS" = "unknown" ] || [ "$REMAINING_HOURS" -lt "$1" ]; }
in_window() { below "$RENEW_BELOW"; }
# An early try that fails has days of further tries, so it stays quiet until this point.
urgent() { below 72; }

# Only the scheduled job sends notices. Someone who runs this by hand sees the output.
notify() {
  local title="Personal Flow stops opening on $IPHONE in $REMAINING_HOURS hours"
  [ "$MODE" = "--auto" ] || return 0
  if [ "$REMAINING_HOURS" = "unknown" ]; then
    title="The renewal of Personal Flow on $IPHONE stopped"
  elif [ "$REMAINING_HOURS" -lt 0 ]; then
    title="Personal Flow has expired on $IPHONE"
  elif [ "$REMAINING_HOURS" -ge 72 ]; then
    title="The update of Personal Flow on $IPHONE stopped"
  fi
  osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title (item 2 of argv)' \
    -e 'end run' "$1" "$title" >/dev/null 2>&1 || true
}

if [ "${PF_SIGNER_LOCKED:-}" != "1" ]; then
  status=0
  PF_SIGNER_LOCKED=1 lockf -t 0 "$STATUS_DIR/.iphone-signing.lock" /bin/bash "$0" "$MODE" \
    ${ALLOW_OLDER:+"$ALLOW_OLDER"} || status=$?
  if [ "$status" -eq 75 ]; then
    echo "An iPhone signing run is already in progress."
    if [ "$MODE" = "--auto" ]; then
      # Leave the other run alone. It may be waiting for the keychain.
      if urgent; then
        notify "Another renewal is still running, so this one did not start. Look for an open prompt on this Mac."
      fi
      exit 0
    fi
  fi
  exit "$status"
fi

DEV_JSON="$(mktemp -t pf-iphone-devices)"
XCODE_LOG="$(mktemp -t pf-iphone-build)"
SEE_LOG="See ~/.personal-flow/logs/iphone-signer.log."
# Each stage sets the notice for its own failure. An expired profile stops the app and
# keyboard from opening, so every scheduled failure in the last 72 hours is shown.
WARNING="Renewal could not read its settings. $SEE_LOG"
ALWAYS_NOTIFY=0
finish() {
  local status=$?
  rm -f "$DEV_JSON" "$XCODE_LOG"
  if [ -n "$WARNING" ] && { [ "$ALWAYS_NOTIFY" = 1 ] || urgent; }; then notify "$WARNING"; fi
  exit "$status"
}
trap finish EXIT

# The Hub shows the last lines of output, so the reason always comes last.
stop() {
  WARNING="$1${2:+ $2}"
  echo "$1" >&2
  exit 1
}
refuse() {
  ALWAYS_NOTIFY=1
  stop "$1 Nothing was installed."
}
show_errors() {
  { grep -a -i -m 5 -E 'error:|FailureReason|RecoverySuggestion' "$XCODE_LOG" || tail -n 5 "$XCODE_LOG"; } \
    | sed -E 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f-]{16,}/<id>/g' >&2
}

# Only these paths reach the iPhone app. Edits elsewhere, such as docs, do not block a renewal.
SOURCES=(ios shared scripts/resign-iphone.sh scripts/refresh_profiles.py scripts/iphone_signing.py)
read_source() {
  local branch changes
  SOURCE_PROBLEM=
  SOURCE_DIRTY=
  SOURCE_COMMIT="$(git -C "$ROOT" rev-parse --verify --quiet HEAD 2>/dev/null)" || SOURCE_COMMIT=
  branch="$(git -C "$ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null)" || branch="no branch"
  changes="$(git --no-optional-locks -C "$ROOT" status --porcelain --untracked-files=all \
    -- "${SOURCES[@]}" 2>/dev/null)" || SOURCE_COMMIT=
  if [ -n "$changes" ]; then SOURCE_DIRTY=1; fi
  if [ -z "$SOURCE_COMMIT" ]; then
    SOURCE_PROBLEM="Git could not read the Mac checkout."
  elif [ -n "$SOURCE_DIRTY" ]; then
    SOURCE_PROBLEM="The Mac checkout has uncommitted source changes."
  elif [ "$branch" != "main" ]; then
    SOURCE_PROBLEM="The Mac checkout is on $branch instead of main."
  fi
}
refuse_older() {
  if [ "$1" -gt "$TARGET_BUILD" ] && [ -z "$ALLOW_OLDER" ]; then
    if [ "$MODE" = "--force" ]; then echo "To go back on purpose, use --force --allow-older." >&2; fi
    refuse "$THE_IPHONE has build $1 and this checkout holds the older build $TARGET_BUILD."
  fi
}

TARGET_BUILD="$(config CURRENT_PROJECT_VERSION)"
TARGET_VERSION="$(config MARKETING_VERSION)"
[[ "$TARGET_BUILD" =~ ^[0-9]+$ && "$TARGET_VERSION" =~ ^[0-9]+[.][0-9]+$ ]] || stop "Shared.xcconfig has no usable version or build."
[[ "$TARGET_BUNDLE" =~ ^[a-zA-Z0-9]+([.][a-zA-Z0-9-]+)+$ ]] || stop "There is no usable bundle id."
[[ "$TARGET_GROUP" =~ ^group([.][a-zA-Z0-9-]+)+$ ]] || stop "There is no usable app group."
[[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || stop "There is no usable signing team."
export TARGET_BUNDLE TARGET_GROUP TARGET_TEAM="$TEAM"

# A newer build does not wait for the renewal day. It goes out at this check and takes a new profile along.
NEWEST_BUILD="$(decide newest-build "$STATUS_FILE")"
UPDATE=
if [ "$TARGET_BUILD" -gt "$NEWEST_BUILD" ]; then UPDATE=1; fi
if [ "$MODE" = "--auto" ] && [ -z "$UPDATE" ] && ! in_window; then
  echo "Provisioning has $REMAINING_HOURS hours remaining."
  exit 0
fi
REFRESH_BELOW="$RENEW_BELOW"
if [ "$MODE" = "--force" ] || [ -n "$UPDATE" ]; then REFRESH_BELOW=168; fi

read_source
if [ "$MODE" != "--build-only" ]; then
  refuse_older "$NEWEST_BUILD"
  if [ -n "$SOURCE_PROBLEM" ]; then
    if [ "$MODE" = "--auto" ]; then refuse "$SOURCE_PROBLEM"; fi
    echo "$SOURCE_PROBLEM Continuing because of --force."
  fi
fi

WARNING="This Mac could not look for $IPHONE. $SEE_LOG"
xcrun devicectl list devices --timeout 20 --json-output "$DEV_JSON" > /dev/null

DEVICE_ID="$(decide device "$DEV_JSON" "$STATUS_FILE" "$DEVICE" "$PHONES")"
DEVICE_UDID="$(decide udid "$DEV_JSON" "$DEVICE_ID")"
# Test only the selected phone. A disconnected phone can have a stale wired label.
if [ "$MODE" != "--build-only" ]; then
  if [ -z "$DEVICE_ID" ] || ! xcrun devicectl device info apps --device "$DEVICE_ID" \
      --bundle-id "$TARGET_BUNDLE" --timeout 15 --json-output "$DEV_JSON" > /dev/null 2>&1; then
    echo "The paired iPhone is unreachable over Wi-Fi or USB." >&2
    WARNING="$THE_IPHONE is locked or away. Unlock it on Wi-Fi or plug it in."
    if [ "$MODE" = "--auto" ] && [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -gt 0 ]; then exit 0; fi
    if [ "$MODE $REMAINING_HOURS" = "--auto unknown" ] && [ "$PF_PHONE" != owner ]; then
      WARNING=  # On the list and never installed. There is nothing on it that could stop.
      exit 0
    fi
    exit 1
  fi
  # An install from Xcode leaves no receipt, so ask the phone as well.
  NEWEST_BUILD="$(decide newest-build "$STATUS_FILE" "$DEV_JSON" "$TARGET_BUNDLE")"
  refuse_older "$NEWEST_BUILD"
fi

echo "Building and signing Personal Flow..."
# An iPhone that never had the app may be new to the Apple team, and Xcode adds only the one it builds for.
DESTINATION=("generic/platform=iOS")
if [ "$PF_PHONE" != owner ] && [ "$NEWEST_BUILD" -eq 0 ] && [ -n "$DEVICE_UDID" ]; then
  DESTINATION=("platform=iOS,id=$DEVICE_UDID" -allowProvisioningDeviceRegistration)
fi
# This Mac runs one heavy build at a time (see verify.sh). The limit is only on waiting for a turn,
# so a build that is waiting for the keychain is never interrupted.
TURN=(lockf -k -s -t "${PF_BUILD_WAIT:-1800}" "$HOME/.mac-build.lock")
if [ "${MAC_BUILD_LOCKED:-}" = "1" ]; then
  TURN=(env)
elif ! lockf -k -s -t 0 "$HOME/.mac-build.lock" true; then
  echo "Another build is running on this Mac. Waiting for it."
fi
status=0
"${TURN[@]}" python3 "$ROOT/scripts/refresh_profiles.py" "$REFRESH_BELOW" "$TEAM" "$TARGET_BUNDLE" \
  xcodebuild build -project "$ROOT/ios/PersonalFlow.xcodeproj" -scheme PersonalFlow \
  -configuration Release -destination "${DESTINATION[@]}" -derivedDataPath "$DERIVED" \
  -jobs 2 -allowProvisioningUpdates "DEVELOPMENT_TEAM=$TEAM" "PF_BUNDLE_ID_PREFIX=$TARGET_BUNDLE" \
  "PF_APP_GROUP=$TARGET_GROUP" >"$XCODE_LOG" 2>&1 || status=$?
if [ "$status" -eq 75 ]; then
  stop "Another build kept this Mac busy, so the iPhone build did not start."
elif [ "$status" -ne 0 ]; then
  show_errors
  if [ "$(decide build-failure "$XCODE_LOG")" = "signing" ]; then
    stop "Apple account or signing failed. Check your account in Xcode Settings." "$SEE_LOG"
  fi
  stop "The iPhone app did not build. The iPhone is not the problem." "$SEE_LOG"
fi
# Someone may have edited or switched the checkout while Xcode was reading it.
BUILT_COMMIT="$SOURCE_COMMIT"
read_source
if [ "$SOURCE_COMMIT" != "$BUILT_COMMIT" ]; then
  SOURCE_PROBLEM="The Mac checkout changed during the build."
  SOURCE_COMMIT="$BUILT_COMMIT"
  SOURCE_DIRTY=1
fi
if [ "$MODE" = "--auto" ] && [ -n "$SOURCE_PROBLEM" ]; then refuse "$SOURCE_PROBLEM"; fi

APP="$DERIVED/Build/Products/Release-iphoneos/Personal Flow.app"
WARNING="The signature or profile in the new iPhone app did not pass its checks. $SEE_LOG"
codesign --verify --deep --strict "$APP"

EXPIRES_AT="$(decide profiles "$APP" "$ROOT" "$TARGET_BUILD" "$TARGET_VERSION")"

if [ "$MODE" = "--build-only" ]; then
  echo "Signed release verified. Earliest profile expiry: $EXPIRES_AT."
  exit 0
fi

# Reinstalling a cached profile does not renew it. Leave the last verified date
# intact, report failure to the scheduled job and retry on the next check.
# A newer build is worth installing with the profile the phone already has.
if [ "$MODE" = "--auto" ] && [ "$REMAINING_HOURS" != "unknown" ]; then
  EXPIRY="$(decide expiry "$STATUS_FILE" "$EXPIRES_AT")"
  if [ "$EXPIRY" != "later" ] && [ "$UPDATE $EXPIRY" != "1 same" ]; then
    stop "Apple did not extend the 7-day profile. Nothing was installed. The next check tries again."
  fi
fi

if ! xcrun devicectl device install app --timeout 90 --device "$DEVICE_ID" "$APP" >"$XCODE_LOG" 2>&1; then
  show_errors
  case "$(decide install-failure "$XCODE_LOG")" in
    phone) stop "The install did not finish because $IPHONE is locked or away. Unlock it on Wi-Fi or plug it in." ;;
    signing) stop "$THE_IPHONE rejected the app's signature or profile." "$SEE_LOG" ;;
    *) stop "$THE_IPHONE did not accept the app." "$SEE_LOG" ;;
  esac
fi
WARNING="The app was sent, but $IPHONE did not confirm it. Unlock it and check again."
if ! xcrun devicectl device info apps --device "$DEVICE_ID" --bundle-id "$TARGET_BUNDLE" \
    --timeout 20 --json-output "$DEV_JSON" >"$XCODE_LOG" 2>&1; then
  echo "The iPhone did not confirm the installation. Signing status was not updated." >&2
  exit 1
fi
decide record "$STATUS_FILE" "$DEVICE_ID" "$EXPIRES_AT" "$DEV_JSON" "$APP" "$SOURCE_COMMIT" "$SOURCE_DIRTY"
WARNING=
echo "Installed. Earliest profile expiry: $EXPIRES_AT."
