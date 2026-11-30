# AGENTS.md

Instructions for AI coding agents working in `/Users/anthony/Projects/personal-flow`.

## Repository Layout

- `shared/PersonalFlowContracts`: Shared Swift 6.2 package used by both Mac and iPhone (`FlowDatabase`, `KeychainVault`, `OpenAITranscriber`, `AnthropicPolisher`, `TextPipeline`, `EncryptedGistSync`, `DictationCoordinator`, `FlowActivityAttributes`).
- `mac-app`: Native macOS 15+ menu bar app (`PersonalFlowMenuBar`), global hotkey engine (`Fn` / Globe + `Right Option`), `FlowBarPill` Dynamic Island HUD, `AXContextReader`, `Paster` with Backtrack, and the 6-section SwiftUI Hub window.
- `ios`: Xcode project (`PersonalFlow.xcodeproj`) with three targets:
  - `PersonalFlow` (`AppCore`): Flow Session warm background audio host, QR provisioning scanner, History, Quick Notes, Dictionary, Snippets, Styles, Transforms, and Settings.
  - `PersonalFlowKeyboard` (`KeyboardCore`): Full QWERTY keyboard extension with inline dictation, spacebar cursor trackpad, accelerating backspace, `UITextChecker` suggestions, `Tone` picker, and 6-second `Undo` / `Use Raw` chip.
  - `PersonalFlowWidgets`: Dynamic Island Live Activity (`pushType: nil`) and Action Button / Control Center `StartFlowControlWidget`.
- `scripts`: Build, signing, secret provisioning, and verification scripts (`verify.sh`, `smoke.sh`, `precommit.sh`, `build-macapp.sh`, `resign-iphone.sh`, `provision-mac-secrets.sh`, `swift-scratch.sh`).

## Critical Environment & Tooling Rules

1. **SwiftPM `--scratch-path` rule:** Running `swift build` or `swift test` inside `~/Projects` without an external `--scratch-path` triggers a SwiftPM SQLite `disk I/O error`. Always use `--scratch-path /tmp/pf-swiftpm/<target>` (or `scripts/swift-scratch.sh`).
2. **App Extension API safety:** `KeyboardCore`, `ios/Keyboard/`, and `ios/Widgets/` run inside iOS extensions. Never call `UIApplication.shared` in those targets; use SwiftUI `Link(destination:)` or `AppIntent`.
3. **Secrets & Privacy:** Never commit, log, or echo `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, GitHub tokens, AES keys, `.db`, `.sqlite`, `.mobileprovision`, `.p12`, or user recordings.
4. **Mac Side-by-Side Safety:** Never touch port `8823` (`personal-plaud`) and never terminate running Wispr Flow. Use the in-app **Pause Hotkeys** toggle when testing side by side.
5. **Verification Gate:** Run `bash scripts/verify.sh` before pushing. Every Swift test suite, `arm64-apple-ios26.0` cross-build, iOS entry typecheck, and `plutil -lint` must pass `GREEN`.
