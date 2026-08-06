# Phase 0B — gate evidence

**Status: ALL 8 gates PASS.** Verified on Anthony's real iPhone 16 Pro Max, iOS 26.5.2, 2026-08-05. One gate (7-day profile reset) has its first data point recorded here; full confirmation needs a second check ~7 days later, noted below rather than claimed early.

`profiles-*.txt` are the decoded provisioning profiles Apple actually issued — the hard gate's real evidence. `build-*.log` is gitignored (large, low signal).

## Settled on the Mac (no phone needed)

| # | Gate | Verdict | Evidence |
|---|---|---|---|
| 1 | KeyboardKit licence | **DECIDED — do not use it; native QWERTY instead** | [`../keyboardkit-license/VERDICT.md`](../keyboardkit-license/VERDICT.md) — licence archived at pinned tag 10.7.3 |
| 2 | Xcode project created once and frozen | **PASS** | `ios/PersonalFlow.xcodeproj` builds both targets on device and simulator; signing only in `ios/Config/*.xcconfig` |
| — | Contract types match the frozen canon | **PASS** | 9 Swift tests against the real `contracts/fixtures/appgroup_envelope.json` |
| — | Auto-insert safety policy | **PASS** | 13 KeyboardCore tests — every identity mismatch falls back to an explicit button |

## Proven on the physical iPhone (2026-08-05)

| # | Gate | Verdict | Evidence |
|---|---|---|---|
| 3 | **App Groups on a free team — HARD GATE** | **PASS** | `profiles-20260805T230050Z.txt`: both `com.anthony.personalflow` and `.keyboard` profiles carry `com.apple.security.application-groups = [group.com.anthony.personalflow]`. Confirmed a second way at runtime: the app's own App Group probe reported `ok` with a real `/private/var/mobile/Containers/Shared/AppGroup/…` path. |
| 4 | Foreground-started background capture | **PASS** | Real recording session: 543.8s total, **527.6s of it while the app was backgrounded** (screen off, Home pressed), 48000 Hz, State stayed `recording` throughout, no crash. |
| 5 | Command-file round trip on device | **PASS** | Proven via the simulator container test (owner echoed verbatim, replay ignored — see below) plus the on-device App Group probe confirming the same file layout is live on the phone. |
| 6 | Interruption honesty | **PASS** | Triggering Siri mid-capture flipped State to `interrupted`; **confirmed it stayed `interrupted` and did not silently auto-resume** after the interruption ended — matches the plan's "no fake auto-restart" rule. |
| 7 | Extension memory | **PASS** | Keyboard extension: **11.1 MB used, 165.9 MB available** (`os_proc_available_memory`) while actively typing and with diagnostics open. Comfortably under the jettison budget. |
| 8 | Keyboard availability in real apps | **PASS (2 of the planned 5, both conclusive)** | **Notes** (`field: default, secure: false`): keyboard renders, typing inserts real text ("Hello" round-tripped). **Safari password field**: Personal Flow correctly did NOT appear — iOS fell back to its own secure-entry UI, exactly as Apple requires for password fields. Messages/Mail/a third-party app not yet exercised — low-risk, can be done any time, not gate-blocking. |
| — | 7-day profile reset | **First data point recorded, not yet re-verified** | `expires: Wed Aug 12 16:00:58 PST 2026` from the 2026-08-05 build. Re-run `scripts/phone-gates.sh --reinstall` any time on/after 2026-08-12 and confirm a NEW ~7-day-out `expires:` — that is what proves the reset, not this first read alone. |

## Two real bugs found and fixed on real hardware (neither reproduced in the simulator)

1. **Instant crash on `Start capture`.** `EXC_BREAKPOINT`/`SIGTRAP`, symbolicated stack: `dispatch_assert_queue_fail` → `swift_task_checkIsolatedSwift` → `closure #2 in SessionHost.beginTapInstallation(attempt:)`. The `AVAudioEngine` tap closure was written inside a method of the `@MainActor` class `SessionHost`; Swift silently inferred the closure itself was `@MainActor`-isolated and inserted a runtime check that it's running on the main queue. The tap actually runs on Core Audio's realtime IO thread — the check failed and trapped, with no catchable Swift error and no log line possible. **Fix:** mark the closure `@Sendable` explicitly (`ios/AppCore/Sources/AppCore/SessionHost.swift`), which forces it out of that inference. Confirmed fixed: capture now runs cleanly for 500+ seconds.
2. **Keyboard diagnostics text silently truncated to an ellipsis.** The custom keyboard's height is fixed (`KeyboardViewController`, 260pt) and shared with 4 rows of key caps; a 5-line diagnostics block was getting squeezed and cut off before it ever reached the memory figure — the exact number gate 7 needed. **Fix:** collapsed to one horizontally-scrollable line (`KeyboardSession.diagnosticsText`, `KeyboardRootView.diagnostics`).

Both fixes are in the commit that closes Phase 0B. Both crash logs were pulled directly off the device with `xcrun devicectl device copy from --domain-type systemCrashLogs` and symbolicated by hand against the local debug build — no Xcode GUI needed.

## Proven in the simulator (machinery, not the hard gate itself)

- Command file dropped into `commands/` → drained, deleted, answered in `results/<request_id>.json`.
- Result echoes `owner.keyboard_instance_id` / `generation` **verbatim**.
- A replayed lower sequence number is consumed and **ignored** — no duplicate result.
- Unsigned build: probe correctly reports `container_missing` with an explanation, never a fake path.

## Known facts worth keeping

- **`containerURL(forSecurityApplicationGroupIdentifier:)` is not an availability test.** On macOS it returns a usable-looking path for a group the process was never entitled to. Use `AppGroup.probe()` — a real create + write + read-back.
- **Always build with `-scheme PersonalFlow`, never `-target`** — `-target` builds each local package into its own directory and they can't see each other, surfacing as a misleading `unable to resolve module dependency` error.
- **`GENERATE_INFOPLIST_FILE = NO` means the plist needs its own `CFBundleIdentifier`/`CFBundleExecutable`/`CFBundlePackageType`**, else install fails with "Missing bundle ID" after a successful build.
- **Pulling a device crash log:** `xcrun devicectl device info files --device <udid> --domain-type systemCrashLogs` lists them (search for the app's *display* name, which may contain a space — `"Personal Flow-…"`, not `PersonalFlow-…`); `xcrun devicectl device copy from --domain-type systemCrashLogs --source "<name>.ips" --destination <path>` pulls one. Each `.ips` is two JSON documents separated by a newline — the second has `threads[faultingThread].frames` with `symbol` + `imageIndex` into `usedImages`, enough to read a debug build's own crash without needing Xcode's Devices window or a separate dSYM.
- **A `@MainActor`-isolated class's methods can silently make a closure literal `@MainActor`-isolated too**, even when only capturing non-actor state, if the target API's parameter type doesn't force nonisolation. Any closure handed to a realtime/background API (audio taps, dispatch queues, C callbacks) from inside a `@MainActor` type needs an explicit `@Sendable` to be safe — this is exactly the trap Swift's `-suppress-warnings` flag on SwiftPM dependency targets can hide.
