# Design

Approved by Anthony on December 16, 2026 for the owner iPhone. Keep these choices unless Anthony changes them.

| Item | Decision |
| --- | --- |
| Direction | Flow Wave: compact teal bars. Voice Deck was the alternate and is not used. |
| Microphone key | Five-bar waveform, 44-point target, spoken label "Dictate". Done and Cancel differ by shape and text. |
| Keyboard | Compact keybed with no brand title. Wide blank spacebar, emoji beside it, gear at the upper left and waveform at the upper right. |
| iPhone Duo, open on its side | Match Apple's keyboard: Full or Split, chosen under More at the upper left. The waveform sits beside Return in Apple's microphone place. Decided by Anthony on December 23, 2026. See [Duo keyboard](design/iphone-duo.md#keyboard-on-the-open-screen). |
| Gear | Writing tone first, then Typing, Swipe, Privacy and Layout in a 2 by 2 grid. App settings in the header. |
| App settings | Live transcription first. Owner and family controls stay separate. |
| Icon | Five-bar waveform in the six iPhone appearances. See [app icon](design/app-icon.md). |
| Library | One word library per person, synced only inside that person's own vault. See [word library](design/word-library.md). |
| Quick edits | Short edits apply at once with Undo. Longer ones show a preview. Approved December 17, 2026. |

## App layout, approved December 23, 2026

Anthony approved these choices for the iPhone app and the Mac app. The recording bar, colors and wording are built first. The places and pages follow in the next change.

| Item | Decision |
| --- | --- |
| Places | Both devices have the same five: Home, Records, Library, Insights, Settings. |
| Records | Notes, History and Meetings become one list with All, Notes, Dictations and Meetings and one search. |
| Insights | Has its own tab. It shows only what the database can answer. |
| Recording bar | One bar above the tab bar on every tab and every page inside a tab. It shows recording, transcribing, a problem to fix or a short notice, one at a time. |
| Open iPhone Duo | The list sits beside the selected item, with a 24 point gutter at the hinge when open sideways. |
| Mac | The window, Settings pages and menu order follow the same five places. The menu stays a native menu. |
| Colors | `FlowTheme` in the shared package holds the teal, warning and failure colors for both apps. The keyboard keeps its own copy of the same teal. |
| Density | Compact rows, short labels and one clear action. Status is shown once and only exceptions are marked. |

Words both apps use: Original and Polished, Play, Copy, Retry, Teach word, Tone, Cleanup, Sync, Setup code. Messages are plain sentences. Codes, file formats and service terms stay out of the interface.

## Rules

- The keyboard shows provisional words only inside its recording panel. Final text is inserted once, after the delivery checks.
- When words will not appear live, the panel says "Words appear after you tap Done".
- A saved key alone never reads as "Connected".
- Use native controls and system symbols. Avoid permanent overlays, decorative cards and pill clutter.
- Starting a Quick Note keeps you on the page you are on. The recording bar comes to you.
- Motion shows capture, a change of stage, success or a warning. Respect Reduce Motion.
- Decisive controls are at least 44 by 44 points. Letter keys are narrower because ten must fit across the phone.
- Check light, dark, enlarged text, 320-point width and both Duo displays. See [iPhone Duo](design/iphone-duo.md).
