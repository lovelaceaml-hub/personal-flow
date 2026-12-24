# iPhone Duo

How the keyboard behaves on the Duo, and what Apple documents about it. The checks on the phone are in [the release checks](../CHECKLISTS.md#iphone-duo). A new phone is set up as in [Recovery](../RECOVERY.md#a-new-or-erased-iphone).

Keep the old phone until its older history and recordings are confirmed on the Duo. The [one-time transfer tool](../../scripts/duo/README.md) stays until then.

## What Apple confirms about Duo

| Context | Display and system behavior |
| --- | --- |
| Closed | 5.4-inch outer OLED, 1398 × 2034 physical pixels. Portrait is compact-width and regular-height. Outer landscape is compact in both dimensions. Vertical bars preserve height in Duo layouts. The corner camera and status controls reserve space. |
| Open flat | 7.6-inch inner OLED, 1878 × 2670 physical pixels. Full inner layouts can use regular width. In landscape the system can put compatible apps side by side in equal Split View panes, switch their sides and reopen a paired combination. A pane gets its own available bounds, not half the raw panel dimensions as an app contract. |
| Partially open or tabletop | The inner display can be used like a book or set down. The fold becomes an active reserved region in relevant poses. System controls, sheets and columns can reposition. Pose, orientation, effects such as StandBy and active scene state can change independently. |
| Pixel and point reference | The Xcode 27.2 simulator profile draws the outer screen at 466 × 678 points and the inner at 669 × 951 points, both at 3×, then scales the inner image to its published 1878 × 2670 pixels. A running keyboard on the open screen reads 951 × 669 for the screen and 800 wide for itself on its side, and the full 669 upright. Measure the window, scale, safe area, keyboard bounds and traits at runtime. Display orientation, bars, compatibility mode and host windowing affect usable space. |

[Apple specifications](https://www.apple.com/iphone-duo/specs/) · [Apple Support specifications](https://support.apple.com/en-us/148588) · [Apple pose guide](https://support.apple.com/guide/iphone/pose-iphone-duo-iphv3p93k1bm/ios) · [Apple Split View guide](https://support.apple.com/en-ph/guide/iphone/iphrj13y9uxz/27/ios/27) · [Duo design guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)

Apple describes three levels of app layout support. iOS 26 SDK and earlier apps run in compatibility layouts with unused space around an open-device app and a reduced content area on the outer display. The iOS 27.0 SDK extends the inner layout up to the side status area. The iOS 27.1+ SDK enables the full Duo layout with adaptive system bars. These are **build SDK** effects. Owner source currently sets an iOS 26.0 **deployment target**, iPhone device family, portrait-only companion orientation and single-scene behavior. Retain iOS 26 compatibility during testing with availability guards for new APIs. Rebuilding today does not add companion landscape orientations or multiwindow support. Inspect how its supported orientation is scaled in an inner or split layout before proposing changes. Split View with a second app and two windows of the companion are separate capabilities. [Apple’s app preparation guide](https://developer.apple.com/iphone-duo/prepare/) · [Multiple scenes on Duo](https://developer.apple.com/videos/play/tech-talks/111464/) · [Owner companion configuration](https://github.com/lovelaceaml-hub/personal-flow/blob/158a3e1/ios/Config/App-Info.plist)

The keyboard extension gets bounds and focus from the system and host. Apple documents secure fields, phone-pad fields and hosts that disallow third-party keyboards as expected fallback cases. The standard keyboard’s Duo features give no assurance of split, floating, one-handed or continuous third-party keyboard behavior. Owner code sizes the extension from view width and uses a layout heuristic that can put a wide keyboard in its landscape calibration bucket. Hardware readback must establish actual widths, globe behavior, mic permission and transitions in each host. A developer forum report about early 27.1 simulator globe and dictation controls squeezing an extension is a reproduction lead, with current OS status unverified. [Apple custom keyboard guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html) · [Duo keyboard forum thread](https://developer.apple.com/forums/thread/847963) · [Owner keyboard geometry](https://github.com/lovelaceaml-hub/personal-flow/blob/158a3e1/ios/KeyboardCore/Sources/KeyboardCore/KeyboardRootView.swift)

### Keyboard on the open screen

Anthony decided on December 23, 2026 that this keyboard follows Apple's.

| Pose | Keyboard |
| --- | --- |
| Closed, either way up | The ordinary keyboard |
| Open and upright | The ordinary keyboard at full width, 287 points tall with rows as far apart as Apple's |
| Open on its side | **Full** or **Split**, 248 points tall, above the strip iOS adds. Full until Split is chosen, then the choice is remembered. |

- **More** (•••) at the upper left offers Full, Split and Keyboard settings.
- Split has G and V on both halves and a blank spacebar for each thumb. Number and symbol pages follow the same rule: a row with a middle key has it on both halves. Apple's own number page was not measured.
- Clean and Format sit beside More. Suggestions, swipe choices, Undo and messages sit over the right half and never cross the hinge. Full uses the same places, so nothing moves when the choice changes.
- The waveform is a key between Space and Return. It dims while dictation is unavailable.
- Swiping works across the gap. A path is compared with the keys where they are drawn, and either G or V can start, end or join a word.
- Touches count up to 26 points past the outer keys and past the inner keys beside the hinge, scaled with the width. The rest of the 86 point side margins does nothing, so a hand holding the phone types nothing. A swipe or cursor drag that has already started may pass through. Other screens keep keys that reach their edges.
- Taps and swipes learned on Split are kept apart from the other layouts. The one-handed setting applies when the phone is closed or upright.
- Emoji, settings, recording, review and message edits keep every control on one side of the hinge.

Sizes were measured from Apple's Full and Split keyboards in the iPhone Duo simulator, and Personal Flow's keys land within about 1 point of them. `OpenKeyboard` in `KeyboardArrangement.swift` owns them.

iOS gives a custom keyboard only the middle 800 of the open screen's 951 points, draws its own background to the edges, and adds a 16 point strip below. So the keyboard is laid out across the whole screen with its blank margins cut off, and leaves its own background out there. An opaque one shows as a box.

The keyboard is on the open screen sideways when the window scene's screen has a short side over 560 points and the keyboard is clearly wider than that side. The closed phone on its side (678 points) is wider than the open one upright (669), so width alone cannot tell them apart.

Checked in the simulator on December 23, 2026 with the real extension: typing on both halves, a swipe across the hinge, blank margins, Full to Split, emoji, settings, dark mode, opening and folding in the middle of a word, and turning upright. The text and cursor stayed each time. Still to check on the phone: folding while dictating, and typing with two thumbs.

### Duo software

Apple shipped Duo with iOS 27.1. iOS 27.3 added Shortcuts actions that lock the inner and outer orientation separately and open an app in Split View. Keep both locks off while checking rotation. [Apple’s Duo SDK announcement](https://developer.apple.com/news/?id=rfb1rooi) · [iOS 27.3 changes](https://support.apple.com/en-sa/149045)
