# Personal Flow handoff

Updated December 16, 2026.

## iPhone 3.0 build 19, owner Duo

Anthony approved [the waveform, settings and one library per person](DESIGN-LOCK.md) for the owner Duo. The family phone remains on its own build 18 and renewal job. The prior owner phone remains the recovery source.

[PR #11](https://github.com/lovelaceaml-hub/personal-flow/pull/11) merged at b60f994. The [399-test verification](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49947251312) and [Duo simulator release](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49947017594) passed. The release and [one-use transfer executable](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49948076779) were checked against the cloud digests and signed on the owner Mac. The aggregate backup record is in private Drive under Automation/Backups.

### Physical Duo checkpoint before import

The Duo was activated and connected by USB, with Developer Mode enabled. Finder and the Mac’s Continuity selector both identified the Duo. iOS reported a successful iCloud restore. Confirm a new iCloud backup independently before updating the operating system.

The temporary transfer app (18.99) installed. All three embedded profiles matched the Duo, validated and remained unexpired. iOS accepted developer team trust but still denied the first launch on iOS 27.2.1. The device identity service reported a failure to copy the system attestation key during [Apple’s first-launch check](https://developer.apple.com/help/account/provisioning-profiles/provisioning-profile-updates/). Ordinary internet access worked. Finder offered iOS 27.3. A fix for this exact issue is unconfirmed.

Keep the old phone and its renewal route intact. After the device can verify the app, run the [transfer procedure](../scripts/duo/README.md) before installing and opening build 19. Confirm the normal companion, the keyboard receipt and the new renewal route independently.

- Pair the owner through the Mac setup QR. Family pairing is a different route. Check streaming status on the phone before testing live words.
- Inspect the destination before importing. Protect transferred history IDs locally from startup retention, verify the linked recordings, then install the standard signed application. The owner keyboard consumes supported preferences on first Full Access and preserves existing choices.
- Confirm the new target and expiry in the owner renewal receipt only after the production install. Keep device identifiers, profiles, credentials, text and recordings out of Git.

## Mac 2.1 build 9 and iPhone 3.0 build 16

Both private, signed updates were installed and launched on December 15. The [release workflow](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49700347047) verified [the application sources](https://github.com/lovelaceaml-hub/personal-flow/commit/c20583daba7668086ef404eab69f76aad6876bd0) on macOS 26 with Xcode 26.6. The follow-up commit changes documentation only.

### Changes

- On iPhone, the repeated-key rule checks the changed key itself. Phrase suggestions stop at line breaks. Prefix suggestions and next-word predictions use the same ranking for learned corrections. A preferred word must already fit the context.
- Keyboard host callbacks now share the document snapshot for edit receipts and swipe results. Calibration tests use the real evidence path. Removed the duplicate sampling and training wrappers, and kept confidence checks for passive learning.
- Mac dictation and voice edits now share the provider error mapping and retry policy. Removed obsolete service errors and test-only factories. Raw error identifiers still decode.

### Verification

| Check | Result |
| --- | --- |
| Automated suite | 376 passed. Shared 125, Mac 128, keyboard 112, companion 11. |
| Mounted keyboard in Simulator | 100 consecutive swipes with exact field checks. Warm 95th percentile below 100 ms. Previous-word, latest-word and typed Undo, cursor safety, delayed text, detached fields, predictions and emoji passed. |
| Appearance | All 11 simulator screenshots matched build 15 byte for byte. |
| iPhone | USB installation and launch verified. App, keyboard and widget signatures, profiles, entitlements, resource checks and release-only binary checks passed. |
| Installed Mac | All six Hub sections, Quick Notes editing, pin persistence, drafts, deletion, reopen, test-field insertion and clipboard restoration passed. Event tap enabled and database quick check passed. |

The installed Mac Hub check took 2.64 seconds and sampled a 54.30 MiB peak footprint. Two 45-second idle checks measured 28.29 MiB average and 13.06 mJ for build 8, then 17.16 MiB and 4.95 mJ for build 9. Build 9 had just restarted. The different process ages and short samples preclude an efficiency or battery-life conclusion.

Build 16 has no new physical swipe score or keyboard energy trace. The earlier 8/8 comparison was on build 14. This maintenance run used the synthetic recorder and did not repeat live speech. The previous signed Mac build 8 and iPhone build 15 were retained locally. Recovery archives were checked without rolling back either live installation.

### Repository maintenance

Retired 20 prior remote branches and 14 local branches, plus one inactive, clean worktree. Sixteen remote tips were already ancestors of main. Four others have verified archive tags, including the patch from merged PR #9 and the unmerged quality-parity work. Removed 19 older simulator preview artifacts and 18 downloaded copies. The current screenshots remain available with the release run during its retention window. There are no hosted preview environments.

## Personal Flow 3.0 for iPhone

The [release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49696758594) ran on the macOS 26 compatibility runner. All 372 tests passed. The Mac app stays on 2.1 build 8. The iPhone app, keyboard and widget share marketing version 3.0 and build 15. See [the iPhone controls](USER-MANUAL.md#iphone-controls) for the two-swipe review window, optional private mode, dictionary, feedback and practice scores.

Build 13 still gave poor results during real swiping. The new ranker considers both sides of the cursor and can re-evaluate the previous automatic swipe when the next swipe resolves a close decision. It uses 24,256 offline two- and three-word counts and a small set of everyday phrases. Replacements require a matching document, revision and exact suffix. Manual choices are locked. Explicit correction Undo rolls back the learning change. Calibration stores numeric residuals separately for portrait and landscape. The keyboard does not persist text or traces as calibration data.

The physical eight-word practice run scored 8/8 on build 14. Apple also scored 8/8 per the user. During a host change the build 14 keyboard then crashed in Foundation converting a missing document identifier to a UUID. The same stack was present on build 13. Build 15 reads the public getter as a nullable object and declines edits if the field has detached. The simulator now checks a valid identifier becoming nil and the target disappearing mid-swipe.

### Recognition checks

- The uncalibrated recognizer matched every one of 11,872 generated paths and returned 11,425 correct first choices. With sentence context, 710 of 720 difficult “morning” endings were correct after “good”, up from 699.
- Four synthetic offsets over 1,201 words excluded from calibration training yielded 4,616 correct first choices versus 4,530 initially. All returned candidates.
- A separate look-back stress test varied the first word’s lift over 77 positions for each of 17 common phrases and supplied the second word. The number of correct first words rose from 1,036 to 1,151 out of 1,309. None of the originally correct decisions in this set changed. This test does not estimate errors on unrelated word pairs.
- The 67-word sequence replay returned 1,065 correct choices across 16 passes, with no unmatched gestures. Nine passes were perfect. The optimized Mac replay measured 2.34 ms at the 95th percentile for warm decoding with ranking. This excludes screen rendering. The mounted simulator also checks exact field contents after each of 100 consecutive insertions and requires a p95 below 100 ms.

### Mac and device checks

The signed Mac Hub check passed all six sections, private pasteboard restoration, Quick Notes editing, pinning, unsaved drafts, deletion and reopening. The hotkey event tap was enabled. A 7.168-second generated clip produced nine live caption updates and matched the target words. Final processing took 374 ms after stopping, including 224 ms of polishing. In 120 samples over one minute on AC power, the idle process averaged 28.26 MiB and peaked at 28.31 MiB. Hardware microphone and Fn key behavior were not re-tested with this clip.

The phone confirmed installation and launch of build 15. The release artifact hashes, the keyboard resources and the app, keyboard and widget signatures were verified. The earliest profile expiry is December 22, 2026 at 19:14 UTC. The signed recovery installer for build 13 passed its offline checks. No downgrade was performed.

The build 14 USB trace captured 13 idle app samples over 64.82 seconds. The footprint went from 21.50 to 21.55 MiB and the CPU counter increased by 3.31 ms. With Swipe check open, the app reached 56.06 MiB and the keyboard peaked at 25.35 MiB. Six keyboard samples spanning 10.46 seconds showed about 0.70 ms of CPU time and two wakeups. The keyboard was largely idle. The trace was too short to measure peak usage while typing continuously.

The wired launch check peaked at 25.16 MiB for the app and reported nominal thermal state. The phone was charging, so the zero readings for total device power cannot be used to estimate battery drain. The user chose to finish with wired results. A separate 30-second Power Profiler run attached directly to the keyboard. Seven memory samples covered 10.63 seconds and peaked at 25.53 MiB. The process used 5.47 ms of CPU time and woke 16 times across those samples. Thermal state stayed nominal. Results are specific to the build 14 test session.

## iPhone build 13

[Build 13 checks](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49686329180) passed all 348 Swift tests. The simulator replayed “Hello world good morning” twice and verified the last word after moving the final lift 1.5 key widths left. It also checked recovery from a host delay of 260 ms, automatic insertion when the proxy catches up sooner, and rejection after cursor movement. All ten keyboard previews matched build 12. The release digest, local code signatures, identities, provisioning profiles and entitlements were verified. The paired iPhone confirmed build 13 was installed and running. Mac build 8 remains installed with the same source. Wireless Instruments sessions did not yield reliable power or memory data for the new keyboard.

After physical testing on build 12, Anthony confirmed correction of the earlier word and retention of the latest alternatives. The final word of two passes through “Hello world good morning” still produced “No match.” Build 13 tries a second search when a valid glide has no candidate. The search relaxes endpoint and length constraints, still scores the entire path and limits the shortlist for comparison of curved paths. A weak choice can be reconsidered if a predicted longer word starts close by and narrowly misses its end key. A slow host that exceeds the retry window now keeps tappable choices while preserving the cursor guard.

In 11,872 mixed generated gestures, first choices improved from 11,418 to 11,425 correct. Eight no-match results became seven correct and one wrong answer. A deliberate stress test used 16 “morning” traces with 45 endpoint changes each. With “good” as context, build 12 returned 450 correct, 18 wrong and 252 empty. Build 13 returned 699 correct, 21 wrong and zero empty. Without the context, build 13 returned 649 correct and 71 wrong. Automatic best matches favor continuous entry and can give incorrect guesses even for very loose glides. Manual selection remains available. These Mac simulations do not guarantee the same result on physical hardware.

## Mac build 8 and iPhone build 12

[Verification](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49683836173) passed all 346 Swift tests under Xcode 26.6. The iPhone simulator passed the 21-word continuous swipe test, late confirmation after lift, rejecting an edit after cursor movement, changing two identical words independently, learning a close match, pausing the preference, emoji replacement, dictation insertion and Undo. The two release checksums and local signatures were verified. The app, keyboard and widget matched the local Xcode identities, profiles and entitlements.

Personal Flow 2.1 was installed on the paired iPhone at build 12 and the Mac at build 8. The phone confirmed the upgrade from build 9 and a successful launch. Mac hotkeys reported ready. The signed Hub check passed all six sections and pin, draft, persistence, deletion, reopen and private pasteboard checks. The installed Mac live service check used 7.168 seconds of synthetic speech. It matched all five target words in raw and polished text, produced nine captions and finished 327 ms after stop. These tests do not by themselves verify the physical mic, a live Fn press, an end-to-end device sync or touch behavior in a third-party host.

The keyboard offers alternatives for either of the last two consecutive swipes and shows the earlier word when reviewing it. A matching text change can acknowledge a keyboard insertion once. A selection callback cannot. When the host still exposes the previous pre-insertion context at finger lift, the keyboard checks up to six times over roughly 96 ms, with a 120 ms deadline. New touches, a different field or cursor, panel changes and dictation cancel that retry. All replacements require the exact current suffix. A host that sends multiple change callbacks can still invalidate the alternatives, so check both corrections in the original host app.

**Learn swipe corrections** is off by default. It uses the keyboard extension’s own defaults and keeps at most 64 English lexicon pairs with counts capped at five. The user can pause, review, forget or clear them. It only reorders candidates in the top three with a score difference no greater than 0.24. The phrase dictionary supports three-word continuations.

In an optimized Swift replay on the Mac, the unchanged default recognizer returned 11,418 correct first choices, 446 wrong words and eight unmatched paths out of 11,872. A separate comparison used the first two gestures for each of 1,200 words per sample to simulate corrections, then compared the remaining gesture with learning off and on. The everyday phrase sample used the first eight gestures per word. Across all four samples, the remaining 4,216 gestures produced 3,984 correct first choices with learning off and 4,054 with it on. Learning helped 77 and hurt seven. These synthetic paths isolate ranking from actual touch capture and app-specific host behavior.

Pinning uses the existing Quick Note field and conditional update. It preserves a Mac draft and triggers the existing sync path. The tests include an offline encrypted snapshot round-trip in each direction. The new shared **MicrophoneDiagnostics** package belongs only to the containing apps. It acquires the route only after an explicit start, gives it back on exit, and uses a constant-space analyzer in **PersonalFlowContracts**. The keyboard retains its independent WebKit capture path.

## Mac build 7 and iPhone build 11

[Release verification](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49672738312) passed all 322 Swift tests and the mounted iPhone keyboard checks under Xcode 26.6. All 21 sequential swipes, both panel spacing checks, corrections and stale input checks passed. The release digests, local signing identities, provisioning profiles and entitlements matched. iPhone build 11 supersedes build 10. At the time of that release the paired phone was unavailable and build 9 was the last confirmed installation.

Mac build 7 was installed. All six Hub sections, persistence, conflict rejection, reopen and the private pasteboard test passed. The installed live speech diagnostic used 7.168 seconds of synthetic audio with the configured providers. All five target words matched in the raw and final text. Nine partial captions arrived, and the final text took 584 ms after stop. These checks do not verify a physical hotkey press or Backtrack in a third-party editor.

The keyboard now weighs the largest local deviation as well as the average distance when ranking candidates. It reuses sample buffers between finalists. The geometric acceptance rule is unchanged. It preserves a pending word boundary through a visit to the emoji picker or gear if the document still matches. The companion app’s **Settings → Swipe check** compares five short prompts locally. It uses bounded word alignment so a single omission does not shift all later words.

On the same 11,872 generated paths with no personal vocabulary or context, the optimized Swift decoder improved from 11,320 to 11,418 correct insertions. Wrong insertions dropped from 544 to 446. Eight paths remained unmatched in each build. A fresh 3,600-path subset accounted for 61 of the 98 extra correct choices. The 1,072 everyday phrase gestures were unchanged. These are Mac simulations, independent of physical iPhone input.

Quick Notes search uses the same title and body matching in both apps. Unsaved Mac drafts live in memory and are lost on quit. Editor changes and deletions use a conditional SQLite update so a stale editor cannot overwrite or resurrect a synced note. Save as Copy creates a separate note. Mac Backtrack checks for the expected caret and field length after Undo and refuses a replacement when the field, app or selection changes. The Hub checks the installed Wispr Flow bundle identifier directly to avoid a synchronous scan of running apps.

## iPhone build 10

The [iPhone build 10 release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49663676729) passed 312 Swift tests under Xcode 26.6. The mounted simulator keyboard inserted all 21 off-center words in sequence with 45 ms between replays. It also passed last-word correction, manual choice, late text update, mid-gesture refresh and cursor movement checks. The release digests, local signatures, profiles and entitlements matched. The paired phone was unreachable at release time. Build 9 is the last confirmed physical installation. The Mac remains on build 6.

With **Auto-insert swipes** enabled, lift inserts the first candidate that passes the geometric filter. Close alternatives remain available for correcting the most recent word. If the decoder finds no candidate, the keyboard shows **No match. Swipe again**. An intentional drag away cancels. A slip up to 0.85 key spacings past the last letter can finish the word. Manual mode waits for a tap.

The decoder compares a rounded path for at most eight finalists. The start and end keys stay fixed. The live gesture checks the field, selection and up to 24 characters on each side of the cursor. A revision-only host refresh can no longer discard the stroke. If the host still reports the text preceding our last insertion at touch-down, the keyboard checks for the projected text at lift. Deferred replacements and Undo still require an exact revision match.

Two optimized Swift runs compared builds 9 and 10 using generated traces on the Mac. Each sample used 1,200 words with three paths apiece, without personal words or sentence context. In the original sample, correct automatic inserts went from 3,230 to 3,501, incorrect inserts from 77 to 98 and skipped inserts from 293 to 1. In a separate sample, correct inserts went from 3,141 to 3,431, incorrect inserts from 111 to 165 and skipped inserts from 348 to 4. The tradeoff is more wrong automatic choices. In two timing runs on the separate sample, the median decode times were 0.25 and 0.28 ms on build 9 and 0.31 and 0.32 ms on build 10. These are synthetic Mac measurements.

## Earlier iPhone builds

Personal Flow 2.1 build 9 was installed on the paired iPhone. The [release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49659463138) passed 310 Swift tests and the mounted keyboard scenarios under Xcode 26.6. Both extensions matched the app’s build number. Local checks verified signing, profiles and entitlements. The phone confirmed launch and a subsequent process check. The Mac remains on build 6.

The keyboard in iPhone build 9 puts next-word predictions in the idle bar. The gear opens an inline settings panel. Word prediction, emoji suggestions, swipe input, automatic swipe insertion, deletion by word, capitalization and double-space punctuation have independent controls. The host’s [autocorrection preference](https://developer.apple.com/documentation/uikit/uitextinputtraits/autocorrectiontype) governs spelling guesses. It no longer blocks a gesture in an ordinary text field. The keyboard still checks field type and selection.

A touch stays a tap until it leaves the original key and moves at least 70% of the distance between adjacent key centers. Overlapping taps stay independent. Very long swipes retain a sample of earlier points when the path reaches 256 points. The same row and column spacing drives gesture classification and decoding.

The keyboard reads the text before the cursor once per shift and suggestion refresh. It requests system completions only when contextual matches and spelling guesses leave a position open. Spaces and punctuation leave the preceding lowercase `i` intact when a selection exists or the field disables capitalization. The double-space shortcut applies in sentence fields.

The mounted simulator check uses a UIKit text view, turns off autocorrection and hit-tests all 26 letter centers. The test passes a synthetic path through the mounted swipe view’s start, movement and finish logic. It verifies `Hello`, the wave suggestion, accepting `you` after `Thank `, number entry, inserting over a selection and lowercase punctuation in a literal field. A simulator replay does not reproduce all characteristics of a physical thumb gesture.

For build 9, a scoring simulation used the first 700 eligible English words to compare options, then 1,250 to refine the confidence threshold. A separate check used the next 1,200 words with three paths per word. Eligible words have at least three key positions after removing apostrophes and collapsing repeated keys. A JavaScript model of the scoring rules used the bundled lexicon, no personal dictionary or phrase boost, and a fixed seed. Correct automatic inserts across the 3,600 simulated paths rose from 3,147 to 3,230. Incorrect automatic inserts went from 78 to 77. On the widest curves there were 89 additional correct inserts and four additional incorrect ones. These counts are specific to this simulation.

The iPhone build 8 keyboard has staggered letter rows, white rounded keys on a light gray background, a dark appearance, a blank spacebar and a Return arrow. The gear and microphone flank the suggestion row. The microphone still has a 44-point tap target and a VoiceOver label. The system controls the area below the extension. The app asks UIKit whether to show an additional keyboard switcher.

The key faces and swipe coordinates come from the same layout. Taps divide the gaps halfway between visible keys. The grid adjusts to the host width and recalculates on rotation. A separate check ran the shipping Swift grid from 320 through 956 points wide. All 121,667 key centers across 3,822 layouts mapped to their intended keys.

On iPhone build 7, the owner confirmed that a suggested emoji replaces the matching word or phrase on the physical phone. Choosing an emoji from the full picker still inserts at the cursor. Before deleting anything, the keyboard rechecks field identity, cursor revision, selection, suffix, word boundary and offered glyph.

Find Smart Auto and the other styles under **Gear > Writing tone**. Suggested emoji share the row with spelling or swipe choices. The keyboard only inserts the next space if it is needed and the cursor is still in place. The gear has an independent switch for emoji suggestions.

Exact names, common English words and short phrases are matched on the phone. The picker and suggestions share one catalog, loaded off the main thread on demand. Suggested emoji use the selected skin tone and the same recent list as the full picker. The swipe decoder rebuilds personal word groups only when the enabled word list changes. The Mac recording waveform updates ten times per second, down from about 17. Recording and caption delivery run independently of the display timer.

The [iPhone build 8 check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49649997940) passed 296 Swift tests with Xcode 26.6. The simulator used a UIKit text field, generated audio and an offline transcription response to exercise swiping, dictation, review, Undo and emoji replacement. Seven previews covered letters, numbers, symbols, dark mode, suggestions, the emoji picker and search. The paired iPhone confirmed installation of Personal Flow 2.1 build 8. The installed Mac app is unchanged.

### December 15 device measurements

The [build 6 verification](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49643479905) passed 292 tests. The owner confirmed suggestions worked on the physical keyboard and reported that tapping one kept the word, prompting the iPhone follow-up.

The [iPhone build 7 check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49645385627) passed 293 tests and exercised the mounted keyboard in a UIKit text view. A tap on the heart suggestion changed `I love` to `I ❤️`. The next letter produced `I ❤️ a`. The test also swiped `hello` and checked for 👋. The picker still inserted and deleted a toned emoji at the cursor. The additional test cases cover matching phrases, selections, punctuation, changed fields and cursor revisions.

The replacement benchmark compiled the shipping matching and editing logic with Swift optimization on the Mac. Three background runs each looked up 4,704 prefixes and checked 1,224 valid edits plus their stale counterparts. Every stale edit was rejected. Median lookup took about 0.011 ms. The 95th percentile ranged from 0.068 to 0.231 ms. Creating the index once took 21 to 329 ms at background priority. The lookup timings exclude that step, UI work, spelling suggestions and iPhone rendering.

Two runs on the same unplugged Mac used process counters from `proc_pid_rusage`. Memory is physical footprint. Energy is the change in the kernel’s `ri_energy_nj` counter for the measured process. The Hub and speech checks used separate signed diagnostic processes. Their totals exclude the display, the rest of the system and other processes. Each speech check used the same 7.168-second generated sentence and the configured providers.

| Mac check | Build 5 | Build 6 |
| --- | ---: | ---: |
| Idle mean memory | 16.52 MiB | 16.44 MiB |
| Idle CPU time | 22.2 ms | 18.5 ms |
| Idle energy over about 65 seconds | 2.52 mJ | 3.40 mJ |
| Six-section Hub peak memory | 51.70 MiB | 51.58 MiB |
| Six-section Hub process energy | 3.08 J | 2.68 J |
| Speech diagnostic peak memory | 12.06 MiB | 12.49 MiB |
| Live speech diagnostic process energy | 0.48 J | 0.30 J |
| Stop to final text | 338 ms | 602 ms |
| Of that, polishing | 207 ms | 481 ms |

Each check ran once per build on battery. Both speech checks produced nine live captions and retained all five target words. Timing varied most in polishing. The short runs do not establish a change in overall battery life or typical provider latency.

On the physical iPhone, Activity Monitor showed a build 5 companion app peak of 23.49 MiB during an unplugged launch, settling at 21.21 MiB. A separate 55-second keyboard session peaked at 44.74 MiB. [Apple’s Power Profiler](https://developer.apple.com/documentation/Xcode/measuring-your-app-s-power-use-with-power-profiler) measured the whole phone at a weighted average of 6.59% of battery capacity per hour during that short keyboard session, including the display and other apps. The launch trace was 22.40% per hour over 31 seconds. Neither figure is an app-only drain rate or a prediction of battery life. Thermal state remained nominal.

Later wireless sessions had connection drops. One build 6 keyboard sample showed 31.8 MiB, with less than a second of power data. That sample is too short for comparison. The post-update traces did not establish any reduction in battery drain.

The paired phone accepted launch of build 8 and the keyboard ran during two 45-second Activity Monitor and Power Profiler recordings. Each gave 35 process samples. With the screen mostly off, keyboard memory peaked at 24.83 MiB and the CPU time delta was 271 ms. With the screen at 53% brightness, memory peaked at 53.96 MiB and ended at 51.31 MiB. CPU time increased by 848 ms. Both sessions had nominal thermal status and the phone was charging. The power samples read zero. These checks do not establish battery drain or a matched before-and-after memory comparison.

### Build 5

Personal Flow 2.1 (build 5) adds a smiley key, offline keyword search, nine categories, skin tones and 32 clearable recent selections. [Keyboard controls](USER-MANUAL.md#iphone-controls) cover switching, search and one-off tone choices. The picker loads its catalog on first use. Recent selections and tone settings stay in the keyboard’s local preferences. No permission changes are needed.

The Mac defers history and statistics reads until the Hub opens. Reopening reloads changes made while closed. The iPhone companion updates its whole-second recording clock once per second. Audio duration still comes from captured frames. Dictionary and snippet saves reload only their own list. The swipe decoder now requests up to 256 preferred spellings and skips this read when Full Access or swipe typing is off.

### Keyboard data and platform design

The picker uses [Unicode Emoji 17](https://unicode.org/emoji/charts-17.0/) and [CLDR English annotations](https://cldr.unicode.org/translation/characters/short-names-and-keywords). The keyboard carries the [Unicode license](../ios/KeyboardCore/Sources/KeyboardCore/Resources/Unicode-LICENSE.txt). On [iOS 26.4 and newer](https://blog.emojipedia.org/apple-ios-26-4-emoji-changelog/), the catalog has 1,914 base entries and 2,030 variants. Earlier iOS 26 releases hide the Emoji 17 additions. The extension uses UIKit’s keyboard switcher when iOS requests it. See [Apple’s keyboard guidance](https://developer.apple.com/documentation/uikit/creating-a-custom-keyboard) and [SwiftUI performance guidance](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance).

### Previous changes

Personal Flow 2.1 (build 4) includes the offline swipe keyboard from [PR #8](https://github.com/lovelaceaml-hub/personal-flow/pull/8). It reuses a per-gesture distance buffer, calculates statistics without loading whole transcripts for counted rows, and wakes socket callers when a send completes. A failed provider stream stops taking audio. OpenAI streaming uses one deadline for the finish sequence.

Mac Quick Notes enter hands-free mode directly. Retrying keeps the note destination and the original duration. The iPhone app suspends the idle timer during capture and releases a microphone opened just for that recording. The keyboard refreshes shared credentials when it appears. Sync now rejects missing and incomplete vault responses and strips local audio paths during pairing and import.

The Hub opens when you launch Personal Flow again. Individual edits refresh only the affected collection. The dictionary importer commits a batch together so a failed import can be retried. The Mac recording meter keeps the waveform live and refreshes its timer once a second. The keyboard rechecks Full Access and tone settings when it returns. The Quick Note writer finishes pending audio before closing and rejects incomplete recordings.

See the [release checks](CHECKLISTS.md) for verification and [setup guide](SETUP-GUIDE.md) for renewal behavior.

The keyboard records through `WebMicRecorder` and its WebKit AudioWorklet. A November 30 device run captured 72.1 seconds of a 72.5-second read-aloud passage. That run established long-capture coverage on the November build. The companion app uses `SessionHost` and releases an audio session opened only for a Quick Note when the note ends.

For audio diagnostics, check the App Group’s `Library/Caches/webmic-stats.json` for coverage, chunk gaps, mutes, and silence gates. Run `bash scripts/verify.sh --simulator UDID` on a dedicated test simulator. Its DEBUG launch runs the recorder with a synthetic tone and checks the resulting `Documents/webmic-selftest.json` without opening the normal app session. The historical phase notes and benchmarks are available in Git and [PLAN.md](../PLAN.md).

## Audit outcomes

Four Opus reviews covered Mac interaction, iOS and keyboard, shared processing and storage, and release tooling. Astra independently reviewed the changes for regressions. The fixes preserve Mac history audio, keep modifier shortcuts out of dictation, complete saved transforms, enforce cursor revisions for deferred keyboard edits, and preserve tombstones during retries. Quick Notes and their history now commit together. Sync applies only newer remote rows and compares snapshots at the timestamp precision it writes. The retired HTTP fixtures and duplicate provisioning utility are available in Git history.

## December 15 release verification

The [first release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49627280206) verified build 3. After iOS accepted the launch, the owner confirmed swipe typing and spoken text appeared together in a note. The keyboard recorded 10.64 seconds without mutes, interruptions or file errors. The transcription finished in 1.735 seconds. That result and a separate Quick Note appeared on the Mac after encrypted sync.

Two physical Mac dictations on build 3 used live transcription. Recognition finished in 90 ms and 119 ms. ChatGPT held Secure Input and both results went to the clipboard. Do not interpret a delivered history record as proof that the host accepted a paste. See [Secure Input guidance](SETUP-GUIDE.md#if-dictation-copies-instead-of-pasting).

The [first build 4 check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49631460327) passed all 279 tests and the keyboard simulator scenarios. With the signed Mac executable, the Hub displayed all six sections and passed edit, delete and reopen checks. The configured providers returned nine caption updates and retained the five target words through polishing on a 7.17-second synthetic clip. Stop to final text took 312 ms in that run.

The [final build 4 check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49632974629) passed 280 tests using Xcode 26.6 on macOS 26. The simulator verified the WebKit tone capture and WAV header, cancel and restart, swipe, automatic insertion, Undo, cursor movement with manual insertion, Full Access revocation and Quick Note audio conversion. The final release also passed the six-section Hub check and a private AppKit text view insertion and clipboard restoration test.

Both devices reported 2.1 build 4 after installation. The Mac logged hotkey readiness, synced successfully and passed SQLite integrity checks. The installed app completed another synthetic speech check with nine captions, all five target words and 357 ms from stop to final text. The iPhone accepted launch and stayed running. All three iPhone signatures, profiles and entitlements matched Xcode. The automatic signer is loaded and skipped reinstalling a fresh profile. The next actual profile extension remains to be verified.

The owner later confirmed that Mac paste worked. While macOS reports Secure Input, the result stays on the clipboard.

The paired phone accepted launch of build 8 and the keyboard ran during two 45-second Activity Monitor and Power Profiler recordings. Each gave 35 process samples. With the screen mostly off, keyboard memory peaked at 24.83 MiB and the CPU time delta was 271 ms. With the screen at 53% brightness, memory peaked at 53.96 MiB and ended at 51.31 MiB. CPU time increased by 848 ms. Both sessions had nominal thermal status and the phone was charging. The power samples read zero. These checks do not establish battery drain or a matched before-and-after memory comparison.

### Build 5 verification

The owner confirmed that searching for a red heart, selecting it, returning to letters and swiping a word worked on the physical iPhone. Only the heart and the swiped word were inserted.

The [build 5 release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49639754986) used macOS 26 and Xcode 26.6. All 288 tests passed across the shared engine (116), Mac (125), keyboard (44) and companion (3). A previous run timed out during simulator installation. The verifier now starts the simulator during compilation and retries installation once. The successful run captured a 21.32-second tone without interruption. It checked swipe, dictation insertion, Undo, review after a cursor move, cancellation, restart and Quick Note audio. With Full Access revoked, the mounted keyboard kept the search query local, inserted and deleted 👍🏽, returned to letters and swiped again. The simulator used a fixed local transcript.

The signed Mac build passed six Hub sections, edit, delete, reopen, deferred history refresh while the Hub was closed, insertion into a private field and clipboard restoration. On the installed app a 7.168-second synthetic speech check through the configured providers returned nine live captions. All five target words survived transcription and polishing. The result arrived 344 ms after stop, including 190 ms for polishing. This was one run. Mac hotkeys, encrypted sync and SQLite integrity checks passed.

Both installations reported version 2.1 build 5. The iPhone app, widget and keyboard had matching signing identities, profiles and entitlements. iOS accepted launch and the app stayed running. The automatic signing check skipped the fresh profile, and eight offline renewal scenarios passed. An actual future extension of the profile remains unverified.

The paired phone accepted launch of build 8 and the keyboard ran during two 45-second Activity Monitor and Power Profiler recordings. Each gave 35 process samples. With the screen mostly off, keyboard memory peaked at 24.83 MiB and the CPU time delta was 271 ms. With the screen at 53% brightness, memory peaked at 53.96 MiB and ended at 51.31 MiB. CPU time increased by 848 ms. Both sessions had nominal thermal status and the phone was charging. The power samples read zero. These checks do not establish battery drain or a matched before-and-after memory comparison.

### Build 5 performance checks

Three rounds compared the median of 456 lookups per implementation, using optimized Swift builds on the same Mac at background priority. Each round repeated 76 English search prefixes six times and produced 51,006 matches per implementation. The median of the three round medians went from 14.41 ms to 0.29 ms. This measures searching an already loaded catalog, excluding first load, layout and the physical iPhone.

The unsigned release keyboard grew from 3,151,270 to 3,694,498 bytes. The full iPhone bundle including both extensions grew from 9,429,631 to 10,559,199 bytes. These file totals exclude signatures and provisioning profiles. They do not measure runtime memory or battery life.

The retry benchmark ran the shared SQLite query in memory on 20,000 synthetic history rows. Each timing is the median of three nine-query medians, with and without the partial index in alternating order. Every result matched, including order. These are database query timings only.

| Retry query | Previous | Build 5 |
| --- | ---: | ---: |
| 10 pending recordings | 66.71 ms | 0.093 ms |
| 9 pending after excluding deleted rows | 52.45 ms | 0.055 ms |

### Earlier local performance checks

Two paired rounds on this Mac used optimized binaries under the same background scheduling policy. Each round took the median of nine measurements. The reported values average the two medians. The synthetic database had 5,000 completed dictations with 60 words each. The swipe checks used the same 16 traces repeated ten times per measurement. Result counts matched. These measurements exclude actual speech handling and provider response times.

| Operation | Previous build source | 2.1 |
| --- | ---: | ---: |
| Calculate statistics for 5,000 records | 3,650 ms | 241 ms |
| Match one swipe | 6.27 ms | 0.79 ms |

The signing script also passed offline fixture checks for skipping a fresh profile, detecting an unchanged expiry, confirming an extended expiry, handling an expired phone offline, refusing the wrong phone, rejecting a mismatched version, forcing an install, and running in build-only mode. The scheduled launcher calls the same verified signing script.

## Provider maintenance

- OpenAI file transcription uses `gpt-transcribe` for the existing default configuration. The request sends `languages[]` and reads the JSON transcript. Custom file models keep their configured value. [OpenAI file transcription](https://developers.openai.com/api/docs/guides/speech-to-text)
- The OpenAI Realtime fallback still uses `gpt-4o-transcribe`, which retires on February 26, 2027. The successor uses explicit commits and changes live audio handling and pricing. Test quiet short phrases, long capture, silence, reconnects, and the saved-file fallback before moving the default. [OpenAI Realtime transcription](https://developers.openai.com/api/docs/guides/realtime-transcription)
- A successful Deepgram stream stays with Deepgram. Groq saved-audio failures can route to OpenAI if configured, while cancellation and confirmed silence stop processing. The OpenAI command retry uses `gpt-6-luna` if `gpt-6.1-terra` is unavailable. Saved legacy text model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
