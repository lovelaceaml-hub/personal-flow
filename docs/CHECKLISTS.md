# Personal Flow release checks

The pull request check runs [the verifier](../scripts/verify.sh) and must say **success**, not skipped, on the final commit before code is merged. [Where work runs](intelligence/GOVERNANCE.md#where-work-runs) says when to run it on the Mac. It links the iPhone app and both extensions and reports unsigned Debug bundle sizes in KiB. Compare size readings from the same build configuration and Xcode version. Run the device checks for changes to capture, swipe input, text insertion, hotkeys, signing, or permissions.

For recording changes, run `bash scripts/verify.sh --simulator UDID` against a dedicated test simulator. It installs the Debug app, records an offline synthetic tone through WebKit, and checks WAV integrity, duration, and cancel/restart. The test hosts the real SwiftUI keyboard over a temporary UIKit text view. It checks consecutive swipes, delayed updates from the text field, cursor changes, corrections and manual choices. It feeds the captured WAV through the coordinator using a fixed local provider response, then checks insertion, Undo, cursor movement, manual review and Full Access revocation. With Full Access disabled, it opens emoji, checks that the search query stays in the keyboard, inserts and deletes a toned emoji, then swipes again. The verifier compares the embedded catalogs and notices with their source files. The companion recorder also checks stereo conversion, immediate buffer reuse and a sample format change. The normal app session stays closed.

## Adaptive keyboard checks

- Compare the eight-word check on both keyboards with the same field settings. Count wrong words, misses, extras and manual corrections separately. Check portrait, landscape and the one-handed controls. Run the long check for throughput.
- With the same two adjacent swipes, confirm the first can be corrected and restored while the second remains. Repeat after moving the cursor, changing fields, making a selection and editing the suffix. Undo must expire after six seconds and leave a restored tapped typo untouched.
- Test calibration with a fresh profile and held-out words. Verify the three-observation threshold, orientation separation, movement limit and four-to-one weights. Check the privacy switch, dictionary removal, reset, and independent pair-learning switch. Keep numeric calibration data separate from saved words.
- Compare wired activity traces with a separate unplugged run. Verify the process is the extension and that sample timestamps span the intended interval. A dropped device connection, charging power reading or companion-only trace cannot establish keyboard battery drain.
- The mounted simulator test replays 100 consecutive words, checks the entire field after each lift and requires a warm p95 below 100 ms. Also compare the generated mixed traces and difficult endings against the build 13 baseline. Keep simulations separate from physical typing results.
- Type `helllo ` and confirm the correction can be undone. In the automated tests, check that a repeated letter elsewhere cannot justify dropping a different key. With phrase suggestions on, type `as soon `, and check the suggestion clears on Return.
- Verify the Mac failure path with synthetic provider errors. A timeout should allow retry. Rejected credentials should leave retry unavailable. Neither case should paste text.

## Cloud release check

The **Verify** workflow can run manually with the release option. It creates a dedicated simulator, checks the synthetic recording, compiles the iPhone release and packages an unsigned Apple silicon Mac build. The iPhone app is always built and signed on the Mac. A plain manual run skips the Mac when the same commit already passed. Choose **repeat** to run it anyway. The compatibility option uses the macOS 26 runner and its default Xcode when the Xcode 27 queue is unavailable. Pull request checks still use Xcode 27.

For visual review, the `keyboard-previews` artifact contains letters in light and dark mode, numbers, symbols, typing settings, next-word predictions, emoji suggestions, the emoji grid and search results rendered in the simulator test host. Release binaries exclude these test actions.

Download only a successful run for the intended commit. Compare each SHA-256 digest with its build step before local signing. The private release artifact expires after one day. Keep all provisioning profiles and signing identities on the Mac. The normal local build commands remain available.

## Mac

Run the diagnostics from the signed bundle. Each uses a temporary database. The window check is offline. It displays the five places, saves and deletes sample content, undoes a delete, opens Records by kind, reopens the window, and tests insertion and restoration on a private pasteboard.

```bash
"/Applications/Personal Flow.app/Contents/MacOS/Personal Flow" --check-hub
```

The optional live test uses the configured transcription and polishing providers and may incur charges. It sends only a fixed sentence generated by macOS speech synthesis. It uses no microphone, personal vocabulary, synced history, clipboard or selected text. It reports elapsed time, caption count and keyword matches. Run it only when a live check is intended.

```bash
"/Applications/Personal Flow.app/Contents/MacOS/Personal Flow" --check-dictation
```

For the hardware and host app checks, use disposable text.

- Dictate into Notes, a browser text field, and an app that re-formats pasted text. Confirm a single insertion and restoration of an existing clipboard item.
- Check hold-to-dictate, hands-free, cancel, paste last, and Backtrack. A password field must receive no dictated text.
- Try Backtrack in a disposable editor where Undo is disabled. No duplicate text should appear. Check that Backtrack right after a dictation replaces it instead of adding a second copy. Check that switching to a different field stops the replacement and pastes there, including if the change happens just after Undo.
- Search for one term from a Quick Note title and another from its body. Change the draft, filter it out, then return. Wait for it to save. Test a concurrent edit with two temporary database connections. Save a separate copy and verify the newer original is intact.
- Rewrite a selected test sentence with Right Option. Change the selection while processing and confirm protection against replacing the wrong text. If the host cannot verify the selection, expect the rewrite on the clipboard.
- Dictate with no editable field and confirm the Quick Note is saved. Test one interrupted recording against the local retry path.

## iPhone

1. Run `bash scripts/resign-iphone.sh --force`. Confirm the installed version in Settings or with `devicectl`. The installer checks the app, keyboard, and widget provisioning profiles. Install a release from an updated `main` checkout, because scheduled renewals build from there and refuse a build older than the phone's.
2. In a disposable text field, mix taps and swipes. Correct a word via its suggestions, use the spacebar cursor gesture, and switch keyboards using the globe. Try common-word swipes with Full Access disabled. Move between two identical paragraphs and confirm an older suggestion or Undo cannot change the second paragraph.
3. With Full Access enabled, dictate a short quiet sentence and a longer passage. Confirm one insertion per result, silence inserts nothing, and the mic stops when dismissed.
4. Cancel while starting, while listening, and while processing. Verify a new recording starts after each cancellation. Move the cursor while processing and verify **Review dictation** offers manual insertion.
5. In the companion app, record a Quick Note. Confirm finishing or cancelling releases the microphone. Check the widget and the keyboard’s settings link on the signed device.
6. Tap the smiley. Search for `heart`, insert a result and confirm the search words stayed out of the document. Try a skin tone, a flag and a family. Check deletion, recents, **Clear**, **ABC**, and the keyboard switcher where iOS requires it. Check landscape and portrait with and without Full Access.
7. Type `I love`, choose the suggested ❤️ and type `a`. Expect `I ❤️ a`. Try selecting a heart from the full picker to confirm it inserts at the cursor. Move the cursor before accepting a suggestion and check that the old suggestion cannot modify any text. Verify a word like `hello` also offers an emoji after a swipe. Change the style from the gear and return to Automatic. Confirm the mic button starts recording. Turn off emoji suggestions and check that spelling suggestions and the full picker still work.
8. Compare the rows in portrait and landscape. Tap near each end of the blank spacebar, switch between **123**, **#+=** and **ABC**, and try Shift and Delete alongside the outer letters. Check that Return uses an arrow in a plain note and shows the action requested by a search field. Confirm the gear and mic appear in light and dark mode.
9. Slide a thumb a little within a single letter before lifting. Check that it types once. Type quickly with two thumbs, then swipe between neighboring keys. Try a long swipe and confirm the first letters still affect the choices. In a blank note, select `word` in `iword` and press Space. Expect `i ` with a single lowercase `i`.
10. In a regular text field that disables autocorrection, swipe `hello` and check that you get a word. In a new field, type `Thank ` and tap **you**. Toggle **Predictive text** and **Emoji suggestions** independently. Disable **Auto-insert swipes** and verify you can choose a result. Enable **Delete swipe by word**, confirm one Backspace undoes a fresh swipe, and check that a cursor move cancels that behavior. Restore the original settings.
11. Swipe `hello world good morning thank you` in a blank note, lifting once per word. Leave out the spacebar and check the text after each lift. Repeat in the app where typing failed. Test a rounded turn in `left` and an off-center `hello`. If a word is wrong, choose an alternative and verify that only the last word changes. Repeat with **Auto-insert swipes** off and check that each word waits for a tap. Restore the original setting.
12. Swipe `hello`, open the emoji picker, return to letters without choosing anything and type `world`. Expect `Hello world`. Repeat with the gear. Move the cursor while a panel is open and confirm the old correction cannot change the text.
13. Use **Settings → Typing and swipe practice** and score a missing word, a substitution and a duplicate. Verify that later correct words still count and only aggregate results survive leaving the screen.

14. Swipe two words with alternatives, including identical adjacent words. Allow a host text callback after each. Use the previous-word arrow and change the older word. Check that the second word, spaces and capitalization survive, then change the latest word. Repeat with a delayed proxy, a cursor move, and a different field.
15. In a test keyboard profile, enable **Learn swipe corrections**. Change a close match, swipe the same path again, then disable learning and compare. Forget the pair and check after restarting. Check that the switch is off on a clean install. Verify that **Let me know** suggests **if** and a line break resets the phrase.
16. Pin and unpin a test note on each device. Verify pin order after sync and that the iPhone **Pin** button leaves the clipboard unchanged. On the Mac, pin while editing, wait for the draft to save, then reopen the window. Test a stale edit as well. Dictate twice in a row with the iPhone keyboard, switch to another app, wait five minutes, open the keyboard again, wait a minute and open the Mac window: both dictations are there. Delete one on the iPhone, wait another minute and open the Mac window again: it is gone.

17. Swipe **Hello world good morning** twice without tapping Space. On the final word, lift roughly one and a half keys to the left of G. Confirm eight words were inserted. Try a short lift to the right, a deliberate drag off the letter rows, and manual choice mode. Hold the host field one insertion behind beyond the retry window. Confirm the keyboard offers choices, waits for a valid tap and never inserts after a cursor move.

18. Type quickly with two thumbs. Press Space, Shift and Delete while a letter is still held. No letter may be missing or out of order. Hold Space for a quarter second, then slide to move the cursor.
19. Hide the keyboard, or take a call, during a dictation. Confirm the speech is in Records with **Retry** and nothing was inserted. Then start another dictation.
20. Start a Quick Note from the Control Center control with the app closed. Stop it from the Lock Screen. Repeat with an incoming call, Siri and AirPods connecting or disconnecting. Each must leave a saved note.
21. Record a meeting past twenty seconds with the phone locked. Decline a call and confirm the recording resumes. Compare the transcript around the interruption.

## iPhone Duo

The simulator cannot settle these. Use made-up text on the phone, in Notes and in Safari's search field.

- Type, swipe, delete, and open emoji and settings with the phone closed, open upright and open on its side. The outermost keys work in each.
- Open, turn, half fold and close the phone while typing, in the middle of a swipe, with emoji open, and while dictating. The text, cursor and draft stay. A finished dictation is inserted once or waits in Records.
- Put the app beside Notes in Split View, swap the sides, and move between them during a draft. Each insert lands once at the current cursor, and the other side stays as it was.
- Repeat typing and dictation on the open phone with VoiceOver and the largest text. Stop and Cancel are never cut off. Attach a hardware keyboard and take it off again.
- Start a Quick Note from the Action Button and from Control Center on both screens, and tap the Live Activity. Each opens the right recording.
- Type a paragraph on Split with two thumbs (W-1).

## Mac recording

- Start speaking the moment the key goes down and stop as it comes up. The first and last words must be there.
- During a dictation, connect or disconnect AirPods, quit the app, and close the lid. Each time the speech must be in Records with **Retry**.
- Tap another key while dictating hands-free. The recording must continue.

## Microphone check on both devices

- In Settings → Dictation → Microphone, deny access in a test profile, then allow and start a check. Watch the level, cancel midway and start again. Close the panel and test a normal dictation. Confirm no diagnostic recording or text appears in Records.
- Verify that a busy recorder or player blocks the check. Test normal voice, quiet input, clipping and a route change. Check that ordinary pauses are distinct from capture gaps. On iPhone, send the app to the background during a check.

## Keep the repository lean

- On each change, remove superseded code and generated outputs, search production and test callers, and verify dynamic entry points, resources, and compatibility readers.
- Keep small commits by behavior. Include a regression check when fixing a bug. Preserve historical benchmark results and generate test inputs when needed.
- Monthly, check provider retirement dates, stable Xcode availability, and CI dependency updates. Compare latency, text accuracy, and cost before changing a provider default.

## Deployment and cleanup

Personal Flow runs as two private, signed native installations. Simulator previews are screenshots in GitHub Actions. There is no hosted preview channel to promote.

1. Match the release source to the successful run. Use the same signing identities, bundle IDs, and entitlements. The Mac script keeps four replaced versions in `~/.personal-flow/previous-apps`.
2. The Mac install copies the library to `~/.personal-flow/backups` first and checks the copy. If that fails, nothing is installed. It keeps the last two copies, none older than 30 days, and erases the others. After the launch, compare the row counts with the new copy.
3. Stage the Mac app with `--build-only`, which prints where the signed app is. Run its window check (`--check-hub`) from there, and confirm capture and processing are idle before installing. Verify launch, event taps and the database quick check. Verify iPhone installation, launch and the signing renewal status separately. Then update the table in [HANDOFF.md](HANDOFF.md#installed). For the Mac, write the version and the commit it was built from in the same change, as “Installed from `1a2b3c4`”. Personal Flow Desk reads it there.
4. Download the new keyboard screenshots the same day and look through them, beside the previous set if it is still there. GitHub deletes them after one day. Keep release packages, test logs and recovery bundles separate.
5. With VoiceOver on and the largest text size, open each screen that changed on both devices. Every control has a name and nothing is cut off. Record the result with the release.
6. Remove finished worktrees with their build folders: `bash scripts/clean-worktree.sh PATH`.
7. Verify `main` matches the tested sources. Before removing a branch, check that no linked worktree uses it and that no open pull request has it as its source or base. Preserve any unique history under a verified archive tag. Use the expected remote commit when deleting a branch.
