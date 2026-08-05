# HANDOFF — state as of Phase 0B part 1 (2026-08-05)

**Phase 0B is NOT closed.** Everything that can be settled on the Mac is done and green; five gates are blocked on Anthony's iPhone (~10 minutes of his time) and one of them is the hard gate that decides whether the keyboard architecture survives at all. Do not start Phase 1 or Phase 3 work until they are answered.

## State of the machine
- Repo at `~/Projects/personal-flow`, `main`, clean at this commit. Last good tag: `phase-0A-good`.
- Apple Development identity: `Apple Development: alovelace144@gmail.com (KV5DSY76JL)`, team `U68DJQ225F`. Unchanged from 0A.
- Python venv `daemon/.venv` (3.13.12) with pinned models; `HF_HUB_OFFLINE=1` at runtime; ffmpeg shim at `daemon/.venv/bin/ffmpeg`. Unchanged from 0A.
- Mac spike app still at `/Applications/Personal Flow Spike.app` — delete it once Phase 1 installs the real menu-bar app.
- **New:** `ios/PersonalFlow.xcodeproj` exists with two targets, builds clean for the simulator, and is installed on the iPhone 17 Pro simulator (`AAB24316-AEF6-4E6B-9A59-6B2D04CC2653`).
- **No iPhone is paired to Xcode yet.** `xcrun devicectl list devices` → none. The phone (`iphone172`) is on the tailnet but that is unrelated to development pairing.
- Ports 8825/8826 free; tailnet 8444 free. Wispr Flow still installed and owns Fn.

## Verified working (Phase 0B, Mac-side)
Full table with evidence: `spikes/phase0b-evidence/README.md`.

1. **KeyboardKit licence verdict — DECIDED: do not use it.** The pinned tag 10.7.3 ships a **"Closed Source License"** (not MIT, whatever web summaries say), gives no clear grant of use, changes licensor between refs, and resolves to a closed `binaryTarget` plus the **LicenseKit** enforcement runtime — an unauditable, network-capable dependency inside the keyboard extension. Full reasoning and archived licence: `spikes/keyboardkit-license/VERDICT.md`. **Consequence: `ios/KeyboardCore/` now holds our own native QWERTY** instead of "the pinned keyboard dependency". Scope impact none — this fallback was already budgeted.
2. **Xcode project created once and frozen.** `ios/` has the project, `Config/*.xcconfig` (all signing), and three local Swift packages: `shared/PersonalFlowContracts` (Foundation-only, shared with mac-app), `ios/AppCore`, `ios/KeyboardCore`. `App/` and `Keyboard/` are **file-system-synchronised groups**, so Phase 3 adds Swift files with zero pbxproj edits.
3. **Contract types validated against the frozen canon.** 9 Swift tests read the real `contracts/fixtures/appgroup_envelope.json`.
4. **Auto-insert safety policy tested.** 13 KeyboardCore tests; every identity mismatch degrades to an explicit Insert button.
5. **Command round trip proven in the simulator** — command drained, result written, owner echoed verbatim, replayed lower sequence ignored. This proves the machinery, **not** the hard gate.

`scripts/smoke.sh` now also runs both Swift test suites, checks the pbxproj parses with both targets, and fails if `DEVELOPMENT_TEAM` ever leaks into the pbxproj.

## Blocked — needs the iPhone (this is the next session's whole job)
Anthony's setup steps and every on-device check are written out in `docs/CHECKLISTS.md` → "Phase 0B". Once he says the phone is paired, run:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/phone-gates.sh
```

It builds for the device with `-allowProvisioningUpdates`, decodes both issued profiles, installs, and prints the hard-gate verdict.

- **Gate 3, App Groups on a free team — HARD GATE, still unanswered.** Apple's server replied *"Your team has no devices from which to generate a provisioning profile."* It never reached the App Groups question. **Do not assume either outcome.** Fail ⇒ keyboard architecture dead; fallback = web app + Shortcut + paste-helper keyboard; Anthony re-decides ($99 revives it).
- Gates 4–8 (background capture, on-device round trip, interruption honesty, extension memory, 7-day profile reset, SpeechTranscriber/Foundation Models, keyboard availability in his apps) — all scripted or checklisted, none guessed.

## Contracts
- CONTRACTS.md v1 still frozen; **no amendments this session.** The Swift types match the golden fixture exactly and the tests enforce it.
- One interpretation recorded, not an amendment: `request_id` is modelled as **optional in Swift** because `host-state.json` describes a session rather than a request. Command/result/ack envelopes always carry one. If Phase 3 wants this settled in the contract text, that is a versioned decision for the main session.

## Deviations from plan
- The plan's skeleton names only `ios/KeyboardCore/` as a local package. A second local package **`ios/AppCore/`** was added so the container app's logic also stays out of the frozen pbxproj — same rationale, applied consistently.
- `KeyboardCore` and `PersonalFlowContracts` declare `.macOS(.v14)` **solely** so their pure logic runs under `swift test` on the Mac with no simulator, per the plan's test architecture. UIKit files are `#if canImport(UIKit)` guarded.
- A minimal but real QWERTY (letters/numbers/symbols planes, shift with caps-lock, globe, backspace) was built now rather than in Phase 3, because gate 8 ("keyboard availability in his real apps") is meaningless without something typeable. It is the first rung of Phase 3's ladder, not extra scope.

## Gotchas for the next session
All Phase 0A gotchas still apply unchanged (ffmpeg shim naming, `mx.clear_cache()` after every MLX job, memory via `mlx.core.get_active_memory()`, polish prompt's numeric few-shot, qwen3-4b reload ~8.4 s, first-ever cold run ~14 s, parakeet is not noise-robust). New for iOS:

- **Build with `-scheme PersonalFlow`, never `-target`.** With `-target` each local package builds into its own directory and cannot see the others; it surfaces as the misleading `unable to resolve module dependency: 'PersonalFlowContracts'`. Cost 20 minutes to diagnose.
- **Do not remove `SDKROOT`/`SUPPORTED_PLATFORMS` from `Shared.xcconfig`.** Without them the scheme offers only macOS destinations.
- **`containerURL(forSecurityApplicationGroupIdentifier:)` is not an availability test** — it returns a real-looking path on macOS for an unentitled group. Use `AppGroup.probe()`.
- **`GENERATE_INFOPLIST_FILE = NO` means the plist must carry its own `CFBundleIdentifier`/`CFBundleExecutable`/`CFBundlePackageType`**, else the build succeeds and the install fails with "Missing bundle ID".
- `-application-extension` as a SwiftPM `unsafeFlags` **breaks module resolution**; the rule is enforced by `APPLICATION_EXTENSION_API_ONLY = YES` in `Config/Keyboard.xcconfig` instead.
- For a simulator build, read the `*-Simulated.xcent` in `Build/Intermediates.noindex/…` to see real entitlements; `codesign -d --entitlements` shows an empty dict and will mislead you.
- `xcrun simctl bootstatus` can take ~4 minutes on a cold simulator; `simctl launch` blocks until boot finishes.

## Next phase entry
- Current: **finish Phase 0B** in a fresh chat, starting with Anthony's ~10 minutes on the phone.
- DO-NOT-TOUCH: `contracts/`, `docs/CONTRACTS.md` (frozen v1, main-session only). `ios/PersonalFlow.xcodeproj/project.pbxproj` is now **frozen** — any edit needs its own justified commit, and signing changes go in `ios/Config/*.xcconfig`.
- Anthony's hands-on remaining for 0B: ~10 min setup + ~10 min of on-device checks.
