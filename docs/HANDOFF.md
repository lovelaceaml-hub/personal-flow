# HANDOFF — state as of Phase 0B close (2026-08-05)

**Phase 0B is CLOSED. All 8 gates PASS.** Phase 1 (Mac end-to-end) may start in a fresh chat.

## State of the machine
- Repo at `~/Projects/personal-flow`, `main`, clean at this commit.
- Apple Development identity: `Apple Development: alovelace144@gmail.com (KV5DSY76JL)`, team `U68DJQ225F`. Unchanged from 0A.
- Python venv `daemon/.venv` (3.13.12) with pinned models; `HF_HUB_OFFLINE=1` at runtime; ffmpeg shim at `daemon/.venv/bin/ffmpeg`. Unchanged from 0A.
- Mac spike app still at `/Applications/Personal Flow Spike.app` — delete it once Phase 1 installs the real menu-bar app.
- `ios/PersonalFlow.xcodeproj` exists, builds clean for simulator AND device, and is installed on **Anthony's real iPhone 16 Pro Max** (`00008140-001260823EE2801C`, iOS 26.5.2) as well as the iPhone 17 Pro simulator.
- Developer Mode is ON on Anthony's iPhone, it is paired to this Mac (cable), and the Personal Flow keyboard is added with Full Access granted.
- Both provisioning profiles (app + keyboard) expire **2026-08-12** — see the 7-day-reset open item below.
- Ports 8825/8826 free; tailnet 8444 free. Wispr Flow still installed and owns Fn.

## Verified working (Phase 0B — ALL 8 GATES PASS)
Full evidence table: `spikes/phase0b-evidence/README.md`. Highlights:

1. **KeyboardKit licence — DECIDED: do not use it.** Pinned tag 10.7.3 is a "Closed Source License" with no clear grant of use, a closed `binaryTarget`, and the LicenseKit enforcement runtime — unacceptable inside the keyboard extension. `ios/KeyboardCore/` holds our own native QWERTY instead. `spikes/keyboardkit-license/VERDICT.md`.
2. **Xcode project — PASS.** Created once, frozen, all signing in `ios/Config/*.xcconfig`.
3. **App Groups on a free team — HARD GATE, PASS.** Both profiles carry the entitlement; confirmed twice (decoded profile + live runtime probe on the phone). The keyboard architecture is alive on the free account — no $99/year needed.
4. **Background capture — PASS.** 527.6s captured with the screen off, real 48kHz audio, no crash.
5. **Command round trip, interruption honesty, extension memory (11.1MB/165.9MB), keyboard availability (Notes + secure-field correctness), SpeechTranscriber/Foundation Models availability — all PASS**, each with real on-device evidence.
6. 22 Swift tests green (9 contract, 13 keyboard policy), run by `scripts/smoke.sh` along with pbxproj integrity checks.

## Two real bugs found and fixed on real hardware (Phase 1 should know about both)
1. **A `@MainActor` class can silently make an unrelated closure `@MainActor`-isolated too.** `SessionHost`'s `AVAudioEngine` tap closure crashed instantly (`EXC_BREAKPOINT`/`SIGTRAP`) on real hardware — never in the simulator — because Swift inferred MainActor isolation for a closure that actually runs on Core Audio's realtime thread, then trapped when the runtime check failed. Fixed with an explicit `@Sendable` on the closure. **Any closure handed to a realtime/background/C-callback API from inside a `@MainActor` type needs this same explicit annotation** — audit for it in Phase 1's daemon-facing Swift code (the client/paster, hotkey capture).
2. **A fixed-height SwiftUI container can silently truncate content to an ellipsis with no visible error.** The keyboard's diagnostics text was being squeezed out of existence before it ever showed the number the gate needed. Fixed by making it a single horizontally-scrollable line. Worth remembering for any other fixed-height UI (the keyboard itself, menu-bar popovers).

Both crash logs were pulled directly off the device (`xcrun devicectl device info files --domain-type systemCrashLogs` + `device copy from`) and hand-symbolicated against the local debug build — documented in `spikes/phase0b-evidence/README.md` as a reusable technique.

## Contracts
- CONTRACTS.md v1 still frozen; no amendments. Swift types match the golden fixture exactly (9 tests enforce it).
- Interpretation, not an amendment: `request_id` is optional in the Swift envelope type because `host-state.json` describes a session, not a request; command/result/ack always carry one.

## Deviations from plan
- Added a second local package **`ios/AppCore/`** (plan named only KeyboardCore) so the container app's logic also stays out of the frozen pbxproj.
- `KeyboardCore` and `PersonalFlowContracts` declare `.macOS(.v14)` solely so their pure logic runs under `swift test` with no simulator.
- A minimal real QWERTY (letters/numbers/symbols, shift/caps-lock, globe, backspace, dictate key) was built now rather than deferred to Phase 3, because gate 8 needed something typeable. It is Phase 3's first ladder rung, not extra scope.

## Gotchas for the next session
All Phase 0A gotchas still apply (ffmpeg shim, `mx.clear_cache()`, `mlx.core.get_active_memory()`, polish prompt few-shot, qwen3-4b reload ~8.4s, first cold run ~14s, parakeet not noise-robust). Phase 0B additions:

- **`@Sendable` is load-bearing on any closure inside a `@MainActor` type that runs off the main thread** (audio taps, dispatch queues, C callbacks) — see bug #1 above. This will matter again in Phase 1's Mac app.
- **Build with `-scheme PersonalFlow`, never `-target`** — `-target` builds each local package into its own directory and they can't see each other.
- **`containerURL(forSecurityApplicationGroupIdentifier:)` is not an availability test** on macOS — use `AppGroup.probe()`.
- **`GENERATE_INFOPLIST_FILE = NO` means the plist needs its own identity keys**, else install fails with "Missing bundle ID" after a clean build succeeds.
- **Pulling a device crash log without Xcode's GUI:** `xcrun devicectl device info files --device <udid> --domain-type systemCrashLogs`, search by the app's *display* name (may contain a space), then `device copy from` to pull the `.ips`. Each is two JSON documents; the second has symbolicated-enough frames for a debug build.
- **Developer Mode's toggle doesn't appear in Settings until the phone has been cable-connected and trusted once** — if Anthony says he can't find it, that's the fix, not a missing iOS feature.
- For simulator builds, read `*-Simulated.xcent` in `Build/Intermediates.noindex/…` for real entitlements — `codesign -d --entitlements` shows an empty dict and misleads.

## Next phase entry
- Current: **Phase 1 (Mac end-to-end)** in a fresh chat, per the plan's phase-per-chat rule.
- DO-NOT-TOUCH: `contracts/`, `docs/CONTRACTS.md` (frozen v1). `ios/PersonalFlow.xcodeproj/project.pbxproj` is frozen — any edit needs its own justified commit; signing changes go only in `ios/Config/*.xcconfig`.
- Open item, not a blocker: re-verify the 7-day profile reset on or after 2026-08-12 with `scripts/phone-gates.sh --reinstall` — confirm a NEW ~7-day-out `expires:`.
- Open item, not a blocker: exercise the keyboard in Messages/Mail/a third-party app/a phone-pad field — low-risk, can happen alongside Phase 1 or 2 work.
- Anthony's hands-on for 0B: done (~10 min setup + on-device checks, completed 2026-08-05).
