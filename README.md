# Personal Flow

Anthony's own dictation app for Mac and iPhone. Speak, and clean text appears where you are typing. The Mac app works by hotkey and can rewrite selected text. The iPhone has a keyboard with dictation, swipe typing and emoji, and an app for quick notes, meetings and settings.

| To | Read |
| --- | --- |
| Set it up | [Setup guide](docs/SETUP-GUIDE.md) |
| Use it | [User manual](docs/USER-MANUAL.md), then [writing, lists and meetings](docs/WRITING-AND-MEETINGS.md) |
| Fix a lost phone, key or database | [Recovery](docs/RECOVERY.md) |
| See what is installed | [Handoff](docs/HANDOFF.md) |
| Test and release it | [Release checks](docs/CHECKLISTS.md) |
| Know why it looks this way | [Design](docs/DESIGN.md) |
| See the plan and what waits for Anthony | [Status page](docs/intelligence/README.md) and [small ideas](docs/BACKLOG.md) |
| See what runs by itself, and what it costs | [Governance](docs/intelligence/GOVERNANCE.md) |
| Know how the keyboard corrects typing | [Typing correction](docs/TYPING.md) |
| Change the code | [AGENTS.md](AGENTS.md) and the [project map](docs/intelligence/world-model.md) |

## Where the words go

Audio is saved on the device first. With a Deepgram key and live transcription switched on, it also goes to Deepgram while you speak, for live words. Otherwise, or if the live stream fails, the saved audio goes to Groq, OpenAI or Deepgram after you stop. A meeting is sent only after you stop, unless you turn on **Transcript while recording** on the iPhone. Typing and swiping are recognized on the phone. Notes, words and recent dictations are encrypted before they sync through a private GitHub gist. Provider keys stay in Keychain.

## Build and check

```bash
bash scripts/verify.sh --portable          # Checks that need no Apple tools
bash scripts/verify.sh                     # The full check. GitHub runs it on each pull request with code changes
bash scripts/build-macapp.sh --build-only  # Build and sign a Mac app to look at
bash scripts/build-macapp.sh               # Install and open the signed Mac app
bash scripts/resign-iphone.sh --force      # Build, check the signing and install on the paired iPhone
```
