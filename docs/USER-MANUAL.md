# Personal Flow User Manual

## Mac Controls

Choose **Record Quick Note** in the menu bar or Hub to start hands-free immediately. Use Stop to save the note or Esc to cancel. Retry in the recording alert keeps the original destination and recording duration. A retry from History stores the recovered result there without pasting into the current app.

- **Hold `Fn` / Globe:** Dictate into the active text field with live streaming transcription (Deepgram Nova-3 / OpenAI Realtime) shown in the 3-line `LiveCaptionCard` above the `FlowBar` pill. Release to finish and paste.
- **Double-tap `Fn` / Globe:** Lock hands-free dictation (up to 20 minutes). Tap `Fn` again to finish, or press `Esc` to cancel.
- **Hold `Right Option` (with text selected):** Command Mode. Speak an instruction (for example, "make this shorter and friendlier") to rewrite the selected text in place.
- **Double-tap `Right Option` (when idle):** Paste the last dictation.
- For Backtrack, double-tap **Right Option** again within four seconds. Personal Flow checks that the previous paste is still at the cursor. After Undo, it checks the field, cursor and text length again before pasting the raw transcript. If the app cannot verify the change, check the text and use the clipboard to paste manually.
- **No editable field focused:** Dictated text is automatically saved to **Quick Notes** and copied to your clipboard so nothing is ever lost.
- **Speed & Providers (Settings):** **Live Realtime Streaming** uses Deepgram Nova-3 (`~81 ms` ASR) when configured, falling back to OpenAI Realtime (`gpt-4o-transcribe`). **Groq Turbo** (`qwen/qwen3.8-27b`, `reasoning_effort: "none"`) runs first for fast polish, with Claude (`claude-haiku-5-5` / `claude-sonnet-5-5`) and OpenAI (`gpt-6-luna` / `gpt-6.1-terra`) fallback, plus `0 ms` Smart Clean bypass for `auto`, `casual`, and `technical` tones.

## Quick Notes

Use **Pin** in the Mac note editor or beside **Copy** on an iPhone note. Pinned notes stay above the others, newest first within each group. Tap **Unpin** to return a note to its usual position. When sync is configured, the pin travels with the note. Pinning a note in the Mac editor leaves your draft open. Save it separately with **Command-S**.

Search by title or text from **Quick Notes** on either device. You can combine words from the title and body. On the Mac, use **Command-S** to save. Unfinished edits stay in memory while you filter the list or switch Hub sections. Save before quitting. If another device changes or removes a note while you edit it, **Save as Copy** keeps your draft separately. **Discard Draft** returns to the saved version, if one exists.

## Microphone check

On the Mac, open the Hub. On iPhone, open the companion app. Choose **Settings → Audio → Microphone check**, finish any playback or recording, and select **Start microphone check**. Speak at your usual distance for six seconds and watch the level. Check for low input, clipping or interrupted audio. Try moving closer if the input is quiet or farther away if it clips. A pause in speech alone does not count as a dropout. The check measures the active input locally. It saves no recording and uses no transcription service. To stop early, select **Cancel** or leave the check.

## iPhone Controls

To check swiping, open **Settings → Swipe check** inside the iPhone app. Choose the Personal Flow keyboard with the globe key. Swipe one word at a time, lift after each word and tap **Check words**. The check compares the text with the prompt and shows missing, changed and extra words. It ignores capitalization and punctuation. Use **Try again** to repeat a prompt or **Next sentence** to try another one. Leaving the screen clears the sample.

The gear at the upper left opens **Keyboard settings**. The top row suggests words as you type. Try typing `Thank ` and tapping **you**, or `Let me ` and tapping **know**. Tap **Done** to leave settings. Tap **123** for numbers, **#+=** for symbols and **ABC** to return to letters. The wide blank key is the spacebar. The Return arrow changes to **Search**, **Send** or another action when the app requests it. The keyboard follows light and dark appearance.

1. **Keyboard Dictation:** Switch to **Personal Flow** and tap the microphone at the upper right. Speak when the panel shows **Listening**. Tap **Done** to transcribe or **Cancel** to discard the recording. If the cursor moved or the mic was briefly muted, scroll through the result under **Review dictation**, then tap **Insert** to place it at the current cursor. Silence and a microphone interruption produce no inserted text.
2. **Typing Features:**
   - **Swipe to Type** is on by default for English. Slide from the first letter through the rest of the word. Lift after each word. With **Auto-insert swipes** on, each match goes into the text immediately. Keep swiping without tapping Space. If you visit the emoji picker or gear and return to the same text without inserting anything, the next typed word still gets a space. Tap an alternative above the keys to change the latest word. When the **‹** button appears after two consecutive swipes, tap it to see alternatives for the earlier word. Choosing one keeps the newer word. Tap the **›** beside the earlier word to return without making a change. Moving the cursor or editing the text clears old choices. If the first search finds nothing, the keyboard tries a wider search and offers its closest matches. Loose swipes may need a correction. If the app takes too long to confirm the previous word, the choices stay available for a tap once the cursor is verified. If a stroke is too short or ends outside the letters, repeat it over the letter rows. To choose every word yourself, open the gear and turn off **Auto-insert swipes** under **Swipe to Type**. Enable **Delete swipe by word** to undo a newly inserted swipe with one press of Backspace. It starts off. When a regular text field disables spelling correction, swipe entry still works. Common words work offline without a sign-in or Full Access. Your Personal Flow Dictionary can supply extra words when shared storage is available.
   - **Learn swipe corrections** starts off. Open the gear and scroll to the swipe settings to enable it. Choosing an alternative for an inserted word can move that choice ahead of a close match next time. The keyboard keeps up to 64 pairs of English dictionary words and capped counts in its own local storage. It does not sync these pairs or learn from sentences you type. Turning the switch off pauses saving and applying corrections. **Review corrections** lets you forget one pair or choose **Clear all corrections** and **Confirm clear**.
   - Tap the **smiley** beside the spacebar. Browse the nine categories or tap **Search emoji** and type an English keyword like `heart`, `pray` or `thumbs up`. Only the emoji you select goes into your message. Tap **Cancel** to leave search or **ABC** to go back to letters.
   - Use the hand at the top right to pick a default skin tone. In a category or search result, hold a supported emoji to choose a different tone for one insertion. For pairs, choose each person’s tone.
   - The clock opens your last 32 distinct selections. Tap **Clear** to remove them. Recent emoji and your preferred skin tone stay on this device. Browsing and search work without Full Access.
   - Slide along the spacebar to move the cursor like a trackpad. A small wobble still types a space.
   - In a sentence field, double-tap Space after a word for a period and a space. In fields that turn off capitalization, the keyboard leaves a lowercase `i` alone. Selecting text and typing a space or punctuation changes only the selection.
   - Hold Backspace for accelerating word-by-word deletion.
   - Tap the gear, then **Writing tone**, to choose **Smart Auto** or another writing style. Control **Predictive text** and **Emoji suggestions** separately. Scroll for **Auto-capitalization**, **Double-space period** and **Open App Settings**. Word predictions consider up to three preceding words and use the system spelling checker. Try typing `Let me know ` for **if** or `Have a great we` for **weekend**. The keyboard does not save your sentences to train predictions.
   - Type or swipe a word like `love`, `coffee` or `hello`, or a phrase like `thank you`. Tap a suggested emoji to replace the matching word or phrase. For example, tapping ❤️ after `I love` gives `I ❤️`. Use the full picker to insert emoji without replacing a word. If you keep typing, the keyboard separates the next word with a space. Suggestions are optional and run on the phone. The keyboard remembers selected emoji in the picker’s recent list.
   - Dictation reads the text around your cursor to spell names and fix misheard words. Words you **star** in the Dictionary, or teach a correction for (wrong → right), are listened for specially.
   - Tap **Undo** or **Use Raw** within 6 seconds after insertion to revert or swap to raw text.
3. **Quick Notes (Companion App):** Tap **Quick Note** in Personal Flow. Tap **Done** to save or the circular **×** to cancel. If the app started the microphone for this note, it releases it when you finish or cancel. You can also review History or teach Dictionary terms.

## Cross-Device Sync & Privacy

- Dictionary words, Snippets, Tones, App Mappings, Saved Transforms, Quick Notes, and your latest 200 History items sync through your private Secret GitHub Gist, encrypted with AES-256-GCM before leaving your device.
- Audio stays out of the sync vault. Dictation sends audio to the configured transcription service. When processing fails and a recording is available, choose **Retry** in History.
- If sync reports that the vault is missing or incomplete, check pairing and the network connection. The app stops before uploading changes to that vault.
