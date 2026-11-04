# Product Brief

## Product

- **Name:** Personal Flow
- **Audience:** Anthony, as a single private user on his own MacBook and iPhone.
- **Problem it solves:** Replace most everyday typing with fast, faithful, locally processed voice dictation without a mandatory subscription or silent cloud dependency.
- **First successful moment:** Anthony holds his chosen Mac trigger or invokes the approved public iPhone capture entry, speaks a normal sentence, and correct final text appears in the intended field within the target latency without changing his meaning.

## Main tasks

1. Dictate everyday messages, emails, notes, prompts, and technical text across Mac and iPhone apps.
2. Recover, correct, compare, copy, retry, or discard any result without re-speaking or losing the raw version.
3. Create local profiles, vocabulary, snippets, and transforms that make future dictation faster and more accurate.

## Constraints

- **Devices / context of use:** M1 Pro/16 GB MacBook and Anthony's iPhone; built-in microphone, AirPods/headsets, quiet/noisy rooms, fan/car/background speech.
- **Phone / desktop / installed-app priorities:** Native Mac menu app/window and native iPhone app/full keyboard are primary. Phone web is disabled-by-default emergency recovery only.
- **Accessibility needs:** Low-typing/RSI-friendly controls, VoiceOver, keyboard-only navigation, large touch targets, reduced motion, clear errors, and no recovery that requires fine motor precision.
- **Brand or content constraints:** Existing Personal Flow identity can evolve but remains quiet, immediate, and trustworthy. Use realistic synthetic dictation examples; never commit real history.
- **Privacy / permissions considerations:** Local-only default, bounded visible context, secure-field/app denylist, explicit provider/payload confirmation for BYOK cloud actions.
- **Data sensitivity and access model:** Single-user, confidential-ready target; not PHI/HIPAA. Touch ID/Face ID/device passcode app lock and encrypted local data.

## Design interview

- **Three precise character words:** Quiet, immediate, trustworthy.
- **Concept sentence:** A private writing instrument that briefly appears when Anthony speaks, proves what it is doing, and then gets out of the way.
- **Signature move:** One continuous capture-to-insert progress surface that shows route, time, local/cloud boundary, and recovery without becoming a permanent floating dashboard.
- **Three anti-goals:** Generic AI dashboard; persistent surveillance-like overlay; decorative card/pill clutter.
- **Realistic fictional content:** Work messages, technical prompts, personal reminders, numbered lists, names, dates, dollar amounts, negations, and correction examples.
- **References Anthony likes / dislikes and why:** Wispr's polish/recovery affordances are useful; its cloud ambiguity and breadth are not. Apple keyboard conventions are the minimum quality baseline. Personal Flow's nonactivating Command pill and explicit raw/local/cloud variants should remain.
- **Photography / illustration / icons / templates / motion that have a useful job:** System symbols and restrained waveform/status motion only when they communicate capture, progress, warning, or recovery. No stock imagery.
- **Existing visual or behavioral decisions that must remain:** Mac focus safety, temporary/nonactivating pill, raw/corrected/delivered separation, local-first language, and explicit cloud egress.

## Risks and exclusions

- **Likely confusion or failure points:** iPhone capture initiation and app-switch return, expired free signing, field focus changes, secure fields, model cold starts, late results, unclear cleanup changes, retry ownership across app/keyboard processes, and the irreducible crash window after OS insertion but before durable acknowledgement. That last case must appear as `insertion-uncertain` with retained text and manual Compare/Copy/Mark inserted/Insert anyway—not an automatic replay.
- **Out of scope for this version:** Public product, Windows, Android, iPad, meetings/Notetaker, Notes/Scratchpad, agents/MCP, Screen OCR, live partial insertion, PHI/HIPAA, and automatic cloud processing.
- **What must not change:** Local-first default, immutable raw text, no silent semantic rewrite, no silent cloud egress, and no claim of reliability without hardware evidence.
