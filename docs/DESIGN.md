# Design

Approved by Anthony on December 16, 2026 for the owner iPhone. Keep these choices unless Anthony changes them.

| Item | Decision |
| --- | --- |
| Direction | Flow Wave: compact teal bars. Voice Deck was the alternate and is not used. |
| Microphone key | Five-bar waveform, 44-point target, spoken label "Dictate". Done and Cancel differ by shape and text. |
| Keyboard | Compact keybed with no brand title. Wide blank spacebar, emoji beside it, three lines at the upper left, wand and waveform at the upper right. |
| iPhone Duo, open on its side | Match Apple's keyboard: Full or Split, chosen under the three lines at the upper left. The waveform sits beside Return in Apple's microphone place. Decided by Anthony on December 23, 2026. See [Duo keyboard](design/iphone-duo.md#keyboard-on-the-open-screen). |
| Three lines | Formatting first, then Typing, Swipe, Privacy and Layout in a 2 by 2 grid. Full or Split above them on the open Duo. App settings in the header. |
| App settings | Live transcription first. Owner and family controls stay separate: a family iPhone has **Family connection** where yours has Sync, Set up from Mac and Providers. |
| Icon | Five-bar waveform in the six iPhone appearances. See [app icon](design/app-icon.md). |
| Library | One word library per person, synced only inside that person's own vault. See [word library](design/word-library.md). |
| Quick edits | Short edits apply at once with Undo. Longer ones show a preview. Approved December 17, 2026. |

## App layout

Anthony approved these choices for both apps on December 23, 2026, and chose new places for the iPhone app on December 24. What each place, menu and page holds is in [the manual](USER-MANUAL.md#where-things-are).

| Item | Decision |
| --- | --- |
| iPhone places | Notetaker, Today, My Voice and Scratchpad in the bar. Insights and Settings are behind the three lines at the top left. The bar is the system's, so on a closed Duo it stands at the right edge. |
| Mac places | Home, Records, Library, Insights, Settings. |
| Records on the Mac | Notes, History and Meetings become one list with All, Notes, Dictations and Meetings and one search. |
| Insights | Has its own page. It shows only what the database can answer. |
| Recording bar | One bar above the tab bar on every tab and every page inside a tab. It shows recording, transcribing, a problem to fix or a short notice, one at a time. |
| Open iPhone Duo | The list sits beside the selected item, with a 24 point gutter at the hinge when open sideways. |
| Mac | The window, Settings pages and menu order follow its five places. The menu stays a native menu. |
| Colors | `FlowTheme` in the shared package holds the teal, warning and failure colors for both apps. The keyboard keeps its own copy of the same teal. |
| Density | Compact rows, short labels and one clear action. Status is shown once and only exceptions are marked. |

How it is built, so the next change keeps it:

| Item | Decision |
| --- | --- |
| One owner | `RecordsModel` in the shared package owns the list, search, filter, open item, drafts, delete with Undo, retry, rewrite and Teach word on both devices. `RecordMenu` and `RecordDetailView` are the only menu and open page. The row is `RecordRow` on the Mac and `DayRow` on iPhone. |
| Rows on the Mac | Where it came from, the words, the time. A status only when there is a problem. Copy is on the row where the open item is not beside it. |
| Rows on iPhone | Under the day, the words first and one small line with the time and the source. A tap on a dictation copies it and says Copied in the row, and the arrow opens it. Notes and meetings open with a tap. |
| Delete | A note, dictation, snippet, word or style of your own goes at once with Undo for 8 seconds. **Delete** inside the snippet or style editor asks first. A waiting delete is carried out before the next save of the same kind. The database marks a recording that waits for its delete, on this device only, so no retry sends it and no late transcription turns it into a note. A note that changed on another device meanwhile stays. A meeting asks first. |
| iPhone pages | `Panes` puts the list and the open item on one page or two. Open sideways, the pages part at the hinge with a 24 point gutter. Open upright, they share the width with only page margins. Half open upright, the item stands on top and the list lies below. When the keyboard leaves the list too little room, the page being typed in or the search takes the upper half, with the recording bar. While the phone unfolds, iOS can leave its tab bar stretched over the whole screen. `Panes` notices that its pages have no height and has the tabs laid out again. |
| One place for each kind on iPhone | Meetings live in Notetaker, dictations in Today, notes in Scratchpad. `RecordsModel.enter` goes to a place and keeps what was open, searched and half typed in the one that is left. An opened record moves the app to its place. |
| Needs attention in Today | Each with its button. On a screen lower than 700 points, or a half open Duo, two or more are one row that opens in place, so the dictations stay in sight. |
| Touch and sound | One value for each switch in the shared library, read by the app and the keyboard (`PhoneFeedback.swift`). The choice is read when the app or the keyboard opens, so with sounds off a recording starts exactly as without them. The start sound ends before the microphone opens, because a sound in a recording hides that nothing was said. The stop sound has one rule: the person stopped the recording, and it is kept. |
| Notetaker | Coming up, then meetings by day, and one round button. `NotetakerModel` belongs to `SessionHost`, so a recording, typed thoughts and a question outlive their page. The recording page pulled down becomes a bar in every place, with the same controls. **Discard** is in the menu, away from **Stop**. The calendar is asked for only after a tap. |
| Ask AI | One page for both devices, `AskView`. `RecordFinder` picks the passages on the device, the person says yes, and `RecordAnswerer` asks. An answer that names no source counts as nothing found. An answer goes when a record it read goes. Dictations and notes are read only while the switch on the page is on (`AskModel.readsAll`). |
| Side menu | A panel over the places. Its pages lie over the bar and are not sheets, because a sheet cannot open while a place shows one, such as a meeting recording. |
| What survives folding | The open item, drafts, the search, the filter, the list's place and the cursor, because they live in `RecordsModel` and not in the views. |
| Mac window | The five places in the sidebar, with one status line at the bottom. Material only on the sidebar and the notice line. A confirmation clears itself. A failure stays until it is dismissed, and what can be fixed is under Needs attention on Home. |
| Mac Settings and menu | Four settings pages. A saved key reads "Key saved · Change" and is never shown again. The menu starts with the state and what needs fixing. Sounds and Sync Now are in Settings, not in the menu. |
| Styles | One list, under My Voice, Styles on iPhone and Library, Writing on the Mac, with one editor. On an open Duo the list stays beside the style. A small wand beside the round record button picks the style of a Quick Note, so recording stays the one main button. The recording panel, the Mac menu and the Mac pill name the style too. A keyboard cannot see the app in front, so only the Mac has a style per app. |
| Saving a style | Compared with what is stored in the same write, part by part. When both sides changed the same part, the person chooses. |
| The wand | One control for Clean up and rewriting on the keyboard, on a record and beside selected text on the Mac. Clean up comes first and stays on the device, then the styles in the same order. On the keyboard it is the system's menu, which also has the dictation style. Only a setting has a check mark. The Mac list marks the style used last, and Return picks it. A style is always shown before it replaces anything. One line near them says that a style sends the text. |
| Rewriting a record | Starts from what was said, or from the page when the words were edited by hand. The result is shown before it replaces anything. On a dictation it becomes an edit. On a note, Original keeps the spoken words. |
| Old links | `personalflow://home`, `records` and `history` open Today, `notes` Scratchpad, `meetings` Notetaker and `library` My Voice. On the Mac, `notes`, `history` and `meetings` open Records on that kind. |
| Left out | Anything without data behind it: "Fixed by hand", suggestion cards, a 90 day range (text is kept 30 days) and "most used" styles in the menu. Also gone from the Mac: the Mac or iPhone filter of History, because the row's icon shows the device, and the list of every matching passage in meetings, because a found meeting opens at its first match. |

Words both apps use: Original and Polished, Play, Copy, Retry, Teach word, Clean up, Replace text, Keep original, Style, Sync, Setup code. Messages are plain sentences. Codes, file formats and service terms stay out of the interface.

## Rules

- The keyboard shows provisional words only inside its recording panel. Final text is inserted once, after the delivery checks.
- Live words keep a fixed height and always show the newest words.
- When words will not appear live, the panel says "Words appear after you tap Done".
- A saved key alone never reads as "Connected".
- Use native controls and system symbols. Avoid permanent overlays, decorative cards and pill clutter.
- Starting a Quick Note keeps you on the page you are on. The recording bar comes to you.
- Motion shows capture, a change of stage, success or a warning. Respect Reduce Motion.
- Decisive controls are at least 44 by 44 points on iPhone and 30 on the Mac. Letter keys are narrower because ten must fit across the phone.
- Check light, dark, enlarged text, 320-point width and both Duo displays. See [iPhone Duo](design/iphone-duo.md).
