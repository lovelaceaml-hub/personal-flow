#!/bin/bash
# Run on a disposable, fresh iPhone simulator. No hardware keyboard, dictation, network or login.
set -euo pipefail
cd "$(dirname "$0")"
device="${1:?supply a fresh iPhone simulator UDID}"
work="$(mktemp -d "${TMPDIR:-/tmp}/pf-pair.XXXXXX")"
echo "Comparison working directory $work"
project=("-project" "Comparison.xcodeproj" -scheme Comparison -configuration Debug -sdk iphonesimulator
         -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$work/build"
         -jobs "${PF_SWIFT_JOBS:-2}" -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1)
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
fi
echo "Building the comparison app and UI tests"
if ! xcodebuild "${project[@]}" build-for-testing >"$work/build.log" 2>&1; then
    grep -m 30 -E 'error:|failed|unavailable|not found' "$work/build.log" | cut -c1-380 || true
    tail -16 "$work/build.log" | cut -c1-360
    exit 1
fi
xcrun simctl boot "$device" || true
perl -e 'alarm 480; exec @ARGV' xcrun simctl bootstatus "$device" -b > "$work/boot.log" || { tail -12 "$work/boot.log"; exit 1; }
xcrun simctl list devices | awk -v udid="$device" '/^-- / {os=$0} index($0,udid) {print os, $0}'
xcrun simctl spawn "$device" defaults write -g KeyboardAutocorrection -bool YES
xcrun simctl spawn "$device" defaults write -g KeyboardContinuousPathEnabled -bool YES
echo "Comparing keyboards"
status=0
xcodebuild "${project[@]}" -resultBundlePath "$work/run.xcresult" \
    test-without-building 2>&1 | tee "$work/ui.log" | grep -E 'PF_RESULT|PF_WORD|PF_PROBE|PF_STRAIGHT|PF_PACE|BENCH_KEYS|Test Case|Error|error:|TEST |failed|started' || status=$?
if [[ -d "$work/run.xcresult" ]]; then
    xcrun xcresulttool export attachments --path "$work/run.xcresult" --output-path "$work/attachments" || true
    if [[ -n "${PF_KEYBOARD_PREVIEW_DIR:-}" ]]; then
        mkdir -p "$PF_KEYBOARD_PREVIEW_DIR"
        find "$work/attachments" -name '*.png' -exec cp {} "$PF_KEYBOARD_PREVIEW_DIR/" \;
    fi
fi
if [[ $status != 0 ]]; then tail -28 "$work/ui.log" | cut -c1-350; exit "$status"; fi
python3 score.py "$work/ui.log" "$work/attachments"
