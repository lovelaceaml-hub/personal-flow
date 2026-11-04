# Voice dictation research — 2026-08-16

## Executive conclusion

Personal Flow should not chase every feature in Wispr Flow. Its winning product is a **single-person, English-only, local-first replacement for everyday typing on Anthony's Mac and iPhone**: reliable final text, faithful cleanup, durable recovery, a full iPhone keyboard, and explicit control over anything that leaves the device.

The most important competitive lesson is not “add more AI.” It is that dictation products repeatedly fail at four boundaries:

1. the beginning, end, or middle of an audio capture is lost;
2. final insertion targets the wrong field or silently falls back to the clipboard;
3. cleanup changes names, numbers, negation, code, or intent;
4. a network, app lifecycle, model, or signing failure makes the product unavailable.

Personal Flow's roadmap therefore prioritizes durable capture, immutable raw text, reversible cleanup, semantic guards, local operation, explicit recovery, and measured insertion reliability before expanding into notes, meetings, agents, or public distribution.

## What changed in Wispr Flow

Wispr is now substantially broader than the earlier gap report described:

- [Flow Notetaker launched August 5](https://wisprflow.ai/whats-new): bot-free meeting capture on Mac, live and refined transcripts, speaker context, summaries, source-linked questions, pre-meeting briefs, and MCP access. Windows is listed as coming.
- Desktop dictation history now offers 14-day audio playback, rich-text snippets shipped, and the Flow Bar can dock at the bottom or sides.
- [Dictionary and snippet bulk import](https://docs.wisprflow.ai/articles/8955301725-how-do-i-bulk-import-for-dictionary-and-snippets) is live on Mac/Windows; the old “future import” gap is obsolete.
- [Context Awareness](https://docs.wisprflow.ai/articles/4678293671-feature-context-awareness) can use the active app/site and nearby text. Accessibility-tree context is on by default; full-display OCR is a separate opt-in control.
- [Transforms](https://docs.wisprflow.ai/articles/8068950331-how-to-use-transforms-beta) now include saved slots, examples, automatic application, a diff, Accept/Undo/Copy/Retry, and explicit clipboard/error states.
- [The current iPhone keyboard](https://docs.wisprflow.ai/articles/7453988911-set-up-the-flow-keyboard-on-iphone) includes a gradually rolling full QWERTY mode, autocapitalization, autocorrect, cursor trackpad, haptics, Undo/Redo, Voice Edit, retry notices, and Reduce Motion behavior.
- [iOS Notes](https://docs.wisprflow.ai/articles/3529886556-using-notes-in-wispr-flow-for-ios) exposes Lock Screen, Control Center, Action Button, Siri, Spotlight, Markdown, summaries, and Scratchpad sync.
- Free currently includes 2,000 desktop words/week, 1,000 iPhone words/week, and a limited meeting allowance; Pro is listed at $15 monthly or $12/month annually on the [pricing page](https://wisprflow.ai/pricing).

These are useful patterns, not Personal Flow's scope. Meetings remain with Personal Plaud; Notes/Scratchpad, MCP agents, Windows, Android, iPad, and public commercialization are excluded from this relaunch.

## What Wispr's failures teach

Wispr's own release notes and support material document the risks Personal Flow must test directly:

- [Missing first words](https://docs.wisprflow.ai/articles/3566082841-fix-missing-first-words-in-transcriptions) can come from wireless-microphone wake delays, cold starts, quiet/numeric speech filtering, and rapid repeated sessions.
- [iOS network instability](https://docs.wisprflow.ai/articles/9620169737-ios-missing-audio-chunks-during-unstable-internet) can produce missing chunks; saved-audio recovery has retention and lifecycle limits.
- [Known Issues](https://docs.wisprflow.ai/collections/5686269587-known_issues) includes text-field detection, non-QWERTY insertion, connection, startup, permission, and account-state failures.
- Wispr's June/July changelog describes vendor outages, scaling instability, slower dictation, inconsistent model routing, and overly aggressive Auto Cleanup. Wispr later reported improved uptime and latency; those are company measurements, not independent audits.
- The [status history](https://statuspage.incident.io/wispr-flow/history) recorded Android dictation failures from August 2–5 and an August 14 Notetaker live-transcript incident shortly after launch.

The product lesson is explicit state, not optimism: recording, locally durable, transcribing, cleaning, ready to insert, insertion-pending, inserted/acknowledged, insertion-uncertain, retryable, and discarded must each be visible and recoverable. Because an OS insertion can succeed immediately before a client crash, an uncertain request must never auto-replay; it keeps the exact result for manual Compare/Copy/Mark inserted/Insert anyway recovery.

## Privacy comparison

Wispr remains a cloud multi-tenant SaaS. Its newer documentation separates two controls:

- [Privacy Mode and Cloud Sync are independent](https://docs.wisprflow.ai/articles/9609615338-private-cloud-sync-and-data-sharing-preferences-in-wispr-flow): Privacy Mode controls model improvement/training; Cloud Sync controls server storage and unlocks cross-device features.
- The detailed [Security and Compliance FAQ](https://docs.wisprflow.ai/articles/3467817258-security-and-compliance-faq) says transcription is cloud-based, strict end-to-end encryption and on-premises deployment are unavailable, and US hosting is used.

Marketing copy and detailed security documentation have conflicted over “keep nothing” language and certification status. Personal Flow should avoid parallel ambiguity. Its product must show exactly what is local, what is retained, what is deleted, and what is about to be sent to Anthropic or OpenAI.

Local-only does not automatically mean private. Plain SQLite pages, WAL files, audio, temp files, crash artifacts, clipboard state, backups, and permissive filesystem modes can all defeat a privacy claim. The relaunch target is **confidential-ready for ordinary personal/company text**, with encryption, device authentication, owner-only permissions, content-free audit events, deletion evidence, and no PHI/HIPAA claim.

## Competitive landscape

### Apple native baseline

[SpeechAnalyzer](https://developer.apple.com/tutorials/data/documentation/speech/speechanalyzer.md) on iOS/macOS 26 supports asynchronous live/file analysis, progressive volatile ranges, finalization, time-indexed results, context, model preheating, and retention/caching controls. Apple's [WWDC25 session](https://developer.apple.com/videos/play/wwdc2025/277/?time=772) describes on-device, long-form, low-latency transcription with system-managed assets.

This should be benchmarked first because it can reduce model size and maintenance on supported devices. It is not the only backend: device/locale availability and technical-vocabulary quality must be measured, with Parakeet/Whisper fallback.

Apple's keyboard rules are a hard architecture constraint. A third-party keyboard extension cannot access the microphone; Full Access adds network/shared-container abilities but not microphone capture. The current SDK also provides no supported general keyboard-extension API that can open its containing app. Secure and phone fields can force the system keyboard. See [Apple's keyboard guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html) and [open-access documentation](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard?changes=l_8).

Therefore the iPhone keyboard remains thin. A supported public entry point—opening Personal Flow directly or through an approved Action Button, Control Center, or Shortcut action—must activate host-app capture; the keyboard may arm/share a request but cannot promise to launch the app. The app records and transcribes locally, then returns the retained result. Automatic return is preferred; one explicit swipe/tap back is an accepted fallback when iOS prevents it. Step 10 must show Anthony the supported initiation options and record his choice before the production iPhone journey is frozen.

### Local model options

- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) supports Apple Silicon/iOS, Metal/Core ML, VAD, quantization, and offline operation. Published memory estimates range from hundreds of MB for small models to roughly 3.9 GB for large.
- [FluidAudio models](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Models.md) include small streaming Parakeet EOU models, batch TDT/Unified models, and Cohere Transcribe. Hardware precision support, cold compile latency, and Cohere's short call cap require device-specific testing; vendor [benchmarks](https://docs.fluidinference.com/reference/benchmarks) are directional, not target-device proof.
- [Superwhisper's model catalog](https://superwhisper.com/models) demonstrates that local ASR plus a 3B cleanup model is plausible on a 16 GB Mac, while 7–8B models need careful residency measurement and a 20B model is not an appropriate always-warm default.

The candidate architecture is two-pass but final-text-only for this release: a durable audio log, one authoritative final ASR pass, and separate cleanup. Streaming can assist diagnostics later, but partial text must never overwrite committed user text.

### Product comparison

| Product | Useful pattern | Important limitation/test |
| --- | --- | --- |
| Wispr Flow | Cross-app polish, context, rich keyboard, transforms, recovery UX | Cloud dependency, service/model regressions, complex storage/privacy controls |
| Apple Dictation/Voice Control | OS-native insertion and offline baseline | Less product-specific cleanup; quality and locale vary |
| Superwhisper | Broad local model choice, local cleanup, CLI/MCP | Model/device complexity; an independent [review](https://tldv.io/blog/superwhisper-review/) reported semantic inversion and a recoverable 25-minute failure; reviewer has a commercial conflict |
| Spokenly | Free local/BYOK model, Local Only claim, iOS keyboard | [Version history](https://apps.apple.com/us/app/spokenly-audio-to-text-ai-app/id6740315592) itself records cutoff, duplication/loss, crash-recovery, and accessibility fixes |
| VoiceInk | Local models, modes, vocabulary, local refinement | Mac [release train](https://github.com/Beingpax/VoiceInk/releases) and iOS App Store product/version must not be conflated |
| Aqua Voice | Strong cloud speed/technical-term positioning and semantic edit | [FAQ](https://aquavoice.com/info/faq) says cloud-only; context and Full Access create privacy tradeoffs |
| Willow | Recognition and keyboard workflow | Current offline marketing conflicts with older [cloud-processing privacy help](https://help.willowvoice.com/en/articles/12854269-how-willow-protects-your-data-and-privacy); verify by network-block test |
| Google AI Edge Eloquent | Free local Gemma transcription/cleanup and Voice Edit | No mature iPhone keyboard; 12B cleanup must be measured on M1 Pro/16 GB; see [Google's announcement](https://developers.googleblog.com/en/bringing-gemma-4-12b-to-your-laptop-unlocking-local-agentic-workflows-with-google-ai-edge/) |

## Approved product decisions

The interview produced these locked decisions:

- Personal, single-user, English-only Mac+iPhone product; no public launch.
- Everyday cross-app writing is the primary workload; speed and reduced typing are the main benefits.
- Conservative automatic cleanup with a semantic gate; uncertain output falls back to raw.
- Final text only; reliable 20-minute cap; 14-day local audio playback; encrypted 30-day transcript history with pin/export.
- General profile first. Anthony creates additional profiles; Mac can map per app, iPhone remembers a manual quick picker.
- Bounded, local, visible nearby-field context; no Screen OCR; secure fields and denylisted apps excluded.
- Mac gets a temporary nonactivating recording pill, rebindable key/mouse triggers, hold/toggle, input route, elapsed/cap, Stop, and Cancel.
- Full Voice Edit before the trial: saved transforms/examples, diff, Accept/Undo/Copy/Retry, local-only automatic application.
- Anthropic and OpenAI BYOK are explicit, previewed, confirmed egress only; keys live in Keychain; cloud never auto-runs.
- Personalization syncs as an encrypted local replica over Tailscale. Mac is authoritative; no iCloud and no history/audio sync.
- Touch ID/Face ID/device passcode app lock with a short re-lock timer.
- Corrections preserve immutable raw and corrected variants. Automatic learning is restricted to a short, visible post-insertion window and ignores secure, denylisted, or unrelated edits.
- Free weekly iPhone signing remains accepted. Expiry must be automated and honestly surfaced; the hardened web phone is disabled by default and emergency-only.
- Existing personal voice fixtures remain in the private Git repository by Anthony's explicit exception. The new 100-utterance benchmark corpus is encrypted and local only.

## Acceptance experiments

1. **Model bakeoff:** Apple SpeechAnalyzer, current Parakeet candidates, Whisper candidates, and the present engine on M1 Pro/16 GB plus representative iPhones. Capture cold/warm latency, real-time factor, peak memory, model reclaim, battery/thermal behavior, and unsupported-device fallback.
2. **Semantic corpus:** at least 100 utterances covering names, dollar amounts, dates, negation, URLs, code/tool names, lists, self-corrections, quiet/numeric starts, noise, AirPods, built-in microphone, fan/car/background speech, and 20-minute continuity.
3. **Durability faults:** kill the daemon/app/keyboard at every state; test sleep, lock, network loss, full disk, corrupt database, stale lease, duplicate request, late response, and expired signing. No recording may require re-speaking after the app accepted it.
4. **Insertion matrix:** AppKit, browser, Electron, Slack/messages, rich text, terminals, non-QWERTY, changed focus, clipboard managers, secure/phone fields, VoiceOver, keyboard-only, switch/foot-pedal compatibility.
5. **Privacy proof:** owner-only permissions, FileVault/Data Protection checks, encrypted database/audio/spools/backups, airplane-mode and packet capture per engine, BYOK confirmation audit, deletion/WAL/temp/crash-artifact scan, and restore test.

## Trial and release gate

Personal Flow may replace Wispr only after:

- the 18-section relaunch plan is complete and independently reviewed;
- four-system bakeoff evidence exists for Personal Flow, Wispr, Apple native, and Google Eloquent; Superwhisper is added only if Anthony separately approves its install/account/cost and it is actually available, otherwise the release records an explicit unavailable/declined exception;
- 40 ordinary dictations pass — 20 Mac and 20 iPhone — with no lost or misplaced text;
- at least 90% of cleaned dictations are delivered within three seconds in the defined representative set;
- one side-by-side week is good enough that Anthony chooses Personal Flow without sacrificing reliability.

Until then: keep Wispr, do not merge/tag Phase 4 as release-ready, and do not use Personal Flow for confidential or patient data.
