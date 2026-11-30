# Personal Flow Handoff

**Last updated:** 2026-11-30  
**Branch:** `main` (v2 native Swift cloud architecture)

## Current State

Personal Flow v2 is built, verified, and installed on the MacBook Pro as `/Applications/Personal Flow.app`.

- **Architecture:** 100% native Swift 6.2 across Mac and iPhone (`shared/PersonalFlowContracts`, `mac-app`, `ios`). The legacy Python/MLX daemon (`daemon/`) and Tailscale proxy scripts have been retired.
- **Mac Cutover:** `/Applications/Personal Flow.app` is installed, signed, running, and added to macOS Login Items. Wispr Flow has been stopped and removed from macOS Login Items (with `/Applications/Wispr Flow.app` kept intact so cutover is reversible).
- **Daily-Impact Upgrades & Collaborative Review Refinements:** Added inline spoken formatting commands (`"scratch that"`, `"bullet point"`, `"question mark"`, `"exclamation point"`), `EditLearnWatcher` auto-learn toast on Mac, subtle `SoundCuePlayer` start/stop/paste chimes, and Menu Bar Quick Switcher (`Active Tone`, `Sound Cues`, `Sync Now`). Completed a two-round collaborative audit by Claude Fable 5 and GPT-6.2 Astra and applied all agreed P0–P3 fixes (update-then-add Keychain writes, ordered `AsyncStream` PCM streaming, `stream_incomplete` + `isTruncated` guards, verified-prefix iOS Undo/Use Raw, per-command iOS spooling, `SyncGate` serialization + content-equality Gist diffing, single Quick Note ownership, and strict `precommit.sh` iOS gating).
- **Secrets & Sync:** `OPENAI_API_KEY`, GitHub token, Secret Gist ID, and 256-bit AES key are provisioned in macOS Keychain (`com.anthony.personalflow.cloud`), and the encrypted `personal-flow-vault.json` Gist is initialized. `AnthropicPolisher` defaults to `claude-haiku-5-5` (dictation) and `claude-sonnet-4-6` (Command Mode), and automatically routes through OpenAI failover (`gpt-4.1-mini` / `gpt-4.1`) until an Anthropic API key is added in Settings.
- **Smart Defaults & Learning:** Pre-seeded 13 built-in per-app tone mappings (Messages/Slack/WhatsApp/Discord -> Casual, Mail/Outlook -> Email, Teams -> Work, Cursor/Xcode/VS Code/Terminal/iTerm2/Warp -> Technical) and added 1-tap word-chip **Teach Dictionary** sheets in History on both Mac and iPhone.
- **7-Day iPhone Re-Signer:** `com.anthony.personal-flow-signer` LaunchAgent is loaded and pointing at `/Users/anthony/Automation/launchers/Personal Flow iPhone Signer` (runs twice daily at 10:15 and 20:15, skips when 72+ hours remain, and alerts under 48 hours).

## Verification Summary

- `shared/PersonalFlowContracts`: 34/34 tests passing (including `PCMResampler`, `OpenAIRealtimeStreamer`, `SmartClean` bypass, and `QRProvisioningPayload` tests)
- `mac-app`: 134/134 tests passing
- `ios/KeyboardCore`: 78/78 tests passing
- `ios/AppCore`: 14/14 tests passing
- `arm64-apple-ios26.0` cross-builds (`PersonalFlowContracts`, `KeyboardCore`, `AppCore`), target typechecks, and full 3-target `.xcodeproj` build (`PersonalFlow`, `PersonalFlowKeyboard`, `PersonalFlowWidgets`) against `iPhoneOS26.5.sdk` (iOS 26.5 runtime installed in Xcode): passed (`** BUILD SUCCEEDED **`) with zero extension-API violations
- Imported 25 Personal Dictionary entries from Wispr Flow (`scripts/import-wispr-dictionary.py`, read-only) and set `AppleFnUsageType = 0` so holding `Fn` never triggers Emoji
- Live Realtime streaming benchmark: `SYNTHETIC-short.wav` completed in `785` ms post-release (`780` ms streaming ASR + `0` ms Smart Clean bypass); `SYNTHETIC-medium.wav` completed in `1847` ms post-release (`741` ms streaming ASR + `1093` ms pre-warmed `gpt-4.1-mini`)
- Live iPhone device install: Xcode iOS 26.5 runtime is installed and ready; awaiting unlocked `Anthony's iPhone` on Wi-Fi or USB for 1-click install via **Refresh iPhone Now**

## Remaining User Actions

1. Optional: Paste `ANTHROPIC_API_KEY` in Personal Flow Settings if you want Claude Haiku 4.5 / Sonnet 4.6 instead of the active OpenAI failover.
2. Install the iOS 26.5 platform component in Xcode (`Xcode > Settings > Components` or `xcodebuild -downloadPlatform iOS`).
3. Unlock `Anthony's iPhone` on Wi-Fi or USB, then click **Refresh iPhone Now** in Mac Settings (or run `bash scripts/resign-iphone.sh --force`).
4. Open Personal Flow on iPhone, scan the setup QR code from Mac Settings, and enable **Personal Flow Keyboard** with **Allow Full Access** in iOS Settings.
