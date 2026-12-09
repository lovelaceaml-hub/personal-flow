# Personal Flow handoff

Updated December 9, 2026.

## Current build

[PR #8](https://github.com/lovelaceaml-hub/personal-flow/pull/8) contains the offline English swipe keyboard, dictation panel refinements, and repository maintenance. See the [release checks](CHECKLISTS.md) for hardware verification and the [setup guide](SETUP-GUIDE.md) for daily installation.

The keyboard records through `WebMicRecorder` and its WebKit AudioWorklet. A November 30 device run captured 72.1 seconds of a 72.5-second read-aloud passage. That run established long-capture coverage on the November build. The companion app uses `SessionHost` and releases an audio session opened only for a Quick Note when the note ends.

For audio diagnostics, check the App Group’s `Library/Caches/webmic-stats.json` for coverage, chunk gaps, mutes, and silence gates. Run `bash scripts/verify.sh --simulator UDID` on a dedicated test simulator. Its DEBUG launch runs the recorder with a synthetic tone and checks the resulting `Documents/webmic-selftest.json` without opening the normal app session. The historical phase notes and benchmarks are available in Git and [PLAN.md](../PLAN.md).

## Audit outcomes

Four Opus reviews covered Mac interaction, iOS and keyboard, shared processing and storage, and release tooling. Astra independently reviewed the changes for regressions. The fixes preserve Mac history audio, keep modifier shortcuts out of dictation, complete saved transforms, enforce cursor revisions for deferred keyboard edits, and preserve tombstones during retries. Quick Notes and their history now commit together. Sync applies only newer remote rows and compares snapshots at the timestamp precision it writes. The retired HTTP fixtures and duplicate provisioning utility are available in Git history.

The linked iPhone build and offline simulator recorder test cover the bundled app. A physical iPhone still needs the launch and keyboard-host checks in the [release checklist](CHECKLISTS.md). The latest signed candidate installed as build 2, and iOS denied the remote launch. Establish the development profile’s trust on the phone if iOS prompts.

## Provider maintenance

- OpenAI file transcription uses `gpt-transcribe` for the existing default configuration. The request sends `languages[]` and reads the JSON transcript. Custom file models keep their configured value. [OpenAI file transcription](https://developers.openai.com/api/docs/guides/speech-to-text)
- The OpenAI Realtime fallback still uses `gpt-4o-transcribe`, which retires on February 26, 2027. The successor uses explicit commits and changes live audio handling and pricing. Test quiet short phrases, long capture, silence, reconnects, and the saved-file fallback before moving the default. [OpenAI Realtime transcription](https://developers.openai.com/api/docs/guides/realtime-transcription)
- A successful Deepgram stream stays with Deepgram. Groq saved-audio failures can route to OpenAI if configured, while cancellation and confirmed silence stop processing. The OpenAI command retry uses `gpt-6-luna` if `gpt-6.1-terra` is unavailable. Saved legacy text model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
