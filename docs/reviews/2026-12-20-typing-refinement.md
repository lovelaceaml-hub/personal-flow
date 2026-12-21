# Personal Flow refinement review

## Typing

The first change addresses a dropped input path in the iPhone keyboard. Tap personalization uses the same touch surface as swipe typing. The old surface could classify movement as a swipe even with swipe typing disabled. At lift, the swipe was discarded and the letter disappeared. The updated surface keeps tap-only input on the tap path, skips gathering swipe samples in that mode, and still cancels a lift well outside the key. With swipe enabled, small slips within the same tap tolerance also stay taps. A held key also checks the destination field when it is released so a change of focus cannot send the key to another field.

The approved key layout and editing controls are the comparison baseline. The regression fixture uses fictional input and measures a small thumb drift across five key widths. Existing swipe fixtures cover short gestures, overlapping fingers, outer keys, and deliberate cancellation.

## Research and measurement

- Tap recognition can use touch geometry together with a language model, with meaningful gains in controlled studies. Personal Flow already combines local touch evidence and context. Establish the hardware error baseline before changing the ranker or increasing automatic corrections. Test names, mixed case, punctuation, numbers, and terms the user intentionally enters. [Goodman et al., Language Modeling for Soft Keyboards](https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/p194-goodman.pdf)
- The 37,370-person mobile typing study measures speed, uncorrected errors, and keystrokes per character. Use those metrics with backspaces, false automatic replacements, and key-to-insertion latency. Compare the same fictional phrases on the same phone against the current Personal Flow build and the system keyboard. Report tap and swipe separately. Set release targets from the matched hardware comparison. [Palin et al., How Do People Type on Mobile Devices?](https://www.pokristensson.com/pubs/PalinEtAlMobileHCI2019.pdf)
- Shape-writing evidence supports recovering a word from both the path shape and its position. Keep short valid gestures in the replay fixtures and report top choice errors and recovery cost. The existing synthetic correction benchmark excludes host input latency and should remain distinct from a mounted keyboard measurement. [Kristensson and Zhai, SHARK²](https://www.pokristensson.com/pubs/KristenssonZhaiUIST2004.pdf) · [Existing Personal Flow benchmark](../design/quick-edit/README.md#performance-checks)

## Remaining acceptance checks

| Surface | Check |
| --- | --- |
| iPhone keyboard | Measure tap and swipe in Notes and Messages. Include fast two-thumb rollover, small thumb slips, cursor edits, field switches, full-width and folded layouts, and VoiceOver. Count dropped, reordered, and duplicated letters. |
| iPhone dictation and Quick Notes | Exercise successful capture, cancellation, lost mic access, poor network, and a host change during processing. Confirm final text reaches the intended destination once and failed sessions retain the available recovery path. |
| Mac capture and Hub | Exercise the hotkey, capture cancellation, focus changes, failed insertion, recovery, and the settings flows used to diagnose them. Verify the visible result with fictional text. |
| Family signing and sync | Keep owner and family evidence separate. A successful profile check is distinct from a later expiration written after verified installation. Validate sync and persistence with isolated test data. |
