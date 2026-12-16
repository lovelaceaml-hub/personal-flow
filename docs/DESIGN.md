# Design Direction

The [December iPhone review](DESIGN-LOCK.md) records the current proposal and decisions. The earlier relaunch plan below remains a separate historical baseline.

## Product-specific foundation

- **Audience truth:** One known user depends on this to type less; clarity, focus safety, recovery, and trust matter more than visual novelty.
- **First successful moment and setting:** Correct final text appears in the intended Mac/iPhone field after a short spoken sentence.
- **Real-content examples used to judge the design:** Synthetic work messages, technical prompts, lists, dates, dollar amounts, negations, names, and failures.
- **Reference links or files:** Current Personal Flow interfaces; [Wispr navigation](https://docs.wisprflow.ai/articles/5096240724-navigating-the-wispr-flow-app-desktop-ios-and-android); [Wispr iPhone keyboard](https://docs.wisprflow.ai/articles/7453988911-set-up-the-flow-keyboard-on-iphone); Apple platform conventions.
- **Useful principle from each reference:** Personal Flow focus safety and explicit variants; Wispr recovery/keyboard completeness; Apple familiar text-entry behavior.
- **What must not be copied:** Wispr's cloud assumptions, feature breadth, persistent bar, or generic AI dashboard shape.

## Organized candidate links

No external assets are approved. Step 10 of the active plan must gather exact product/platform references, generate two or three materially distinct directions, and commit the evidence before Anthony selects one.

## Direction comparison

| Direction | Concept + three adjectives | Signature move | Composition + type voice | Color / material / imagery | Phone vs desktop | Anti-goals |
| --- | --- | --- | --- | --- | --- | --- |
| A | Pending Step 10 | Pending | Pending | Pending | Pending | Generic dashboard, surveillance overlay, card clutter |
| B | Pending Step 10 | Pending | Pending | Pending | Pending | Same |
| C (optional) | Pending Step 10 | Pending | Pending | Pending | Pending | Same |

- **Four or more axes that differ:** Required in Step 10: density, navigation, capture-state shape, type voice, color/material, and correction workflow.
- **Silhouette-test evidence:** Pending.
- **Generic-AI patterns challenged:** Permanent chat shell, glowing gradients, excessive pills/cards, and ambiguous magic actions.
- **Committed direction evidence:** `docs/design/directions/` (pending Step 10).
- **Stitch project and screen IDs (working metadata, not the sole handoff):** Pending Step 10.

## Approved direction

- **Approval status:** Pending
- **Approved by and date:** Pending Anthony.
- **Approval revision and note:** None.
- **Direction-selection note recorded before prototype work:** Required.
- **Direction and concept sentence:** Candidate foundation: “A private writing instrument that briefly appears when Anthony speaks, proves what it is doing, and then gets out of the way.” Not yet approved as a visual direction.
- **Three precise adjectives:** Quiet, immediate, trustworthy (interview result; visual interpretation pending).
- **Signature move:** Pending prototype approval.
- **Composition rule:** Pending.
- **Type voice:** Pending.
- **Color logic:** Pending.
- **Material / imagery logic:** Pending.
- **Three anti-goals:** Generic AI dashboard; persistent surveillance-like overlay; decorative card/pill clutter.
- **Why this belongs to the audience and first successful moment:** Pending direction comparison.
- **Committed clickable prototype route or file:** `docs/design/prototype/` (pending).
- **Local run instructions:** Pending.
- **Prototype commit:** Pending.
- **Phone interactions verified:** No.
- **Desktop interactions verified:** No.
- **Decisive action and recovery verified:** No.
- **Empty / loading / error / success states verified:** No.
- **Static-only approval prohibited:** Confirmed.

## Frozen plan targets

- **Stable target ID:** `PF-QUALITY-PARITY-UI` (reserved; not frozen).
- **Active plan path:** `docs/PLAN-QUALITY-PARITY-RELAUNCH.md`
- **Plan freeze status:** Pending
- **Plan records Anthony's approval date:** No
- **Plan cites this `DESIGN.md`:** Yes
- **Plan cites committed direction evidence:** Not yet
- **Plan cites committed prototype files or route:** Not yet
- **Plan cites approved fidelity manifest and reference commit:** Not yet
- **UI implementation sections that cite this target ID:** Steps 11–13, blocked until Step 10 freezes it.
- **Material revision rule:** Return to Anthony, record the new approval revision, replace references only through the approved path, and update every affected plan section.

## Frozen fidelity references

All fields are pending Step 10. No implementation mismatch may be “fixed” by changing a reference.

## Hierarchy and content

- **Dominant action on each key screen:** Pending prototype; capture/recovery must remain dominant over settings/stats.
- **Navigation model:** Pending prototype; native Mac window and native iPhone app/keyboard.
- **Content tone and real-content examples:** Plain, specific, local-boundary language with deterministic synthetic examples.
- **Imagery / illustration purpose:** None unless Step 10 identifies a functional job.
- **Motion purpose:** Capture activity, stage transition, success, warning, and recovery only; reduced-motion equivalent required.

## Tokens

Token decisions remain pending the approved direction. Step 10 must unify current web, phone, iOS, and Mac status semantics rather than preserving four unrelated palettes.

## Components, platforms, and responsive behavior

- **Use / avoid:** Use native controls and system symbols where they improve familiarity; avoid decorative wrappers and custom controls that weaken accessibility.
- **Phone composition:** Thumb-reachable full keyboard, an honestly supported app/Action Button/Control Center/Shortcut capture entry, host-app capture, and one-action return/recovery.
- **Desktop composition:** Native history/settings window plus temporary nonactivating capture/command pills.
- **Apple / Android / Windows / web adaptations:** Apple native primary; emergency phone web only; Android/Windows excluded.
- **Empty, loading, error, success states:** Required in the clickable prototype.
- **Accessibility decisions:** WCAG 2.2 AA where web applies, VoiceOver, keyboard-only, at least 44×44 points for decisive and other non-dense controls, visible focus, semantic live status, reduced motion, and Dynamic Type. Dense alphabetic keyboard keys use a documented platform-appropriate geometry/spacing exception because ten non-overlapping 44-point-wide keys cannot fit a 390-point viewport; the frozen target must record their measured geometry and pass real-device mistap, edge, multi-touch, and assistive-technology checks.

## Human-craft record

Pending Step 10 and implementation reviews. No visual direction is approved by this placeholder contract.
