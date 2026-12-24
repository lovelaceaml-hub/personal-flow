# iPhone Duo

How Personal Flow behaves on the Duo, and what Apple documents about it. What to try on the phone is in [the release checks](../CHECKLISTS.md#iphone-duo). A new phone is set up as in [Recovery](../RECOVERY.md#a-new-or-erased-iphone).

Keep the old phone until its older history and recordings are confirmed on the Duo. The [one-time transfer tool](../../scripts/duo/README.md) stays until then.

## The screens

| Pose | What matters |
| --- | --- |
| Closed | 5.4 inch outer screen, 1398 × 2034 pixels, 466 × 678 points. Compact width upright, compact both ways on its side. The camera corner takes room. |
| Open | 7.6 inch inner screen, 1878 × 2670 pixels, 669 × 951 points. On its side iOS can put two apps next to each other, swap them and open the pair again. Each gets its own size, not simply half the screen. |
| Half open | The fold becomes a reserved area. System bars, sheets and columns may move. Pose, rotation and StandBy change independently. |

Points are from the Xcode 27.2 simulator, which draws both screens at 3× and scales the inner one to its real pixels. Measure the window, safe area and keyboard while running instead of trusting these numbers.

[Specifications](https://www.apple.com/iphone-duo/specs/) · [Support specifications](https://support.apple.com/en-us/148588) · [Poses](https://support.apple.com/guide/iphone/pose-iphone-duo-iphv3p93k1bm/ios) · [Split View](https://support.apple.com/en-ph/guide/iphone/iphrj13y9uxz/27/ios/27) · [Design guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)

**The SDK decides the layout.** Built with the iOS 26 SDK or earlier, an app runs in a compatibility layout with unused space. The iOS 27.0 SDK extends it up to the status area. The iOS 27.1 SDK and later gives the full Duo layout. The app still runs on iOS 26.0, so newer calls need an availability check. [Preparing an app](https://developer.apple.com/iphone-duo/prepare/)

**The app** allows portrait only and one window in its Info.plist, and in the simulator iOS still turns it on the open screen. Leave that setting alone (L-5). Its two pages are described in [Design](../DESIGN.md#app-layout). Two windows of the app at once would be separate work. [Several scenes on Duo](https://developer.apple.com/videos/play/tech-talks/111464/)

**The keyboard** gets its size and focus from iOS and the app it types in. Password fields, phone number fields and apps that refuse other keyboards show Apple's instead. Apple promises none of its own Duo keyboard features to others. [Custom keyboards](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html)

**Software:** the Duo shipped with iOS 27.1. iOS 27.3 added Shortcuts actions that lock each screen's rotation and open an app in Split View. Keep both locks off while checking rotation. [iOS 27.3 changes](https://support.apple.com/en-sa/149045)

## Keyboard on the open screen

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

The keyboard is on the open screen sideways when the window scene's screen has a short side over 560 points and the keyboard is clearly wider than that side. Width alone cannot tell: the closed phone on its side (678 points) is wider than the open one upright (669).

Checked in the simulator on December 23, 2026 with the real extension: typing on both halves, a swipe across the hinge, blank margins, Full to Split, emoji, settings, dark mode, opening and folding in the middle of a word, and turning upright. The text and cursor stayed each time. Still to try on the phone: folding while dictating (Q-2) and typing with two thumbs (W-1).
