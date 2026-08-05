# Phase 0B — gate evidence

Status as of 2026-08-05. Gates that need Anthony's iPhone are **blocked, not failed** — nothing here guesses at an answer.

`profiles-*.txt` and `build-*.log` land in this folder when `scripts/phone-gates.sh` runs. (Build logs are gitignored; the decoded profiles are committed, because they are the hard gate's evidence.)

## Settled on the Mac

| # | Gate | Verdict | Evidence |
|---|---|---|---|
| 1 | KeyboardKit licence | **DECIDED — do not use it; native QWERTY instead** | [`../keyboardkit-license/VERDICT.md`](../keyboardkit-license/VERDICT.md) with the licence and manifest archived at the pinned tag 10.7.3 |
| 2 | Xcode project created once and frozen | **PASS** | `ios/PersonalFlow.xcodeproj` builds both targets; `xcodebuild -list` shows `PersonalFlow` + `PersonalFlowKeyboard`; signing lives only in `ios/Config/Shared.xcconfig` (smoke asserts the pbxproj stays free of it) |
| — | Contract types match the frozen canon | **PASS** | 9 Swift tests read the real `contracts/fixtures/appgroup_envelope.json` — key set, round trip, expiry, atomic IO, command ordering |
| — | Auto-insert safety policy | **PASS** | 13 KeyboardCore tests: every identity-mismatch branch falls back to an explicit Insert button, never a silent paste |

## Proven in the simulator (real code paths, NOT the hard gate)

Run on iPhone 17 Pro / iOS 26.5. The simulator grants entitlements without a provisioning profile, so this proves the **machinery**, not that Apple will grant App Groups to a free team. That is what the phone is for.

- App launches; App Group probe reports `ok` with a real shared container.
- Container app writes `host-state.json` in exactly the contract's envelope shape, with a 2-second heartbeat.
- A command file dropped into `commands/` is drained, deleted, and answered with `results/<request_id>.json`.
- The result echoes `owner.keyboard_instance_id` and `generation` **verbatim** (`11111111-…-555555555555`, gen 7) — this is what makes the auto-insert identity check possible.
- A replayed command with a lower sequence is consumed and **ignored** — no duplicate result.
- With no entitlement (unsigned build) the probe reports `container_missing` and explains why, rather than inventing a path.

## Blocked on the iPhone (Anthony ~10 min — `docs/CHECKLISTS.md` "Phase 0B")

| # | Gate | Why it cannot be answered yet |
|---|---|---|
| 3 | **App Groups on a free team (HARD GATE)** | Apple's server answered: *"Your team has no devices from which to generate a provisioning profile."* No registered device ⇒ no profile ⇒ no entitlement to decode. It did **not** refuse App Groups — it never got that far. |
| 4 | Background capture, command round trip on device, interruption honesty | Needs a real audio session and a real phone call |
| 5 | Extension memory | Simulator memory is not representative of the extension jettison limit |
| 6 | devicectl Wi-Fi re-install + 7-day `ExpirationDate` reset | Needs a paired device and a real profile |
| 7 | SpeechTranscriber / Foundation Models | Simulator does not reflect this iPhone's installed assets or Apple Intelligence eligibility |
| 8 | Keyboard availability in his real apps | Needs his actual apps |

## Known facts worth keeping

- **`containerURL(forSecurityApplicationGroupIdentifier:)` is not an availability test.** On iOS an unentitled group id returns `nil`; on macOS the same call returns a usable-looking `~/Library/Group Containers/<id>` path for a group the process was never entitled to (verified 2026-08-05). Availability is decided by `AppGroup.probe()` — a real create + write + read-back.
- **Always build this project with `-scheme PersonalFlow`, never `-target`.** With `-target`, each local Swift package builds into its own directory and the targets cannot see each other's modules; the failure reads as the misleading `unable to resolve module dependency: 'PersonalFlowContracts'`.
- **`GENERATE_INFOPLIST_FILE = NO` means the plist must declare its own identity keys** (`CFBundleIdentifier`, `CFBundleExecutable`, `CFBundlePackageType`, …). Without them the build succeeds and then the install fails with "Missing bundle ID".
- For simulator builds Xcode embeds `*-Simulated.xcent` (which carries the App Group) via the linker, while `codesign -d --entitlements` shows the empty signature entitlements. Read the `.xcent` files in `Build/Intermediates.noindex/…`, not `codesign`, when checking a simulator build.
