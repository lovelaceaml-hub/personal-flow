# Personal Flow handoff

Updated December 15, 2026.

## Current build

Personal Flow 2.1 (build 3) includes the offline swipe keyboard from [PR #8](https://github.com/lovelaceaml-hub/personal-flow/pull/8). It reuses a per-gesture distance buffer, calculates statistics without loading whole transcripts for counted rows, and wakes socket callers when a send completes. A failed provider stream stops taking audio. OpenAI streaming uses one deadline for the finish sequence.

Mac Quick Notes enter hands-free mode directly. Retrying keeps the note destination and the original duration. The iPhone app suspends the idle timer during capture and releases a microphone opened just for that recording. The keyboard refreshes shared credentials when it appears. Sync now rejects missing and incomplete vault responses and strips local audio paths during pairing and import.

See the [release checks](CHECKLISTS.md) for verification and [setup guide](SETUP-GUIDE.md) for renewal behavior.

The keyboard records through `WebMicRecorder` and its WebKit AudioWorklet. A November 30 device run captured 72.1 seconds of a 72.5-second read-aloud passage. That run established long-capture coverage on the November build. The companion app uses `SessionHost` and releases an audio session opened only for a Quick Note when the note ends.

For audio diagnostics, check the App Group’s `Library/Caches/webmic-stats.json` for coverage, chunk gaps, mutes, and silence gates. Run `bash scripts/verify.sh --simulator UDID` on a dedicated test simulator. Its DEBUG launch runs the recorder with a synthetic tone and checks the resulting `Documents/webmic-selftest.json` without opening the normal app session. The historical phase notes and benchmarks are available in Git and [PLAN.md](../PLAN.md).

## Audit outcomes

Four Opus reviews covered Mac interaction, iOS and keyboard, shared processing and storage, and release tooling. Astra independently reviewed the changes for regressions. The fixes preserve Mac history audio, keep modifier shortcuts out of dictation, complete saved transforms, enforce cursor revisions for deferred keyboard edits, and preserve tombstones during retries. Quick Notes and their history now commit together. Sync applies only newer remote rows and compares snapshots at the timestamp precision it writes. The retired HTTP fixtures and duplicate provisioning utility are available in Git history.

## December 15 release verification

[Release check for build 3](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49627280206) passed 277 tests on the macOS 26 runner with Xcode 26.6. The WebKit simulator test recorded 21.26 seconds of a synthetic tone, finalized in 8 ms, verified the WAV header and passed cancel and restart. The signed apps use the matching CI artifacts and local Apple Development credentials. Both devices reported version 2.1 build 3.

The Mac logged hotkey readiness and a configured transcription provider. Its sync timestamp advanced and the SQLite integrity check passed. The desktop automation tool timed out trying to attach to the menu bar app. Physical microphone, host app paste, and live provider latency still need the [device checks](CHECKLISTS.md).

The iPhone reported the expected build. iOS denied launch with a signing, entitlement or developer trust error. The app and both extensions passed strict signature checks and their entitlements, signing identity and profiles matched the local Xcode build. Try opening the app on the phone and follow the [trust instructions](SETUP-GUIDE.md) if prompted. A device installation alone does not verify keyboard operation.

### Local performance checks

Two paired rounds on this Mac used optimized binaries under the same background scheduling policy. Each round took the median of nine measurements. The reported values average the two medians. The synthetic database had 5,000 completed dictations with 60 words each. The swipe checks used the same 16 traces repeated ten times per measurement. Result counts matched. These measurements exclude actual speech handling and provider response times.

| Operation | Previous build source | 2.1 |
| --- | ---: | ---: |
| Calculate statistics for 5,000 records | 3,650 ms | 241 ms |
| Match one swipe | 6.27 ms | 0.79 ms |

The signing script also passed offline fixture checks for skipping a fresh profile, detecting an unchanged expiry, confirming an extended expiry, handling an expired phone offline, refusing the wrong phone, rejecting a mismatched version, forcing an install, and running in build-only mode. The next automatic renewal still needs confirmation.

## Provider maintenance

- OpenAI file transcription uses `gpt-transcribe` for the existing default configuration. The request sends `languages[]` and reads the JSON transcript. Custom file models keep their configured value. [OpenAI file transcription](https://developers.openai.com/api/docs/guides/speech-to-text)
- The OpenAI Realtime fallback still uses `gpt-4o-transcribe`, which retires on February 26, 2027. The successor uses explicit commits and changes live audio handling and pricing. Test quiet short phrases, long capture, silence, reconnects, and the saved-file fallback before moving the default. [OpenAI Realtime transcription](https://developers.openai.com/api/docs/guides/realtime-transcription)
- A successful Deepgram stream stays with Deepgram. Groq saved-audio failures can route to OpenAI if configured, while cancellation and confirmed silence stop processing. The OpenAI command retry uses `gpt-6-luna` if `gpt-6.1-terra` is unavailable. Saved legacy text model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
