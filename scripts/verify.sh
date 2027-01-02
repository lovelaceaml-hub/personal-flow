#!/bin/bash
# Local and CI verification. Each run writes its own diagnostics.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# This Mac runs one heavy build at a time, across every project and assistant. A second one waits.
# Checks that need no Apple tools skip the lock, and so does a system without lockf.
if [ "${1:-}" != "--portable" ] && [ "${MAC_BUILD_LOCKED:-}" != "1" ] && command -v lockf >/dev/null; then
  lockf -k -s -t 0 "$HOME/.mac-build.lock" true || echo "Another build is running on this Mac. Waiting for it."
  MAC_BUILD_LOCKED=1 exec lockf -k "$HOME/.mac-build.lock" /bin/bash "$ROOT/scripts/verify.sh" "$@"
fi

# shellcheck source=scripts/swift-scratch.sh
source "$ROOT/scripts/swift-scratch.sh"
LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pf-verify.XXXXXX")" || exit 1
SIMULATOR_TO_SHUT_DOWN=
cleanup() {
  if [ -n "$SIMULATOR_TO_SHUT_DOWN" ]; then
    perl -e 'alarm 15; exec @ARGV' xcrun simctl shutdown "$SIMULATOR_TO_SHUT_DOWN" >/dev/null 2>&1 || true
  fi
  rm -rf "$LOG_DIR"
}
trap cleanup EXIT

# --portable runs only what needs no Apple tools. The full run includes all of it.
PORTABLE=
SIMULATOR=
case "${1:-}" in
  "") ;;
  --portable)
    if [ "$#" -ne 1 ]; then echo "Usage: $0 [--portable | --simulator UDID]" >&2; exit 2; fi
    PORTABLE=yes ;;
  --simulator)
    if [ "$#" -ne 2 ]; then echo "Usage: $0 [--portable | --simulator UDID]" >&2; exit 2; fi
    SIMULATOR="$2" ;;
  *) echo "Usage: $0 [--portable | --simulator UDID]" >&2; exit 2 ;;
esac
FAIL=0
ok()  { echo "  OK   $1"; }
bad() { echo "  FAIL $1"; FAIL=1; }
# A step that was left out because the run is red already. It never turns the result green.
skipped() { echo "  SKIP $1"; }

echo "== Personal Flow verification =="

# 1. Privacy & secret scan on tracked files.
if ! git ls-files > "$LOG_DIR/tracked"; then
  bad "could not list tracked files"
elif grep -Eq '((^|/)data/|\.(db|sqlite|sqlite3|mobileprovision|p12|cer|ipa)$|(^|/)\.env($|\.)|\.(wav|m4a|caf|aac|mp3)$|spike-log|^daemon/)' "$LOG_DIR/tracked"; then
  bad "sensitive or retired file tracked in git"
else
  ok "no sensitive or retired files tracked"
fi

# Report only filenames so a suspected credential never appears in the log.
git grep -IlE 'sk-(proj|ant)-[A-Za-z0-9_-]{20,}|gsk_[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|BEGIN [A-Z ]*PRIVATE KEY' \
  -- . ':(exclude,glob)**/Tests/**' >"$LOG_DIR/credential-files"
case "$?" in
  0) bad "possible credential in a tracked file"; cat "$LOG_DIR/credential-files" ;;
  1) ok "no known credential patterns in tracked source" ;;
  *) bad "credential scan failed to run" ;;
esac

for script in scripts/*.sh; do
  bash -n "$script" && ok "shell syntax: $script" || bad "shell syntax: $script"
done

# The register behind docs/intelligence. Passed review dates are printed and never fail.
if python3 -B scripts/project_intelligence.py check; then ok "project register"; else bad "project register"; fi

# The family worker's deploy script, against a stand-in for Cloudflare. test-worker.mjs
# covers the worker itself and needs the miniflare package, so it runs by hand.
if python3 -B family/worker/test-deploy.py >"$LOG_DIR/family-deploy.log" 2>&1; then
  ok "Family worker deploy checks"
else
  bad "Family worker deploy checks"
  tail -20 "$LOG_DIR/family-deploy.log"
fi

if [ -n "$PORTABLE" ]; then
  # The other script tests drive Apple tools and run in the full check.
  if (cd scripts/tests && python3 -B -m unittest test_project_intelligence test_ci_scope test_housekeeping test_verify_stops_early); then
    ok "script tests that need no Apple tools"
  else
    bad "script tests that need no Apple tools"
  fi
  echo "== Personal Flow portable checks: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
  exit $FAIL
fi

# Synthetic fixtures run on every PR as well as both release configurations.
if python3 -B -m unittest discover -s scripts/tests && python3 scripts/benchmark-typing.py --check; then
  ok "Typing regression checks"
else
  bad "Typing regression checks"
fi

# 2. Swift unit test suites. Each package has its own scratch folder, so they run side by side.
# All of them compile first, because compiling takes the processor time that timed tests need.
packages=(shared/PersonalFlowContracts mac-app ios/KeyboardCore ios/AppCore)
# Once a suite has failed the result is red. Every suite still runs, so one run shows all failing tests, but the
# iPhone build and the simulator self-test are left out: on GitHub they held a Mac for 20 more minutes
# (pull request 95, December 24, 2026) while other pull requests waited for it.
SWIFT_FAILED=
builds=()
for pkg in "${packages[@]}"; do
  name="$(basename "$pkg")"
  (cd "$pkg" && pf_swift "$name" build --build-tests >"$LOG_DIR/$name.log" 2>&1) &
  builds+=("$!")
done
built=()
for pid in "${builds[@]}"; do
  if wait "$pid"; then built+=(yes); else built+=(no); fi
done
suites=()
for index in "${!packages[@]}"; do
  pkg="${packages[$index]}"
  name="$(basename "$pkg")"
  # A package that did not compile keeps its build log, and never runs an older build of its tests.
  if [ "${built[$index]}" = yes ]; then
    (cd "$pkg" && pf_swift "$name" test --skip-build >"$LOG_DIR/$name.log" 2>&1) &
  else
    false &
  fi
  suites+=("$!")
done
for index in "${!packages[@]}"; do
  pkg="${packages[$index]}"
  name="$(basename "$pkg")"
  if wait "${suites[$index]}"; then
    count="$(sed -nE 's/.*Test run with ([0-9]+) tests? in .* passed.*/\1/p' "$LOG_DIR/$name.log" | tail -1)"
    xctest_count="$(sed -nE 's/.*Executed ([0-9]+) tests?, with 0 failures.*/\1/p' "$LOG_DIR/$name.log" | tail -1)"
    ok "swift test: $pkg ($(( ${count:-0} + ${xctest_count:-0} )) passed)"
  else
    bad "swift test: $pkg"
    SWIFT_FAILED=yes
    # The final build lines can contain only warnings. Preserve the first
    # compiler diagnostic and test names as well as the test runner summary.
    grep -E 'error:|recorded an issue|Expectation failed|failed after' "$LOG_DIR/$name.log" | head -35 || true
    tail -25 "$LOG_DIR/$name.log"
  fi
done

# An isolated client exercises the same binary local integrations use.
if (cd mac-app && pf_swift mac-app build --product PersonalFlowMCP) &&
   mcp_bin="$(cd mac-app && pf_swift mac-app build --show-bin-path)" &&
   python3 scripts/check-meeting-mcp.py "$mcp_bin/PersonalFlowMCP"; then
  ok "Meeting MCP smoke"
else
  bad "Meeting MCP smoke"
fi

# 3. Build the real app and embedded extensions using the iPhone SDK.
build_iphone() {
  local sdk="$1" destination="$2" output="$3" configuration="$4"
  xcodebuild -project ios/PersonalFlow.xcodeproj -scheme PersonalFlow -configuration "$configuration" \
    -sdk "$sdk" -destination "$destination" -derivedDataPath "$output" \
    -jobs "${PF_SWIFT_JOBS:-2}" CODE_SIGNING_ALLOWED=NO SWIFT_COMPILATION_MODE=wholemodule build
}

if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  # A release run sets Release here, so one device build covers what the phone will get.
  device_configuration="${PF_IOS_CONFIGURATION:-Debug}"
  device_build="$(pf_scratch ios-device)"
  device_app="$device_build/Build/Products/$device_configuration-iphoneos/Personal Flow.app"
  if [ -n "$SWIFT_FAILED" ]; then
    skipped "iOS app build: a Swift suite failed"
  elif build_iphone iphoneos 'generic/platform=iOS' "$device_build" "$device_configuration" >"$LOG_DIR/ios-build.log" 2>&1 &&
     [ -d "$device_app/PlugIns/PersonalFlowKeyboard.appex" ] &&
     [ -d "$device_app/PlugIns/PersonalFlowWidgets.appex" ]; then
    ok "iOS app and both embedded extensions linked ($device_configuration)"
    for resource in english-swipe-lexicon.tsv english-words.tsv english-pairs.tsv english-context.tsv wordfreq-NOTICE.md emoji.tsv Unicode-LICENSE.txt; do
      packaged="$(find "$device_app/PlugIns/PersonalFlowKeyboard.appex" -type f -name "$resource" -print -quit)"
      if [ -n "$packaged" ] && cmp -s "ios/KeyboardCore/Sources/KeyboardCore/Resources/$resource" "$packaged"; then
        ok "keyboard resource: $resource"
      else
        bad "missing or changed keyboard resource: $resource"
      fi
    done
    du -sk "$device_app" "$device_app/PlugIns/"*.appex
  else
    bad "iOS app build or extension embedding"
    grep -m 8 'error:' "$LOG_DIR/ios-build.log" | cut -c1-350
    tail -25 "$LOG_DIR/ios-build.log" | cut -c1-300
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
else
  bad "iphoneos SDK not present (required for release verification)"
fi

# Run only on a designated test simulator. This uses a generated tone and no provider.
verify_simulator() {
  local sim_build app data report
  sim_build="$(pf_scratch ios-sim)"
  app="$sim_build/Build/Products/Debug-iphonesimulator/Personal Flow.app"
  # Start the simulator before compiling so a fresh runtime can initialize its services. On GitHub that
  # slows this build from 3 minutes to between 14 and 18. Compiling first was tried on December 24, 2026:
  # the build took 3 minutes, but install and launch then timed out on the simulator that had just started.
  if perl -e 'alarm 20; exec @ARGV' xcrun simctl boot "$SIMULATOR" >/dev/null 2>&1; then
    SIMULATOR_TO_SHUT_DOWN="$SIMULATOR"
  fi
  build_iphone iphonesimulator "id=$SIMULATOR" "$sim_build" Debug >"$LOG_DIR/sim-build.log" 2>&1 || return
  echo "Simulator build finished $SECONDS seconds into the check."
  perl -e 'alarm 480; exec @ARGV' xcrun simctl bootstatus "$SIMULATOR" -b ||
    { echo "Simulator did not become ready."; return 1; }
  echo "Simulator ready $SECONDS seconds into the check."
  # On cold runners, installation services may still be starting after bootstatus.
  if ! perl -e 'alarm 90; exec @ARGV' xcrun simctl install "$SIMULATOR" "$app"; then
    echo "Retrying simulator installation once."
    perl -e 'alarm 90; exec @ARGV' xcrun simctl install "$SIMULATOR" "$app" ||
      { echo "Simulator app installation failed."; return 1; }
  fi
  touch "$LOG_DIR/sim-start" || return
  perl -e 'alarm 40; exec @ARGV' xcrun simctl launch --terminate-running-process "$SIMULATOR" \
    com.anthony.personalflow -pfWebMicSelfTest ||
    { echo "Simulator app launch failed."; return 1; }
  data="$(perl -e 'alarm 15; exec @ARGV' xcrun simctl get_app_container "$SIMULATOR" com.anthony.personalflow data)" || return
  report="$data/Documents/webmic-selftest.json"

  # About 110 seconds of checks, and up to 60 for the first page on a simulator that has just started.
  local deadline=$((SECONDS + 240))
  while [ ! "$report" -nt "$LOG_DIR/sim-start" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 1; done
  [ "$report" -nt "$LOG_DIR/sim-start" ] || return 1
  if [ -n "${PF_KEYBOARD_PREVIEW_DIR:-}" ]; then
    mkdir -p "$PF_KEYBOARD_PREVIEW_DIR" || return
    for view in letters launch-help single-letter specific-prefix numbers symbols dark emoji search suggestions settings predictions previous correction typing learning phrases quick-edit wand wand-preview format list-preview edit-preview practice practice-compact boundary; do
      [ "$data/Documents/$view.png" -nt "$LOG_DIR/sim-start" ] || continue
      cp "$data/Documents/$view.png" "$PF_KEYBOARD_PREVIEW_DIR/$view.png" || return
    done
  fi
  python3 - "$report" <<'PYTHON'
import json
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
flags = ("routeSettings", "routeSetup", "routeHome", "keyboardAppScheme", "appLaunchHint", "appLaunchDismissal", "done", "complete", "wavHeaderOK", "restartComplete", "secondFinishIsNil",
         "keyboardGrid", "digits", "selectionSpace", "literalPeriod", "suggestedHeart", "replacedWord", "spaceAfterEmoji", "swipeEmoji",
         "ordinarySingleLetter", "specificPersonalPrefix", "removedPersonalWord",
         "predictionInput", "predictionInsert", "autocorrectionOffSwipe", "letterHitTesting",
         "allEightSwipes", "lastMorning", "lateTapChoice",
         "postLiftContext", "postLiftCursorSafe", "learnedPrediction", "pausedPrediction",
         "previousSwipe", "twoCorrections", "noImplicitLearning", "learnCorrection",
         "previousUndo", "latestUndo", "typedCorrection", "typedUndo",
         "cleanSelection", "undoMessage", "styleAfterClean", "styleFromOwnWords", "styleReplaces", "styleUndo", "wandDictationStyle",
         "styleOnCleanText", "styleChangeSafe", "stylePrivateBlocked", "formatSelection", "listPreview", "listUndo", "listCardinals", "listOrdinals",
         "longEditPreview", "editChangeSafe",
         "mixedRepairs", "backspaceReversal", "noReapply", "smartPunctuation",
         "numberedReturn", "returnAfterCorrection", "emptyMarkerExit", "checklistReturn", "phraseCompletion", "phraseUndo", "vocabularyLearning",
         "contextualCorrection", "contextualUndo", "contextualAmbiguity", "contextualPasteSafe",
         "repeatedUndo", "acceptedAgain", "tapFieldChangeSafe", "hostEchoes", "hiddenRecordingSaved", "cancelKeepsRecording",
         "practicePreviews", "boundaryOffered", "boundaryAuto", "boundaryBackspace",
         "wordFormCorrection", "wordFormUndo", "wordFormSafety",
         "combinedCorrection", "combinedBackspace", "initialCorrection",
         "everydayRepairs", "splitUndo", "compoundSafety", "editedToken", "typedCallbacks", "lateHostCorrection", "lateHostTooEarly",
         "swipeAfterCorrection", "selectionThenCorrection", "ignoredReturn", "returnAndTypedOn", "lateHostReturn", "lateHostUnseenDelete", "lateHostTwoSpaces", "lateHostShortWords", "olderTextAgain", "olderTextWords",
         "sentAndTypedOn", "lateHostRefusal", "fieldOptOut", "undoCursorSafe",
         "typedSnippet", "snippetLiteralUndo", "pastedSnippetUntouched", "snippetFieldChangeSafe",
         "privateSnippetBlocked", "secureSnippetBlocked", "snippetUndoFieldSafe",
         "quickTextSpace", "quickTextUndo", "quickTextPunctuation", "quickTextPasteBlocked", "quickTextFieldBlocked",
         "hundredSwipes", "warmSwipeUnder100ms", "detachedProxy", "detachedField",
         "continuousSwipes", "swipeCorrection", "swipeAfterChoice", "staleSwipeRejected",
         "delayedSwipeContext", "refreshedSwipe", "emojiSwipeSpace", "settingsSwipeSpace",
         "swipe", "autoInsert", "undo", "reviewAfterMove", "manualInsert", "accessRevoked", "twoResults", "quickNoteAudio",
         "continuousOffByDefault", "continuousStarts", "continuousSurvivesAppChange", "continuousTypedOnce",
         "continuousWaitsAfterMove", "continuousCallIsSaved", "continuousCancel", "continuousOutlivesKeyboard",
         "inPlaceStarts", "inPlaceOutlivesKeyboard", "inPlaceNextKeyboard", "inPlaceNumbers", "inPlaceFinishes",
         "inPlaceCancel", "inPlaceCancelKeeps", "inPlaceControl", "inPlaceSwitchOff", "inPlaceNoSound",
         "leavesNothing")
passed = (
    all(report.get(flag) is True for flag in flags)
    and all(report.get(key) is True for key in ("emojiOpens", "emojiSearchLocal", "emojiInsert", "emojiDelete", "emojiReturn"))
    and report.get("interrupted") is False
    and .95 <= report.get("coverage", 0) <= 1.05
    and abs(report.get("toneHz", 0) - 440) <= 2
)
print("Simulator recorder:", json.dumps(report, sort_keys=True))
raise SystemExit(0 if passed else 1)
PYTHON
}

# Use the fresh simulator after the timed Swift suites so the emulator does not compete with them.
if [[ -n "$SIMULATOR" && "${GITHUB_HEAD_REF:-}" == "codex/standard-typing" && -f bench/KeyboardComparison/run.sh ]]; then
  if bash bench/KeyboardComparison/run.sh "$SIMULATOR"; then
    ok "iPhone keyboard comparison"
  else
    bad "iPhone keyboard comparison"
  fi
  SIMULATOR_TO_SHUT_DOWN="$SIMULATOR"
fi

if [ -n "$SIMULATOR" ]; then
  if [ -n "$SWIFT_FAILED" ]; then
    skipped "iOS Simulator self-test: a Swift suite failed"
  elif verify_simulator; then
    ok "iOS Simulator capture, WAV, cancel/restart, swipe, emoji, insertion, review and undo"
  else
    bad "iOS Simulator recorder smoke"
    if [ -f "$LOG_DIR/sim-build.log" ]; then
      grep -m 8 'error:' "$LOG_DIR/sim-build.log" | cut -c1-350
      tail -12 "$LOG_DIR/sim-build.log" | cut -c1-300
    fi
  fi
  # For looking at, so only in a release run: pull requests wait for the same Macs. A missing picture says
  # nothing about the code, so it never fails the check. Without the simulator check no app is installed.
  if [ -z "$SWIFT_FAILED" ] && [ "${PF_IOS_CONFIGURATION:-}" = Release ] && [ -n "${PF_KEYBOARD_PREVIEW_DIR:-}" ]; then
    python3 scripts/app-pictures.py "$SIMULATOR" "$PF_KEYBOARD_PREVIEW_DIR" 2>&1 | tail -20 | cut -c1-300 || true
  fi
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
echo "== Personal Flow verification: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) =="
exit $FAIL
