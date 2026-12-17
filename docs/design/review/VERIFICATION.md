# Browser verification

Review version `pf-ios-20261216-r1` was tested in headless Chrome 159 on the Mac with a temporary browser profile and a dedicated synthetic feedback directory.

| Area | Result |
| --- | --- |
| Responsive layout | Directions, prototype, before/after and feedback had no document overflow at 320, 360, 375, 379, 380, 381, 390, 393, 412, 430, 480, 568, 640, 641, 679, 680, 681, 767, 768, 820, 899, 900, 901, 1024, 1180, 1280, 1440 and 1920 CSS px. All four views reflowed at 320px with 200% root text size. |
| Portrait first fold | At 375 × 812, the gear, waveform, suggestions and all four key rows are visible in the idle keyboard prototype. The phone fixture omits the extra in-keyboard globe. The waveform and gear measure at least 44 × 44 CSS px. Dense typing keys use a narrower geometry to fit ten letters. |
| Primary tasks | Idle to warming to caption or batch to processing to insertion. Undo, Use Raw, Cancel, microphone error, retry and empty capture were exercised. The gear opens a two-by-two category grid and a header link to the companion. Checked all four category routes, single-column reflow at 200% text, the Done capture label, and the batch-only caption. Companion Settings shows Live Transcription status, Keyboard & Audio, and Connections. Checked the streaming toggle, provider list, and a disabled field in the Deepgram detail. Smart Auto, the practice field and 1-hour timeout defaults were checked against source. Provider fields and real sync are disabled in the review. |
| Browser accessibility | Space activated the focused waveform button. Native roles, names, visible focus, light and dark appearance and 200% text reflow were checked. Accessibility tree, native VoiceOver, touch, and real Dynamic Type remain device checks. |
| Feedback | Approval, required adjustment note, skip, reopen, undo, visible progress, persistent readback and reload covered with synthetic decisions. The local server denied foreign Host and Origin, rejected writes missing expected headers and returned 409 for stale revisions. |
| Offline | Opened the single HTML directly, with fixture evidence embedded for the initial check. Verified data URL use, offline feedback localStorage readback and reload. No off-origin browser requests appeared during the run. |
| Browser coverage | Mac Chromium checked. Safari/WebKit, Firefox, physical iPhone layout and production fidelity remain open. |

## Rendered browser evidence

These images are design-board evidence. The coordinated simulator images use the separate fixed names in the [capture manifest](evidence/README.md).

- [Both directions on desktop, 1440 × 900](evidence/board-desktop.png)
- [Both directions in a portrait scroll, 375 CSS px wide](evidence/board-directions-portrait.png)
- [Flow Wave keyboard at 375 × 812](evidence/board-keyboard-portrait.png)
- [Keyboard settings grid at 375 × 812](evidence/board-gear-portrait.png)
- [Listening and live caption at 375 × 812](evidence/board-caption-portrait.png)
- [Companion Settings at 375 × 812](evidence/board-settings-portrait.png)
- [Provider fields in dark appearance at 375 × 812](evidence/board-providers-dark.png)

The approval record starts empty. Authority to ship stays with Anthony.


## Integrated review

The final board has 13 screen choices and 20 embedded images. It includes the six icon appearances, compact and wide keyboards, both caption states, app settings for each account type and the Duo baseline. Rendered screenshots and interactive controls have separate roles. The browser fixture only simulates recording. There is no microphone permission request or production provider connection.

The combined export passed a 24-width Chrome sweep including 320, 390, 466 and 890. The initial browser fixture also passed 200% text reflow. The first online recheck hit a navigation timeout, and one later attempt reported a missing favicon. An embedded icon now removes the extra browser request. Device coverage and physical limitations are listed in the [UI quality report](../../UI-QUALITY-REPORT.md).
