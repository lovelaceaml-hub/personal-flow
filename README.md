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

- **ASR (Sub-Second Realtime + Fallback):** Streams live 24 kHz PCM16 audio over OpenAI's GA Realtime transcription WebSocket (`wss://api.openai.com/v1/realtime?intent=transcription` with `gpt-4o-transcribe`) while you hold the mic key, showing live words in the Mac `FlowBar` pill and iPhone keyboard (`~0.75s` post-release). Automatically falls back to the saved local `.wav` via Groq `whisper-large-v3-turbo` (if configured) or OpenAI REST if offline or interrupted.
- **AI Polish & Command Mode:** Smart Clean Instant Bypass pastes crisp sentences in `0 ms` without an extra LLM round-trip; longer or filler-heavy dictations use Anthropic (`claude-haiku-5-5` / `claude-sonnet-4-6`), optional Groq (`llama-3.3-70b-versatile`), or pre-warmed OpenAI (`gpt-4.1-mini` / `gpt-4.1`).
- **Durability & Safety:** Audio is saved to owner-only local storage (`0700`/`0600`) before upload. Immutable `raw` ASR text is preserved alongside `polished` text, guarded by deterministic vocabulary replacement, snippet placeholder shielding, spoken newline conversion, `SemanticGuard`, and `CommandGuard`.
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
