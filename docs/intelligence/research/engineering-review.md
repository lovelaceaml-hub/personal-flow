# Personal Flow engineering review

Reviewed 2026-12-23 at `89e4f91` (main plus the unmerged iPhone Duo split keyboard, iPhone 3.4 build 33). Scope: correctness, reliability, efficiency, structure, and the build, test, signing and release workflows. Everything here comes from reading the code. Nothing was built, run or installed, and no user data was opened. No secrets were found in the tree.

Labels: **CONFIRMED** means the path was traced end to end in code. **PLAUSIBLE** means the code path exists but the trigger depends on hardware, timing or a third party that could not be exercised. Sizes are S (under half a day), M (one to two days), L (more).

Paths are relative to the `duo-split-keyboard` worktree. `S/` is `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/`, `M/` is `mac-app/Sources/`, `K/` is `ios/KeyboardCore/Sources/KeyboardCore/`, `A/` is `ios/AppCore/Sources/AppCore/`.

Fuller notes per lane, with the disproof attempts, are in `parts/mac.md`, `parts/shared.md` and `parts/workflows-ios.md` beside this file.

## Verdict on the split keyboard diff

**Nothing in the diff's code should block releasing it.** On every device except the open Duo held sideways the arrangement is `.standard`, the standard grid is the same arithmetic moved into `standardRows` and is pinned by `KeyboardFrameBaselineTests`, and the one behaviour change that reaches all phones (the space key now owns its own press state, `KeyboardRootView.swift:1066-1086`, `SpacePress.swift:265-302`) was traced through tap, hold-then-slide, system cancel, panel open and key disappearance and behaves as before. A wrong posture reading fails safe: a false negative shows the ordinary keyboard.

Three things must be done around the release, none of them inside the diff's logic:

1. **Release order (blocking precondition, defect 1).** The renewal job builds whatever the main checkout holds, and that checkout is 3.3 build 32. Installing 3.4 from the worktree and leaving main alone means the next scheduled renewal puts 3.3 back. Merge, update the main checkout, then install from there, or add the build-number guard first.
2. **Device checks the design doc itself lists as open** (`docs/design/iphone-duo.md`, "Still to check"): that the extension sees the 951 by 669 screen, the real keyboard width, and folding or turning while typing, swiping and dictating. If iOS recreates the input view controller on a fold, a dictation in progress goes to History with Retry and is not inserted (`KeyboardDictation.swift:290-296`). That is safe but worth knowing before relying on it.
3. **Two small loose ends.** The Duo preference transfer rewrites swipe calibration without the new `split` profile (`S/KeyboardPreferenceTransfer.swift:199-222` against `K/SwipeCalibration.swift:87-91`); only an out-of-order transfer hits it, and it is a one-line fix. The design doc says the open keyboard is 260 points tall and `OpenKeyboard.height` is 278 (`K/KeyboardArrangement.swift:35`); reconcile whichever is stale.

Lower-priority observations on the diff, none blocking:
- Unfolding while sideways sets the height from the old screen for one pass (`KeyboardViewController.swift:134-137` reads `screen.bounds` before it updates), then `viewWillLayoutSubviews` corrects it. Expect at most one frame at 246 points. PLAUSIBLE.
- Full on the open screen, the open screen upright and any phone in landscape all learn into the one `landscape` tap and swipe profile (`KeyboardRootView.swift:1034-1045`, `K/TapCalibration.swift:137-141`). Shifts are capped at 8% of a key so harm is small. It is already in the backlog.
- Both copies of G (and V) on Split feed one calibration sample (`K/TapCalibration.swift:75-84`). Left-thumb and right-thumb bias point opposite ways and cancel, so those two keys will not learn. Cosmetic.
- A path that passes both copies of G and V decodes up to four times on the main thread (`K/KeyboardGrid.swift:232-259`, `K/SwipeDecoder.swift:111-123`). Rare, and bounded.
- The tests for the diff are real: 21 geometry, posture and decoding cases in `KeyboardSplitTests.swift` run in `swift test`. What they cannot see is `KeyboardRootView`, `KeyboardFold` and the panels, which compile only for iOS (see defect 16).

## (a) Defects, ranked by harm to the user

### 1. A scheduled renewal can downgrade the phone or install unfinished work. CONFIRMED. S
- **Where:** `scripts/resign-iphone.sh:5` (`ROOT` is whichever checkout holds the script), `:172-186` (builds it as it stands), `:246-262` (compares profile expiry only, never the build number). `M/PersonalFlowMenuBar/Hub/HubModel.swift:523-531` hard-codes the same checkout.
- **Scenario:** install split keyboard 3.4 (33) from the worktree. Within four days the 10:15 job runs from main, builds 3.3 (32), gets a later expiry, passes the check and installs. The split keyboard is gone and an older binary opens newer data. The same path installs a half-finished branch if main is left on one, and fails every run if that branch does not compile. This assumes `devicectl` accepts a lower development build, which it does today.
- **Fix:** in `--auto`, refuse when the built build number is below the receipt's and notify. Record the source commit in the receipt. Have the scheduled job build a pinned clean worktree (a release tag), and refuse a dirty tree.
- **Test:** `scripts/tests/test_iphone_update.py`: receipt build 33, target 32, expiry in window, succeeding fake `xcodebuild`; expect no install. Today the stub always fails, so no test reaches a successful renewal install.

### 2. Renewal failures are reported with the wrong cause or not at all. CONFIRMED. S
- **Where:** `scripts/resign-iphone.sh:80` (one message, "keep your iPhone unlocked", for build, account, quota and profile-not-extended failures), `:19-24` (exits 0 silently while another run holds the lock; `xcodebuild` at `:176` has no bound, so a run waiting on a dialog blocks every later one), `:86` (no notice when status is unknown; negative hours after expiry). `docs/SETUP-GUIDE.md:36` describes 48 and 24 hour reminders that do not exist.
- **Scenario:** Xcode's account session expires. Each run fails and tells Anthony to unlock the phone. He does, nothing changes, and the profile runs out with the phone away from the Mac. Nothing ever reaches the phone itself.
- **Fix:** a message per stage. When the lock is busy inside the window, notify rather than kill (a process may be waiting on the keychain). Schedule local notifications on the phone from the embedded profile's expiry at each app launch.
- **Test:** fake `xcodebuild` exits 65 inside the window; the notification stub must name the build, not the phone. Lock held: a notification is sent.

### 3. Esc pressed for any reason destroys a hands-free recording on the Mac. CONFIRMED. M
- **Where:** `M/PersonalFlowMenuBar/HotkeyManager.swift:211` (global tap, any Esc key-down) to `M/PersonalFlowCore/DictationStateMachine.swift:345-351` (`.deleteRecording`) to `M/PersonalFlowMenuBar/AppController.swift:449-462` (no History row exists yet, so the audio file is removed).
- **Scenario:** double-tap Fn, speak for eight minutes while working, press Esc to close a popup. The recording is deleted with no History row, no toast and no Undo. During "Transcribing" the row becomes cancelled with no error code, so Retry is never offered (`S/FlowModels.swift:161`).
- **Fix:** for a recording over about 3 seconds, a cancel saves it to History as retryable and shows "Cancelled. Kept in History". Keep the silent delete for short taps.
- **Test:** state machine: Esc after 5 s hands-free emits a keep effect, under 3 s still deletes. Coordinator: a cancelled row with audio reports `canRetry`.

### 4. A meeting recording on iPhone never resumes after most interruptions. CONFIRMED path. M
- **Where:** `A/MeetingRecording.swift:182-190` (resumes only on `interruptionEnded(shouldResume: true)`), `A/MeetingCapturePanel.swift:47-58`, `:101-105` (the only signal is a line inside the sheet).
- **Scenario:** recording with the phone locked. A call is answered, or Anthony dictates with the Personal Flow keyboard in another app. iOS sends "began" and frequently no resumable "ended". The rest of the meeting is not recorded and nothing says so.
- **Fix:** on interruption post a time-sensitive notification and try to resume on any "ended" and on scene activation.
- **Test:** `MeetingPolicy` table gains `interruptionEnded(shouldResume: false)` and `becameActive` rows that resume. The current test asserts the opposite.

### 5. Dictation is pasted into whichever app is in front, and the docs say otherwise. CONFIRMED. M
- **Where:** `M/PersonalFlowCore/ClipboardRestorePolicy.swift:133` (the only veto is app changed and more than 5 s waited; no field check). `docs/HANDOFF.md:19` says text is pasted only where the dictation began. `ClipboardRestorePolicyTests.swift:60` pins the current behaviour.
- **Scenario:** dictate into Slack, release, switch to Mail. The answer arrives 1.5 s later and lands in Mail's focused field. `waited` counts from the end of speech, so a ten-minute hands-free dictation finished while looking at another app always pastes there.
- **Fix:** decide which is wanted. Either remember the focused element at capture and copy instead of pasting when the app or element differs, or correct the handoff doc.
- **Test:** policy table: app changed at 0.5 s gives copy-only.

### 6. Deleting a History item older than the newest 200 never reaches the other device. CONFIRMED. S
- **Where:** `S/EncryptedGistSync.swift:331` (exports 200 rows by `created_at`, tombstones included), `:228-232` (merge cuts to 200 the same way), `S/FlowDatabase.swift:575-594` (a tombstone keeps its `created_at`).
- **Scenario:** at 60 rows a day, a dictation from five days ago is row 300. Delete it on the Mac. Its marker is never uploaded and the iPhone keeps the full text until its own 30-day limit. The comment at `FlowDatabase.swift:581` says the marker tells other devices; it does not.
- **Fix:** export every tombstone inside the retention window (they are blank) plus the 200 newest live rows, and cap only live rows on merge.
- **Test:** two databases through one fake gist; A holds 250 rows and deletes the oldest; after both sync, B's row is deleted. `StabilityTests.swift:395` (`oldRowTombstone`) checks only the local sweep and passes today.

### 7. A provider that stalls is never skipped. CONFIRMED. S to M
- **Where:** cleanup `S/AnthropicPolisher.swift:213-252` under the budget at `S/DictationCoordinator.swift:319-327`; saved audio `S/OpenAITranscriber.swift:45-74` (90 s per attempt) under the Mac deadline at `AppController.swift:648`.
- **Scenario:** Groq accepts a request and hangs. The outer budget cancels the whole operation, so the pause and the fallback provider never run. Each dictation waits 6 to 20 s and arrives uncleaned, and the next one does the same. For saved audio the Mac deadline (about 42 s for a 10 s clip) fires before the second provider is tried, and automatic retry starts with Groq again.
- **Fix:** give each attempt a share of the remaining budget and count an attempt timeout as a provider pause.
- **Test:** transport that sleeps on the first host and answers on the second; expect text from the second inside the budget and no call to the first on the next request.

### 8. Every dictation re-uploads the whole encrypted vault, including from the keyboard. CONFIRMED waste, PLAUSIBLE memory. S
- **Where:** `S/DictationCoordinator.swift:414`, `:591-610`; `S/EncryptedGistSync.swift:199-212`; keyboard callers `K/KeyboardDictation.swift:160,185,203` and every `processRecording`.
- **Scenario:** 50 dictations a day means 50 full downloads, decrypts, re-encrypts and uploads and 50 new gist revisions, roughly 25 MB of mobile data, done inside the keyboard extension's memory limit with several transient copies of the vault. Encrypted output never deltas.
- **Fix:** the keyboard never syncs. Elsewhere debounce to one sync per few minutes and send `If-None-Match`.
- **Test:** counting transport; ten dictations inside the window make at most one GET and one PATCH.

### 9. A Quick Note requested while the previous one is processing is dropped silently. CONFIRMED. S
- **Where:** `A/SessionHost.swift:239` (`guard activity == .idle`), `:349` (`.processing` until the network work ends).
- **Scenario:** finish a note, press the Control Center control again within seconds. The app opens and records nothing while Anthony talks.
- **Fix:** processing does not need the microphone; track it apart from capture. At minimum show an error and a haptic.
- **Test:** slow fake coordinator; a second start must reach recording.

### 10. Backtrack leaves the cleaned text and adds the raw text. CONFIRMED. S
- **Where:** `M/PersonalFlowCore/DictationStateMachine.swift:414` (window reset on every delivery), `:446` (armed only by Paste Last). `V2MacHotkeyTests` pins this.
- **Scenario:** after an automatic paste, the first double-tap pastes the cleaned text a second time, and the second swaps only that copy for the raw words.
- **Fix:** arm the window at delivery. **Test:** response at t=1, double-tap at t=3 gives replace-with-raw.

### 11. Retry is not safe across the app and the keyboard. CONFIRMED. S
- **Where:** `S/DictationCoordinator.swift:539-548`, `A/SessionHost.swift:459-467`, `K/KeyboardDictation.swift:514-525`.
- **Scenario:** a keyboard dictation fails offline and shows Retry. Opening the app retries it into History. Back in the keyboard, Retry says "No saved audio found" and inserts nothing. Run together, both pay.
- **Fix:** return the stored text when the row is already delivered; claim the row in SQL. **Test:** two coordinators on one database, one upload seen.

### 12. Retention, recovery and remote deletions are applied only at launch. CONFIRMED. S
- **Where:** `M/PersonalFlowMenuBar/AppController.swift:100-103`, `A/SessionHost.swift:86`.
- **Scenario:** the Mac app is a login item that stays up for weeks. Audio past 14 days and audio for items deleted on the phone stay on disk until the next relaunch. The Mac also never runs automatic retry.
- **Fix:** run the sweep daily, on wake and after a sync that imported a deletion.

### 13. Every word typed in any Mac app costs a database query and up to about 18 Accessibility calls on the main thread. CONFIRMED. S
- **Where:** `M/PersonalFlowMenuBar/HotkeyManager.swift:223` to `QuickTextExpander.swift:54-70`. The query runs even when no Quick Text exists; the hotkey is served by the same thread.
- **Fix:** keep Quick Text entries in memory and return before any Accessibility call when there are none. **Test:** ten words with no Quick Text make zero database and zero Accessibility calls.

### 14. The correction-learning watcher reads the focused field with Context Awareness off. CONFIRMED. S
- **Where:** `M/PersonalFlowMenuBar/AppController.swift:476`, `EditLearnWatcher.swift:28-41`. `Paster.swift:52` promises it never does. The read stays on the Mac.
- **Fix:** guard with the setting and the private-app check.

### 15. Meetings are cut every 20 seconds on the clock and transcribed one part at a time at save. CONFIRMED by design. M
- **Where:** `A/MeetingCapturePanel.swift:22`, `:129-133`, `A/MeetingRecording.swift:116-157`.
- **Harm:** an hour has about 180 mid-word cuts and 180 sequential requests that cannot finish with the phone locked. `WAVRepair` already makes longer parts crash-safe (`S/DictationCoordinator.swift:624`).
- **Fix:** cut at the first quiet moment after 60 to 120 s, transcribe each part as it closes, and run the rest three at a time.

### 16. The pull request check never executes most iPhone code. CONFIRMED. M
- **Where:** 3,291 of 4,040 AppCore lines and 6,126 of 12,490 KeyboardCore lines sit behind `#if os(iOS)` and are compiled out of `swift test`. The simulator self-test runs only on a manual release dispatch (`.github/workflows/verify.yml:53-61`). `scripts/verify.sh:73-75` accepts a suite with zero tests.
- **Tests that pass with the feature broken:**
  - `RecordingTests` and the `MeetingPolicy` tests still pass with the interruption observers deleted from `SessionHost`.
  - All Mac tests target `PersonalFlowCore`; `AppController`, `Paster`, `AudioRecorder`, `HotkeyManager`, `QuickTextExpander` and `MeetingCaptureService` have none. Defects 12 and 14 could not have been caught.
  - The stale-response branches (`DictationStateMachine.swift:405`, `CommandStateMachine.swift:321`) are unreachable because `AppController.swift:673` and `:902` build the response from the same ID. Their tests exercise nothing real.
  - No test drives two devices through one sync store.
  - The worker budget test uses a limit of 0, so the cost formula, rate limiter and m4a path are untested.
- **Fix:** run the simulator self-test on pull requests touching `ios/` or `shared/`, fail a suite below a floor count, and put `SessionHost`'s recorder and coordinator behind protocols.

### 17. Replacing the Mac app leaves recovery to chance. CONFIRMED, rare. S
- **Where:** `scripts/build-macapp.sh:21` (first Apple Development identity; a second certificate changes the signature and drops Accessibility and Microphone grants), `:120-131` (no trap between the two moves), `:139-145` (the recovery copy goes to an unprinted temporary folder), `:109-119` (quits the app without checking for a live capture).
- **Fix:** pin the identity by team, add a trap, keep the previous app at a fixed printed path.

### PLAUSIBLE, not confirmed
| # | Item | Where | Size |
|---|---|---|---|
| P1 | Every Fn press (Fn+arrow, Globe) opens the microphone, a provider socket and a cleanup warm-up, then discards them. Connect only once the hold threshold passes; `ChunkRelay` already buffers. | `AppController.swift:546-590` | S |
| P2 | Cold launch from the Control Center control runs the retention sweep, a full reload and a sync before recording, and has no second try if the first start is refused while inactive. | `A/SessionHost.swift:79-87`, `:121` | S |
| P3 | The keyboard builds three in-memory copies of the recording for upload (file, part, body), about 18 MB for a three-minute dictation, in the most memory-limited process. Upload from the file. | `S/OpenAITranscriber.swift:105-185`, `S/MultipartFormData.swift:23-39` | S |
| P4 | The keyboard opens SQLite, runs a word migration and reads the keychain on the main thread each time it appears, behind a 2 s busy timeout. A sync import in the app can stall the keyboard's first frame. | `K/KeyboardDictation.swift:237`, `:327-353` | M |
| P5 | A loaded keyboard keeps old API keys after the QR is rescanned. | `S/CloudCredentials.swift:376-391` | S |
| P6 | Saving the whole clipboard on the main thread before each paste forces large or lazy items to materialise. | `M/PersonalFlowMenuBar/PasteboardIO.swift:9` | M |
| P7 | Meeting parts that are silent are uploaded, about double spend with system audio on; a lost microphone pauses the meeting with only a Hub status change. | `MeetingCaptureService.swift:384`, `:311-317` | S |
| P8 | Vocabulary hint work is dictionary size times dictation length. Unmeasured. | `S/TextPipeline.swift:395-449` | S |
| P9 | Column-add migrations can race when app and keyboard open together after a schema change. None is pending. | `S/FlowDatabase.swift:229-238` | S |
| P10 | OpenAI live audio is unbounded while the handshake stalls; the 2 MB backstop cannot fire before ready. | `S/OpenAIRealtimeStreamer.swift:165-169`, `:250-252` | S |
| P11 | Family worker: each m4a reserves 600 s ($0.12) with no refund, so about 40 uploads use the $5 month. | `family/worker/worker.mjs:191-194` | S |
| P12 | Dictated text is written to the clipboard without the transient marker, so clipboard managers may record every dictation. | `M/PersonalFlowMenuBar/Paster.swift:133` | S |

### Checked and found sound
Second hotkey press while transcribing or pasting; cancel during the release tail; clipboard restore against a newer copy; Backtrack undo verification; event tap re-enable; AirPods route recovery; SQLite journal mode, busy timeout and transactions (none spans an await; the MCP helper never opens the database); streamer continuations and close on cancel; concurrent two-device pushes; `WebMicRecorder` generations, start and stop deadlines and single resume of every continuation; cancel while starting then starting again in the keyboard; the suspected 120 s watchdog deleting a capture (cannot happen, `finish()` is bounded at 800 ms, `K/WebMicRecorder.swift:245-248`).

## (b) Structural simplifications

| # | Change | Lines removed | Risk | Size |
|---|---|---|---|---|
| B1 | Remove the staged `Pending-<build>` path from `resign-iphone.sh` (`:42-71`, `:94-101`, `:151-171`, `:212-222`, `:264-275`, `:314-322`). Nothing in the repo creates that folder and it cannot cross a marketing version. Confirm no private wrapper makes it first. | about 95 script, 60 test | Low | S |
| B2 | Move the eight Python heredocs in `resign-iphone.sh` into one `scripts/iphone_signing.py`. `parse()` is defined three times today. Tests call functions instead of faking five binaries. | about 60 net | Low to medium | S |
| B3 | Share the swipe calibration, learning and practice shapes between KeyboardCore and `KeyboardPreferenceTransfer` (private look-alikes at `:163-270`). Removes the cause of the split-profile loss. | about 90 | Low | S |
| B4 | One generic synced-table helper for vocabulary, snippets, tones, mappings, transforms and notes (`S/FlowDatabase.swift:669-1054`, six copies of list, upsert and last-writer-wins SQL). | about 180 | Medium, covered by existing tests | M |
| B5 | Drop `DictateResponse` and `CommandResponse` with their unreachable stale-response branches and tests. | about 70 | Low | S |
| B6 | Move the Mac menu bar sources into a library target behind small protocols so the effect interpreter can be tested, then fold dictation and Voice Edit capture into one `CaptureSession` in `AppController` (1,360 lines). | about 120 after 40 added | Medium, hot path | M |
| B7 | One microphone-owner value in `SessionHost` instead of four flags checked in five guards (`:209`, `:222`, `:235-249`, `:537`). Fixes defect 9 as a side effect. | about 25 | Medium | S |
| B8 | Drop the v1 legacy import (`S/FlowDatabase.swift:265-338`) once both devices show the migrated flag, plus unused `getSettingInt`, `usedFallbackProvider` and `confidence`. | about 100 | Low | S |
| B9 | Split `KeyboardRootView.swift` (2,331 lines, about 40 state values, compiled out of every unit test) by moving the top bar decisions and the swipe and space handling into plain types like `TopBar`, `SpacePresses` and `KeyboardGrid` already are. No lines saved; it makes the largest untested file testable. | 0 | Medium | L |
| B10 | Rename the review-named test files (`ReviewFixes20261130Tests`, `Round2FixesTests`, `V2EngineTests`, `StabilityTests`) into behaviour suites. | 0 | Low | S |

## (c) Workflow improvements

| # | Change | Saves | Size |
|---|---|---|---|
| C1 | Renew from a pinned release worktree with a build-number guard and the source commit in the receipt (defect 1). Releasing becomes "move the tag". | Removes the silent downgrade and "work in progress reaches the phone" paths | S to M |
| C2 | Inside the window, retry hourly rather than twice a day and open the window at 96 hours. The script exits in milliseconds outside it. Add stage-specific messages and a phone-side expiry notification (defect 2). | About 90 chances instead of 6; most "phone was locked at 10:15" misses | S |
| C3 | Stop `verify.sh` after the unit suites when one fails. The 11:16 run on 2026-12-23 failed a Deepgram timing test at minute 4 and ran 21 more minutes. | About 20 runner minutes per red release run | S |
| C4 | Run the simulator self-test on pull requests touching `ios/` or `shared/`, with previews uploaded (defect 16). | Catches UI-layer regressions before merge, including everything in the split diff that unit tests cannot see | M |
| C5 | Build each module once. The four suites each compile the shared package in their own scratch folder and Xcode compiles it again. Locally, cap jobs at 2 under `nice -n 19 taskpolicy -b`; four unrestricted `swift test` runs start together today on a Mac short of memory. | Est. 3 to 5 minutes per check; avoids local swap and the timing flake in C3 | M |
| C6 | Add a two-device sync harness and a stalled-provider transport to the shared test helpers. | Would have caught defects 6 and 7; guards every later sync or failover change | S |
| C7 | Put the renewal launchd job and its wrapper in the repo with an install script and a `--status` command. They exist only on the Mac. | Rebuild after a Mac reset; a reviewable schedule | S |
| C8 | A one-minute Linux job for the secret scan, Python tests and the worker tests with a locked miniflare. The worker tests run only by hand (`verify.sh:94-95`). | Fast first signal; worker covered | S |
| C9 | Raise the release job limit from 40 minutes (runs take 32 to 33), or apply C3 and C5. | Avoids a timeout on a slow runner | S |
| C10 | Generate the Installed table in `docs/HANDOFF.md` from the signing receipt and the Mac app's Info.plist. | One fewer hand-written commit per release; no version drift | S |

## Suggested order

1. Before installing 3.4: merge, update the main checkout, add the build-number guard (defect 1), fix the transfer's missing `split` field.
2. Same week: renewal messages and retries (2, C2), Esc keeps long recordings (3), tombstone export (6), keyboard stops syncing (8).
3. Next: stalled-provider failover (7), meeting resume (4), paste target decision (5), simulator self-test on pull requests (C4).

## Where each finding is now

Added December 24, 2026, after reading the code again at `c080a2c`. The findings above are left as they were written. The review's own P, B and C numbers are not the numbers of the [register](../register.jsonl).

| Finding | Now |
| --- | --- |
| 1, 2, 3, 4, 5, 6 | D-1, D-2, D-3, D-4, D-5, D-6 |
| 7, 8, 9, 10, 11, 12 | D-7, D-8, D-9, D-10, D-11, D-12 |
| 13, 14 | D-13, D-14 |
| 15 | P-2 |
| 16 | D-16 and W-9 |
| 17 | D-21. The replaced app is kept in a fixed folder since G-9 |
| P1, P2, P3, P4 | D-22, D-23, D-24, D-25 |
| P5 | Already fixed. The keyboard reads the keys again each time it appears: `KeyboardDictation.refreshFromHost` calls `loadConfigOrThrow`, which does not use the stored copy |
| P6, P7, P8, P9, P10, P11 | D-26, D-27, D-28, D-29, D-30, D-31 |
| P12 | Already fixed in pull request 63. `DictatedClipboardTests` covers the marks |
| B1, B2, B3, B4, B5 | P-8, P-9, P-10, P-11, P-12 |
| B6, B7, B8, B9, B10 | P-13, P-14, P-15, P-16, P-17 |
| C1 | Already done in W-2 |
| C2 | P-22. The messages are done in D-2 |
| C3, C5, C8 | P-18, P-19, P-20 |
| C4 | W-9 |
| C6 | Done. `DeletionSyncTests` syncs two libraries through one made-up store, and `SteadySpeedTests` has services that hang |
| C7 | P-21 |
| C9 | No longer needed. The last three release checks that passed on December 23 took 29, 7 and 8 minutes, and the limit is 40 |
| C10 | P-23 |
| Missing Split layout in the move to a new phone | Already fixed. `KeyboardPreferenceTransfer.Calibration` has `split` |
