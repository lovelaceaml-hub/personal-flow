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

- **ASR:** OpenAI Audio Transcriptions API (`gpt-4o-transcribe`), primed with your Personal Dictionary and active app/field context.
- **AI Polish & Command Mode:** Anthropic Messages API (`claude-haiku-4-5` for dictation cleanup, `claude-sonnet-4-6` for Command Mode & Saved Transforms), with automatic failover to OpenAI (`gpt-4.1-mini` and `gpt-4.1`) whenever Anthropic is unconfigured, rate-limited, or returns 5xx.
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
