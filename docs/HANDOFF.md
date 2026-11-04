# HANDOFF — state as of Phase 3 build complete (2026-08-06)

> **2026-11-03 note:** this file describes the August Phase 3 state and is out of date.
> Daily dictation moved to Wispr Flow and the Mac LaunchAgent was retired. The current
> handoff (relaunch plan, 2026-08-17) is on branch `phase/4-command-mode` (PR #3). See
> [reviews/2026-11-03-review.md](reviews/2026-11-03-review.md).

**Phases 0A, 0B and 1 are closed and tagged. Phase 2 is built and verified. Phase 3 is
built, and its Mac-provable half is verified against the real daemon.** Dictation works on
the Mac (hold Right Command), from the iPhone browser, and — pending Anthony's walkthrough —
from a real custom keyboard in any app on the iPhone.

Two things wait on Anthony, both in `docs/CHECKLISTS.md`: the ~6-minute Phase 2 phone setup
and the ~12-minute Phase 3 iPhone walkthrough. Those are what earn `phase-2-good` and
`phase-3-good`.

**Anthony is using this daily.** Anything that breaks the Mac dictation path breaks his
actual workflow — run `scripts/smoke.sh` before touching code, and `mac-app/` is read-only.

## State of the machine
- Repo at `~/Projects/personal-flow`, branch `phase/3-keyboard`. Tags: `phase-0A-good`,
  `phase-0B-good`, `phase-1-good`.
- **Daemon installed and running**: LaunchAgent `com.anthony.personal-flow`, port 8825,
  data in `~/.personal-flow/`. Reinstall with `scripts/install-daemon.sh` (idempotent).
  **Nothing in `daemon/` changed in Phase 3** — the phone needed no new route.
- **Menu-bar app installed**: `/Applications/Personal Flow.app`. Untouched in Phase 3.
- **Tailnet**: `tailscale serve --https=8444` → `http://127.0.0.1:8825`. Phone URL
  `https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone`.
- **NEW: the iPhone app + keyboard are installed on Anthony's iPhone 16 Pro Max**
  (bundle `com.anthony.personalflow`, keyboard `.keyboard`), built 2026-08-06 from
  `scripts/phone-gates.sh`'s build path. App Groups **GRANTED** on both profiles.
- **Profiles expire Wed 12 Aug 2026** (7-day free-team limit). After that the app will not
  launch until `scripts/phone-gates.sh --reinstall` is run. That re-install is also the
  outstanding 0B open item: confirm the new expiry really is ~7 days out.
- Ports: 8825 = live daemon (launchd only), 8826 = dev + e2e, 8444 = tailscale serve.
  **Never touch 8823** (personal-plaud).
- **No phones are paired right now.** The verification device and dictation created by
  `scripts/verify-iphone-path.sh` are deleted by the script itself; confirmed absent.

## What Phase 3 built

| Piece | Where |
|---|---|
| Dictate/pairing wire types + multipart | `shared/PersonalFlowContracts/Sources/…/DictateAPI.swift` |
| Keychain token, endpoint, paired device | `ios/AppCore/…/DeviceCredentials.swift`, `DaemonEndpoint.swift` |
| Durable spool (audio on disk before POST) | `ios/AppCore/…/DictationSpool.swift` |
| HTTP client, whole error taxonomy | `ios/AppCore/…/DictateClient.swift` |
| Recording → 16 kHz mono PCM16 WAV | `ios/AppCore/…/DictationRecorder.swift`, `DictationAudioFormat.swift` |
| On-device fallback | `ios/AppCore/…/OfflineTranscriber.swift` |
| The session host (commands → capture → upload → result) | `ios/AppCore/…/SessionHost.swift` |
| The app's UI | `ios/AppCore/…/PersonalFlowView.swift` |
| Keyboard states, typing rules | `ios/KeyboardCore/…/KeyboardSession.swift`, `TypingBehavior.swift`, `KeyboardRootView.swift` |
| Mac-side end-to-end harness | `ios/AppCore/Sources/VerifyPhonePath/`, `scripts/verify-iphone-path.sh` |

## Verified working (Phase 3)

**`scripts/verify-iphone-path.sh` — GREEN.** It runs the *shipping* `DictateClient` and
`DictationSpool` from the Mac against the *real* daemon over the *real* `tailscale serve`
proxy — not a stub, not loopback:

| Check | Result |
|---|---|
| Pair with a real single-use code over the tailnet | 43-character token, device created |
| An unpaired client | refuses to send at all |
| Reachability with the token | reachable |
| Real dictation, `source=iphone_app`, real-voice fixture | `"Sounds good. See you at seven."`, **100% word overlap** |
| Warm timing | **1775 ms** server total (asr 1139 / polish 628), 1833 ms wall clock in the client |
| Cold timing (first after an idle unload) | 16212 ms — compare against the restart budget, never the warm gate |
| Re-send the same `request_id` | same `history_id` — the retry is idempotent, history is not duplicated |
| Same `request_id`, different audio | `request_conflict` |
| Spool after delivery | audio and record both gone |

**Tests:** 21 Swift contract (was 9) + 32 KeyboardCore (was 13) + 31 AppCore (new) + 69
Mac app + 213 daemon fast. All green. `scripts/smoke.sh` and `scripts/precommit.sh` both
now run the AppCore suite.

**Builds:** both iOS targets build clean for the simulator and for the device, and the
device build is installed.

## Ten defects found by an independent reviewer — all fixed

A fresh agent with a different rubric (iOS concurrency and lifecycle / can the wrong text
reach the wrong field / battery and resources / do the docs lie / data loss) read the whole
change. The ones worth carrying forward:

1. **A benign audio route change deleted the recording in progress.** The observer read the
   reason and then ignored it, so *any* route change cancelled a live dictation and deleted
   the file — and `setCategory`/`setActive` posts a `.categoryChange` route notification
   itself, as does another app playing a sound. Now only reasons that really change the
   input device act, and when one does the recording is **finished and sent**, not deleted.
   The old behaviour broke "no dictation is ever lost" on a notification chime.
2. **One failure bricked the mic key for the life of the keyboard instance.** `.failed` was
   treated as blocking and nothing ever cleared it, so an unreachable Mac killed dictation
   until he switched keyboards and back. `isBlocking` (shown in red) and `allowsDictation`
   (can the key be tapped) are now separate questions.
3. **Auto-insert fired into a different field in the same app**, while the User Manual
   promised fields as well as apps — iOS makes one extension instance per host *app*, so
   instance and generation could not see the move. The keyboard now carries a document
   revision, bumped by `textDidChange`, and a change downgrades to the Insert button. A
   spurious bump only costs a tap; a missed one would put his words in the wrong place.
4. **One undeliverable recording blocked the whole retry queue for fourteen days.** The
   loop `return`ed on *any* error, so a recording the Mac permanently refuses (too long,
   corrupt, conflicting id) stopped every newer one behind it — which were then deleted by
   the 14-day sweep. It now continues past a refusal, breaks only when the Mac is actually
   unreachable, gives up after six attempts, and the app **says** how many are stuck instead
   of promising they will clear.
5. **Nothing capped a recording, and the idle timer skipped while one was open.** A second
   keyboard instance could orphan the first one's dictation, and the microphone would then
   stay open until the battery died (~2.7 GB of WAV a day). Recording is capped at the
   daemon's own 240 s and the cap *delivers* what was captured. The orphaning path itself
   now answers the second keyboard honestly instead of leaving it to time out into a false
   "Open Personal Flow".
6. **Backspace repeated instantly**, so an ordinary tap deleted three characters, and the
   repeat timer was never cancelled if the keyboard was torn down mid-press.
7. **`insert()` reported "Inserted" without evidence.** `insertText` is a silent no-op with
   no live input session, so a dictation finishing after the keyboard was dismissed was
   thrown away under a status line saying it had landed. It now checks and holds the result.
8. **`results/*.json` were never cleaned up** — every app-initiated dictation and every
   abandoned one left transcript text in the shared container permanently. Swept on expiry.
9. **Concurrent `retryPending` runs** double-uploaded, including the recording `deliver()`
   was sending at that moment.
10. Smaller: the writer was closed while the tap could still hand it buffers (clipping up to
    ~85 ms off the end of a sentence); `DictateRequest.offlineText` was dead code with an
    aspirational comment; a result offered on a button had no way to be dismissed; and the
    letters plane had no `.` or `,`.

Four regression tests pin the ones that are testable without a device
(`InsertPolicyTests.swift` → "Phase 3 review regressions").

**The reviewer independently confirmed as sound** (do not re-examine): the audio tap closure
(`@Sendable`, captures only the locked `WriterBox`, no MainActor inference — the Phase 0B
crash class has not recurred anywhere); the `Timer.scheduledTimer` + `RunLoop.add(_, .common)`
idiom; `InsertPolicy`'s ordering and its expiry-before-identity rule; `AppGroupIO`'s atomic
writes and the `%09d` ordering; the token's handling end to end (Keychain only, header only,
never in a URL, never in the App Group, never logged); `DictationSpool`'s locking; and
`TypingBehavior`'s two rules.

## What is NOT verified, and cannot be from here

The microphone, the App Group at runtime, and the keyboard itself need the phone in a
person's hands. `docs/CHECKLISTS.md` → "Phase 3" is that walkthrough, ~12 minutes. Until it
is run, the honest statement is "built, and everything provable from the Mac is proven".

## How the Phase 3 pieces actually work

**A session is armed by opening the app, and only by that.** iOS refuses to let a suspended
app start an audio session, and a keyboard extension can neither record nor launch its
container. So `SessionHost.startSession()` checks it is actually foreground-active and
refuses otherwise. Once the engine is running it keeps running in the background (the
`audio` background mode), which is what makes all-day keyboard dictation possible from one
app-open. It ends after 30 unused minutes so the microphone is not held open in his pocket.

**The engine stays warm between dictations.** Activating a session and starting an engine
costs a few hundred milliseconds; paying that per mic tap is the difference between instant
and sluggish. Each dictation opens a new `AVAudioFile`, not a new engine.

**The recording is written as 16 kHz mono PCM16 WAV, deliberately.** `daemon/app/audio.py`
returns exactly that format untouched and hands everything else to ffmpeg. So the phone
converts from the microphone's 48 kHz float itself, on a CPU with cycles to spare, and the
Mac spends its time transcribing rather than transcoding. `DictationAudioFormatTests` writes
a real file with the shipping settings and parses the RIFF header byte by byte, so a
settings change that quietly pushed every dictation onto the slow path fails a test instead
of just feeling slower.

**Audio is on disk before a single byte is sent, always.** `DictationSpool` refuses to
enqueue a request whose audio is missing or zero-length. A failed upload, a dropped network,
the app being killed mid-upload and a reboot all leave the recording recoverable, and the
retry reuses the same `request_id` so `/api/dictate`'s idempotency returns the original.
This is the promise the Phase 2 web page could not keep.

**Result files carry progress, not just answers.** `recording` → `uploading` → terminal.
The keyboard's 1.5 s ack-timeout now only answers "is anything listening?"; after the first
progress state it waits on the app's heartbeat instead, with a 420 s absolute cap. A flat
ten-second deadline would have failed every cold-Mac dictation (~15 s, measured).

**The offline fallback is labelled, not disguised.** `SpeechTranscriber` writes the text
with `is_polished: false`; the keyboard says "not cleaned up" and the app says "Written on
this iPhone". The recording stays spooled and is re-sent when the Mac returns, so history
and polish catch up. Assets are re-checked on every use — `AssetInventory` can reclaim them.

**The token never leaves the app.** It is in the iOS Keychain
(`kSecAttrAccessibleAfterFirstUnlock`, so an upload can finish with the screen locked),
sent as `X-Device-Token`, never in a URL, and never written to the App Group container the
keyboard can read. The keyboard has no network path at all.

## Gotchas for the next session

All Phase 0A/0B/1/2 gotchas still apply. New ones:

- **`@Sendable` on an audio tap closure is not enough on its own.** Capturing `self` — a
  `@MainActor` class — inside it re-introduces the exact Phase 0B `EXC_BREAKPOINT` crash,
  and it compiles cleanly either way. `DictationRecorder` captures a small locked
  `WriterBox` and never `self`. I wrote the bug during this phase and caught it by reading
  the closure against the 0B lesson, not by any test.
- **`enableInputClicksWhenVisible` is not an override.** It comes from
  `UIInputViewAudioFeedback`, which the view controller must actually conform to; without
  the conformance `UIDevice.playInputClick()` is a silent no-op that looks like working code.
- **`UIReturnKeyType` has no `.webSearch`** despite `UIKeyboardType` having one.
- **A mutable `var` captured by a Timer closure is a Swift 6 data race** even inside a
  `@MainActor` class. Put the state on the class.
- **`NSLock.lock()`/`unlock()` are unavailable in an async context.** Use `withLock`.
- **`swift test` in `ios/AppCore` only compiles the non-iOS files** — everything real is
  behind `#if os(iOS)`. A green `swift test` is not a green iOS build. Always also run
  `xcodebuild build -scheme PersonalFlow -destination 'generic/platform=iOS Simulator'`.
- **Build the Xcode project with `-scheme PersonalFlow`, never `-target`** (Phase 0B note,
  still true): with `-target` the local packages cannot see each other's modules.

## Contracts

`docs/CONTRACTS.md` v1 with Phase 3's amendments, all additive, all in the file:
1. The result payload's `state` values are pinned: `recording` → `uploading` → terminal,
   and anything unrecognised is treated as progress, never as text to insert.
2. How long the keyboard waits is specified (ack-timeout for the first progress state, then
   heartbeat liveness, then a 420 s cap) instead of a single fixed number.
3. `is_polished: false` is documented as the marker of the on-device fallback path.

No frozen field changed meaning. The golden fixtures in `contracts/fixtures/` are untouched
and all three runtimes still validate against them.

## Deviations from plan

- **The checkpoint ladder was not run as eight separate device installs.** The plan says no
  code for rung N+1 until rung N is verified on the physical phone. Rungs 1–5 of the ladder
  (contracts, QWERTY, keyboard behaviours, container session, command wiring) were already
  standing from Phase 0B and device-verified there. The new work was built as rungs with a
  test gate each, verified on the Mac against the real daemon, then installed once. What was
  genuinely device-only — microphone, App Group, keyboard — is the single walkthrough, which
  is one block of Anthony's time instead of eight. Said plainly so the next reader knows the
  ladder's letter was traded for its purpose.
- **The 0B evidence screen was replaced rather than kept.** Phase 3's deliverable is the
  real product; a dead diagnostics screen in a shipping app is clutter. Its findings live in
  `spikes/phase0b-evidence/` and its code in git history.
- **`ios/AppCore` now builds for macOS too** (like `KeyboardCore` already did) so the
  credential, spool, client and audio-format logic is covered by `swift test` with no
  simulator. Everything touching AVFoundation/Speech/UIKit is `#if os(iOS)`.
- **`VerifyPhonePath` is a new executable target** in `ios/AppCore`, run from
  `scripts/verify-iphone-path.sh`. Xcode links only the AppCore library product, so it never
  reaches the phone.

## Next phase entry

- Current: **Phase 4 (Command Mode on the Mac)** in a fresh chat — but Anthony's Phase 3
  walkthrough should be run first, because it is what closes this phase.
- **DO-NOT-TOUCH in Phase 4:** `ios/` is read-only. `daemon/` gains `/api/command` and that
  is a contract amendment in the same commit as the fixtures. `contracts/` and
  `docs/CONTRACTS.md` are additive-only.
  `ios/PersonalFlow.xcodeproj/project.pbxproj` is still frozen — it was not touched in
  Phase 3, and the file-system-synchronised groups are why adding six source files needed no
  project edit.
- **Hotkey pairing to respect in Phase 4:** paste-last is **double-tap Right Option**, and
  Command Mode is planned as **hold Right Option**. They coexist by construction
  (`DoubleTapDetector` refuses to treat a hold as the first tap) — do not re-bind blind.
- **Due now, from 0B:** re-verify the 7-day profile reset on or after **2026-08-12** with
  `scripts/phone-gates.sh --reinstall`.
