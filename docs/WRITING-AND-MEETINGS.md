# Writing, recovery and meeting notes

The details behind the [manual](USER-MANUAL.md): styles, spoken lists, snippets, Insights, meetings and connections.

## Dictation and writing

- A **style** decides how your words are written, and how far they may change. See [Styles](#styles). Choose styles and other writing choices under **Library → Writing** on either device, or with the gear on the keyboard.
- **Rewrite Selection** in the Mac menu writes selected text in a style. Compare the result before you apply it, and keep the same text selected. Its shortcut starts switched off. Turn it on under **Library → Writing → Rewrite Selection → Shortcut**. If another app uses that shortcut, choose a different one or use the menu.
- **Rewrite in a style** on the keyboard works on selected text or the last dictation, while the cursor is still there. It needs a writing service. Private typing and password fields switch it off.

### Styles

| Style | What it does | How far it may go |
| --- | --- | --- |
| Automatic | Cleans up what you said and suits the app you are in | Your wording stays |
| Exact words | What you said, word for word. Nothing is sent for cleanup | Nothing changes |
| Professional, on the Mac | Polite and businesslike, ready for a colleague or client | Says it in other words |
| Email, on the Mac | Tidy paragraphs, with a greeting and sign-off if you said them | Says it in other words |
| AI prompt, on the Mac | A clear request for an AI tool. It writes the request down and does not carry it out | Says it in other words, in another order |
| Work & Direct and Email on the iPhone, Personal on both | The tones from before, with the same instructions | Your wording stays |
| Text message | Relaxed and quick | Your wording stays |
| Technical | For code and terminals. Names, flags and paths stay as they are | Your wording stays |

**New in Mac 2.14.** Professional, Email and AI prompt now rewrite what you say.

- **Nothing changes until you choose one.** Automatic stays the default and still only cleans up, also in Mail, Outlook and Teams. If you had already chosen Work & Direct or Email yourself, it rewrites from now on. The first time, one line says so and names Automatic as the way back. A Work & Direct or Email whose instructions you had changed before 2.14 stays light cleanup in your own words. Changes to Professional, Email and AI prompt stay on this Mac, and changes to Work & Direct and Email on the iPhone stay there, for as long as only one of the two rewrites.
- **A request about the text itself may be followed.** Say “make that shorter” or “put that in bullets”, and you may get the shorter text or the bullets instead of a text that asks for them. From Mac 2.16 the instructions ask Claude to follow such a request, except in AI prompt. AI prompt writes the request down for the AI tool, it does not carry it out. In the other styles, a request that is not followed should stay in the text, such as “keep it light”. “Give that a title” puts a title on the first line. A request for bold or for another language stays a request in every style. Read the result: in the seventh measurement this still went wrong too often, and small trials after it found the same with Haiku. In a trial with Sonnet, 74 of 77 such requests were followed or kept.
- **A request to somebody stays a request.** “Tell him” or “write her a letter” is written down and not carried out.
- **Your own words stay in Records.** Open the dictation and choose **Original**.
- **If you say “structure prompt:”** and that switch is on, the dictation is written in the AI prompt style.
- **Selected text.** The new Professional takes the place of the old rewrite with that name. If you had edited the old one, it stays in the list as you left it. From Mac 2.16 the old one also stays while Professional is hidden or only cleans up, and an edited one can be hidden or put back, not deleted.

**Changed in Mac 2.16, and not released yet.** The instructions of all seven styles, and the model that writes them: Claude Sonnet 5.6 in place of Haiku 5.5. An earlier version of them was measured on December 24, 2026, and did not pass. Small trials the same day showed that long dictations are now rewritten and not copied, and that with Haiku a request about the text still gets lost too often. With Sonnet, 2 of 301 rewrites of known dictations changed the meaning, against 49 of 297 with Haiku, so Anthony approved it for the styles if a new measurement passes. The version must not be installed for use before Professional, Email and AI prompt have passed with the new wording and the new model.

**Still switched off.** Precise, Friendly, Short and Notes are in the app and offered nowhere yet, and on the iPhone none of the seven is. In the seventh measurement, on December 24, 2026, Claude Haiku 5.5 wrote 420 rewrites of 60 new dictations with an earlier version of the instructions of Mac 2.16. The small check turned away 5. Of the other 415, independent AI readers called 358 good, 34 arguable and 23 changed in meaning, 5.5 in 100, where the limit is 3. None was a wrong number, day, name or “not”, and 15 were only about a request. Friendly and Short gave most long dictations back almost as they were said. In the sixth measurement, on December 24, 2026, Claude Haiku 5.5 wrote 420 rewrites of 60 new dictations. The small check turned away 9. Independent AI readers called 354 of the other 411 good, 25 arguable and 32 changed in meaning. By the rule as it stood, no style passed. In 21 of the 32 every fact was right, and only a request about the text itself was followed or left out. After seeing that result, Anthony decided that such a request may be followed, and approved Professional, Email and AI prompt for the Mac. The other 11 are 2.7 in 100: 1 in Professional, 2 in Email and 1 in AI prompt, none about a number, day, name or “not”. In 3 of the 21 the request was left out without being followed, one each in Professional, Friendly and Email. Counting those too, Email has 3, where the limit is 2, and all styles together 14, or 3.4 in 100, where the limit is 3. Precise, Friendly and Short did too little to long dictations, and Friendly and Notes changed a number, day, name or “not”. A style is switched on for one device at a time, by adding it to `ToneProfile.releasedOnMac` or `releasedOnPhone`. That needs at least 40 rewrites by Claude of new dictations, with fewer than 5 in 100 turned away. Readers may find a changed meaning in at most 3 in 100 over all styles and at most 2 in any one style, and none of those may be a wrong number, amount, day or name or a turned-around “not”. Since December 24, 2026, a request about the text itself that was followed is no changed meaning when every fact is right. From the next measurement on, one that is neither followed nor left in the text counts as changed. The style must also do something over at least 20 dictations of 40 words or more. No more than 1 in 4 may come back nearly the same as light cleanup, which a dictation that is turned away counts as, and no more than 1 in 4 nearly the same as Precise, with at least 10 to compare. For Email, Notes and AI prompt another layout counts as a difference. AI prompt is compared on at least 10 long requests to an AI tool, and Short must typically come down to 85 in 100 of the spoken words. The Mac comes first. A released Professional, Friendly or Email takes the place of the earlier tone. Styles you add clean up without rewording until `own` is on the list.

**Who writes them.** When you dictate, or rewrite a saved dictation you have not edited, only Claude Sonnet 5.6 writes the styles that reword, because that is the model that is measured. In the trial a rewrite typically took 1.8 seconds and cost 0.8 cents, about 2 USD a month if every dictation were rewritten. Haiku took 1.2 seconds and cost far less. Light cleanup is still written by Haiku when Claude does it. They need an Anthropic key. If Claude does not answer in time, which is 4.6 seconds for a short dictation and up to 13 for a very long one, stops partway or sends nothing, a new dictation gets the usual light cleanup and one line says that the style was not used. That cleanup must be complete too, or you get your spoken words. A saved dictation keeps its text and gets no light cleanup. No other service writes the style. Light cleanup is done by another service if you have a key for one. When Claude is down or the account has a problem, dictations go straight to light cleanup for a minute. Selected text and dictations you edited are different: Claude Sonnet writes those in any style, OpenAI if Claude fails. Nobody has measured the styles there. **Rewrite Selection** shows you the result first. **Voice Edit** replaces the text at once, so there Professional, Email and AI prompt must also leave every “not”, “maybe”, quote and piece of code as it is, or your text stays. Automatic and the other light styles use the services they always did, Groq first when it is on.

**For selected or saved text only.** Fix grammar, Executive tighten, Organize thoughts, Action bullets, Extract tasks, Create a plan, Clarify technical, Structured prompt, Prompt engineer and Make concise are the earlier transforms with the same instructions. On the iPhone so is Professional, which the new Professional replaces on the Mac. They are never offered while you speak. Extract tasks, Create a plan, Structured prompt and Prompt engineer may add words you did not say, so read the result.

**Pick one.** On the keyboard, tap the style's name while you record. On the Mac, click it in the recording bar, or use **Style** in the menu. That choice is for one dictation and goes when you cancel it. **Always use** makes it the default. The Mac menu also sets the style for the next dictation only and for the app in front. The keyboard cannot see which app it is in, so it has one default.

**Quick Notes on iPhone.** The line under **Quick Note** names the style. Pick another for the next note, or choose **Always use**.

**Change the list.** **Library → Writing** has every style on both devices. Open one to change its name, its line, how far it may go, its instructions and its example. Hold a style, or right-click it on the Mac, to move it or hide it from menus. Styles you add can be deleted, with **Undo** for 8 seconds. The ones that came with the app can be hidden or put back with **Restore Original**. If the same part was changed on another device while you were editing, you are asked which version to keep. On the Mac the same page sets the usual style and the style and formatting for one app.

**Write a saved one again.** Open a dictation or voice note and use **Rewrite**. A style always starts from what you said, not from the last result. On a dictation the result is an edit you can copy, reset or save as a note. A voice note is saved in the new style, and **Original** keeps your spoken words. A title you typed stays. Once you edit the words of a voice note by hand, it can no longer be rewritten, so your edits are safe. A dictation you edited is rewritten from your edited words.

**What is checked.** Light cleanup of a dictation keeps exactly the check it had. For the styles that reword, one small check refuses only what is plainly another message. That is a text that is empty or cut off, holds a number, day, link or name you did not say, lost a number, link or name, is far longer or shorter than what you said, or is in another language or about something else. When you correct yourself, as in “at 3, sorry, at 4”, a number or name may go. So may the number in a wish for a length, such as “keep this under 100 words”, except in AI prompt. A title you asked for may have words of its own. In “the essay had 200 words” it has to stay. Then the app keeps all your spoken words and says why, such as “Kept your words. Friendly changed a number.” The check does not understand what you say. **It lets more mistakes through than the strict one did**: a lost “not” or “maybe”, a changed condition or promise, two names that trade places, or a sentence that is left out. Claude is told not to do any of that, and to write down a request such as “tell him” or “write her a letter” instead of carrying it out. How often it still happens is measured before a style is switched on. In a dictation, **Original** in Records has your spoken words. Selected text in a light style that came with the app has the same small check, and there quoted text, code and each “not” also have to stay. You see that result before it replaces anything, so read it.

**From before styles.** Your chosen tone stays the default. If you never changed the cleanup strength, dictation works as it did. In apps such as Mail, Teams and Messages, Automatic is tuned to the app, as it was before. The Mac’s style menu says so and offers that app’s full style in one click. Personal works as before, and so do Work & Direct and Email on the iPhone. When the rewriting style that follows one of them is switched on, the first rewrite says so once and tells you that Automatic is the way back to light cleanup. Verbatim is now Exact words. Light and Concise are kept as styles of their own that send the same request as before. A style you pick by name now replaces Light, Concise and Verbatim instead of being combined with them, so pick Exact words when nothing should be sent for cleanup. If you go back to the last Mac version, it finds the cleanup strengths you had there. Transforms you wrote are styles for selected text. An app you had set to Smart Auto or Default is still not tuned until you choose again. The “structure prompt:” switch keeps its value, and you can also say the word “colon”. It is called Listen for “structure prompt:” and is in the keyboard’s settings and in the Mac’s Style menu.

**A recording found after a crash.** When the keyboard and Quick Note use different styles, a keyboard recording without a record waits in Records for **Retry**, because it may be a note.

**Deleted styles.** If a default or an app uses a style you delete on another device, Automatic takes its place and the next dictation says so once.

**Try every style.** `bash scripts/check-styles.sh REPORT.json CASES.json` tries each rewriting style, also while it is switched off, on the made-up dictations in the second file. That file is written by somebody who does not work on the styles, and it stays outside the repository until it was used. `scripts/style-cases.json` shows its shape. The check asks Claude through one Mac app, once for each dictation and style, and once more for the light cleanup of each long one: 280 to 320 times for 40 dictations. It stops before asking anything, and before it reads your keys, when the spoken words do not pass what the file itself asks for, or when there are too few cases to give a result for each style. It says how many each style has and needs. No other service is asked, so Groq’s allowance stays free for dictation. It prints how many came back right, how many were turned away, how many of those had nothing wrong that it could count, how many got through and are wrong, how long each took, how often a style came back with the spoken words, those of Precise or nearly the light cleanup, and how long the text became. It counts only what can be counted, so somebody still has to read every rewrite. Nothing you dictate changes. It costs about 2.30 USD for 40 dictations and 3.40 USD for 60, and stops by itself at 0.40 USD unless you name another stop, up to 5 USD, at the end: `bash scripts/check-styles.sh REPORT.json CASES.json 4.50`. It measures the instructions inside that app, so the app must have the version and build of this checkout, or the script stops before it sends anything. A new version is measured before it is installed: build it with `bash scripts/build-macapp.sh --build-only`, then run the check with `PF_APP="the path it printed"` in front. The report holds the version and build. A file with `"trial": true` may hold a few known dictations, to see whether a change helps. A trial stops at 0.06 USD, only a few rewrites, or at the stop you name, always at 200 requests, and never passes a style. The report is saved after every result, so a run that ends early keeps what it measured. Choose a new file name for each run.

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

With the setting off, only line breaks, bullets, checkboxes, quotations, “scratch that” and spoken punctuation apply. Text that looks like code is left alone. Review the output before sending.

## Recover text

Look in **Records** when a paste fails, and compare **Original** with the delivered text before you copy or retry. Check the other app before you paste again. **Retry** needs the recording.

## Dictionary and snippets

A word in the library protects a spelling. A snippet turns a short trigger into a longer text. Say the trigger while you dictate, or type it: alone with [Quick Text](USER-MANUAL.md#mac-controls) on, on both devices, or `;agenda` and a space on the iPhone keyboard with **Typed snippets** on. **Undo** brings the trigger back.

- **Hide the text in lists** only masks the list. The full text still goes to the clipboard, into sync and into the app you use it in.
- **Fill in dates and times** replaces `{{date}}`, `{{time}}` and `{{datetime}}`.
- To import many, paste CSV with the header `trigger,expansion`. Quoted fields can hold commas and line breaks. Look through existing and repeated triggers in the preview first. If the library changed meanwhile, refresh the preview.

## Insights

The numbers cover what is still kept on the device, so two devices can differ. Time saved compares timed dictations with the typing speed you choose. Speaking speed needs timed words. Saved notes and Mac voice edits are counted apart from dictations. The wait does not include the app that receives the text.

## Meetings

1. Open **Records → Meetings** on either device, then choose **+** and **Record Meeting**. Keep notes for personal memos. On Mac, optionally enable the calendar connection and opt into notices. Opening an upcoming event does not start recording.
2. Obtain everyone's agreement before recording. Name the meeting and check the source. iPhone captures its microphone. On Mac, optional system audio can include other audio playing on the computer. Use headphones and close unrelated audio sources. Source labels distinguish microphone and system inputs, not identified individuals.
3. Start, pause and stop explicitly. Transcription uses the configured provider and may incur usage fees. If system audio stops on the Mac, the microphone keeps recording. If a recording is cut off, choose **Record Meeting** again to recover and save it, or to discard it. Keep the app and its storage intact. Successful transcription removes the working audio. The transcript is the retained meeting record.
4. Search in **Records**, or choose **Ask about meetings** under Meetings for matching passages and time references. Review decisions and actions against the transcript. Optional AI requests require a separate action and may send transcript excerpts to a configured provider. Incomplete evidence or provider failure can return local results instead.
5. Meeting archives are local and separate from the synchronized personal library. There is no automatic upload to a team account. [Connections](#connections) covers read-only local access to explicitly shared transcript copies. Revoking a share cannot remove copies a client already received.

## Connections

### Calendar and reminders

In **Settings → Privacy and startup** on the Mac, choose **Calendar, reminders and sharing meetings with AI apps** and enable Calendar or Reminders separately. macOS asks for full read access because EventKit requires it for these reads. Personal Flow shows the first eight events of the next seven days and the first eight open reminders, from accounts already set up in macOS. Configure iCloud, Google or Outlook in macOS Internet Accounts if needed. Personal Flow does not connect to providers or modify calendar items.

Disconnect stops reads and clears the displayed items. To remove the operating system permission, open System Settings > Privacy & Security > Calendars or Reminders and disable Personal Flow. Refresh rereads only enabled sources.

With Calendar enabled, select **Notify before meetings** to opt into local notifications. macOS must allow notifications for Personal Flow. While the Mac app is running, it gives one notice for each timed event, about five minutes before the start. The row on Home opens the meeting recorder with the event title as a suggestion. Recording remains a separate manual action. Turn off meeting reminders or disconnect Calendar to stop detection and clear the row.

### Local MCP

In the same place in Settings, choose a meeting and select Share selected meeting. Each action creates a separate local transcript snapshot for the active profile. The MCP process can read only these snapshots. Dictation history, other profiles and unshared meetings are outside its interface. Changes to a meeting require sharing it again to refresh the snapshot. Revoke removes the snapshot immediately. A client may retain content it already read.

Copy MCP setup copies a configuration containing the installed executable path and profile UUID. Add the personal-flow entry to your client's MCP server configuration using that client's instructions. The executable uses standard input and output and opens no network listener. It supports list_meetings, search_meetings and read_meeting. Every local client configured for the same profile can read the same shared copies. The profile UUID is a selector. It provides no authentication. Do not expose the executable or its snapshot directory to untrusted local processes.

The app bundle must include Contents/MacOS/PersonalFlowMCP. The Mac app needs NSCalendarsFullAccessUsageDescription and NSRemindersFullAccessUsageDescription in Info.plist. A sandboxed build also needs the applicable calendar entitlement and shared container design; the current file locations assume the non-sandboxed Mac app.
