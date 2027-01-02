# Release checks

How a version gets onto the devices, and what a person still has to try. Rules for pull requests and merging are in [AGENTS.md](../AGENTS.md#checks-and-merging).

## Release

1. **Start from `main`.** The pull request is merged with **Verify Personal Flow** on success, and the main checkout is updated. Check that `main` holds exactly the sources that were tested. If something else was merged since, run **Verify** on `main` first. Use the same signing identity, bundle ids and entitlements as before.
2. **Mac,** each build under the [shared lock](../AGENTS.md#checks-and-merging): `bash scripts/build-macapp.sh --build-only` prints where the signed app is. Run the [window check](#mac) on that copy. The next command closes the running app, so first make sure that nothing is recording or still being processed: no dictation, meeting, retry or rewrite. Then `bash scripts/build-macapp.sh`.
   - It first copies the library to `~/.personal-flow/backups` and checks the copy. If that fails, nothing is installed. The last two copies stay, none older than 30 days.
   - It keeps the newest four replaced versions in `~/.personal-flow/previous-apps`.
   - Afterwards look at the launch, the hotkeys and `pragma quick_check`, and compare the row counts with the new copy.
3. **iPhone:** `bash scripts/resign-iphone.sh --force` from the updated main checkout, because renewals build from there and refuse a build older than the phone's. Stop if it prints “Continuing because of --force”: the checkout is not a clean `main`. It checks the profiles of the app, the keyboard and the widgets. It must end with “Verified Personal Flow” and the version and build on the iPhone. It takes a new 7-day profile along. If the phone is away, the next check at 8:00 AM or 11:30 PM installs the new build by itself. Then look at the renewal status. Without `PF_PHONE=owner` in front, the command also installs on each [family iPhone](SETUP-GUIDE.md#3-family-iphones) on the list. **If `family/worker` changed,** choose **Update Service** under **Family iPhones** in the new Mac app before the phones get the new version.
4. **Record it at once:** the table in [HANDOFF.md](HANDOFF.md#installed). For the Mac write the version and the commit it was built from, as “Installed from `1a2b3c4`”. Personal Flow Desk reads it there.
5. **Try what changed** with the lists below. A change to recording, swiping, inserting text, hotkeys, signing or permissions always needs the device, because no simulator settles it.
6. **Accessibility:** with VoiceOver on and the largest text, open each screen that changed on both devices. Every control has a name and nothing is cut off. Record the result with the release.
7. **Clean up:** remove finished worktrees with `bash scripts/clean-worktree.sh PATH`. Before deleting a branch, check that no worktree uses it and that no open pull request has it as its source or base. Keep history that exists nowhere else under a verified archive tag, and name the expected remote commit when you delete. Keep release packages, test logs and recovery bundles apart.

### Checks that run by themselves

| Check | How | What it covers |
| --- | --- | --- |
| Pull request | GitHub | [verify.sh](../scripts/verify.sh): both apps, the extensions, bundle sizes, the Swift suites and the script tests. For a change under `ios/` or `shared/`, or to the check's own files, also the Simulator check of the next row, with pictures of the keyboard kept for one day (`keyboard-previews`). Compare sizes only between the same configuration and Xcode version |
| Simulator | GitHub, inside the pull request check when `scripts/ci_scope.py` asks for it. By hand, only when GitHub cannot: `bash scripts/verify.sh --simulator UDID`, on a simulator used for nothing else | The real keyboard over a test field, with a made-up tone and a fixed answer instead of a provider: recording, cancel and restart, insertion, Undo, review, emoji, corrections, 100 swipes in a row (at least 95 of 100 under 100 ms), Full Access switched off |
| Release run | The **Verify** workflow by hand, with **release**. Add **duo** for the iPhone Duo simulator, **repeat** without **release** to test a commit again, **compatibility** for the macOS 26 runner and its own Xcode when the usual queue is not available | The simulator check, the iPhone release build, an unsigned Mac build and pictures of the keyboard (`keyboard-previews`) |

In a release run the pictures also show the places, Settings and Notetaker with made-up records, light, dark and with very large text, on the Duo in the one position its simulator starts in. GitHub deletes the pictures and the Mac build after one day. Look through the pictures the same day, beside the previous set if it is still there. Use only a successful run of the intended commit, and compare each SHA-256 with the one in its log before signing. To sign that build, set `PF_MAC_EXECUTABLE`, `PF_MAC_SHA256`, `PF_MCP_EXECUTABLE` and `PF_MCP_SHA256` for both commands of step 2, the one with `--build-only` first. The iPhone app is always built and signed on the Mac. Profiles and signing identities never leave it.

**Before changing which provider comes first,** compare speed, accuracy and cost on the same recordings.

For every list below: use made-up text, use a test profile for anything the keyboard learns, and put every switch back afterwards.

## Mac

The window check needs no network and uses a temporary database and its own clipboard. It opens the five places, saves, deletes and undoes, and tests pasting. Before installing, use the path the build printed:

```bash
"PRINTED-PATH/Personal Flow.app/Contents/MacOS/Personal Flow" --check-hub
```

The same command with `/Applications` in place of `PRINTED-PATH` checks the installed app.

To look at every screen without your own data, a debug build draws them with made-up content into an empty folder that already exists: `--pf-preview-hub FOLDER`, and `--pf-preview-styles FOLDER` for the style picker and the wand.

The live check sends one fixed, computer-spoken sentence to the providers you have set up. **It may cost money, so run it only when a live check is meant.** It uses no microphone, words, history, clipboard or selection, and reports the time, the live captions and the words it recognized.

```bash
"/Applications/Personal Flow.app/Contents/MacOS/Personal Flow" --check-dictation
```

By hand:

- Dictate into Notes, a browser and an app that changes pasted text. The text arrives once, and what was on the clipboard comes back.
- Dictate with the focus on a button, for example after a click on a toolbar button. The Mac says **No text field found. Your words are on the clipboard.**, and **⌘V** in a text field gives the words. In a chat app that sends a paste to its message box, the words still arrive.
- Try hold to dictate, hands-free, cancel, paste last and Backtrack. A password field gets no dictated text.
- Backtrack right after a dictation replaces it and adds no second copy. Where Undo is disabled there is no double text either. Switch fields, also just after the Undo: nothing is replaced there. A switch before Backtrack pastes the last dictation, and a switch just after the Undo leaves the original words on the clipboard.
- **Click to dictate**, with the middle button over a link and over a browser tab: click, speak, click. The text arrives once, and the link and the tab stay as they were. Hold and release, a double click, `Esc`, and **Option** with a click, which does open the link. Then the same with the shortcut from Logi Options+, and compare with **Test** in Settings.
- **Control the Mac**, by a double click: “scroll down”, “open Notes”, “new tab”. “Click” with a button that sends something asks first, and does nothing after `Esc`, a typed letter or a click elsewhere. Return answers it once and does not reach the app. In a password field and in System Settings it refuses. Hold the dictation key while it listens, and again while it asks: the command ends and the words arrive. “Go back” goes back in a browser and changes nothing in Notes. Nothing of it is in Records.
- Change a selected sentence by voice with Right Option, and change the selection meanwhile. Nothing else may be replaced. If the app cannot confirm the selection, the rewrite is on the clipboard.
- **The wand:** select a sentence in Notes, a browser and Mail, and tap Right Option once. The list opens beside the text. Press 1, then Undo in the app. Tap again, press 2, wait, press Return. Open the list once more: the style just used is marked, and Return picks it. Click elsewhere while the list is open: it closes and nothing changes. Go to another app while a style is written: the result shows with **Copy** and does not take the keys. On text of a web page, which cannot be edited, the button also says **Copy**.
- The list never opens after a double tap, a hold, a special character typed with Right Option, a click or scrolling with the key, in a password field, or with nothing selected. Double tap and hold are as fast as before.
- Click the wand on the bar while changing text by voice: the list opens, also when you then let go of the key.
- Dictate with no text field open: the note is saved.
- **Distant voices:** switch **Leave out distant voices** on and play a video across the room. Dictate three sentences and wait 5 seconds after each: all of yours arrive, and most of the video's words do not, and a short message says how many words were left out. In the record, **Bring back** gets the video's words back. Stop the video, say one sentence much more softly and let someone beside you add one: both are there. Switch it off and repeat with the video: its words are back. Repeat with AirPods.
- Speak the moment the key goes down and stop as it comes up. The first and last words are there.
- During a dictation connect or disconnect AirPods, quit the app, and close the lid. Each time the speech is in Records with **Retry**.
- Tap another key while dictating hands-free. The recording goes on.
- Search a note by one word from its title and one from its text. Edit it, filter it out and return: the edit is there. Change the same note from two places: a separate copy keeps yours, and the newer one stays.
- With made-up provider errors: after a timeout **Retry** is offered, after a refused key it is not. Neither pastes text.

## iPhone

1. **Dictate** a short quiet sentence and a longer passage. Each arrives once, silence inserts nothing, and the microphone is off after you close the panel.
   - **Distant voices:** the same tries as [on the Mac](#mac), in the keyboard and in a Quick Note.
2. **Cancel** while starting, after 1 second, after 5 seconds and while processing. The two longer ones are in Today with **Retry**, and nothing was inserted. Tap **Retry** in the keyboard once: the text arrives. A new recording starts each time. Move the cursor while it processes: **Review dictation** lets you insert it yourself.
3. **Interrupt it:** hide the keyboard, or take a call. The speech is in Today with **Retry** and nothing was inserted. Then dictate again. Once more with music playing, and change apps in the middle of a sentence: the orange dot goes out and the music comes back.
4. **Quick Note:** record one in the app, one from Control Center with the app closed, and stop it from the Lock Screen. Repeat with a call, Siri and AirPods. Each leaves a saved note and frees the microphone. **Open App** in the keyboard opens Today.
5. **Meeting:** record past twenty seconds with the phone locked. Decline a call: recording resumes. Pull the page down, open another place and stop from the bar. Compare the transcript around the call.
   - **Transcript while recording** sends sound to Deepgram and costs money, so try it only after Anthony's yes, for a few minutes and with made-up sentences. Switch on Low Data Mode under Wi-Fi or Cellular in the iPhone’s Settings during the recording: within a few seconds the page says **No connection, or Low Data Mode is on**. Count aloud meanwhile. Switch it off: within half a minute the words go on after a marked gap, and the final transcript has every number. Repeat with Airplane Mode, and with **Pause** and **Stop sending**.
6. **Type and swipe** in one field. Fix a word from its suggestions, slide on the spacebar, change keyboards with the globe. Repeat common words with Full Access off.
   - With Smart formatting on, say “Make a list one pack supplies two confirm seats three print tickets” and repeat with “first”, “second” and “third”. Expect three numbered lines. Check that “one suitcase and two coats” keeps its quantities.
   - Select a long message with a list title, two sentences and “Third,” joined to the last sentence. Choose **Numbered**. Verify the introduction sits above three items. Tap **Replace text**, select the entire replacement and check **Undo**.
7. **The wand:** type a message with a mistake and tap it. The menu starts with **Clean up**, and all of it can be reached by scrolling. Double-tap the wand: the text is cleaned and nothing is sent. Choose a style, then **Replace text**, then **Undo**: your first words are back. In an empty field the menu shows the dictation styles with a check mark, and a double tap changes nothing. Open it while listening too, on a closed and an open Duo. With Private typing on, and with Full Access off, it offers no rewriting. On the page of a dictation and of a note, try Clean up, a style and **Undo**.
8. **Pins:** pin and unpin a note on each device. The order follows after a sync, and the clipboard is untouched. On the Mac, pin while editing and reopen the window.
9. **Sync:** dictate twice in a row with the keyboard and switch to another app. Wait five minutes, open the keyboard again, wait a minute and open the Mac window: both are there. Delete one on the iPhone, wait another minute and open the Mac window again: it is gone.
10. **Touch and sound:** switch **Keyboard feedback** on in the app: the keys tap, and the switch under **Three lines → Layout** is on. Switch it off there: the app shows it off. Switch **Interaction sounds** on, with the ring switch on: a sound comes before **Listening** and after the check mark, in the keyboard and in a Quick Note. The first and last words are complete and the sound is not in the recording. Nothing sounds at the end after Cancel or a call. With **Continuous dictation** on, press the Dictate control twice quickly: nothing records. Stop a keyboard's recording with the control: it sounds once.

### Continuous dictation

Only a real iPhone can prove these. Switch on **Continuous dictation** in **Settings**. Use Notes, Safari and made-up sentences. Count aloud while you change apps: a missing number shows where sound was lost.

In the keyboard. After steps 2 to 4 open Personal Flow and write down the newest line under **Sound while the keyboard was away**, for example `12 of 12 s`. The same number twice means that nothing was lost:

1. **Start:** in Notes tap the waveform. **Listening** appears in place, and Personal Flow does not open.
2. **Change pages:** count to 10, go back to the list of notes, open another note and its keyboard. It shows the same time. Tap the check mark: every number is there, once.
3. **Change apps:** count to 20 while you go from Notes to Safari, and open the keyboard in its search field. Note whether it still says **Listening** or offers **Retry**, and which numbers are missing.
4. **Lock:** count to 20, and lock the phone from 5 to 15. Unlock, open the keyboard and note the same.
5. **How long:** in Notes start, go to the Home Screen and keep counting. The orange dot goes away before 4 minutes have passed. Note when. The next keyboard offers **Retry**, with everything up to that moment, and types nothing by itself.
6. **Right place:** finish in Safari: the text is in Safari and not in Notes. Then finish and tap another field at once: the words wait for **Insert**.
7. **Mic in use:** start a recording in Voice Memos, then dictate in Notes. After 3 to 8 seconds the keyboard offers **Open App**. After a tap Personal Flow opens and listens, or says why it cannot.

With **Dictate**. Add it to Control Center, the Lock Screen and the Action Button first:

8. **Closed app:** swipe Personal Flow away, then press **Dictate** in Control Center. Personal Flow does not open. The Dynamic Island shows the recording. Open a keyboard, which shows the same time, and tap the check mark.
9. **Other places:** repeat 8 with the Action Button, and on the Lock Screen while the phone is locked.
10. **Lock and apps:** start with the Action Button, count to 60, change apps twice and lock the phone in between. No number is missing.
11. **Stop:** press **Stop** in the Dynamic Island, and next time press **Dictate** again. Each time the orange dot goes away, Personal Flow stays closed, and the next keyboard offers **Retry**.
12. **One at a time:** start in the keyboard, then press **Dictate** in Control Center. The recording stops, and the keyboard offers **Retry**. No second one starts.
13. **Close the app:** swipe Personal Flow away while talking. The orange dot and the sign go away. The next keyboard offers **Retry**.
14. **Limit:** leave one running for 5 minutes. At 4:30 the Dynamic Island opens for a moment and says **Ends at 5:00**. At 5:00 it ends and is in Today.
15. **No Live Activities:** turn them off for Personal Flow in the iPhone’s Settings. **Dictate** says what is needed, and the orange dot stays off.

With both ways:

16. **Call:** take a call while talking. The keyboard says the mic was interrupted. **Retry** types what came before the call.
17. **No network:** turn on Airplane Mode while talking and finish. The keyboard offers **Retry**. It works after Airplane Mode is off.
18. **AirPods:** connect them and take them out while talking. Note whether the recording goes on.
19. **Style:** pick another style while talking, change apps and finish there. That style is used.
20. **Not started by you:** open `personalflow://dictate` from Safari. Personal Flow opens and the orange dot stays off.
21. **Off:** switch it off. Hiding the keyboard stops the recording as before, and **Dictate** says that it is off.
22. **Stop in the app:** start in Notes, go to the Home Screen and open Personal Flow. A bar says **Keyboard is listening**. **Stop** turns the orange dot off and the words are in Today. Do it again and switch **Continuous dictation** off instead: the same happens within 2 seconds.

### After a change to typing or swiping

- **Slips:** in Messages, Mail and a web page, type quickly with a slip in every third word. Then put the cursor between two words, type a word with a slip and press Space. Most slips are repaired. Names stay. One Backspace gives a changed word back.
- **Fast thumbs:** type quickly with two thumbs, and press Space, Shift and Delete while a letter is held. No letter is missing or out of order. A thumb that slides a little inside a letter types it once. In a long swipe the first letters still count.
- **Swipes in a row:** swipe “Hello world good morning” twice without Space. On the last word lift about one and a half keys left of G. All eight words are there. Repeat in the app where typing failed and with **Predictive text** off. Each word should still appear on lift.
- **Rounded and off-center swipes:** try `left` and `hello`. Choosing another word changes only the last one.
- **The word before:** with **‹**, change the older of two swiped words, also when both are the same. The newer word, spaces and capitals stay. Undo ends after six seconds and leaves a restored typo alone.
- **Nothing old may change new text:** move the cursor, change the field, select text or open a panel, then try an older suggestion or Undo. Also between two identical paragraphs.
- **Panels:** swipe `hello`, open emoji or the three lines, return, type `world`. Expect `Hello world`.
- **Spacebar:** tap near each end. Hold a quarter second and slide to move the cursor.
- **Fields without autocorrection:** a swipe still gives a word. Selecting `word` in `iword` and pressing Space gives `i `.
- **Suggestions:** `Thank ` offers **you**, `as soon ` offers a phrase that goes away on Return, `helllo ` is corrected and can be undone. Check **Predictive text**, **Emoji suggestions**, **Auto-Correction** and **Delete Slide-to-Type by Word** independently. With the last one on, one Backspace removes a fresh swipe, and after a cursor move it deletes a letter again.
- **Learned corrections** are off after a clean install. Switch them on, correct a close match, swipe it again, switch off and compare. Forget the pair and look again after a restart.
- **Calibration:** use a fresh profile and words kept apart. Check the three observations it needs, that portrait and landscape stay separate, the limit on movement, the four-to-one weight, the privacy switch, a word removed from the dictionary and the reset. **Learn swipe corrections** works without it. Its numbers stay apart from saved words.
- **Practice page:** score a missing, a wrong and a doubled word. Later correct words still count, and only totals stay after you leave.
- **Accuracy:** compare with Apple's keyboard on the practice page with the same settings, in portrait, landscape and one-handed. Count wrong, missed, extra and hand-corrected words apart. Run the long check too, for speed over time. Never mix simulated and real typing in one number. See the [typing benchmark](../bench/typing-benchmark.md).
- **Battery:** compare a wired recording with a separate unplugged run. Make sure the process is the keyboard and the times cover the whole test. A dropped connection, a charging reading or a recording of the app alone proves nothing about the keyboard.

### After a change to emoji or the look

- Search `heart` and insert one: the search words stay out of the text. Try a skin tone, a flag, a family, recents, **Clear** and **ABC**.
- `I love`, then the suggested ❤️, then `a` gives `I ❤️ a`. A heart from the picker is added at the cursor instead. An emoji is also offered after a swiped word. Change the dictation style from the wand and go back to **Automatic**: the waveform still starts a dictation.
- Look at the rows in portrait and landscape, light and dark, with and without Full Access. Return shows an arrow in a note and the action in a search field.

## iPhone Duo

The simulator cannot settle these. Use Notes and Safari's search field.

- Type, swipe, delete, and open emoji and settings with the phone closed, open upright and open on its side. The outermost keys work.
- Open, turn, half fold and close it while typing, in the middle of a swipe, with emoji open and while dictating. Text, cursor and draft stay. A finished dictation is inserted once or waits in Today.
- Put the app beside Notes in Split View, swap the sides and move between them during a draft. Each insert lands once at the current cursor, and the other side stays as it was.
- Repeat typing and dictation on the open phone with VoiceOver and the largest text. **Done** and **Cancel** are never cut off. Attach a hardware keyboard and take it off again.
- Start a Quick Note from the Action Button and Control Center on both screens, and tap the Live Activity. Each opens the right recording.
- Type a paragraph on Split with two thumbs (W-1).

## Microphone check, both devices

- Deny the microphone in a test profile, then allow it and start a check. Watch the level, cancel, start again. Close the page and dictate normally. No recording or text from the check is in Records or Today.
- While something records or plays, the check does not start. Try a normal voice, a quiet one, one that is too loud, and a change of microphone. Pauses are not reported as missing sound. On iPhone, leave the app during a check.
