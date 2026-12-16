# Personal Flow

Personal Flow is a private Swift dictation and text rewriting app for Anthony's Mac and iPhone. The Mac app supports hotkey dictation and selection rewriting. The iPhone includes a swipe-to-type keyboard with offline emoji suggestions, emoji search and in-keyboard dictation and a companion app for Quick Notes and settings.

- [Setup](docs/SETUP-GUIDE.md)
- [User manual](docs/USER-MANUAL.md)
- [Release checks](docs/CHECKLISTS.md)
- [Handoff and provider status](docs/HANDOFF.md)
- [Project maintenance](AGENTS.md)

## Current personal release

The iPhone runs 3.0 build 16 and the Mac runs 2.1 build 9. See the [release record](docs/HANDOFF.md) for the tested revisions and device checks. Both apps are installed directly on the paired devices. The [release checklist](docs/CHECKLISTS.md) covers signing, recovery and cleanup.

## Code

| Area | Source |
| --- | --- |
| Mac menu bar, hotkeys, accessibility, and clipboard | [mac-app](mac-app/Package.swift) |
| Companion app and native microphone recording | [AppCore](ios/AppCore/Package.swift) |
| iPhone keyboard, offline swipe decoding, emoji, and WebKit recording | [KeyboardCore](ios/KeyboardCore/Package.swift) |
| Storage, encrypted sync, transcription, and text processing | [PersonalFlowContracts](shared/PersonalFlowContracts/Package.swift) |

Deepgram provides live transcription when configured. OpenAI Realtime is available when Deepgram is unconfigured. Failed streams can use the saved audio with Groq or OpenAI. Common swipe words are recognized on the device. Dictation audio goes to the configured transcription provider, and shared app data is encrypted before GitHub Gist sync. Provider credentials stay in Keychain.

## Build and verify

```bash
bash scripts/verify.sh                     # Swift tests, linked iPhone app and extensions, and configuration checks
bash scripts/build-macapp.sh --build-only  # Build and sign a Mac bundle for inspection
bash scripts/build-macapp.sh               # Install and launch the signed Mac app
bash scripts/resign-iphone.sh --force      # Build, verify signing, and install on the paired iPhone
```
