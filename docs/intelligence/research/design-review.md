# Personal Flow design review

December 23, 2026. Read-only review of `duo-split-keyboard`. Nothing was built or run. Evidence is the source, the two Duo app screenshots and the keyboard previews in `fable/current/`.

Scope: design, information architecture, layout, flow and interaction. Approved choices in `docs/DESIGN.md` (Flow Wave, app icon, keyboard matching Apple's on the Duo, gear order, quick edits) are treated as settled and are not reopened here.

Each finding is marked **Fact** (read in code or seen in a screenshot) or **Judgement** (my design call). Sizes: S is under a day in one file, M is one to three days across a few files, L is a week or touches navigation.

Paths are relative to the worktree. Short names used below:

- `PFV` = `ios/AppCore/Sources/AppCore/PersonalFlowView.swift`
- `SET` = `ios/AppCore/Sources/AppCore/SettingsIOSTab.swift`
- `HUB` = `mac-app/Sources/PersonalFlowMenuBar/Hub/HubViews.swift`
- `APP` = `mac-app/Sources/PersonalFlowMenuBar/AppController.swift`
- `INS` = `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/FlowInsightsView.swift`
- `MLV` = `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/MeetingLibraryView.swift`

## The short version

The keyboard is the strongest surface: it has an approved direction, a token (teal), a motion rule and Duo rules. The companion app and the Mac Hub do not share any of that. They are stock SwiftUI lists assembled feature by feature, so the same job has different names, places and controls on each device, the Home screens report status instead of offering the next thing to do, and the Duo inner screen is a stretched phone. The fix is structural, not cosmetic: one map of the product used on both devices, one small set of shared rows and tokens, and one clearly bounded place where the interface is allowed to change with use.

## Ranked findings

### 1. A Quick Note started from the Notes tab has no Stop, Done or Cancel on screen
- **Screen:** iPhone Notes.
- **Fact:** The Notes toolbar starts a recording (`PFV:332-341`). The recording bar that holds Cancel and Done exists (`PFV:74-86`) but is attached only to Meetings, Insights and the history editor (`PFV:181`, `186`, `557`). Notes, History, Library and Settings never show it. Home shows the controls inline in its card (`PFV:137-140`).
- **For the person:** they tap the mic on Notes, nothing visibly changes on that page, and the only way to finish is to guess that Home holds the controls. Errors from that recording (`host.lastError`) also render only on Home (`PFV:155-159`).
- **Change:** attach one recording bar at the `TabView` level so it is present on every tab and every pushed page, and remove the inline copy from the Home card. Show failures in that same bar. **S.** `PFV`.

### 2. Home leads with status, not with the task, and its failure state whispers
- **Screen:** iPhone Home (`app-home-duo-closed.png`).
- **Fact:** In order, Home shows a signing banner even when signing is fine ("Free Signing Active", `PFV:97-112`), a card titled "Dictation" whose only button is "Quick Note" (`PFV:114-143`), two links, four zero-value stat tiles (`PFV:192-199`) and a four-row "Setup Checklist" that stays forever (`PFV:201-206`). In the screenshot the message "Your saved keys can't be read right now" is grey caption text above a bright, enabled Quick Note button. The checklist rows are not tappable (`PFV:251-262`), and their labels are internal terms: "Cloud Keys Provisioned", "Encrypted Gist Sync", "Shared App Group".
- **For the person:** the first screen answers "is the plumbing OK?" four different ways and never shows the last thing they dictated. When something is actually broken it looks like help text, the main button still invites a recording that will fail, and the orange marks lead nowhere.
- **Change:** Home becomes three fixed zones. (a) Capture: one Quick Note button with the Flow Wave mark. (b) Needs attention: only exceptions, each a row with one fix action (Open Settings, Scan setup code, Retry, Allow microphone). When nothing is wrong the zone is absent. (c) Recent: the last five items across notes, dictations and meetings with Copy. Signing appears only under 48 hours. Stats shrink to one line that opens Insights. Delete `StatTile`, `StatusRow` and the checklist section. **M.** `PFV:88-262`, small additions to `SessionHost.swift` for a unified recent list.

### 3. The Duo inner screen is a stretched phone
- **Screen:** Duo open (`app-home-duo-open-sideways.png`).
- **Fact:** No file in `ios/AppCore` or `ios/App` reads `horizontalSizeClass` or uses `NavigationSplitView`. The screenshot shows one 1,140 point wide column: a full-width button, four stats spread across the whole display, and rows whose label and status icon are a hand-span apart. `ios/Config/App-Info.plist:55-58` lists portrait only.
- **For the person:** opening the phone gives nothing extra. Every list still pushes a full-screen detail or a sheet, so comparing a dictation with its edit, or a note list with a note, means going back and forth.
- **Change:** one `AdaptivePane` container used by every tab: single column when compact, two panes when regular width. Left pane is the list, right pane is the selected item or editor. Home's right pane is Recent plus the Insights digest. A 24 point gutter is kept clear at the centre when the screen is open on its side. Selection, draft text and scroll position live in `SessionHost` so folding does not lose them. **L.** New `AdaptivePane.swift`, `PFV` (all tabs), `SET`, `NoteEditor.swift`, `SessionHost.swift`, and the plist if landscape is enabled.
- **Not verified:** how a portrait-only app is presented on the open screen on real hardware. The screenshot is wide, the plist says portrait only.

### 4. The same things have different names and homes on Mac and iPhone
- **Screens:** iPhone tab bar, Mac sidebar.
- **Fact:** iPhone has five tabs: Home, Notes, History, Library, Settings (`PFV:15-35`), with Meetings and "Writing insights" as rows inside Home (`PFV:179-190`). Mac has eight sidebar items: Home, History, Quick Notes, "Dictionary & Snippets", "Writing & Transforms", Meetings, Insights, Settings (`HubModel.swift:10-18`). The iPhone Library is Words, Snippets, Tones; the Mac one is Dictionary, Snippets, with tones in a different section. Tones on iPhone are read-only text (`PFV:651-658`). Cleanup strength is in iPhone Settings (`SET:130-136`) but in Mac "Writing & Transforms". Buttons differ too: "Raw / Polished" vs "Show Raw / Show Polished", "Play" vs "Play Audio", relative time vs absolute time, "Heard as" vs "Replaces".
- **For the person:** what they learn on one device does not transfer. Two real features on iPhone are only reachable by scrolling Home.
- **Change:** one map for both devices, five places: **Home, Records, Library, Insights, Settings**. Records holds Notes, Dictations and Meetings behind one scope control and one search. Library holds Words, Snippets and Writing (cleanup, tones, transforms). Same words, same order, same icons. See `direction.md`. **L.** `PFV:15-35` and tab bodies, `HubModel.swift:10-33`, `HUB:59-83`, strings across both.

### 5. History rows are tall, button-heavy and cannot be deleted on iPhone
- **Screen:** iPhone History, Mac History.
- **Fact:** Each iPhone row shows the full text with no line limit (`PFV:382`) and a wrapping grid of up to six text buttons: Edit, Copy, Raw, Play, Retry, + Dictionary (`PFV:387-413`). There is no delete on iPhone; the Mac has one (`HUB:382`). There is no empty state when history is empty (`PFV:427-429` covers only an empty search). The Mac row repeats the same six controls at caption size (`HUB:357-386`). The Mac has a device filter (`HUB:315-323`), the iPhone has none.
- **For the person:** one long dictation fills the screen, about two items are visible at a time, and the most common action (copy) is one of six equal blue words. Something dictated by mistake cannot be removed from the phone.
- **Change:** a shared `RecordRow`: source glyph, two lines of text, time, problem badge only when there is a problem, and one trailing Copy button. Everything else moves to the detail pane (right pane on Duo and Mac, pushed page on a closed phone) and to swipe and context menus: swipe left Delete, swipe right Copy, long press for Raw, Play, Retry, Teach word. Add the empty state and the delete path with Undo. **M.** `PFV:349-484`, `HUB:283-432`, new shared `RecordRow` in `PersonalFlowContracts`, `SessionHost.swift` (delete).

### 6. Mac Settings is one long engineering form
- **Screen:** Mac Hub Settings.
- **Fact:** A single grouped form (`HUB:708-851`) with section titles "Cloud AI Keys (Keychain)", "Encrypted GitHub Gist Sync & iPhone QR Setup", "iPhone 7-Day Free Signing", "Hotkeys & Privacy". Four secure fields are always open with model names as placeholders (`HUB:732-735`). The live transcription toggle sits inside the keys section (`HUB:752`), although `docs/DESIGN.md` says app settings lead with live transcription. Family pairing is second from the top. Two rows are buttons that leave Settings for another sidebar section or a sheet (`HUB:724`, `728`). The signing section prints raw script output in monospace (`HUB:809-814`).
- **For the person:** the everyday choices (which key dictates, sounds, live preview) are at the bottom or buried, and the rare ones (tokens, gist IDs) are permanently open. It is easy to change a key by accident.
- **Change:** four pages in a standard settings layout: **Dictation** (live transcription first, keys, sounds), **Providers** (one status row per provider: "Key saved" and Change, the same pattern the iPhone already uses at `SET:341-368`), **Devices** (iPhone setup code, sync, signing, family), **Privacy and startup**. Raw script output goes behind a "Details" disclosure. **M.** `HUB:700-924`, `FamilyCloudPanel.swift`, `IntegrationSettingsView.swift`.

### 7. Colour and accent are defined six different ways
- **Screens:** all.
- **Fact:** Teal is declared as `(0,109,112)` light and `(98,216,208)` dark in iPhone Settings only (`SET:89-93`, applied at `SET:178`); `(0.04,0.48,0.45)` in Meetings (`MLV:3`); `(0.12,0.65,0.61)` in Insights (`INS:11`); system `.teal` on the Mac Hub (`HUB:87`), snippets (`PersonalLibraryView.swift:99`) and meeting capture (`MeetingCapturePanel.swift:203`); and cyan plus red in the Live Activity (`ios/Widgets/PersonalFlowWidgets.swift:21`, `59`, `96`). There is no accent colour asset in the iOS project, so Home, Notes, History and Library render in system blue (visible in both Duo screenshots and in `practice.png`). Status messages use raw `.red`, `.blue`, `.orange`, `.green`.
- **For the person:** the product changes colour from tab to tab. The approved identity (Flow Wave teal) is visible in the keyboard and one settings page and nowhere else in the app.
- **Judgement:** the Insights teal at `INS:11` is probably under 3:1 against a white background when used for the "time saved" figure (`INS:80`). Not measured.
- **Change:** one `FlowTheme` in `PersonalFlowContracts` with accent (the two values already in `SET:89-93`), four semantic status colours, three radii and the spacing scale. Set it once at each app root and delete the local constants. **S.** New `FlowTheme.swift`, then one-line removals in `SET`, `MLV`, `INS`, `HUB`, `PersonalLibraryView.swift`, `MeetingCapturePanel.swift`, `MeetingsView.swift`, `PersonalFlowWidgets.swift`.

### 8. Insights is a static report with debugging numbers at the same weight as value
- **Screen:** Insights on both devices.
- **Fact:** Four metric tiles, a bar chart, a time-saved figure with a stepper, two lists and a "Processing" list of seven counters including "Safety guard triggered" and "Uncertain insertions" (`INS:38-98`). Changing the range sets `result = nil` first, so the page blanks to "Loading insights" on every switch (`INS:109-111`). The page carries its own "Insights" title and a manual refresh button (`INS:16-23`), and on iPhone it is pushed with no navigation title. Home shows a second, separately computed set of stats (`PFV:192-199`). Nothing compares this period with the last one and nothing on the page can be acted on.
- **For the person:** numbers without direction. It does not say whether things are getting better, and the one page meant to show improvement never suggests an improvement.
- **Change:** restructure into three bands. **Trend:** three figures with change against the previous period, and the chart. **Suggestions:** up to three actionable cards produced from the data (a word corrected three times, an app where the tone is changed by hand every time, a phrase typed often enough to be a snippet), each with Accept and Not now. **Health:** the processing counters collapsed into one line ("3 need attention") that opens the filtered Records list. Keep the previous result on screen while the new range loads. Remove the in-page title and refresh button; pull to refresh on iPhone. The data and rules behind suggestions belong to the intelligence review; this is the surface for them. **M** for layout, plus whatever the data work costs. `INS`, `FlowInsights.swift`, `PFV:192-199`.

### 9. The Mac Home is a table of contents with duplicated controls
- **Screen:** Mac Hub Home.
- **Fact:** A large "Personal Flow" title under a window already titled "Personal Flow" (`HUB:114-115`), a hotkey hint, then up to three coloured banners with two different corner radii (`HUB:136-190`). Pause Hotkeys appears twice on this page (`HUB:157`, `196`) and again in the menu bar (`APP:1171`). Then six recent dictations, a "View History" button, a stats line with "View Insights", and the latest note's title with "Open Quick Notes" (`HUB:202-261`). The whole detail area sits on `.ultraThinMaterial` (`HUB:85`). The status banner at the bottom never clears itself, so "Copied to clipboard." and "Synced." stay until Dismiss is clicked, and failures use the same blue info style (`HUB:88-100`, `HubModel.swift:232`, `285`).
- **For the person:** most of the page is buttons to other sidebar items that are already one click away. Confirmation messages become clutter that has to be dismissed by hand, and a failed save looks the same as a success.
- **Change:** same three zones as iPhone Home (Capture with the hotkey hint, Needs attention, Recent). One pause control, in the attention zone only when paused and always in the menu. Banners become attention rows with one style. Replace the bottom banner with a transient toast that clears after four seconds for confirmations and stays, in the warning colour, for failures. Use an opaque window background and keep material for the sidebar only. **M.** `HUB:53-268`, `HubModel.swift` (banner type and timer).

### 10. The menu bar menu is a flat list with jargon and no state
- **Screen:** Mac menu bar.
- **Fact:** It is an `NSMenu`, not a popover (`APP:1150-1243`). Items in order: Open, Record Quick Note, Transform Selection, "Pause Hotkeys (Wispr Side-by-Side)", Active Tone, Sound Cues, "Sync Now (raw timestamp)", then errors as "Last error: CODE", permissions, Undo Last Quick Text, Paste Last Dictation, Quit. Sound Cues is also in Settings (`HUB:842`). The two things used most after a dictation, Paste Last and Undo, are at the bottom beside Quit.
- **For the person:** the menu does not say what state the app is in, the label for pausing mentions another product, and an error is a code.
- **Change:** keep it a native menu (fast, light on memory, keyboard friendly) and reorder it: a disabled header line with state ("Ready · Auto tone", "Paused", "Microphone access needed"); attention items directly under it in plain words with their fix; then Paste Last Dictation, Record Quick Note, Transform Selection; then Tone and Pause Hotkeys; then Open and Quit. Remove Sound Cues and fold sync into the header ("Synced 2 min ago"). **S.** `APP:1150-1243`, `ErrorCode.swift` for readable messages.

### 11. Notes rows carry three buttons each and unlimited text
- **Screen:** iPhone Notes.
- **Fact:** Every row shows the whole body (`PFV:293`) and three 44 point text buttons, Copy, Edit, Pin (`PFV:301-318`). There is no way to start a typed note on iPhone; the Mac has a plus button (`HUB:465-470`).
- **Change:** use `RecordRow` (title, two body lines, time, pin glyph), tap opens the editor, swipe for Pin and Delete, one trailing Copy. Add a plus beside the mic. This falls out of findings 4 and 5. **S** once `RecordRow` exists. `PFV:266-345`.

### 12. Meetings has a double title, double padding and a risky control stack
- **Screen:** iPhone Meetings, meeting capture.
- **Fact:** The pushed page has a navigation title "Meetings" (`PFV:231`) above the shared view's own large "Meetings" heading and tagline "Record and revisit conversations." (`MLV:171-176`), and padding is applied twice (`MLV:137`, `PFV:230`). During capture, Pause, "Stop and save" and "Discard recording" are three plain form rows stacked together (`MeetingCapturePanel.swift:204-211`). Meeting detail opens as a sheet with its own "Done" (`MLV:226-230`).
- **For the person:** a third of the first screen is headings, and the destructive row is one row below the save row, the same size and style.
- **Change:** drop the in-view heading and tagline on both platforms and let the container title it. In capture, one prominent Stop and save, a secondary Pause beside it at equal height, and Discard separated at the bottom of the form. Detail uses the right pane on Duo and Mac. **S.** `MLV:39-52`, `171-176`, `PFV:217-237`, `MeetingCapturePanel.swift:196-212`, `MeetingsView.swift`.

### 13. iPhone Settings spends its first screen on a hero for one switch and hides sync two levels down
- **Screen:** iPhone Settings.
- **Fact:** The first section is a 44 point waveform tile, a title-size heading, a status line, a toggle and a paragraph (`SET:110-128`). Sync status and Sync Now are inside Connections, then Encrypted Sync (`SET:154-174`). "Set Up from Mac" is a button styled like the navigation rows around it (`SET:148-150`). Keyboard setup always shows four numbered instruction rows, even after the keyboard is installed (`SET:264-269`). The practice page is in system blue with five text-button runs (`practice.png`).
- **Judgement:** live transcription first is approved and stays. The hero treatment around it is not part of that approval and costs about 180 points.
- **Change:** first row is the toggle with its status as the row's secondary line ("On · Deepgram"). Then a "This iPhone" group with value rows: Keyboard (Installed / Needs Full Access), Microphone (Allowed), Sync (2 min ago, with Sync Now inside), Setup from Mac. Instructions appear only when the keyboard is not yet working. **S.** `SET:107-209`, `257-303`.

### 14. The history editor's main button does something its title does not say
- **Screen:** iPhone "Edit Text".
- **Fact:** The page is titled "Edit Text" and the confirm action is "Save as Note" (`PFV:555-565`). Editing never changes the history item. The five transform presets are plain rows that send text to a provider the moment they are tapped (`PFV:521-525`), with the result reported in a grey footnote (`PFV:553`).
- **Change:** title the page by what it is ("Dictation"), make Copy the primary action, and put "Save as note" and the transforms in one "Rewrite" menu whose result appears as a preview with Use and Discard. That matches the approved quick-edit rule (short edits apply with Undo, longer ones preview). **M.** `PFV:486-586`.

### 15. Library has three different patterns in three segments
- **Screen:** iPhone Library, Mac Dictionary.
- **Fact:** Words uses a hand-made search field inside a list section (`PFV:686-693`) while Notes and History use the system search. Snippets drops in a shared view with its own "Personal snippets" title, its own search and toggles (`PersonalLibraryView.swift:41-60`). Tones is read-only. A word opens a whole page whose only content is "Remove Word" (`PFV:789-823`). On the Mac, removing a word is one click on a trash icon with no confirmation or undo (`HUB:644`), while the iPhone asks first.
- **Change:** one list pattern for all three segments: system search, plus in the toolbar, swipe to remove with Undo on both platforms, tap to edit in place. Remove the word detail page. **M.** `PFV:588-823`, `PersonalLibraryView.swift`, `HUB:597-696`.

### 16. Large text and narrow widths are not handled in the app
- **Fact:** The recording bar is one row holding a dot, a label, a timer, a cancel icon and Done (`PFV:50-70`). The stats row is four fixed columns (`PFV:193-198`). Neither reflows. `ScaledMetric`, `dynamicTypeSize` and `ViewThatFits` appear a dozen times in total across the app, Hub and shared views. The cancel control in the recording bar is a bare 17 point icon with no minimum size (`PFV:58-62`).
- **Judgement:** at the largest text sizes or 320 points the recording label will truncate and Cancel will be hard to hit. Not run.
- **Change:** build the recording bar and `RecordRow` once with `ViewThatFits` (row, then stacked), 44 point minimum targets, and check at 320 points and the largest accessibility size. **S** inside findings 1 and 5.

### 17. Motion and reduced motion
- **Fact:** `accessibilityReduceMotion` is read in the keyboard recording panel, the swipe surface and the Mac pill, and nowhere in the app or Hub. The app has almost no motion at all, so little is broken today.
- **Change:** adopt the motion rules in `direction.md` before adding any. **S.**

### 18. The Live Activity and Mac pill use their own palette
- **Fact:** Red and cyan in the Live Activity and Dynamic Island (`PersonalFlowWidgets.swift:21`, `59`, `86-100`), cyan for Voice Edit in the pill (`FlowBarPill.swift:132`).
- **Change:** recording keeps red for the dot only (a system convention). Everything else uses the Flow accent, and the compact island shows the five-bar mark instead of the word "Flow". **S.** `PersonalFlowWidgets.swift`, `FlowBarPill.swift`.

## What is already good and should be kept

- The keyboard's gear panel (`settings.png`): tone first, a 2 by 2 grid, one tint. This is the reference for the rest of the product.
- iPhone provider keys as status rows with a separate editor (`SET:341-414`).
- Confirmation text on destructive and send-to-AI actions in Meetings (`MLV:155-170`, `272-300`).
- Notes conflict handling on the Mac (`HUB:581-591`).
- Unsaved-change protection in the note and history editors.

## Could not verify

- Anything at run time: no build, simulator or device was used, by instruction.
- How the portrait-only companion is presented on the open Duo screen, and where the system places the tab rail in each pose.
- Contrast ratios (estimated from colour values, not measured).
- VoiceOver order and labels beyond what the source declares.
- `KeyboardRootView.swift`, `KeyboardSettingsPanel.swift` and `WritingHubView.swift` were skimmed for structure, not read line by line, because the keyboard direction is approved.
- Whether iPhone Home stats and Insights can disagree. They come from different code paths (`host.stats` vs `database.insights`); I did not compare the queries.
