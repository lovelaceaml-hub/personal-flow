# Writing, recovery and meeting notes

Applies to Mac 2.2 and iPhone 3.1 and later. Styles need Mac 2.9 or iPhone 3.9.

## Dictation and writing

- Use the dictation hotkey on Mac or the waveform on the keyboard. A **style** decides how your words are written, and how far they may change. See [Styles](#styles).
- On the Mac, **Rewrite Selection** in the menu writes selected text in a style. Its shortcut starts disabled. If another app has claimed a shortcut, use the menu action or choose a different shortcut. Compare the proposed text before applying. Return to the same selection before replacing it.
- The keyboard's **Rewrite in a style** works with selected text or the last available dictation. It requires a usable provider and access to the same insertion point. Private typing and secure fields disable this action.
- On iPhone, use **Library → Writing** for the styles and writing choices, which save as you change them, or open the keyboard gear. An edited dictation can be saved separately as a note.
- Keep provider credentials in the system credential store. Live captions need a streaming provider. Private Typing pauses keyboard personalization. It does not change how the configured speech service handles audio.

### Styles

| Style | What it does | How far it may go |
| --- | --- | --- |
| Automatic | Cleans up what you said and suits the app you are in | Your wording stays |
| Exact words | What you said, word for word. Nothing is sent for cleanup | Nothing changes |
| Work & Direct, Personal and Email | The tones from before, with the same instructions | Your wording stays |
| Text message | Relaxed and quick | Your wording stays |
| Technical | For code and terminals. Names, flags and paths stay as they are | Your wording stays |

**Built, but switched off.** Seven styles that reword what you say are in the app and offered nowhere yet: Precise, Professional, Friendly, Short, Email, Notes and AI prompt. Four rounds of real rewrites were judged by independent AI readers that did not know the check’s answer. In the first two, on December 23, 2026, eight of 524 had changed the meaning and three of those got past the check. In the third, on December 24, Claude Haiku 5.5 wrote 280 rewrites of 40 short sentences, and none had changed the meaning. That is one set of short sentences, so it does not prove that it never happens. Six of the seven styles turned away fewer than 15 in 100, and Short did not. None was switched on, because on short sentences they hardly differed from each other. Their instructions are new since then. In the fourth round, also on December 24, Claude rewrote 44 new and mostly long dictations in all seven styles. None of the 142 texts that got through had changed the meaning, and five were arguable. No style passed, because the check turned away 54 in 100, most of them good. A second reader for those is being measured (see **Try the second reader** below). A style is switched on for one device at a time, by adding it to `ToneProfile.releasedOnMac` or `releasedOnPhone`. That needs at least 40 rewrites by Claude on new sentences, with no changed meaning past the check and fewer than 15 in 100 turned away. The style must also do something over at least 20 dictations of 40 words or more. The check may put back fewer than 25 in 100 of their sentences, and a dictation that is turned away counts with all of its sentences. No more than 1 in 4 may come back nearly the same as light cleanup, which a dictation that is turned away counts as, and no more than 1 in 4 nearly the same as Precise, with at least 10 to compare. For Email, Notes and AI prompt another layout counts as a difference. AI prompt is compared on at least 10 long requests to an AI tool, and Short must typically come down to 85 in 100 of the spoken words. The Mac comes first. Professional, Friendly and the new Email then take the place of the three earlier tones. Styles you add clean up without rewording until `own` is on the list.

**Who writes them.** When you dictate, or rewrite a saved dictation you have not edited, only Claude Haiku 5.5 writes the styles that reword, because that is the model that is measured. They need an Anthropic key. If Claude does not answer in time, stops partway or sends nothing, a new dictation gets the usual light cleanup and one line says that the style was not used. That cleanup must be complete too, or you get your spoken words. A saved dictation keeps its text and gets no light cleanup. No other service writes the style. Light cleanup is done by another service if you have a key for one. When Claude is down or the account has a problem, dictations go straight to light cleanup for a minute. Selected text and dictations you edited are different: Claude Sonnet writes those in any style, OpenAI if Claude fails, and you see the result before you use it. Nobody has measured the styles there. Automatic and the other light styles use the services they always did, Groq first when it is on.

**For selected or saved text only.** Fix grammar, Executive tighten, Organize thoughts, Action bullets, Extract tasks, Create a plan, Clarify technical, Structured prompt, Prompt engineer, Professional and Make concise are the earlier transforms with the same instructions. They are never offered while you speak. Extract tasks, Create a plan, Structured prompt and Prompt engineer may add words you did not say, so read the result.

**Pick one.** On the keyboard, tap the style's name while you record. On the Mac, click it in the recording bar, or use **Style** in the menu. That choice is for one dictation and goes when you cancel it. **Always use** makes it the default. The Mac menu also sets the style for the next dictation only and for the app in front. The keyboard cannot see which app it is in, so it has one default.

**Quick Notes on iPhone.** The line under **Quick Note** names the style. Pick another for the next note, or choose **Always use**.

**Change the list.** **Library → Writing** has every style on both devices. Open one to change its name, its line, how far it may go, its instructions and its example. Hold a style, or right-click it on the Mac, to move it or hide it from menus. Styles you add can be deleted, with **Undo** for 8 seconds. The ones that came with the app can be hidden or put back with **Restore Original**. If the same part was changed on another device while you were editing, you are asked which version to keep. On the Mac the same page sets the usual style and the style and formatting for one app.

**Write a saved one again.** Open a dictation or voice note and use **Rewrite**. A style always starts from what you said, not from the last result. On a dictation the result is an edit you can copy, reset or save as a note. A voice note is saved in the new style, and **Original** keeps your spoken words. A title you typed stays. Once you edit the words of a voice note by hand, it can no longer be rewritten, so your edits are safe. A dictation you edited is rewritten from your edited words.

**What is checked.** Cleanup and rewrites of selected text in a light style keep exactly the check they had, with a stricter one for the styles that reword. Before one of those is used, the app compares it with your words, sentence part by sentence part. Names, numbers, days, links and amounts must be there, with their “about” or “at least”. So must each “not”, “unless”, “maybe”, “should” and promise, with the same person. A question must still be a question, and nothing may be added or carried out. That includes a request about the text itself, such as “proofread this for me”. In a longer dictation, a sentence the app cannot vouch for goes back to exactly what you said, only without “um”, “uh” and “erm”, and the others stay rewritten. One line says so: “One sentence stayed as you said it.” This happens only when it is certain which rewritten sentence stands for which spoken one, in the same order. In AI prompt a part may move under Background or Limits, but only as a whole. A sentence with “it” or “they” has to stay behind the one it was said after. A greeting, subject line or sign-off that you did not say is taken out, and the line says that too. In every other case the app keeps all your spoken words and says why, such as “Kept your words. Friendly changed a number.”: when Claude left a sentence out or added one, wrote other headings or a numbered list, or when more than three quarters would stay as you said it. An email with a greeting or a sign-off is laid out before it is rewritten, so there the app takes the whole rewrite or none of it. That also turns away some good rewrites, most often in Short, Notes and AI prompt. A request about the text counts wherever you say it, also at the end. When you clearly correct yourself, such as “Tuesday, no, Wednesday”, what you said last must be there, and what you took back may not come after it. When it is not clear what replaces what, as in “she wants tea, sorry, coffee”, a rewrite has to keep your “sorry”, or else you get your spoken words. The check compares words. It does not understand them, so two things that trade places, or steps in another order, can get through: “the inspection is Monday and the party is Saturday” the other way round. So can some corrections, such as one without a correcting word (“positive, uh, negative”), and some requests at the end, such as “in a table” or “number the points”.

**From before styles.** Your chosen tone stays the default. If you never changed the cleanup strength, dictation works as it did. In apps such as Mail, Teams and Messages, Automatic is tuned to the app, as it was before. The Mac’s style menu says so and offers that app’s full style in one click. Personal, Work & Direct and Email work as before. When the rewriting style that follows one of them is switched on, the first rewrite says so once and tells you that Automatic is the way back to light cleanup. Verbatim is now Exact words. Light and Concise are kept as styles of their own that send the same request as before. A style you pick by name now replaces Light, Concise and Verbatim instead of being combined with them, so pick Exact words when nothing should be sent for cleanup. If you go back to the last Mac version, it finds the cleanup strengths you had there. Transforms you wrote are styles for selected text. An app you had set to Smart Auto or Default is still not tuned until you choose again. The “structure prompt:” switch keeps its value, and you can also say the word “colon”. It is called Listen for “structure prompt:” and is in the keyboard’s settings and in the Mac’s Style menu.

**A recording found after a crash.** When the keyboard and Quick Note use different styles, a keyboard recording without a record waits in Records for **Retry**, because it may be a note.

**Deleted styles.** If a default or an app uses a style you delete on another device, Automatic takes its place and the next dictation says so once.

**Try every style.** `bash scripts/check-styles.sh REPORT.json CASES.json` tries each rewriting style, also while it is switched off, on the made-up dictations in the second file. That file is written by somebody who does not work on the styles, and it stays outside the repository until it was used. `scripts/style-cases.json` shows its shape. The check asks Claude through the installed Mac app, once for each dictation and style, and once more for the light cleanup of each long one: 280 to 320 times for 40 dictations. It stops before asking anything, and before it reads your keys, when the spoken words do not pass what the file itself asks for, or when there are too few cases to give a result for each style. It says how many each style has and needs. No other service is asked, so Groq’s allowance stays free for dictation. It prints how many came back right, how many had a part kept as spoken, how many good ones were turned away, how long each took, how often a style came back with the spoken words, those of Precise or nearly the light cleanup, how many sentences of the long ones were put back by the check, and how many the style itself left word for word. Nothing you dictate changes. It costs less than 0.15 USD and stops by itself at 0.40 USD. If the installed app is too old for this check, the script says so and stops. The report is saved after every result, so a run that ends early keeps what it measured. Choose a new file name for each run.

**Try the second reader.** `bash scripts/check-reader.sh REPORT.json JUDGED.json` measures a second request to Claude that reads what was dictated and what a style made of it, and says only “same” or “different”. It is there for rewrites that the check does not accept whole. It is not connected to anything, so your dictations do not use it. The second file holds rewrites of made-up dictations that independent readers have judged. The script asks about one pair at a time and prints how many changed meanings and planted mistakes the reader caught, how many good rewrites it turned away, how long it took and what it cost. A late or unreadable answer counts against it. The requests follow each other at once, so a first dictation after a quiet spell can wait longer than it shows. It passes when it catches every changed meaning and at least 34 of 36 planted mistakes, turns away at most 5 in 100 good ones, and takes at most 1.5 seconds typically and 2.5 seconds in 9 of 10 on long dictations. Even then it is connected only later, and new dictations decide whether a style is switched on. It asks no service but Claude and stops by itself at 0.40 USD. It needs Mac 2.13 or later. Keep both files outside the repository.

### Smart formatting and lists

Dictation on Mac and iPhone can turn spoken structure into plain text. Enable **Smart formatting and lists** in writing settings or **Smart dictation formatting** on the keyboard. Existing writing profiles default to on. The Exact words style keeps the original transcription.

| To get | Say |
| --- | --- |
| Line or paragraph break | “new line” or “new paragraph” |
| Bullets | “Bullet point milk. Bullet point eggs.” You can also say “next bullet”. |
| Numbered list | “Number one, pack the bags. Number two, check the tickets.” “Step one” and “First, … Second, …” work too. |
| Checklist | “Checkbox call Sam. Checkbox buy milk.” or “Create a checklist: call Sam, send notes and get milk.” |
| Titled list | “Shopping list: apples, pears and milk.” or “Here are the verses: John 3:16, Romans 8:28 and 1 Corinthians 5:7.” |
| Work list | “Action items: Rosa will call the venue, Omar will order shirts, and I'll book the band.” “Next steps”, “Decisions”, “Reminders” and “Goals” take full sentences too. |
| Untitled list | “Make a list: milk, eggs, bread.” Pause after “list”. |
| Nested bullets | “Bullet point fruit. Sub bullet apples. Sub bullet pears. Bullet point bread.” |
| Back to normal text | “End list.” or “New paragraph.” |
| Drop the last item | “Scratch that.” Only the current item goes. |
| Heading | “Heading: Budget. We spent $4,000.” or “New heading Budget.” |
| Quotation | “She said quote we are ready end quote.” |
| Parentheses and marks | “open paren … close paren”, “question mark”, “exclamation point”, “colon” |

**What stays as sentences.** A list needs a clear cue, because a wrong list is harder to fix than a missing one. “We need milk, eggs and bread” and a story told with “first” and “then” stay as written. So do amounts such as “two boxes”. “Make a list of milk, eggs and bread” stays too, because it may be a request to somebody else. Say “Make a bulleted list of …” to format it.

**Where it goes.** Lists use plain text markers: `- `, `1. ` and `- [ ] `. Headings become `## ` titles in Obsidian, Bear, Notion, Typora and iA Writer, and plain lines elsewhere. A list starts on its own line, and text after the cursor moves to the line below it. On the Mac this needs **Use the text around the cursor to improve accuracy** in **Settings → Privacy and startup**. Search and address fields get everything on one line. With the Email style, the greeting, body and sign-off are separated. Text is pasted as a whole, so a line break does not press Send.

**Cleanup.** Formatting runs on your device after transcription. If the words also need cleaning, such as removing “um”, the usual cleanup request follows. Its result is used only if it passes the checks in [Styles](#styles). Otherwise you get the text formatted on your device.

With the setting off, only line breaks, bullets, checkboxes and spoken punctuation apply. Text that looks like code is left alone. Review the output before sending.

## Recover text

Look in **Records** when a paste fails. Check the original and delivered text before copying or retrying. A recording must be available to retry transcription. If the selection, field or application has changed, Personal Flow may leave the text available for manual use. A status indicating uncertain insertion means the receiving application should be checked before another paste.

## Dictionary and snippets

A vocabulary entry protects a spelling. A snippet expands an intentional phrase. Keep each person's library separate. Encrypted library sync operates only on devices configured for the same vault. Family speech access is independent.

- Search, edit or star entries in **Snippets**. Mark sensitive expansions to mask list previews. This is a display setting. Treat expanded text, clipboard contents, synced data and the receiving app as separate privacy decisions.
- The iPhone keyboard can expand a single token, such as `;agenda`, followed by a space. Enable typed expansion deliberately. Use Undo to restore the literal. The prefix does not turn a normal single letter into a shortcut.
- Paste CSV with `trigger,expansion` headers. Quoted fields can include commas and line breaks. Review existing and repeated triggers before importing. If the library changed during review, refresh the preview before trying again.

## Insights

Use **Insights** on either device. The selected period covers retained history. Devices with different retained history may show different totals. The time estimate compares timed dictations with your chosen typing rate. Speech speed uses measured durations and is unavailable without timed words. Saved notes and Mac voice edits are separate from delivered dictations. Processing time excludes the receiving application.

## Meetings

1. Open **Records → Meetings** on either device, then choose **+** and **Record Meeting**. Keep notes for personal memos. On Mac, optionally enable the calendar connection and opt into notices. Opening an upcoming event does not start recording.
2. Obtain everyone's agreement before recording. Name the meeting and check the source. iPhone captures its microphone. On Mac, optional system audio can include other audio playing on the computer. Use headphones and close unrelated audio sources. Source labels distinguish microphone and system inputs, not identified individuals.
3. Start, pause and stop explicitly. Transcription uses the configured provider and may incur usage fees. If system audio stops on the Mac, the microphone keeps recording. If a recording is cut off, choose **Record Meeting** again to resume, recover or discard it. Keep the app and its storage intact. Successful transcription removes the working audio. The transcript is the retained meeting record.
4. Search in **Records**, or choose **Ask about meetings** under Meetings for matching passages and time references. Review decisions and actions against the transcript. Optional AI requests require a separate action and may send transcript excerpts to a configured provider. Incomplete evidence or provider failure can return local results instead.
5. Meeting archives are local and separate from the synchronized personal library. There is no automatic upload to a team account. [Connections](#connections) covers read-only local access to explicitly shared transcript copies. Revoking a share cannot remove copies a client already received.

## Connections

### Calendar and reminders

In **Settings → Privacy and startup** on the Mac, choose **Calendar, reminders and sharing meetings with AI apps** and enable Calendar or Reminders separately. Upcoming event notices are a separate opt-in, five minutes before the event while the app is running. macOS asks for full read access because EventKit requires it for these reads. Personal Flow displays events in the next seven days and incomplete reminders from accounts already configured in macOS. Configure iCloud, Google or Outlook in macOS Internet Accounts if needed. Personal Flow does not connect to providers or modify calendar items.

Disconnect stops reads and clears the displayed items. To remove the operating system permission, open System Settings > Privacy & Security > Calendars or Reminders and disable Personal Flow. Refresh rereads only enabled sources.

With Calendar enabled, select **Notify before meetings** to opt into local notifications. Personal Flow asks for notification permission separately. While the Mac app is running, it checks the next fifteen minutes for timed events and gives one notice per occurrence, approximately five minutes before the start. The row on Home opens the meeting recorder with the event title as a suggestion. Recording remains a separate manual action. Turn off meeting reminders or disconnect Calendar to stop detection and clear the row.

### Local MCP

In the same place in Settings, choose a meeting and select Share selected meeting. Each action creates a separate local transcript snapshot for the active profile. The MCP process can read only these snapshots. Dictation history, other profiles and unshared meetings are outside its interface. Changes to a meeting require sharing it again to refresh the snapshot. Revoke removes the snapshot immediately. A client may retain content it already read.

Copy MCP setup copies a configuration containing the installed executable path and profile UUID. Add the personal-flow entry to your client's MCP server configuration using that client's instructions. The executable uses standard input and output and opens no network listener. It supports list_meetings, search_meetings and read_meeting. Every local client configured for the same profile can read the same shared copies. The profile UUID is a selector. It provides no authentication. Do not expose the executable or its snapshot directory to untrusted local processes.

The app bundle must include Contents/MacOS/PersonalFlowMCP. The Mac app needs NSCalendarsFullAccessUsageDescription and NSRemindersFullAccessUsageDescription in Info.plist. A sandboxed build also needs the applicable calendar entitlement and shared container design; the current file locations assume the non-sandboxed Mac app.

## Test without live services

Run `bash scripts/verify.sh` on an Apple runner. The release workflow additionally supports an iPhone Duo simulator. Its keyboard and audio smoke checks use a generated tone, a synthetic text field and a read-only test vault. The Mac debug executable accepts `--pf-preview-hub EXISTING_OUTPUT_DIRECTORY` to render sample screens, and `--pf-preview-styles` with the same argument for the style picker. Use an empty directory. The preview does not start the normal application controller. Never supply personal data to fixtures or include actual device identifiers, transcripts or credential material in public artifacts.

The release workflow packages the Mac application binary and MCP helper together. It compiles the iPhone release and does not package it. Verify the source revision and the digests of both executables. Signing and installing are independent of packaging. For a local Mac build from verified cloud artifacts, provide the two executable paths and their hashes through `PF_MAC_EXECUTABLE`, `PF_MAC_SHA256`, `PF_MCP_EXECUTABLE` and `PF_MCP_SHA256` and run `bash scripts/build-macapp.sh --build-only` before installing.
