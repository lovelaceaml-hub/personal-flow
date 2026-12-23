# Personal Flow design direction

December 23, 2026. A proposal for review. Nothing here is approved until Anthony says so. The approved items in `docs/DESIGN.md` (Flow Wave, icon, keyboard layout and the Duo keyboard, gear order, quick edits, live transcription first in settings) stay exactly as they are; this builds the app and the Mac Hub around them.

Pictures: the mockups shown to Anthony on December 23, 2026. Evidence and line numbers: `design-review.md`.

## 1. The idea in one paragraph

The keyboard is where dictation happens. The app and the Hub exist for four other jobs: capture a note without a text field, get back something already said, teach the system, and fix it when it stops working. So every screen is organised around those four jobs, in the same five places on both devices, built from the same few rows. Status is silent when things are fine and specific when they are not. One labelled area per screen is allowed to change with use; everything else stays where it is.

## 2. Structure

### One map, both devices

| Place | Holds | iPhone today | Mac today |
| --- | --- | --- | --- |
| **Home** | Capture, Needs attention, Recent | Home (status, stats, checklist) | Home (links to other sections) |
| **Records** | Notes · Dictations · Meetings, one search, one scope control | Notes tab, History tab, Meetings row inside Home | Quick Notes, History, Meetings |
| **Library** | Words · Snippets · Writing (cleanup, tones, transforms) | Library tab, plus Cleanup in Settings | Dictionary & Snippets, Writing & Transforms |
| **Insights** | Trend, Suggestions, Health | A row inside Home | Insights |
| **Settings** | Dictation, Providers, Devices, Privacy | Settings | Settings (one long form) |

- iPhone: five tabs in that order. Mac: five sidebar items, with Records and Library showing their three children indented. Eight Mac items become five; two hidden iPhone features become reachable.
- Same names, same order, same icons on both. Icons: `waveform` Home, `tray.full` Records, `character.book.closed` Library, `chart.bar.xaxis` Insights, `gearshape` Settings.

### What merges

- **Notes + History + Meetings become Records.** They are the same kind of thing (text you said, with a time and a source) and people look for them the same way. A scope control (All, Notes, Dictations, Meetings) and one search field cover all three. Each kind keeps its own detail view and its own rules (notes are editable and pinnable, dictations keep raw and polished, meetings keep summary and transcript).
- **Cleanup, Tones and Transforms become Library > Writing** on both devices. Tones stop being read-only on iPhone.
- **Home stats merge into Insights.** Home keeps one line.
- **Setup checklist, signing banner, sync error, status message and last error merge into Needs attention.** One list, one row style, one action per row.

### What is removed

- iPhone: `StatTile`, `StatusRow`, the Setup Checklist section, the always-on signing banner, the word detail page, the in-view "Meetings" and "Insights" headings, the settings hero tile, per-row text buttons in Notes and History.
- Mac: the "Personal Flow" page title, the two extra Pause controls, "View History / View Insights / Open Quick Notes" buttons, the sticky bottom banner, Sound Cues in the menu, always-open key fields, raw script output on the main settings page.

### Screen by screen

**Home.** Three fixed zones, top to bottom.
1. *Capture.* Quick Note button with the five-bar mark. On Mac the hotkey hint sits beside it. While recording, this zone is replaced by the recording bar.
2. *Needs attention.* Zero to three rows. Each has a plain sentence and one button. Absent when empty. Order is fixed by severity: cannot dictate, cannot sync, recording to recover, signing under 48 hours.
3. *Recent.* The last five records of any kind. Tap opens, trailing Copy. A one-line stat footer opens Insights.

**Records.** List on the left or full width; detail on the right or pushed. Row is `RecordRow`. Search covers all scopes. Empty states per scope with the one action that fills it.

**Library.** Three segments, one list pattern: search, plus, swipe to remove with Undo, tap to edit.

**Insights.** Trend (three figures with change against the previous period, plus the chart), Suggestions (up to three cards with Accept and Not now), Health (one line that opens the records needing attention). Range control keeps the old numbers visible while loading.

**Settings.** Live transcription first, as approved, as a normal row. Then value rows that show their state on the right. Mac uses four pages; iPhone uses grouped rows that push.

**Mac menu.** State header, attention items, the three after-dictation actions, tone and pause, open and quit.

### iPhone Duo

| Pose | Layout |
| --- | --- |
| Closed | Single column, exactly the phone layout. |
| Open upright (669 pt wide) | Two panes, about 280 pt list and the rest detail. |
| Open on its side (951 pt wide) | Two equal panes either side of a 24 pt clear gutter at the centre. No control, divider label or text crosses it. |

- Home: left is Capture and Needs attention, right is Recent and the Insights digest.
- Records and Library: left is the list, right is the selected item, editable in place. No sheets for editing on the open screen.
- Settings: left is the category list, right is the page.
- The recording bar spans the bottom of the left pane only, so it never straddles the hinge.
- Selection, draft text, scroll position and search text are held in `SessionHost`, so closing the phone shows the selected item's detail pushed on the stack, and opening it again restores both panes.
- The keyboard on the open screen is unchanged from the December 23 decision.

## 3. Shared components and tokens

All in `shared/PersonalFlowContracts` so the Mac and iPhone cannot drift.

### Tokens (`FlowTheme`)

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `accent` | `#006D70` | `#62D8D0` | Tint, primary button, Flow Wave. These are the values already in iPhone Settings. |
| `accentSoft` | accent at 12% | accent at 18% | Selected row, suggestion card wash |
| `ok` | system green | same | Shown only inside Settings value rows |
| `attention` | system orange | same | Needs attention glyph and badge |
| `failure` | system red | same | Failed action, recording dot |
| Surfaces | system grouped backgrounds | same | No custom greys |

- Monochrome first: text and glyphs are primary and secondary label colours. Accent is for the one primary action per screen, the selection, and the Flow Wave. Status colour never appears without a glyph and words.
- Radii: 8 (controls), 12 (rows and cards), 20 (sheets). Spacing: 4, 8, 12, 16, 24.
- Type: system text styles only, no fixed sizes. Title for page titles (from the container), headline for row titles, body for content, footnote for metadata. Numbers use monospaced digits.
- Glass: the tab bar, the Mac sidebar, the recording bar and the Mac pill. Content surfaces are opaque.
- Targets: 44 pt minimum on iPhone, 28 pt on Mac. Prominent actions 48 pt on iPhone.

### Components

| Component | Replaces | Contract |
| --- | --- | --- |
| `RecordRow` | Notes rows, History rows on both devices, Home recent rows, meeting rows | Source glyph, title or first line, up to two lines of text, time, optional problem badge, one trailing action. Stacks at large text sizes. |
| `AttentionRow` | Checklist, signing banner, sync error, coloured Mac banners, permission prompts | Glyph, one sentence, one button. Never more than three on screen. |
| `RecordingBar` | Home inline controls, `recordingBar`, meeting capture controls | Dot, state, timer, Cancel, Done. One instance at the app root. Stacks when it does not fit. |
| `ValueRow` | Mixed settings rows | Label left, current state right, chevron when it pushes. |
| `ScopeBar` | Three different segmented pickers | Segmented control with counts hidden; same height and padding everywhere. |
| `SuggestionCard` | New | One sentence saying what was noticed, Accept, Not now, and a "Why" disclosure. |
| `Toast` | Mac sticky banner, iPhone blue and red text sections | Confirmations clear after 4 seconds; failures stay until acted on or dismissed and offer the fix. |
| `AdaptivePane` | Per-tab `NavigationStack` | One column when compact, two when regular, hinge gutter when open on its side. |
| `EmptyState` | Missing or inconsistent empty states | Glyph, one line, the one action that fills the screen. |

### Vocabulary (use these words everywhere)

Quick Note. Dictation. Meeting. Word. Snippet. Tone. Original / Polished. Play. Copy. Teach word. Sync. Setup code. Replace "Cloud Keys Provisioned", "Encrypted Gist Sync", "Shared App Group", "ASR", "Wispr Side-by-Side" and raw error codes with plain sentences.

### States every list and action must define

Empty, loading (keep the previous content, show progress in place), failed (what happened and the one fix), offline (say what still works: typing, swipe and recording to recover later), success (toast or inline change, with Undo for removals).

## 4. Motion

Motion is allowed for four things only, matching the rule already in `docs/DESIGN.md`.

| Moment | Motion | Reduced motion |
| --- | --- | --- |
| Capture | Flow Wave bars follow the input level; recording bar slides up 200 ms | Bars hold at a steady height; bar appears with a fade |
| Change of stage (recording, transcribing, done) | Cross-fade of label and glyph, 150 ms | Instant swap |
| Success | Row inserts at the top of Recent with a 250 ms spring; toast fades | Row appears; toast appears and disappears without movement |
| Warning | Attention row fades in once; no pulsing, no shake | Same |

No decorative or looping animation, nothing over 300 ms, nothing that moves a control the person might be about to tap. Pane changes on the Duo use the system transition.

## 5. How the interface adapts with use

The request is for an interface that changes and improves over time. The danger is an interface that moves things. The rule that reconciles them: **places never move; only the content of clearly labelled slots changes, on a schedule, with a reason shown, and every change can be pinned, hidden or switched off.**

### What may adapt

| Surface | What changes | Signal | Earliest it can appear |
| --- | --- | --- | --- |
| Home > Needs attention | Which exception rows show | Live state (keys, sync, microphone, recordings to recover, signing) | Immediately. This is state, not learning. |
| Home > Recent | Pinned items first, then most recent | Use | Immediately |
| Insights > Suggestions | Up to three cards | Patterns in history (below) | After the threshold in each rule |
| Mac menu > Tone | The two most used tones listed first under Auto | Tone choices over 30 days | After 10 manual choices |
| Records > default scope | Opens on the scope used last | Last use | Immediately |
| Settings > setup rows | Instructions collapse once the step works | Live state | Immediately |

### Suggestion rules (the surface; thresholds are proposals for the intelligence review to tune)

- **Teach a word.** The same correction made by hand three times in 14 days. Card: "You changed X to Y three times. Always use Y?" Accept adds the word.
- **Set a tone for an app.** The tone was changed by hand in the same app in five of the last six dictations. Accept sets the app tone.
- **Make a snippet.** The same phrase of four or more words dictated five times in 30 days. Accept opens the snippet editor pre-filled.
- **Turn on live preview / change cleanup.** Raw text was chosen over polished in a third of the last 30 dictations. Card offers a lighter cleanup level.
- **Recalibrate.** Swipe corrections rise week over week on one layout. Card opens the practice run.

### Guard rails that keep it predictable

1. **Fixed frame.** Tabs, sidebar order, the primary button and every row's trailing action never move or reorder because of learning.
2. **One slot per screen.** Adaptive content appears only in Needs attention, Recent and Suggestions. Each has a visible heading, so it is always clear which part of the screen is "live".
3. **Slow clock.** Suggestions are recomputed at most once a day and never while the screen is visible. Nothing appears or disappears under a finger.
4. **Small numbers.** At most three attention rows and three suggestions. Extra ones wait.
5. **Say why.** Every suggestion has a "Why" line stating the evidence in counts ("3 corrections since December 9"), never the dictated text itself.
6. **Ask, do not act.** Learning never changes behaviour on its own. Accept applies it with an Undo toast; Not now hides it for 14 days; "Do not suggest this" ends that rule for that subject for good.
7. **One place to see and control all of it.** Settings > Suggestions lists each rule with a switch, what it has learned, a per-item remove, and "Reset learning". Turning everything off returns the app to a fully static layout.
8. **Local.** Signals are computed on the device from data it already holds. The surface shows counts, not content, so a suggestion never leaks text onto a screen someone else can see.

### How it grows

Start with Needs attention and Recent (no learning involved). Add the Teach a word card alone and watch the accept rate. Add further rules one at a time only while more than half of shown cards are accepted; retire a rule whose cards are mostly dismissed. That keeps "dynamic" meaning "more useful each month" and not "different each day".

## 6. Order of work

Sizes: S under a day, M one to three days, L about a week.

| # | Change | Size | Files |
| --- | --- | --- | --- |
| 1 | Recording bar on every screen; failures shown in it | S | `PersonalFlowView.swift` |
| 2 | `FlowTheme` tokens; delete six local colour definitions | S | new `FlowTheme.swift`, `SettingsIOSTab.swift`, `MeetingLibraryView.swift`, `FlowInsightsView.swift`, `HubViews.swift`, `PersonalLibraryView.swift`, `MeetingCapturePanel.swift`, `MeetingsView.swift`, `PersonalFlowWidgets.swift` |
| 3 | Home rebuilt as Capture, Needs attention, Recent on both devices | M | `PersonalFlowView.swift`, `HubViews.swift`, `SessionHost.swift`, `HubModel.swift` |
| 4 | `RecordRow` and row actions moved to swipe, menu and detail; iPhone delete; empty states | M | new shared `RecordRow.swift`, `PersonalFlowView.swift`, `HubViews.swift`, `SessionHost.swift` |
| 5 | One map: Records and Library merges, same names on both | L | `PersonalFlowView.swift`, `HubModel.swift`, `HubViews.swift`, `WritingHubView.swift`, `SettingsIOSTab.swift` |
| 6 | `AdaptivePane` and Duo two-pane layouts with hinge gutter | L | new `AdaptivePane.swift`, all iPhone tabs, `NoteEditor.swift`, `SessionHost.swift`, `App-Info.plist` |
| 7 | Mac menu reorder with state header and plain errors | S | `AppController.swift`, `ErrorCode.swift` |
| 8 | Mac Settings in four pages; provider status rows | M | `HubViews.swift`, `FamilyCloudPanel.swift`, `IntegrationSettingsView.swift` |
| 9 | Insights as Trend, Suggestions, Health; first suggestion rule | M + data work | `FlowInsightsView.swift`, `FlowInsights.swift`, new `SuggestionCard.swift` |
| 10 | iPhone Settings as value rows; Toast replaces banners; Settings > Suggestions | M | `SettingsIOSTab.swift`, `HubViews.swift`, `HubModel.swift`, new `Toast.swift` |

Items 1, 2 and 7 change no flow and could ship first. Items 3, 5, 6, 8 and 9 move primary actions or navigation, so each needs a phone before-and-after and Anthony's yes before it is built, per `design-pass`.

## 7. Open decisions for Anthony

1. **Merge Notes, Dictations and Meetings into Records?** Recommended. The alternative keeps Notes as its own tab and puts Meetings beside History.
2. **Insights as a tab on iPhone?** Recommended, since improvement over time is the stated goal. The alternative keeps it one tap from Home.
3. **Enable landscape for the companion app on the Duo?** Needed for the side-by-side layout when open on its side. Upright two-pane works without it.
4. **Mac menu stays a native menu?** Recommended over a custom popover: faster, lighter, keyboard friendly.
