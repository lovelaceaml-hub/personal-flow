# Personal Flow

Private, native Swift 6.2 voice dictation and AI text rewriting for Anthony's MacBook Pro and iPhone, built as a full-featured personal replacement for Wispr Flow.

## Quick Links

- [AGENTS.md](AGENTS.md)
- [Handoff](docs/HANDOFF.md)
- [Setup Guide](docs/SETUP-GUIDE.md)
- [User Manual](docs/USER-MANUAL.md)
- [Shared Swift Engine](shared/PersonalFlowContracts/Package.swift)
- [Mac App](mac-app/Package.swift)
- [iOS Project](ios/PersonalFlow.xcodeproj/project.pbxproj)

## Architecture (v2 Native Cloud)

Personal Flow runs 100% natively in Swift 6.2 with zero background Python servers, zero local MLX model caches, and zero Tailscale tunnels:

- **ASR (Sub-100ms Live Streaming + Fallback):** Streams live 16 kHz PCM16 audio over **Deepgram Nova-3** WebSocket (`wss://api.deepgram.com/v1/listen`, `~81 ms` verified post-release) when a Deepgram key is configured, falling back to OpenAI's GA Realtime WebSocket (`wss://api.openai.com/v1/realtime?intent=transcription` with `gpt-4o-transcribe`) and saved-WAV REST (`whisper-large-v3-turbo` on Groq or OpenAI) if offline or interrupted. Live multi-line captions render in the Mac `LiveCaptionCard` above the `FlowBar` pill and in the iPhone keyboard.
- **AI Polish & Command Mode:** Smart Clean Instant Bypass pastes crisp sentences in `0 ms` across `auto`, `casual`, and `technical` tones without an LLM round-trip; longer or filler-heavy dictations use **Groq Turbo** (`qwen/qwen3.8-27b` with `reasoning_effort: "none"`, fallback `openai/gpt-oss-20b`), Anthropic (`claude-haiku-5-5` / `claude-sonnet-5-5` with 404 fallback and 15-minute circuit breaker), or OpenAI (`gpt-6-luna` / `gpt-6.1-terra`).
- **iPhone Keyboard:** iOS does not let keyboard extensions use `AVAudioSession`. On `spike/keyboard-webmic`, `PersonalFlowKeyboard` records through a hidden WKWebView's `getUserMedia` (`WebMicRecorder`, an AudioWorklet build) and streams to Deepgram with no app switch. That path is not yet device-verified for the AudioWorklet build. On `main`, tap **Start Flow** once (the app keeps a background audio session for up to an hour), and the keyboard starts and stops recording in the app over the App Group. In both designs the app restarts its mic after calls or other audio interruptions.
- **Durability & Safety:** Audio is saved to owner-only local storage (`0700`/`0600`) before upload. Immutable `raw` ASR text is preserved alongside `polished` text, guarded by deterministic vocabulary replacement, snippet placeholder shielding, spoken newline/formatting conversion, `SemanticGuard`, and `CommandGuard`.
- **Cross-Device Sync:** Single Secret GitHub Gist (`personal-flow-vault.json`) encrypted client-side with `CryptoKit` AES-256-GCM. API keys and the Gist AES key stay strictly in Keychain (`com.anthony.personalflow.cloud`) and transfer to iPhone via a 1-scan QR code in Mac Settings.

## Build & Verify

```bash
# Run all 4 Swift test suites, iOS arm64 cross-builds, target typechecks, and plist lint
bash scripts/verify.sh

# Build, sign, install, and launch /Applications/Personal Flow.app
bash scripts/build-macapp.sh

# Build, sign, and install Personal Flow onto paired iPhone (Free Personal Team)
bash scripts/resign-iphone.sh --force
```
