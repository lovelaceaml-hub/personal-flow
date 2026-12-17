# Personal Flow iPhone review record

**Version pf-ios-20261216-r1 • December 16, 2026 • Owner Duo approved**

The user opens the keyboard, finds the voice action, sees whether words can appear as they speak and inserts the result once. Anthony uses the direct owner setup. Skye uses isolated family pairing. The owner's current phone runs build 16. The family phone runs build 18. Anthony approved the waveform, settings and personal library for installation on the owner Duo on December 16. This approval does not change the family installation.

## Sources and boundaries

- Baseline owner source c20583d, family release 98097ad, development base 158a3e1. Candidate owner UI 72708b0. Family settings use an [isolated overlay](design/family-preview/README.md). The production phones were left unchanged during design review.
- The supplied iPhone examples were a reference for the compact keybed, globe, emoji placement, spacing and visual hierarchy. Keep the keyboard free of a brand title. Keep Smart Auto in the gear, the dictation action icon-only, the spacebar wide, and emoji word replacement intact.
- The request for a recognizable button distinct from the system microphone supersedes the previous plain microphone glyph. Live words means a provisional transcript inside the recording panel. The final text still inserts only after the applicable delivery checks.
- [Review application and private feedback instructions](design/review/README.md). The Mac loopback server reads and writes only the versioned review record in the owner's private Drive backup folder. A downloaded HTML copy uses that browser's own storage. Unsynced changes there do not appear in the Mac reader. No remote monitoring is assumed.

## Decisions

| Stable item | Screen | Proposal | Decision |
| --- | --- | --- | --- |
| direction · r1 | First dictation | Flow Wave with compact teal bars. Voice Deck remains an alternate concept. | Approved on owner Duo |
| mic · r1 | Tap, prepare, listen, live caption, finish and recover | Five-bar mark, 44-point target, Done and Cancel. Explicit after-stop wording. | Approved on owner Duo |
| keyboard · r1 | Gear, typing, swipe, privacy, layout | Writing tone above a 2 by 2 grid. App settings in the header. | Approved on owner Duo |
| app · r1 | Settings, provider status, practice, microphone, connections | Streaming first. Separate family and owner controls. | Approved on owner Duo |
| icon · r1 | Home Screen and Settings | Five-bar waveform in six iPhone appearances. | Approved on owner Duo |
| library · r1 | Library words and suggestions | One library per person, synchronized only within the person’s own vault. Optional correction and a one-letter suggestion guard. The storage boundary was requested on December 16. | Approved on owner Duo |
| duo · r1 | Folded, unfolded and Split View | Measure the host width, right-side inset and focus behavior on hardware. | Device check pending |

The first settings concept hid the fourth category. The second kept all four visible but put a partially visible app link at the bottom at 320 and 375 points. The third moved that action beside Done, retaining a full accessibility label. Capture sizes, test scope and open checks are recorded in [UI quality](UI-QUALITY-REPORT.md). The existing 2026 relaunch design plan is historical context. No approval was inferred from the successful physical pairing or from a test pass.
