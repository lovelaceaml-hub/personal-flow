# AGENTS.md

Instructions for every assistant that works on Personal Flow, in every checkout. Personal Flow is Anthony's own dictation app for Mac and iPhone. **This repository is public.**

## Read first

1. The shared defaults, `~/.claude/INSTRUCTIONS.md` on the Mac. Without that file, read the two texts it points to: [Cloud-first operations](https://github.com/lovelaceaml-hub/projects-index/blob/main/docs/CLOUD-FIRST-OPERATIONS.md) and [Personal intelligence](https://github.com/lovelaceaml-hub/projects-index/blob/main/docs/PERSONAL-INTELLIGENCE.md). If you cannot open them, say so.
2. The [status page](docs/intelligence/README.md) and the [project map](docs/intelligence/world-model.md).
3. Before planning or reviewing, Anthony's [directive](docs/intelligence/DIRECTIVE.md) and the [record](docs/intelligence/RECORD.md): what is made but not yet verified, lessons and ideas. For jobs, measurements and reviews, [GOVERNANCE.md](docs/intelligence/GOVERNANCE.md).

## What needs Anthony

- **Ask first** about spending, deleting data, privacy, messages to others, and moving where things are in the app. Go ahead alone when work is authorized, reversible and understood.
- **Only Anthony's own words are a yes.** What needs them goes into Waiting on you in Personal Flow Desk with the next free number, not only into a chat. [How](docs/project-app/RUNS.md#every-chat-and-thread-in-this-project)
- The coordinating session owns the plan, reviews, merges and releases.
- Never say that something runs between sessions unless it is listed in [What runs by itself](docs/intelligence/GOVERNANCE.md#what-runs-by-itself).

## Private data

- Never put these in commits, logs, pull requests or the register: names, contact details, private addresses or any other personal details; dictated text, recordings or databases (`.db`, `.sqlite`); any key, token, password or signing file, such as `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GROQ_API_KEY`, `DEEPGRAM_API_KEY`, GitHub tokens, AES keys, `.mobileprovision` and `.p12`.
- Use made-up names, addresses and text in tests, comments and examples.
- A finding that would name someone or point at an open hole gets a neutral line in the register or document. The detail goes to Anthony privately.
- Never save swipe traces or text from other apps as calibration data.

## Operating method

**Before**

1. Run `python3 scripts/project_intelligence.py due`. Decide where the work runs ([where](docs/intelligence/GOVERNANCE.md#where-work-runs)) and say what private data it touches.
2. Pick by value: protect speech first, then correct text, then speed, then polish. Look for causes, problems nobody has named, and work that can be removed.
3. Before a significant change, say what you expect, how you will measure it and what would prove you wrong. Compare at least two approaches when the choice is hard to undo.
4. Give each independent part its own visible thread, with a goal, limits, the files it may touch and what done means. Use extra agents only when a second view or parallel work pays for itself.

**After**

1. Check the result against the expectation where it is used: in the running app or from recorded numbers. Finished work is not evidence that it helped.
2. Record it in the same pull request: add or update the entry in `docs/intelligence/register.jsonl`, then run `python3 scripts/project_intelligence.py render`. One fact per entry, with evidence, failures and why. **Implemented** means made. **Verified** means someone saw the real result, and the entry says how. Take a new number at the last commit before review, and take one that is free on `origin/main` and in every open branch: other pull requests add entries too.
3. Add one line to Activity in Personal Flow Desk when you finish, receive, change or correct something.
4. Stop the programs you started, remove your own temporary files, and record what is left over.
5. When a step here costs more than it returns, change it and say why.

## Checks and merging

- **The pull request check is the full run.** It runs `bash scripts/verify.sh`: the iOS app with both extensions, bundle sizes, the four Swift suites and the script tests. For a change under `ios/` or `shared/`, or to the check's own files, it also runs the keyboard self-test in a simulator, on GitHub (`scripts/ci_scope.py` has the list). Run that on the Mac only when GitHub cannot. **Quick checks** run on Linux for every pull request. **Verify Personal Flow** then runs on a Mac, unless every changed file is a document, a register file or in the short list in `scripts/ci_scope.py`.
- **Merge code only when Verify Personal Flow says success on the final commit.** **Skipped** is not a pass: a draft skips it, and GitHub shows no warning. A change that `scripts/ci_scope.py` exempts, such as documents or the register alone, needs only **Quick checks**.
- **Every pull request gets a second reader.** If the Codex review is out of allowance, have a Claude review read the diff before the merge and say so in the pull request. Someone who did not write the change reviews anything that touches recordings, delivery, storage, sync, signing or navigation. Verify a finding in the code before acting on it.
- **Push rarely.** Each push to a ready pull request starts 11 to 12 Mac minutes, and 23 to 32 when the self-test runs too (measured December 24, 2026). Finish and test first, and keep it a draft until the last push. Then push the last commit, wait until **Quick checks** have passed on it, and only then mark it ready. A push and "ready" within the same seconds can cancel the real check and leave a skipped one, as on pull request 87. Never start a manual run for a commit that already passed.
- **On the Mac, run only the focused tests a change needs,** with `PF_SWIFT_JOBS=3`. Look at `uptime` first: above a load of 20, wait or leave it to GitHub. Builds run with `nice -n 19`. Tests with time limits can fail under it, so run a failed one again alone and without `nice` before you believe it. Run the full verifier there only when GitHub cannot, never while GitHub is running it, and say so in the pull request. `bash scripts/verify.sh --portable` needs no Apple tools and runs anywhere.
- **One heavy build at a time on the Mac.** `scripts/verify.sh` and `scripts/resign-iphone.sh` take the shared lock themselves. Run anything else heavy, `build-macapp.sh` included, as `MAC_BUILD_LOCKED=1 lockf -k ~/.mac-build.lock COMMAND`. It waits its turn. With `-t SECONDS` it gives up after that time, and exit code 75 means the lock was busy.
- **A pass belongs to one commit.** Before you report a pass or merge, compare the head of the pull request with the commit the check ran on. After another merge, GitHub can merge `main` into an open branch by itself, and that new head has no check at all (G-15).
- **Ask GitHub rarely.** Every assistant shares one account's limit. Wait for a run with `gh run watch ID --interval 60 --exit-status`, once, in the background, and never in a loop that asks every few seconds.
- **Merge** with `gh pr merge NUMBER --repo lovelaceaml-hub/personal-flow --merge --delete-branch --match-head-commit SHA`, with the commit the check passed on. First make sure that no open pull request has this branch as its base, because deleting the branch closes it. Then remove the worktree and its build folder with `bash scripts/clean-worktree.sh PATH`, and the local branch with `git branch -d NAME`. To keep the worktree, use `--build-folder PATH`.
- **Release** by the [release checks](docs/CHECKLISTS.md). Merge before installing on the iPhone, because renewals build from the main checkout.

## Where things are

| Folder | What it holds |
| --- | --- |
| `shared/PersonalFlowContracts` | The Swift package both apps use. `DictationCoordinator` owns capture processing and provider choice. Also storage, sync, the text pipeline and shared views |
| `shared/MicrophoneDiagnostics` | The microphone check, used by both apps |
| `mac-app` | The menu bar app for macOS 15 and later (`PersonalFlowMenuBar`), its testable rules (`PersonalFlowCore`) and the meeting helper (`PersonalFlowMCP`) |
| `ios` | `PersonalFlow.xcodeproj` with the app (`AppCore`), the keyboard (`KeyboardCore`) and the widgets |
| `family/worker` | Cloudflare relay for the family phones, one member each. `test-worker.mjs` needs `miniflare` on `NODE_PATH` |
| `scripts` | Building, signing, checks and generated resources. Each script says at the top what it does |
| `docs/intelligence` | Status page, record, register, findings, project map, governance and research |
| `docs/project-app` | Source of Personal Flow Desk. Code and docs only: its data lives in its own private database. Read its [README](docs/project-app/README.md) before changing it |

## Code rules

- Give each behavior one owner: keyboard interaction in `KeyboardCore`, app-only recording and screens in `AppCore`, anything several targets use in the shared package. Extract a helper when it removes a duplicated decision or makes a regression test possible.
- When you replace a feature, remove the old one in the same change. Search source, tests, manifests, resources, scripts and documents. Keep tests of what stays, and the readers and migrations that existing data needs.
- Default Swift declarations to internal. Use private for details, and public for what another target calls or Apple's frameworks discover.
- Add a focused regression test for each bug you reproduce, and read your changed lines.
- Apply each Xcode, model or dependency upgrade in its own change and check existing behavior with the tests. The [monthly review](docs/intelligence/GOVERNANCE.md#monthly-first-monday-after-the-weekly-steps) looks for them.

### Traps

1. **SwiftPM:** `swift build` or `swift test` inside `~/Projects` without an outside `--scratch-path` fails with a SQLite `disk I/O error`. Use `scripts/swift-scratch.sh`, which also keeps checkouts apart.
2. **Timers in release builds (Swift 6.2):** use a `Task<Void, Never>` with `Task.sleep`. Passing a `@MainActor` closure to `DispatchWorkItem(block:)` or `DispatchQueue.main.asyncAfter` crashes with `EXC_BAD_ACCESS` in `_swift_dispatch_block_create`.
3. **Extensions:** `KeyboardCore`, `ios/Keyboard` and `ios/Widgets` cannot use `UIApplication.shared`. Use SwiftUI `Link(destination:)` or an `AppIntent`.
4. **Signing:** check with `bash scripts/build-macapp.sh --build-only` before replacing the installed Mac app. Tests use a fake keychain, never the login keychain. If a password window appears, stop, do not retry, and tell Anthony. Never kill a command that waits for the keychain or give it a short time limit.
5. **Port `8823`** on the Mac belongs to `personal-plaud`.
6. **Keyboard microphone:** in the extension folders of point 3, record only through the hidden WKWebView (`WebMicRecorder` and `WebMicScripts`). iOS refuses `AVAudioSession` and `AVAudioEngine` there with "Mic start failed", and `scripts/verify.sh` checks for them. Test the recorder with `bash scripts/verify.sh --simulator UDID` on a simulator used for nothing else. The app itself records through `SessionHost`.

### Keyboard resources

- Swipe prediction considers the text around it and the next swipe. Reconsider only the neighbouring automatic choice, keep choices made by hand, and make every change reversible. Keep learning on the device and resettable.
- **Phrase counts:** `python3 scripts/keyboard-context.py /path/to/eng_sentences_CC0.tsv.bz2`, with the pinned [Tatoeba English CC0 export](https://downloads.tatoeba.org/exports/per_language/eng/). Before updating, verify the license and review the change of the input hash. The app reads only the counts and asks no network for suggestions.
- **Typing correction:** [docs/TYPING.md](docs/TYPING.md) says how it works and names each word list with its source and licence. `scripts/keyboard-words.py` and `scripts/keyboard-pairs.py` rebuild its two lists.
- **Emoji:** `python3 scripts/generate-emoji.py` checks pinned SHA-256 hashes of Unicode and CLDR. Keep the Unicode license beside the resource. When the data changes, review the oldest supported iOS version, adjust the availability checks and test counts, and run the simulator check.
