# Personal Flow

Personal Flow is a private Swift dictation and text rewriting app for Anthony's Mac and iPhone. The Mac app supports hotkey dictation and selection rewriting. The iPhone includes a swipe-to-type keyboard with offline emoji suggestions, emoji search and in-keyboard dictation and a companion app for Quick Notes and settings.

- [Setup](docs/SETUP-GUIDE.md)
- [User manual](docs/USER-MANUAL.md)
- [Release checks](docs/CHECKLISTS.md)
- [Installed versions and provider status](docs/HANDOFF.md)
- [Design decisions](docs/DESIGN.md)
- [Status, plan and open choices](docs/intelligence/README.md)
- [Jobs, measurements and reviews](docs/intelligence/GOVERNANCE.md)
- [Recovery](docs/RECOVERY.md)
- [Backlog](docs/BACKLOG.md)
- [Project maintenance](AGENTS.md)

## Code

| Area | Source |
| --- | --- |
| Mac menu bar, hotkeys, accessibility, and clipboard | [mac-app](mac-app/Package.swift) |
| Companion app and native microphone recording | [AppCore](ios/AppCore/Package.swift) |
| iPhone keyboard, offline swipe decoding, emoji, and WebKit recording | [KeyboardCore](ios/KeyboardCore/Package.swift) |
| Cloudflare relay for the separate family phone | [family/worker](family/worker/worker.mjs) |
| Storage, encrypted sync, transcription, and text processing | [PersonalFlowContracts](shared/PersonalFlowContracts/Package.swift) |

Deepgram provides live transcription when configured, and OpenAI Realtime when it is not. A failed stream falls back to the saved audio with Groq, OpenAI or Deepgram. Common swipe words are recognized on the device. Dictation audio goes to the configured transcription provider, and shared app data is encrypted before GitHub Gist sync. Provider credentials stay in Keychain.

## Build and verify

```bash
bash scripts/verify.sh --portable          # Checks that need no Apple tools
bash scripts/verify.sh                     # The full check. GitHub runs it on each pull request with code changes
bash scripts/build-macapp.sh --build-only  # Build and sign a Mac bundle for inspection
bash scripts/build-macapp.sh               # Install and launch the signed Mac app
bash scripts/resign-iphone.sh --force      # Build, verify signing, and install on the paired iPhone
```
