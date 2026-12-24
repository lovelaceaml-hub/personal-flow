# AGENTS.md

Shared defaults: `~/.claude/INSTRUCTIONS.md` on the Mac. A session without that file reads the two texts it points to:

- [Cloud-first operations](https://github.com/lovelaceaml-hub/projects-index/blob/main/docs/CLOUD-FIRST-OPERATIONS.md): where work runs, storage, privacy, cost and cleaning up.
- [Personal intelligence](https://github.com/lovelaceaml-hub/projects-index/blob/main/docs/PERSONAL-INTELLIGENCE.md): how to think, check and report.

How this project follows them, what runs by itself and how reviews run: [GOVERNANCE.md](docs/intelligence/GOVERNANCE.md). If you cannot open the two texts, say so.

Project instructions for Personal Flow, including linked Git worktrees.

## Repository Layout

- `shared/PersonalFlowContracts`: Shared Swift package used by Mac and iPhone. `DictationCoordinator` owns capture processing and provider selection. The package also contains storage, sync, and extension contracts.
- `mac-app`: Native macOS 15+ menu bar app (`PersonalFlowMenuBar`), global hotkey engine (`Fn` / Globe + `Right Option`), `FlowBarPill` Dynamic Island HUD with 3-line `LiveCaptionCard`, `AXContextReader`, `Paster` with Backtrack, and the SwiftUI window with five places (Home, Records, Library, Insights, Settings).
- `ios`: Xcode project (`PersonalFlow.xcodeproj`) with three targets:
  - `PersonalFlow` (`AppCore`): Companion app with the same five places, Quick Notes and the setup code scanner.
  - `PersonalFlowKeyboard` (`KeyboardCore`): Full QWERTY keyboard extension. It records in the keyboard through `WebMicRecorder`, a hidden WKWebView's `getUserMedia` with an AudioWorklet (device-verified 2026-11-30, merged in PR #7), with no app switch. Also offline swipe typing, an on-demand emoji picker, spacebar cursor trackpad, accelerating backspace, `UITextChecker` suggestions, style picker, 4-line live captions, and 6-second `Undo` / `Use Raw` chip.
  - `PersonalFlowWidgets`: Dynamic Island Live Activity (`pushType: nil`) and the Control Center / Lock Screen control that records a Quick Note.
- `family/worker`: Cloudflare worker that relays speech and polishing for the separate family phone. `test-worker.mjs` needs `miniflare` on `NODE_PATH`.
- `docs/project-app`: Source of Personal Flow Desk, Anthony's private app for this project. Code and docs only. Its data lives in its own private database. Read its [README](docs/project-app/README.md) before changing it.
- `docs/intelligence`: Status page, governance, findings, project map, register and research behind the plan.
- `scripts`: Build, signing, and verification scripts (`verify.sh`, `ci_scope.py`, `build-macapp.sh`, `resign-iphone.sh`, `swift-scratch.sh`, `previous-apps.sh`, `database-copies.sh`, `clean-worktree.sh`, `project_intelligence.py`).

## Operating method

Anthony's full directive of December 23, 2026 is in [DIRECTIVE.md](docs/intelligence/DIRECTIVE.md). Read it before planning or reviewing. In daily work it means:

1. **Start from what is known.** Read [the status page](docs/intelligence/README.md) and [the project map](docs/intelligence/world-model.md), and run `python3 scripts/project_intelligence.py due`. Then follow [before and after each task](docs/intelligence/GOVERNANCE.md#before-and-after-each-task).
2. **Pick by value.** Protect speech first, then correct text, then speed, then polish. Look for causes, problems nobody has named, and work that can be removed.
3. **Say what you expect before a significant change,** how you will measure it, and what would prove you wrong. Compare at least two approaches when the choice is hard to undo.
4. **Challenge it.** Someone who did not write the change reviews anything that touches recordings, delivery, storage, sync, signing or navigation. Verify a finding in the code before acting on it.
5. **Check the result against the expectation** in the running app or from recorded numbers. Finished work is not evidence that it helped.
6. **Record it in the same pull request.** Add or update entries in `docs/intelligence/register.jsonl`, then run `python3 scripts/project_intelligence.py render`. Take a new number from a fresh `origin/main` at the last commit before review. Note failures and why. One fact per entry, with evidence. **Implemented** means made. **Verified** means someone saw the real result, and the entry says how. Never put dictated text, keys or personal details there.
7. **Tell the app.** When you finish, receive, change or correct something, add one line to Activity in Personal Flow Desk. What needs Anthony goes into its Waiting on you with the next free number, not only into a chat. A yes counts only in Anthony's own words. [How](docs/project-app/RUNS.md#every-chat-and-thread-in-this-project).
8. **Improve the method too.** When a step here costs more than it returns, change it and say why.

The coordinating session owns the plan, reviews, merges and releases. Give each independent part its own visible thread with a goal, limits, files it may touch, and what done means. Use extra agents only when a second view or parallel work pays for itself.

Go ahead alone when work is authorized, reversible and understood. Ask Anthony about spending, deleting data, privacy, messages to others, and moving where things are in the app. What runs between sessions is listed in [GOVERNANCE.md](docs/intelligence/GOVERNANCE.md#what-runs-by-itself). Never claim anything else does.

## Maintenance

- Give each behavior one owner. Keep keyboard interaction in `KeyboardCore`, app-only recording and UI in `AppCore`, and code used by multiple targets in the shared package. Extract helpers when they remove duplicated decisions or make a regression test possible.
- When replacing a feature, remove the retired implementation in the same change. Search source, tests, package and project manifests, resources, scripts, and docs. Keep tests for surviving behavior and retain readers or migrations needed for existing user data.
- Default Swift declarations to internal. Use private for implementation details and public for interfaces another target calls or Apple frameworks discover.
- Review stable Xcode releases and the providers' model and deprecation notices monthly. Apply each upgrade in its own change and verify existing behavior with the repo's tests. Dependabot checks GitHub Actions monthly.
- **The pull request check is the full run.** GitHub's **Verify Personal Flow** runs `bash scripts/verify.sh`: the iOS app with both extensions, bundle sizes, the four Swift suites and the script tests. Merge code only when it says **success** on the final commit. **Skipped** is not a pass: a draft skips it, and GitHub shows no warning. A change to documents or the register alone needs only **Quick checks**.
- **On the Mac, run only the focused tests a change needs,** with `nice -n 19` and `PF_SWIFT_JOBS=3`. Run the full verifier there only when GitHub cannot, and say so in the pull request. `bash scripts/verify.sh --portable` needs no Apple tools and runs anywhere.
- **Push rarely.** Each push to a ready pull request starts about 7 Mac minutes. Keep it a draft until the last push. Never start a manual run for a commit that already passed.
- **Every pull request gets a second reader.** If the Codex review is out of allowance, have a Claude review read the diff before the merge and say so in the pull request.
- Check changed lines and add focused regression tests for reproduced bugs. Use made-up names, addresses and text in tests, comments and examples. Use `bash scripts/build-macapp.sh --build-only` to verify signing before replacing the installed Mac app. After a merge, remove the worktree with `bash scripts/clean-worktree.sh PATH`.

### Keyboard resources

Swipe predictions should consider both surrounding text and the next swipe. Reconsider only an adjacent automatic choice, keep manual choices intact and make changes reversible. Keep gesture learning local and resettable. Never persist traces or host text as calibration data.

Regenerate the offline English phrase counts with `python3 scripts/keyboard-context.py /path/to/eng_sentences_CC0.tsv.bz2` using the pinned [Tatoeba English CC0 export](https://downloads.tatoeba.org/exports/per_language/eng/). Verify the license and review changes to the input hash before updating. The app reads only aggregate counts and makes no network request for suggestions.

Regenerate the offline emoji catalog with `python3 scripts/generate-emoji.py`. The script checks pinned SHA-256 hashes for Unicode and CLDR. Keep the Unicode license with the resource. When updating the data, review the oldest supported iOS version, adjust the availability checks and test counts, and run the simulator scenarios.

## Environment & Tooling Notes

1. **SwiftPM `--scratch-path`:** Running `swift build` or `swift test` inside `~/Projects` without an external `--scratch-path` triggers a SwiftPM SQLite `disk I/O error`. Use `scripts/swift-scratch.sh` to keep each checkout’s scratch directory separate.
2. **Swift 6.2 Release timers:** Use structured `Task<Void, Never>` with `Task.sleep` instead of passing `@MainActor` closures to `DispatchWorkItem(block:)` or `DispatchQueue.main.asyncAfter` (which triggers `_swift_dispatch_block_create` `EXC_BAD_ACCESS` in release builds).
3. **App Extension APIs:** `KeyboardCore`, `ios/Keyboard/`, and `ios/Widgets/` run inside iOS extensions; use SwiftUI `Link(destination:)` or `AppIntent` rather than `UIApplication.shared`.
4. **Secrets & Privacy:** Keep `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GROQ_API_KEY`, `DEEPGRAM_API_KEY`, GitHub tokens, AES keys, `.db`, `.sqlite`, `.mobileprovision`, `.p12`, and user recordings out of commits and logs.
5. **Mac Side-by-Side:** Port `8823` belongs to `personal-plaud`, and Wispr Flow may be running alongside. Use the in-app **Pause Hotkeys** toggle when testing side by side.
6. **Keyboard microphone capture:** In `PersonalFlowKeyboard`, `KeyboardCore`, `ios/Keyboard/`, and `ios/Widgets/`, use the hidden WKWebView `getUserMedia` path (`WebMicRecorder` + `WebMicScripts`, device-verified on 2026-11-30) rather than `AVAudioSession` or `AVAudioEngine` (iOS returns "Mic start failed" for those in keyboard extensions, checked by `scripts/verify.sh`). Run `bash scripts/verify.sh --simulator UDID` on a dedicated test simulator for a synthetic recorder test. App-side capture (Quick Notes) goes through `SessionHost`.
