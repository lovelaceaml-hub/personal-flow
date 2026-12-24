#!/bin/bash
# Build, verify, and install Personal Flow on the paired iPhone.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_DIR="$HOME/.personal-flow"
STATUS_FILE="$STATUS_DIR/iphone-signing-status.json"
DERIVED="${PF_IOS_DERIVED_DATA:-/tmp/pf-ios-device}"
MODE="${1:---auto}"
ALLOW_OLDER="${2:-}"
case "$#:$MODE $ALLOW_OLDER" in
  "0:--auto "|"1:--auto "|"1:--force "|"1:--build-only "|"2:--force --allow-older") ;;
  *) echo "Usage: $0 [--auto | --force [--allow-older] | --build-only]" >&2; exit 2 ;;
esac

umask 077
mkdir -p "$STATUS_DIR"
decide() { python3 -B "$ROOT/scripts/iphone_signing.py" "$@"; }
REMAINING_HOURS="$(decide hours "$STATUS_FILE")"
in_window() { [ "$REMAINING_HOURS" = "unknown" ] || [ "$REMAINING_HOURS" -lt 72 ]; }

# Only the scheduled job sends notices. Someone who runs this by hand sees the output.
notify() {
  local title="Personal Flow stops opening in $REMAINING_HOURS hours"
  [ "$MODE" = "--auto" ] || return 0
  if [ "$REMAINING_HOURS" = "unknown" ]; then
    title="Personal Flow iPhone renewal stopped"
  elif [ "$REMAINING_HOURS" -lt 0 ]; then
    title="Personal Flow has expired on your iPhone"
  elif [ "$REMAINING_HOURS" -ge 72 ]; then
    title="Personal Flow iPhone update stopped"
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
      if in_window; then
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
# keyboard from opening, so every scheduled failure inside the renewal window is shown.
WARNING="Renewal could not read its settings. $SEE_LOG"
ALWAYS_NOTIFY=0
finish() {
  local status=$?
  rm -f "$DEV_JSON" "$XCODE_LOG"
  if [ -n "$WARNING" ] && { [ "$ALWAYS_NOTIFY" = 1 ] || in_window; }; then notify "$WARNING"; fi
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
    refuse "The iPhone has build $1 and this checkout holds the older build $TARGET_BUILD."
  fi
}

# A staged release can be installed with the current valid profile. Normal
# renewal still requires a later expiry and keeps its existing schedule.
TARGET_BUILD="$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
TARGET_VERSION="$(awk '$1 == "MARKETING_VERSION" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
[[ "$TARGET_BUILD" =~ ^[0-9]+$ && "$TARGET_VERSION" =~ ^[0-9]+[.][0-9]+$ ]] || stop "Shared.xcconfig has no usable version or build."
TARGET_BUNDLE="$(awk '$1 == "PF_BUNDLE_ID_PREFIX" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
[[ "$TARGET_BUNDLE" =~ ^[a-zA-Z0-9]+([.][a-zA-Z0-9-]+)+$ ]] || stop "Shared.xcconfig has no usable bundle id."
export TARGET_BUNDLE
PENDING="$STATUS_DIR/Pending-$TARGET_BUILD/Personal Flow.app"
UPGRADE=0
if [ "$MODE" = "--auto" ] && [ -d "$PENDING" ] && [ -f "$STATUS_FILE" ]; then
  if python3 - "$STATUS_FILE" "$TARGET_BUILD" "$TARGET_VERSION" <<'PYUP'
import json, sys
from datetime import datetime, timezone
from pathlib import Path
state = json.loads(Path(sys.argv[1]).read_text())
old = str(state.get("build", ""))
try:
    expires = datetime.fromisoformat(state["expires_at"].replace("Z", "+00:00"))
    valid = (expires - datetime.now(timezone.utc)).total_seconds() > 12 * 3600
except (KeyError, TypeError, ValueError):
    valid = False
ok = (valid and bool(state.get("device_id")) and old.isdigit()
      and int(old) < int(sys.argv[2]) and state.get("version") == sys.argv[3])
sys.exit(0 if ok else 1)
PYUP
  then
    UPGRADE=1
  fi
fi

if [ "$MODE" = "--auto" ] && [ "$UPGRADE" = 0 ] && ! in_window; then
  echo "Provisioning has $REMAINING_HOURS hours remaining."
  exit 0
fi

read_source
if [ "$MODE" != "--build-only" ]; then
  NEWEST_BUILD="$(decide newest-build "$STATUS_FILE")"
  refuse_older "$NEWEST_BUILD"
  if [ -n "$SOURCE_PROBLEM" ]; then
    if [ "$MODE" = "--auto" ]; then refuse "$SOURCE_PROBLEM"; fi
    echo "$SOURCE_PROBLEM Continuing because of --force."
  fi
fi

WARNING="This Mac could not look for your iPhone. $SEE_LOG"
xcrun devicectl list devices --timeout 20 --json-output "$DEV_JSON" > /dev/null

if [ "$UPGRADE" = 1 ] && [ -n "${PF_IOS_DEVICE:-}" ]; then
  python3 - "$STATUS_FILE" "$PF_IOS_DEVICE" <<'PYID'
import json, sys
from pathlib import Path
if json.loads(Path(sys.argv[1]).read_text()).get("device_id") != sys.argv[2]:
    sys.exit("Staged update requires the pinned owner device.")
PYID
fi
DEVICE_ID="$(python3 - "$DEV_JSON" "$STATUS_FILE" "${PF_IOS_DEVICE:-}" <<'PY'
import json
import sys
from pathlib import Path

preferred = sys.argv[3]
if not preferred:
    try:
        preferred = json.loads(Path(sys.argv[2]).read_text()).get("device_id", "")
    except (OSError, ValueError):
        pass

eligible = []
for device in json.loads(Path(sys.argv[1]).read_text())["result"]["devices"]:
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    if hardware.get("reality") == "simulated":
        continue
    if not any(hardware.get(key, "").startswith("iPhone") for key in ("marketingName", "productType")):
        continue
    if connection.get("pairingState") == "paired" and (
        connection.get("tunnelState") in ("connected", "available")
        or (connection.get("transportType") in ("wired", "localNetwork")
            and connection.get("tunnelState") != "unavailable")
    ):
        eligible.append(device)
if preferred:
    for device in eligible:
        if preferred in (device["identifier"], device.get("hardwareProperties", {}).get("udid")):
            print(device["identifier"])
            break
elif len(eligible) == 1:
    print(eligible[0]["identifier"])
elif len(eligible) > 1:
    sys.exit("More than one iPhone is paired. Set PF_IOS_DEVICE to the intended phone’s identifier.")
PY
)"
# Test only the selected phone. A disconnected phone can have a stale wired label.
if [ "$MODE" != "--build-only" ]; then
  if [ -z "$DEVICE_ID" ] || ! xcrun devicectl device info apps --device "$DEVICE_ID" \
      --bundle-id "$TARGET_BUNDLE" --timeout 15 --json-output "$DEV_JSON" > /dev/null 2>&1; then
    echo "The paired iPhone is unreachable over Wi-Fi or USB." >&2
    WARNING="Your iPhone is locked or away. Unlock it on Wi-Fi or plug it in."
    if [ "$MODE" = "--auto" ] && [ "$REMAINING_HOURS" != "unknown" ] && [ "$REMAINING_HOURS" -gt 0 ]; then exit 0; fi
    exit 1
  fi
  # An install from Xcode leaves no receipt, so ask the phone as well.
  NEWEST_BUILD="$(decide newest-build "$STATUS_FILE" "$DEV_JSON" "$TARGET_BUNDLE")"
  refuse_older "$NEWEST_BUILD"
fi

if [ "$UPGRADE" = 1 ]; then
  ALWAYS_NOTIFY=1
  WARNING="The staged iPhone update did not pass its checks. $SEE_LOG"
  # Recheck the actual installed version before using a staged release.
  xcrun devicectl device info apps --device "$DEVICE_ID" --bundle-id "$TARGET_BUNDLE" \
    --timeout 20 --json-output "$DEV_JSON" >"$XCODE_LOG" 2>&1
  python3 - "$DEV_JSON" "$STATUS_FILE" "$DEVICE_ID" "$TARGET_BUILD" "$TARGET_VERSION" <<'PYINST'
import json, os, sys
from pathlib import Path
apps = json.loads(Path(sys.argv[1]).read_text())["result"]["apps"]
state = json.loads(Path(sys.argv[2]).read_text())
if state.get("device_id") != sys.argv[3]:
    sys.exit("Unexpected device.")
matches = [a for a in apps if a.get("bundleIdentifier") == os.environ["TARGET_BUNDLE"]]
if len(matches) != 1:
    sys.exit("Owner app is missing or ambiguous. Staged update stopped.")
app = matches[0]
if (app.get("version"), str(app.get("bundleVersion"))) != (state["version"], str(state["build"])):
    sys.exit("Installed version differs from the signing receipt. Staged update stopped.")
if app["version"] != sys.argv[5] or int(app["bundleVersion"]) >= int(sys.argv[4]):
    sys.exit("Staged update would downgrade the app.")
PYINST
  APP="$PENDING"
else
  echo "Building and signing Personal Flow..."
  TEAM="$(awk '$1 == "DEVELOPMENT_TEAM" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
  [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || stop "Shared.xcconfig has no usable signing team."
  # This Mac runs one heavy build at a time (see verify.sh). The limit is only on waiting for a turn,
  # so a build that is waiting for the keychain is never interrupted.
  TURN=(lockf -k -s -t "${PF_BUILD_WAIT:-1800}" "$HOME/.mac-build.lock")
  if [ "${MAC_BUILD_LOCKED:-}" = "1" ]; then
    TURN=(env)
  elif ! lockf -k -s -t 0 "$HOME/.mac-build.lock" true; then
    echo "Another build is running on this Mac. Waiting for it."
  fi
  status=0
  "${TURN[@]}" python3 "$ROOT/scripts/refresh_profiles.py" "$TEAM" "$TARGET_BUNDLE" \
    xcodebuild build -project "$ROOT/ios/PersonalFlow.xcodeproj" -scheme PersonalFlow \
    -configuration Release -destination "generic/platform=iOS" -derivedDataPath "$DERIVED" \
    -jobs 2 -allowProvisioningUpdates >"$XCODE_LOG" 2>&1 || status=$?
  if [ "$status" -eq 75 ]; then
    stop "Another build kept this Mac busy, so the iPhone build did not start."
  elif [ "$status" -ne 0 ]; then
    show_errors
    if [ "$(decide build-failure "$XCODE_LOG")" = "signing" ]; then
      stop "Apple account or signing failed. Check your account in Xcode Settings." "$SEE_LOG"
    fi
    stop "The iPhone app did not build. Your iPhone is not the problem." "$SEE_LOG"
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
fi
WARNING="The signature or profile in the new iPhone app did not pass its checks. $SEE_LOG"
codesign --verify --deep --strict "$APP"

EXPIRES_AT="$(python3 - "$APP" "$ROOT" "$UPGRADE" "$TARGET_BUILD" "$TARGET_VERSION" <<'PY'
import fnmatch
import os
import plistlib
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

app, root = map(Path, sys.argv[1:3])
upgrade, target_build, target_version = sys.argv[3:]
expires_at = []
for bundle, config in (
    (app, "App"),
    (app / "PlugIns/PersonalFlowKeyboard.appex", "Keyboard"),
    (app / "PlugIns/PersonalFlowWidgets.appex", "Widgets"),
):
    profile = bundle / "embedded.mobileprovision"
    granted = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile]))
    requires = plistlib.loads((root / f"ios/Config/{config}.entitlements").read_bytes())
    signed = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", "--xml", bundle], stderr=subprocess.DEVNULL
    ))
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    suffix = {"App": "", "Keyboard": ".keyboard", "Widgets": ".widgets"}[config]
    bid = os.environ["TARGET_BUNDLE"] + suffix
    if (info.get("CFBundleIdentifier"), str(info.get("CFBundleVersion")), info.get("CFBundleShortVersionString")) != (bid, target_build, target_version):
        sys.exit(f"{config} is not version {target_version} build {target_build}.")
    if upgrade == "1":
        prefix = granted["ApplicationIdentifierPrefix"][0] + "."
        if signed.get("application-identifier") != prefix + bid or granted["Entitlements"].get("application-identifier") != prefix + bid:
            sys.exit("Staged signing identity mismatch.")
        if signed.get("com.apple.developer.team-identifier") != granted["Entitlements"].get("com.apple.developer.team-identifier"):
            sys.exit("Staged signing team mismatch.")
    expiry = granted["ExpirationDate"].replace(tzinfo=timezone.utc)
    if expiry <= datetime.now(timezone.utc):
        sys.exit(f"{config} provisioning profile is expired.")
    for entitlement in requires:
        rules = granted["Entitlements"].get(entitlement, [])
        values = signed.get(entitlement, [])
        expected = [value.replace("$(AppIdentifierPrefix)", granted["ApplicationIdentifierPrefix"][0] + ".")
                    for value in requires[entitlement]]
        if any(value not in values or not any(fnmatch.fnmatchcase(value, rule) for rule in rules)
               for value in expected):
            sys.exit(f"{config} is missing a required entitlement: {entitlement}")
    expires_at.append(expiry)
print(min(expires_at).strftime("%Y-%m-%dT%H:%M:%SZ"))
PY
)"

if [ "$MODE" = "--build-only" ]; then
  echo "Signed release verified. Earliest profile expiry: $EXPIRES_AT."
  exit 0
fi

# Reinstalling a cached profile does not renew it. Leave the last verified date
# intact, report failure to the scheduled job and retry on the next check.
if [ "$MODE" = "--auto" ] && [ "$REMAINING_HOURS" != "unknown" ]; then
  EXPIRY="$(decide expiry "$STATUS_FILE" "$EXPIRES_AT")"
  if [ "$UPGRADE" = 0 ] && [ "$EXPIRY" != "later" ]; then
    stop "Apple did not extend the 7-day profile. Nothing was installed. The next check tries again."
  elif [ "$EXPIRY" = "earlier" ]; then
    refuse "The staged update would shorten the current profile."
  fi
fi

if ! xcrun devicectl device install app --timeout 90 --device "$DEVICE_ID" "$APP" >"$XCODE_LOG" 2>&1; then
  show_errors
  case "$(decide install-failure "$XCODE_LOG")" in
    phone) stop "The install did not finish because your iPhone is locked or away. Unlock it on Wi-Fi or plug it in." ;;
    signing) stop "The iPhone rejected the app's signature or profile." "$SEE_LOG" ;;
    *) stop "The iPhone did not accept the app." "$SEE_LOG" ;;
  esac
fi
WARNING="The app was sent, but your iPhone did not confirm it. Unlock it and check again."
if ! xcrun devicectl device info apps --device "$DEVICE_ID" --bundle-id "$TARGET_BUNDLE" \
    --timeout 20 --json-output "$DEV_JSON" >"$XCODE_LOG" 2>&1; then
  echo "The iPhone did not confirm the installation. Signing status was not updated." >&2
  exit 1
fi
# A staged app was built earlier, so this checkout cannot name its source.
if [ "$UPGRADE" = 1 ]; then SOURCE_COMMIT= SOURCE_DIRTY=; fi
python3 - "$STATUS_FILE" "$DEVICE_ID" "$EXPIRES_AT" "$DEV_JSON" "$APP" "$SOURCE_COMMIT" "$SOURCE_DIRTY" <<'PY'
import json
import os
import plistlib
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

target = Path(sys.argv[1])
info = plistlib.loads((Path(sys.argv[5]) / "Info.plist").read_bytes())
apps = json.loads(Path(sys.argv[4]).read_text())["result"]["apps"]
if not any(app.get("bundleIdentifier") == info["CFBundleIdentifier"]
           and app.get("bundleVersion") == info["CFBundleVersion"]
           and app.get("version") == info["CFBundleShortVersionString"] for app in apps):
    sys.exit("Installed version did not match. Signing status was not updated.")
source = {"source_commit": sys.argv[6], "source_dirty": bool(sys.argv[7])} if sys.argv[6] else {}
print(f'Verified Personal Flow {info["CFBundleShortVersionString"]} build {info["CFBundleVersion"]} on the iPhone.')
with tempfile.NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as output:
    json.dump({
        "device_id": sys.argv[2],
        "expires_at": sys.argv[3],
        "build": info["CFBundleVersion"],
        "version": info["CFBundleShortVersionString"],
        "refreshed_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        **source,
    }, output)
    output.write("\n")
os.replace(output.name, target)
PY
if [ "$UPGRADE" = 1 ]; then
  python3 - "$PENDING" <<'PYCLEAN'
import shutil, sys
from pathlib import Path
app = Path(sys.argv[1])
if app.name == "Personal Flow.app" and not app.is_symlink():
    shutil.rmtree(app)
PYCLEAN
fi
WARNING=
echo "Installed. Earliest profile expiry: $EXPIRES_AT."
