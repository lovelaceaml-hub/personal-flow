# UI Quality Report

## December 16, 2026 • iPhone voice and keyboard review

Anthony approved the owner Duo waveform, settings and word library on December 16. Hardware checks are tracked in the [handoff](HANDOFF.md). [Decision record](DESIGN-LOCK.md) · [Browser checks](design/review/VERIFICATION.md) · [Keyboard research](design/iphone-research.md) · [Wispr Flow comparison](design/wispr-research.md) · [Feature priorities](design/roadmap.md) · [Duo migration](design/iphone-duo.md)

| Check | Evidence | Scope |
| --- | --- | --- |
| Owner build 19 | [PR #11 checks](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49947251312) | 399 tests including 143 shared, 128 Mac, 117 keyboard and 11 companion. Both extensions linked. |
| Duo build 19 | [Xcode 27.2 release](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49947017594) | All eight words, 100 swipes, warm response threshold, previous-word Undo, emoji replacement, single-letter suggestions and simulated audio passed. Captured 13 views. Verify the trailing inset in a real text field because the simulator preview shows extra space at right. |
| Initial owner PR | [Xcode 27.2](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49929086941) | 383 tests, iOS app, keyboard and widget linked. |
| Owner compatibility | [Xcode 26.6 release](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49928310378) | 383 tests and simulator smoke. This preceded the small-screen header and recording-color changes. |
| Device-size comparison | [Original](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49927851718) and [revised](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49929016917) | Debug-only fixtures. No real accounts, QR payloads or microphone input. |
| Family controls | [Family overlay](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49928471976) | Companion settings fixture with pairing and offline speech. No owner credential or sync UI. |
| Duo owner baseline | [Xcode 27.2 Duo simulator](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49928128297) | Existing owner code 158a3e1, 382 tests and a mounted keyboard in the simulator. A right margin on the simulator remains a physical check. |
| Appearance | [Contact sheet](design/icon-themes.png) | Six appearances at 20, 40 and 60 points. |
| Interactive review | [Review board](design/review/README.md) | Two visual directions, fictional recording and typing, review, adjustment, skip, reopen and undo. |

The [native evidence](design/review/evidence/README.md) includes the keybed and gear at 375 points, live captions, after-stop messaging, owner and family settings and compact or wide reference layouts. The owner settings fixture includes a bottom tab bar in the new capture. The original capture hosts just the vertical Settings form. It is a content comparison, not a pixel-for-pixel measurement of the system tab bar.

- Reviewed keyboard rendering at 320, 375, 390, 430, 466, 568, 626 and 890 points, light and dark. App fixtures include 320, 375, 390 and 430 points with normal and enlarged text. Synthetic widths are not proof of an actual fold or transition. At default text, all four category destinations and Writing tone are visible without scrolling on the 320-point gear screen. Selecting a group adds one tap to reach an individual setting. Larger rows scroll.
- Remaining checks include real VoiceOver focus, Safari and physical keyboard extension behavior, on-device authentication and dictation in the proposed interface, enlarged text interacting with system bars, energy measurements and the Duo fold transition. The current release remains available. Visual sign-off and authorization to ship are separate.
- Two earlier screenshot-only harness runs failed to finish while mounting a separate Settings host. Attaching the child to its parent view and moving the capture after the keyboard test resolved the timeout. Corrected capture jobs are linked above. They use only synthetic data and temporary instrumentation. The product's normal verification path is separate.


## Archived relaunch assessment

## Release and evidence

- **App / version / date:** Personal Flow relaunch planning baseline, 2026-08-16
- **Tester:** Pending Step 10 prototype and Steps 11–15 implementation.
- **Browser and device / viewport:** Pending target-device verification.
- **Primary journey evidence:** Not yet available.
- **Clickable prototype route:** Pending `docs/design/prototype/`.
- **Committed prototype path and commit:** Pending.
- **Frozen plan target ID:** `PF-QUALITY-PARITY-UI` — not frozen.
- **Implementation sections cite the frozen target:** Steps 11–13 cite it but remain blocked until frozen.
- **Hosting decision:** [HOSTING-DECISION.md](HOSTING-DECISION.md)

## Quality gate

Every row below currently **fails closed** because the approved clickable target and production evidence do not yet exist.

| Check | Result | Evidence / issue | Owner / follow-up |
| --- | --- | --- | --- |
| Primary journey completes on desktop | Fail | Historical build only; current release evidence stale | Step 11/15 |
| Primary journey completes on phone | Fail | Free profiles expired; architecture must change | Step 12/13/15 |
| Empty, loading, error, and success states | Fail | Not frozen in approved prototype | Step 10 |
| Keyboard-only completion and visible focus | Fail | Partial implementation; no complete evidence | Step 10–13 |
| WCAG 2.2 AA manual review | Fail | Not run | Step 10–15 |
| Automated axe scan | Fail | Emergency web only; not run | Step 14 |
| Visual screenshots reviewed | Fail | No approved references | Step 10 |
| Approved references and hashes are intact | Fail | Manifest not created | Step 10 |
| Design fidelity passes on phone | Fail | No frozen target | Step 13/15 |
| Design fidelity passes on desktop | Fail | No frozen target | Step 11/15 |
| Fresh reviewer compared approved and real screens | Fail | Not run | Step 15A |
| Long content and narrow screens | Fail | Not run | Step 10–15 |
| Direction is recognizable and product-specific | Fail | Direction pending Anthony | Step 10 |
| Generic AI/template patterns challenged | Fail | Directions pending | Step 10 |
| Phone and desktop are intentionally composed | Fail | Prototype pending | Step 10 |
| Typography, rhythm, and optical alignment reviewed | Fail | Direction pending | Step 10 |
| Target-platform behavior follows current guidance | Fail | Hardware verification pending | Step 11–13 |
| Clickable prototype completes on phone and desktop | Fail | Not built | Step 10 |
| Hosting decision is complete and current | Pass | Local-only decision recorded | Current |
| Production-build performance gate | Fail | Not run | Step 15A |
| Representative concurrency/load gate | Fail | Not run | Step 2/15 |
| Cold-start and repeat-visit evidence | Fail | Not run | Step 5/6/15 |

## Design-to-build fidelity

The approved manifest, references, mismatch reports, no-instructions usability test, distinctiveness review, performance results, and final release decision remain pending. A static mockup cannot turn any of these rows green.

## Decision

- **Release decision:** Fix before release
- **Known limitations and next action:** Complete Step 10's direction selection and clickable prototype before production UI work; complete all reliability/security steps before confidential use.
- **Static-only prototype, missing hosting decision, or performance failure:** Prototype and performance evidence block completion; hosting direction is resolved.
