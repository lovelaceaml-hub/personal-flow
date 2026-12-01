# AGENTS.md

Instructions for AI coding agents working in `/Users/anthony/Projects/personal-flow`.

## Repository Layout

- `shared/PersonalFlowContracts`: Shared Swift 6.2 package used by both Mac and iPhone (`FlowDatabase`, `KeychainVault`, `DeepgramRealtimeStreamer`, `OpenAIRealtimeStreamer`, `OpenAITranscriber`, `AnthropicPolisher`, `TextPipeline`, `EncryptedGistSync`, `DictationCoordinator`, `FlowActivityAttributes`).
- `mac-app`: Native macOS 15+ menu bar app (`PersonalFlowMenuBar`), global hotkey engine (`Fn` / Globe + `Right Option`), `FlowBarPill` Dynamic Island HUD with 3-line `LiveCaptionCard`, `AXContextReader`, `Paster` with Backtrack, and the 6-section SwiftUI Hub window.
- `ios`: Xcode project (`PersonalFlow.xcodeproj`) with three targets:
  - `PersonalFlow` (`AppCore`): Companion app for Quick Notes, QR provisioning scanner, History, Dictionary, Snippets, Styles, Transforms, and Settings.
  - `PersonalFlowKeyboard` (`KeyboardCore`): Full QWERTY keyboard extension. On `main` it sends start/stop commands over the App Group to the container app's warm Flow session (one-time "Start Flow" hop). On `spike/keyboard-webmic` it records in the keyboard through `WebMicRecorder`, a hidden WKWebView's `getUserMedia` with an AudioWorklet, which is not yet verified on device. Also spacebar cursor trackpad, accelerating backspace, `UITextChecker` suggestions, `Tone` picker, 4-line live captions, and 6-second `Undo` / `Use Raw` chip.
  - `PersonalFlowWidgets`: Dynamic Island Live Activity (`pushType: nil`) and Action Button / Control Center `StartFlowControlWidget`.
- `scripts`: Build, signing, secret provisioning, and verification scripts (`verify.sh`, `smoke.sh`, `precommit.sh`, `build-macapp.sh`, `resign-iphone.sh`, `provision-mac-secrets.sh`, `swift-scratch.sh`).

## Critical Environment & Tooling Rules

1. **SwiftPM `--scratch-path` rule:** Running `swift build` or `swift test` inside `~/Projects` without an external `--scratch-path` triggers a SwiftPM SQLite `disk I/O error`. Always use `--scratch-path /tmp/pf-swiftpm/<target>` (or `scripts/swift-scratch.sh`).
2. **Swift 6.2 Release `DispatchWorkItem` rule:** Never pass `@MainActor` closures to `DispatchWorkItem(block:)` or `DispatchQueue.main.asyncAfter` in release builds (triggers `_swift_dispatch_block_create` `EXC_BAD_ACCESS`). Always use structured `Task<Void, Never>` with `Task.sleep`.
3. **App Extension API safety:** `KeyboardCore`, `ios/Keyboard/`, and `ios/Widgets/` run inside iOS extensions. Never call `UIApplication.shared` in those targets; use SwiftUI `Link(destination:)` or `AppIntent`.
4. **Secrets & Privacy:** Never commit, log, or echo `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GROQ_API_KEY`, `DEEPGRAM_API_KEY`, GitHub tokens, AES keys, `.db`, `.sqlite`, `.mobileprovision`, `.p12`, or user recordings.
5. **Mac Side-by-Side Safety:** Never touch port `8823` (`personal-plaud`) and never terminate running Wispr Flow. Use the in-app **Pause Hotkeys** toggle when testing side by side.
6. **Keyboard microphone rule:** Never use `AVAudioSession` or `AVAudioEngine` in `PersonalFlowKeyboard`, `KeyboardCore`, `ios/Keyboard/`, or `ios/Widgets/`. iOS refuses them there ("Mic start failed" on device, reverted 2026-11-30), and `scripts/precommit.sh` enforces it. The supported keyboard capture is a hidden WKWebView `getUserMedia` (`WebMicRecorder`, with the AudioWorklet build on `spike/keyboard-webmic`). Its first version was proven on device on 2026-11-30, but the AudioWorklet build is not device-verified yet, so `main` keeps the Start Flow hop until that is recorded in `docs/HANDOFF.md`. All app-side capture still goes through `SessionHost`.
7. **Verification Gate:** Run `bash scripts/verify.sh` before pushing. Every Swift test suite, `arm64-apple-ios26.0` cross-build, iOS entry typecheck, and `plutil -lint` must pass `GREEN`.
