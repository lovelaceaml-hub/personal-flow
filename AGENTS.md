# AGENTS.md

Shared defaults: `~/.claude/INSTRUCTIONS.md`

Instructions for AI coding agents working in `/Users/anthony/Projects/personal-flow`.

## Repository Layout

- `shared/PersonalFlowContracts`: Shared Swift 6.2 package used by both Mac and iPhone (`FlowDatabase`, `KeychainVault`, `DeepgramRealtimeStreamer`, `OpenAIRealtimeStreamer`, `OpenAITranscriber`, `AnthropicPolisher`, `TextPipeline`, `EncryptedGistSync`, `DictationCoordinator`, `FlowActivityAttributes`).
- `mac-app`: Native macOS 15+ menu bar app (`PersonalFlowMenuBar`), global hotkey engine (`Fn` / Globe + `Right Option`), `FlowBarPill` Dynamic Island HUD with 3-line `LiveCaptionCard`, `AXContextReader`, `Paster` with Backtrack, and the 6-section SwiftUI Hub window.
- `ios`: Xcode project (`PersonalFlow.xcodeproj`) with three targets:
  - `PersonalFlow` (`AppCore`): Companion app for Quick Notes, QR provisioning scanner, History, Dictionary, Snippets, Styles, Transforms, and Settings.
  - `PersonalFlowKeyboard` (`KeyboardCore`): Full QWERTY keyboard extension. It records in the keyboard through `WebMicRecorder`, a hidden WKWebView's `getUserMedia` with an AudioWorklet (device-verified 2026-11-30, merged in PR #7), with no app switch. Also spacebar cursor trackpad, accelerating backspace, `UITextChecker` suggestions, `Tone` picker, 4-line live captions, and 6-second `Undo` / `Use Raw` chip.
  - `PersonalFlowWidgets`: Dynamic Island Live Activity (`pushType: nil`) and Action Button / Control Center `StartFlowControlWidget`.
- `scripts`: Build, signing, secret provisioning, and verification scripts (`verify.sh`, `smoke.sh`, `precommit.sh`, `build-macapp.sh`, `resign-iphone.sh`, `provision-mac-secrets.sh`, `swift-scratch.sh`).

## Environment & Tooling Notes

1. **SwiftPM `--scratch-path`:** Running `swift build` or `swift test` inside `~/Projects` without an external `--scratch-path` triggers a SwiftPM SQLite `disk I/O error`. Use `--scratch-path /tmp/pf-swiftpm/<target>` (or `scripts/swift-scratch.sh`).
2. **Swift 6.2 Release timers:** Use structured `Task<Void, Never>` with `Task.sleep` instead of passing `@MainActor` closures to `DispatchWorkItem(block:)` or `DispatchQueue.main.asyncAfter` (which triggers `_swift_dispatch_block_create` `EXC_BAD_ACCESS` in release builds).
3. **App Extension APIs:** `KeyboardCore`, `ios/Keyboard/`, and `ios/Widgets/` run inside iOS extensions; use SwiftUI `Link(destination:)` or `AppIntent` rather than `UIApplication.shared`.
4. **Secrets & Privacy:** Keep `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GROQ_API_KEY`, `DEEPGRAM_API_KEY`, GitHub tokens, AES keys, `.db`, `.sqlite`, `.mobileprovision`, `.p12`, and user recordings out of commits and logs.
5. **Mac Side-by-Side:** Port `8823` belongs to `personal-plaud`, and Wispr Flow may be running alongside. Use the in-app **Pause Hotkeys** toggle when testing side by side.
6. **Keyboard microphone capture:** In `PersonalFlowKeyboard`, `KeyboardCore`, `ios/Keyboard/`, and `ios/Widgets/`, use the hidden WKWebView `getUserMedia` path (`WebMicRecorder` + `WebMicScripts`, device-verified on 2026-11-30) rather than `AVAudioSession` or `AVAudioEngine` (iOS returns "Mic start failed" for those in keyboard extensions, checked by `scripts/precommit.sh`). Test it end to end with the DEBUG in-app self-test (`-pfWebMicSelfTest` launch flag on the simulator), since XCTest does not attach to the simulator on this Mac. App-side capture (Quick Notes) goes through `SessionHost`.
7. **Verification:** Run `bash scripts/verify.sh` to check the Swift test suites, `arm64-apple-ios26.0` cross-build, iOS entry typecheck, and `plutil -lint`.
