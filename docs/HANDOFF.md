# Personal Flow Handoff

**Last updated:** 2026-11-30  
**Branch:** `main` (`113143c` + doc updates, v2 native Swift cloud architecture)

## Current State

Personal Flow v2 is built, verified, and installed on both Anthony's **MacBook Pro** (`/Applications/Personal Flow.app`) and **iPhone 16 Pro Max** (`Anthony’s iPhone`, `356C05B3-B845-513F-93C2-E07A479C0F9C`).

- **Architecture:** 100% native Swift 6.2 across Mac and iPhone (`shared/PersonalFlowContracts`, `mac-app`, `ios`). Legacy Python/MLX daemon (`daemon/`) and Tailscale proxy scripts are retired.
- **Mac Cutover:** `/Applications/Personal Flow.app` is installed, signed (`KV5DSY76JL`), running, and in macOS Login Items. Wispr Flow is stopped and removed from Login Items (app kept on disk).
- **Live Streaming & Polish Pipeline:**
  - **ASR:** **Deepgram Nova-3** WebSocket streaming (`wss://api.deepgram.com/v1/listen`, verified live at **`81 ms`** post-release), with automatic fallback to OpenAI Realtime (`gpt-4o-transcribe`) and saved-WAV REST (`whisper-large-v3-turbo` / OpenAI).
  - **Polish:** **Groq Turbo** (`qwen/qwen3.8-27b` with `reasoning_effort: "none"`, fallback `openai/gpt-oss-20b`), Anthropic (`claude-haiku-5-5` / `claude-sonnet-5-5` with 404 fallback + 15-min circuit breaker), and OpenAI (`gpt-6-luna` / `gpt-6.1-terra`). Smart Clean `0 ms` instant bypass is active for `auto`, `casual`, and `technical` tones.
  - **Live Captions:** Mac shows a 3-line floating `LiveCaptionCard` above the `FlowBar` pill; iPhone keyboard shows a 4-line live transcript banner.
- **iPhone Keyboard (warm Flow session):** Built against `iPhoneOS26.5.sdk` and installed via `scripts/resign-iphone.sh --force` (profile expires `2026-12-07T20:09:39Z`). The in-keyboard recording attempt (`113143c`) failed on device ("Mic start failed", iOS blocks the mic in keyboard extensions) and was reverted on 2026-11-30. The keyboard again sends commands to `SessionHost`, which now checks the engine's real running state, restarts it after audio interruptions or media resets, and never re-sets the session category while backgrounded (the cause of OSStatus `560557684` / `!int`). If the mic is lost in the background, the keyboard falls back to **Start Flow** with a clear message. Also 2026-11-30: a near-silent recording got an invented sentence pasted (the Deepgram stream said no speech, then the REST fallback with a vocabulary prompt made up text). Fixes: no REST fallback after a streamed `no_speech`; `SessionHost` pastes nothing when the recording's peak is below 0.01 or under 0.3 s; the tap is rebuilt on route changes (a stale tap records silence, which also left live captions empty). Later the same day: dictionary names (Anthony Lovelace, OptimuMedicine, Ahnsahnghong, emails) were being written into dictations because the whole dictionary went to the OpenAI transcriber prompt and the polisher. Now OpenAI transcribers get no term list (Deepgram keeps keyterm boosting, emails excluded), the polisher only sees terms the transcript already contains, and any polish that adds a dictionary name is rejected (`inserted_terms`) in favor of what was said. Tests: `VocabularyLeakTests`.
- **Secrets & Sync:** `OPENAI_API_KEY`, `GROQ_API_KEY`, `DEEPGRAM_API_KEY`, GitHub token, Secret Gist ID, and 256-bit AES key are provisioned in Keychain (`com.anthony.personalflow.cloud`), with encrypted `personal-flow-vault.json` Gist sync and 1-scan QR transfer to iPhone. One-shot `pending-keys.json` import in `AppController` cleanly ingests staged keys on launch without Keychain ACL popups.
- **Key Fixes Landed (2026-11-30):**
  - Replaced all `DispatchWorkItem` timers with structured `Task<Void, Never>` (`73ec825`, fixed Swift 6.2 release `EXC_BAD_ACCESS` on `Fn`).
  - Fixed case-insensitive APFS self-deletion in `DictationCoordinator.persistAudioToDatabaseFolder` (`11f0361`).
  - Soft-deleted imported Wispr referral snippet and hardened `TextPipeline.vocabularyHint` against URLs, multi-line entries, and long phrases (`9317642`).
  - Added Deepgram Nova-3 streaming, Groq-first `qwen/qwen3.8-27b` (`reasoning_effort: "none"`), Anthropic 404 fallback + 15-min circuit breaker, and `0 ms` Smart Clean bypass for `casual`/`technical` (`aa5f905`, `9fad8d7`, `762f1f5`, `2c14a02`).
  - Fixed iOS background `AVAudioSession` `OSStatus 560557684` (`6be9846`) then reverted the in-keyboard recording (`113143c`) and added warm-engine recovery.
- **7-Day iPhone Re-Signer:** `com.anthony.personal-flow-signer` LaunchAgent is loaded and pointing at `/Users/anthony/Automation/launchers/Personal Flow iPhone Signer` (runs twice daily at 10:15 and 20:15).

## Verification Summary

- `bash scripts/verify.sh`: `cumulative verification: GREEN`
  - `shared/PersonalFlowContracts`: 44/44 tests passing
  - `mac-app`: 134/134 tests passing
  - `ios/KeyboardCore`: 78/78 tests passing
  - `ios/AppCore`: 14/14 tests passing
  - `arm64-apple-ios26.0` cross-builds, target typechecks, extension API safety (`no UIApplication.shared`), `plutil -lint`, and `/Applications/Personal Flow.app` codesign valid
- `bash scripts/build-macapp.sh`: release build signed, installed, and running
- `bash scripts/resign-iphone.sh --force`: full 3-target `.xcodeproj` build (`PersonalFlow`, `PersonalFlowKeyboard`, `PersonalFlowWidgets`) installed onto `Anthony’s iPhone`

## Remaining User / Next-Session Checks

1. On iPhone, tap **Start Flow** in the app (or the keyboard's Start Flow chip), swipe back to Messages or Notes, and dictate with the keyboard mic. Confirm no `!int` / Mic start failed.
2. Confirm live Groq `qwen/qwen3.8-27b` (`reasoning_effort: "none"`) polish latency in `~/.personal-flow/personal-flow.db` (`history_items`) on a multi-sentence dictation.
