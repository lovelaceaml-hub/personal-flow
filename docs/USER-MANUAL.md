# Personal Flow User Manual

See [Writing and meetings](WRITING-AND-MEETINGS.md) for cleanup strengths, transforms, recovery, snippets, Insights and the optional meeting tools.

## Where things are

The Mac window and the iPhone app have the same five places.

- **Home:** Quick Note, anything that needs your attention, and the five newest records.
- **Records:** every note, dictation and meeting in one list. Choose **All**, **Notes**, **Dictations** or **Meetings**. On iPhone the choice is above the list. On the Mac it is under Records in the sidebar. One search covers all of them. Type words in any order.
- **Library:** Words and Snippets, and the writing settings.
- **Insights:** words, time saved and how dictation is going, for 7 or 30 days.
- **Settings.**

Open a record to read or change it. Its page has **Copy**, **Play**, **Original**, **Retry**, **Rewrite**, **Teach word**, **Save as note**, **Pin** and **Delete**, whichever apply. On iPhone you can also swipe a row right to copy it or left to delete it, and hold a row for the other actions. On the Mac, right-click a row.

**Delete** removes a note, dictation, snippet or word at once and shows **Undo** for 8 seconds. From that moment a deleted recording is not sent anywhere. If one was being transcribed, **Undo** brings it back with its words. Deleting a voice note keeps its recording under Dictations until you delete that too. A meeting asks first, because its transcript is only on this device.

Dictations stay for 30 days and their recordings for 14 days. A recording that still waits for **Retry** is kept until you retry or delete it. Notes and meetings stay until you delete them.

A row says something only when there is a problem, such as **Not transcribed** with **Retry**. Recordings that wait for you are also listed under **Needs attention** on Home.

**iPhone Duo, open:** the list is on one side and the open record on the other, clear of the hinge. Half open and upright, the open record stands on top and the list lies below. While the keyboard covers the lower half, the page you are typing in, or the search, stands on top with the recording bar. Folding, unfolding and turning the phone keep the open record, what you typed, the search and your place in the list.

Links, widgets and shortcuts made for the old Notes, History and Meetings pages open Records on the matching kind.

## Mac Controls

Choose **Record Quick Note** in the menu bar, or **Quick Note** on Home, to start hands-free immediately. Use Stop to save the note or Esc to cancel. Retry in the recording alert keeps the original destination and recording duration. A retry from Records stores the recovered result there without pasting into the current app.

The menu bar menu starts with one line that says **Ready**, **Paused** or **Needs attention**, and when the last sync was. Anything to fix is listed right under it. Then come **Paste Last Dictation**, **Undo Last Quick Text**, **Record Quick Note**, **Transform Selection…**, **Tone**, **Pause Hotkeys**, **Open Personal Flow…** and **Quit**. Sounds are turned on or off in **Settings → Dictation**. To sync right away, use **Settings → Devices → Save and Sync Now**.

Mac Settings has four pages: **Dictation** (keys, live transcription, sounds, microphone check), **Providers** (each key shows **Key saved** with **Change**, and is never shown again), **Devices** (sync, the iPhone setup code, iPhone renewal, family dictation) and **Privacy and startup**.

- **Hold `Fn` / Globe:** Dictate into the active text field with live streaming transcription (Deepgram Nova-3 / OpenAI Realtime) shown in the 3-line `LiveCaptionCard` above the `FlowBar` pill. Release to finish and paste.
- **Double-tap `Fn` / Globe:** Lock hands-free dictation (up to 20 minutes). Tap `Fn` again to finish, or press `Esc` to cancel.
- **After `Esc`:** A recording of 3 seconds or more, or one that was already being transcribed, stays in Records with **Retry** for 14 days. Shorter ones are deleted.
- **Hold `Right Option` (with text selected):** Command Mode. Speak an instruction (for example, "make this shorter and friendlier") to rewrite the selected text in place.
- **Double-tap `Right Option` (when idle):** Paste the last dictation. This also works after you reopen the app.
- For Backtrack, double-tap **Right Option** again within four seconds. Personal Flow checks that the previous paste is still at the cursor. After Undo, it checks the field, cursor and text length again before pasting the raw transcript. If the app cannot verify the change, check the text and use the clipboard to paste manually.
- **Lists and layout:** Say “bullet point”, “number one”, “checkbox”, “new paragraph” or “end list” while you dictate. [See everything you can say](WRITING-AND-MEETINGS.md#smart-formatting-and-lists).
- **No editable field focused:** Dictated text is saved as a note in **Records** and copied to your clipboard, so nothing is lost.
- **Speed and providers (Settings):** **Live transcription** uses Deepgram Nova-3 (`~81 ms` ASR) when configured, falling back to OpenAI Realtime (`gpt-4o-transcribe`). **Use Groq first** (`qwen/qwen3.8-27b`, `reasoning_effort: "none"`) runs first for fast polish, with Claude (`claude-haiku-5-5` / `claude-sonnet-5-5`) and OpenAI (`gpt-6-luna` / `gpt-6.1-terra`) fallback, plus `0 ms` Smart Clean bypass for `auto`, `casual`, and `technical` tones.

## Notes

Open a note in **Records** and use **Pin** below its text. Under **Notes**, pinned notes stay above the others, newest first within each group. **Unpin** returns a note to its usual position. When sync is configured, the pin travels with the note. Pinning leaves what you are typing in place.

Search by title or text from **Records** on either device. You can combine words from the title and body. Edits save by themselves shortly after you stop typing, when you open another record and when you leave the app. If another device changes or removes a note while you edit it, **Save as Copy** keeps your version separately. **Discard My Edits** returns to the saved version, if one exists. A voice note keeps what was heard: choose **Original** to compare it with the note, and **Play** to listen.

## Microphone check

On the Mac, open the Personal Flow window. On iPhone, open the app. Choose **Settings → Microphone** (on the Mac, **Settings → Dictation → Microphone → Check…**), finish any playback or recording, and select **Start microphone check**. Speak at your usual distance for six seconds and watch the level. Check for low input, clipping or interrupted audio. Try moving closer if the input is quiet or farther away if it clips. A pause in speech alone does not count as a dropout. The check measures the active input locally. It saves no recording and uses no transcription service. To stop early, select **Cancel** or leave the check.

## iPhone Controls

Open **Settings → Typing and swipe practice** to compare tap typing and swipes. Choose the label for Personal Flow, Apple, Gboard or SwiftKey, then use the globe to switch to the actual keyboard. A label only identifies a run. The app does not install, switch or detect other keyboards.

- **Tap checks** use the same short inputs for every keyboard. Type the mistakes exactly, press Space after the last word, and score before editing. Test missing spaces, nearby letters and protected text separately. The protected test checks case and punctuation.
- **Swipe checks** include an eight-word check and a longer run. Swipe each word, then lift your thumb. The short check repeats “Hello world good morning” twice. The longer run finishes the sentence that takes you past 100 expected words.

Each phone keeps the latest 30 completed runs as totals and timings. Compare the same test across keyboards. Word match percentage counts the expected words matched. Review the extra word count too. Timing includes reading and pauses. Optional correction tracking counts manual fixes after scoring. Practice entries are discarded when you leave. **Clear saved results** removes the saved totals.

**Automatic typo correction** considers the whole word at Space or punctuation. A near-edge tap can support another spelling if the complete sequence was tapped and tap personalization is enabled. The keyboard can suggest two or three words even without a recorded phrase. An uncertain split can stay in the suggestion bar. **Correct words in context** lets the next word distinguish “Please back up the file” from “The backup plan.” A Backspace right after an automatic edit restores the original without its separator. The Undo arrow restores the separator too.

Your shortcuts and explicit dictionary entries take priority. To use your repeated local expressions for predictions, enable **Learn frequent words and phrases** under **Gear → Privacy**. Private typing pauses personal learning. Each person’s learning stays separate.

To open Personal Flow from the keyboard, tap the **gear**, then **Open App** beside **Done**. If you’re in a settings category, tap the back arrow first. This opens Home without starting the microphone or sending any draft text. If iOS keeps the keyboard on screen, follow the hint or open Personal Flow from the Home Screen.

The gear at the upper left opens **Keyboard settings**. The top row suggests words as you type. Try typing `Thank ` and tapping **you**, or `Let me ` and tapping **know**. Tap **Done** to leave settings. Tap **123** for numbers, **#+=** for symbols and **ABC** to return to letters. The wide blank key is the spacebar. The Return arrow changes to **Search**, **Send** or another action when the app requests it. The keyboard follows light and dark appearance.

**iPhone Duo, open on its side:** tap **•••** at the upper left to choose **Full** or **Split**, or to open **Keyboard settings**. The keyboard remembers your choice. Split puts half the keys under each thumb, with G, V and a spacebar on both sides. The waveform sits beside Return. Closed or upright, the keyboard and gear work as usual. Where this guide says to tap the gear, use **••• → Keyboard settings** on the open screen.

### Edit a message before sending

Select the message in its text field. Tap **Clean up** above the keys to fix common spacing, punctuation, repeated words and obvious typos. **Format** offers paragraphs, bullets, numbers and checklists. You can also use the wand and list icons at the end of a draft or just after dictating. The keyboard never presses Send for you.

Short edits apply immediately. Tap **Undo** to restore the original. Changes longer than 160 UTF-16 units show a preview. For a long draft, select the full message first. To undo a long replacement, select the edited text and tap **Undo**. When a field gives the keyboard only a fragment, selecting the whole draft gives the keyboard an exact replacement range.

Quick edits run on the phone. **More writing tools** uses the configured writing service when available. Those styles always show a preview. Changing the field or selection cancels a pending edit.

### Keyboard features

1. **Keyboard Dictation:** Switch to **Personal Flow** and tap the microphone at the upper right. Speak when the panel shows **Listening**. Tap **Done** to transcribe or **Cancel** to discard the recording. If the cursor moved or the mic was briefly muted, scroll through the result under **Review dictation**, then tap **Insert** to place it at the current cursor. Silence inserts nothing. If you hide the keyboard or a call interrupts you, what you said is saved in Records and is not inserted. When a dictation fails, the top bar says why and offers **Retry** if the audio was saved.
2. **Typing Features:**
   - **Swipe to Type** is on by default for English. Slide from the first letter through the rest of the word. Lift after each word. With **Auto-insert swipes** on, each match goes into the text immediately. Keep swiping without tapping Space. If you visit the emoji picker or gear and return to the same text without inserting anything, the next typed word still gets a space. Tap an alternative above the keys to change the latest word. When the **‹** button appears after two consecutive swipes, tap it to see alternatives for the earlier word. Choosing one keeps the newer word. Tap the **›** beside the earlier word to return without making a change. Moving the cursor or editing the text clears old choices. If the first search finds nothing, the keyboard tries a wider search and offers its closest matches. Loose swipes may need a correction. If the app takes too long to confirm the previous word, the choices stay available for a tap once the cursor is verified. If a stroke is too short or ends outside the letters, repeat it over the letter rows. To choose every word yourself, open the gear and turn off **Auto-insert swipes** under **Swipe to Type**. **Delete swipe by word** removes a newly inserted swipe with one press of Backspace. It starts on and respects a previously saved choice. When a regular text field disables spelling correction, swipe entry still works. Common words work offline without a sign-in or Full Access. Your Personal Flow Dictionary can supply extra words when shared storage is available.
   - **Correct previous swipe** uses the next swipe to resolve a close call. For example, if “good” and “god” were close, swiping “morning” can change “god morning” to “good morning”. The earlier word must be an untouched automatic swipe at the same cursor. Picking an alternative yourself protects it. Turn this off independently under the gear.
   - **Correction level** under **Typing** starts at Balanced. Conservative leaves more choices in the suggestion bar. Aggressive accepts more likely repairs. The keyboard recognizes “Whatelse” and can fix a typo and missing space together, as in “thankyuo” → “thank you”. Explicit dictionary spellings and Quick Text take priority.
   - **Backspace** immediately after an automatic correction restores the original word without its last space or punctuation. Use the Undo arrow to keep the separator. Both work within the same Undo window. Choosing a suggestion yourself, swiping, inserting a shortcut or pasting text keeps ordinary Backspace behavior.
   - **Phrase suggestions** can offer several words at a time. After “have a ”, tap “great day” to finish the phrase. With **Learn frequent words and phrases** enabled in **Privacy & Learning**, the keyboard also saves recurring words and short phrases on this iPhone. It starts off. Use **Review learned words** to forget an entry or clear the list. Private typing pauses learning and hides personal suggestions.
   - **Smart punctuation** handles common misplaced spaces and sentence starts. **Continue lists on Return** carries a bullet, number or checklist marker to the next line. Press Return again on that empty item to finish the list. Send, Search and other action keys retain their normal behavior.
   - **Correction Undo** shows a curved arrow for six seconds or until the next edit. Tap it to restore the exact original text, including capitalization and spaces. If the earlier swipe changed, Undo keeps the new word.
   - **Automatic typo correction** checks tapped words when you press Space or punctuation. It can fix a missing letter, an extra letter or a swap. Balanced and Aggressive can also fix two slips in a common word, such as “ssyill” → “still”. It also restores common missing spaces, so “thankyou” becomes “thank you” and “onmyway” becomes “on my way”. Quick Text shortcuts take priority. Return and the start of a swipe finish the last tapped word the same way. When a word is about to change, your own spelling appears first in the bar. Tap it to keep what you typed. Names and unfamiliar words are left alone, and uncertain corrections stay in the bar for you to choose. Turn off automatic correction under the gear to keep suggestions and make changes yourself. The keyboard respects each field’s spelling settings.
   - **Typing → Correct words in context** uses up to three consecutive words you tap. For example, “Your going to” becomes “You’re going to” when you press Space. “Your welcome gift” stays intact. Press Undo to restore the entire change, including punctuation. This works alongside automatic typo correction.
   - **Undo a correction once** and the keyboard leaves that word alone until it closes. Deleting the correction and typing your word again does the same. With **Privacy & Learning → Learn from Undo** on, undoing the same correction twice stops it for good on that phone. The suggestion stays available, and choosing it brings the automatic correction back.
   - **Privacy & Learning → Personalize taps** adjusts the edges of letter keys after repeated, consistent taps in words you keep. The keys stay in place. Portrait and landscape use separate averages. **Reset typing adjustments** clears the tap and Undo preferences on that phone. Your dictionary, shortcuts and swipe calibration stay intact.
   - **Adaptive swipe calibration** adjusts recognition without moving the keys. It tracks horizontal and vertical offsets separately in portrait and landscape. Explicit corrections carry four times the weight of an accepted match. **Learn from accepted swipes** lets confident matches count after they leave the correction window. **Reset calibration** clears both orientations without touching saved words.
   - **Private typing** pauses calibration, saved vocabulary, learned pairs and recent emoji. The shield replaces the gear until you turn it off. On the open iPhone Duo it appears beside •••. Dictation still uses the configured provider.
   - **Library → Words** in the companion app lets you find a word, save a preferred spelling or add a correction for something the recognizer often mishears. A correction is optional. Open a word to see its details or remove it. Each person has one word library across their own devices where encrypted sync is set up. Family dictation pairing does not connect the two libraries.
   - To save a word from the keyboard, type it in an ordinary field, open **Gear → Privacy → Personal dictionary** before adding a space, and choose the word. With Full Access, explicit changes go to the same library as the companion app. Without it, the keyboard keeps up to 128 local entries. The next nonprivate session with Full Access imports these entries. Manage correction rules in the app.
   - After a single letter, the keyboard offers common or context-specific words. For example, `a` on its own can suggest **and** or **are**, while `I a` can suggest **am**. Longer personal names wait for four matching letters. See [word library behavior and limits](design/word-library.md).
   - Choose **Left**, **Full width** or **Right** for one-handed typing. Arrow controls in the side margin restore full width or change hands. Very narrow screens keep the full width. **Keyboard haptics** and **Phrase suggestions** start off. For example, turn on phrase suggestions and type “as soon ” to offer “as possible”. Starting a new line ends that suggestion.
   - **Learn swipe corrections** starts off. Open the gear and use Privacy to enable it. Choosing an alternative for an inserted word can move that choice ahead of a close match next time. After two corrections, a preferred word can move up among the predictions that already fit the sentence. This also applies when you type the start of that word. The keyboard keeps up to 64 pairs of English dictionary words and capped counts in its own local storage. It does not sync these pairs or learn from sentences you type. Turning the switch off pauses saving and applying corrections. **Review corrections** lets you forget one pair or choose **Clear all corrections** and **Confirm clear**.
   - Tap the **smiley** beside the spacebar. Browse the nine categories or tap **Search emoji** and type an English keyword like `heart`, `pray` or `thumbs up`. Only the emoji you select goes into your message. Tap **Cancel** to leave search or **ABC** to go back to letters.
   - Use the hand at the top right to pick a default skin tone. In a category or search result, hold a supported emoji to choose a different tone for one insertion. For pairs, choose each person’s tone.
   - The clock opens your last 32 distinct selections. Tap **Clear** to remove them. Recent emoji and your preferred skin tone stay on this device. Browsing and search work without Full Access.
   - Hold the spacebar for a moment, then slide to move the cursor like a trackpad. A small wobble still types a space.
   - In a sentence field, double-tap Space after a word for a period and a space. In fields that turn off capitalization, the keyboard leaves a lowercase `i` alone. Selecting text and typing a space or punctuation changes only the selection.
   - Hold Backspace for accelerating word-by-word deletion.
   - Tap the gear, then **Writing tone**, to choose **Smart Auto** or another writing style. Control **Predictive text** and **Emoji suggestions** separately. Scroll for **Auto-capitalization**, **Double-space period** and **Open App Settings**. Word predictions consider up to three preceding words and use the system spelling checker. Try typing `Let me know ` for **if** or `Have a great we` for **weekend**. The keyboard does not save your sentences to train predictions.
   - Type or swipe a word like `love`, `coffee` or `hello`, or a phrase like `thank you`. Tap a suggested emoji to replace the matching word or phrase. For example, tapping ❤️ after `I love` gives `I ❤️`. Use the full picker to insert emoji without replacing a word. If you keep typing, the keyboard separates the next word with a space. Suggestions are optional and run on the phone. The keyboard remembers selected emoji in the picker’s recent list.
   - Say the layout as you dictate: “new paragraph”, “bullet point”, “number one”, “checkbox”, “sub bullet”, “end list” or “heading: Budget”. “Shopping list: apples, pears and milk” becomes a titled list. [See everything you can say](WRITING-AND-MEETINGS.md#smart-formatting-and-lists).
   - Dictation reads the text around your cursor to spell names and fix misheard words. Words you **star** in the Dictionary, or teach a correction for (wrong → right), are listened for specially.
   - Tap **Undo** or **Use Raw** within 6 seconds after insertion to revert or swap to raw text.
3. **Quick Notes (Companion App):** Tap **Quick Note** in Personal Flow. A recording bar appears above the tab bar and stays there while you look through the app. Tap **Done** to save or **×** to cancel. A cancelled note of 3 seconds or more stays in Records with **Retry**, and the iPhone keeps its recording for 14 days. Nothing is transcribed unless you tap **Retry**. Shorter ones are deleted. If something goes wrong, the bar says what happened and offers **Retry** or **Settings** when that helps. The microphone is released when you finish or cancel. A call or Siri ends the note and keeps what you said. The Control Center and Lock Screen control starts a Quick Note too. Open a dictation in **Records** to read it again, or use **Teach word** there to save a spelling.

## Cross-Device Sync & Privacy

- Dictionary words, Snippets, Tones, App Mappings, Saved Transforms, notes, and your latest 200 dictations sync through your private GitHub gist, encrypted with AES-256-GCM before leaving your device.
- Every live Deepgram stream opts out of Deepgram's Model Improvement Program (`mip_opt_out=true`), so Deepgram does not keep the audio or transcript for training. Text sent to OpenAI for polishing is marked `store: false`. Groq's own data retention is set in the Groq console, not by the app.
- If Personal Flow quits or the keyboard is stopped in the middle of a dictation, the saved audio is not lost. The next time the app opens, it repairs the recording and lists it in Records as an interrupted dictation, ready for **Retry**. Quitting or putting the Mac to sleep during a dictation keeps it the same way. Recordings too short or too damaged to use are kept for a week before cleanup.
- Audio stays out of the sync vault. Dictation sends audio to the configured transcription service. When processing fails and a recording is available, choose **Retry** in Records. On Mac, the dictation menu offers an immediate retry only for recoverable failures. If the provider rejects your credentials, check the provider settings first.
- If sync reports that the vault is missing or incomplete, check pairing and the network connection. The app stops before uploading changes to that vault.
