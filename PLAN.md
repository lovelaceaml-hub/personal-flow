# Personal Flow — approved plan (revision 3)

This file is the canonical plan + build log from Phase 0A onward. (The original approved copy lives at `~/.claude/plans/i-want-you-to-cheeky-summit.md` and now points here.) Every build session: read this whole file, then `docs/HANDOFF.md`, then run `scripts/smoke.sh` (once it exists) before touching code.

## Context

Anthony uses Wispr Flow (installed July 24, 2026, currently running) for hold-key voice dictation. He wants his own version — free, private, no subscription — on his MacBook and iPhone. Speech never leaves his hardware on the normal path; the only cloud touch is an explicit "Re-polish with Claude" button.

**Name:** Personal Flow. **Project:** `~/Projects/personal-flow`.

## Decisions log (locked with Anthony, 2026-07-29)

1. **Replace Wispr Flow** — side by side first (ours on Right Command, Wispr on Fn); after **one good week**, switchover checklist + cancel.
2. **iPhone = real custom keyboard, full QWERTY from day one.** Keyboard dependency rule: *use KeyboardKit only if the exact pinned version's license clearly permits this private app; otherwise build the English QWERTY directly on Apple's keyboard APIs.* Phase 0B decides with archived evidence. Autocorrect lighter than Apple's either way (accepted).
3. **AI polish on every dictation, always local, tiered by length** (short/long local models pinned after Phase 0A benchmarks). **Claude never in the paste path** — history's "Re-polish with Claude" button only.
4. **Speed contract:** polish deadline (default 2500 ms) **starts when transcription finishes** (`raw_ready`), so long dictations still get polished; perceived wait = ASR + ≤2.5 s. If polish misses the deadline → paste the vocab-corrected raw text; polish finishes async into history as a variant; **pasted text is never auto-replaced**.
5. **Free Apple account accepted.** Honest rollback promise: re-sign failure preserves the still-valid install and alerts — an expired profile cannot be revived by an old build.
6. **Mac never sleeps** (his standing setting) — full-quality phone dictation from anywhere.
7. **History retention:** default 30 days; settings 7d / 30d / 3m / forever; history-off toggle (affects new dictations only). Audio: deleted on successful transcription; failed-dictation audio kept 24 h for retry.
8. **English only.**
9. Disagreements recorded: Codex round 1 said reject the plan / add tailnet ACLs — overruled (single-person tailnet); middle ground adopted: Phase 0 gates, token-gated phone API, history-off toggle. Codex round 2 preferred an async submit+poll HTTP protocol — simplified to one blocking POST with the raw_ready-anchored deadline (the iOS App Group envelope provides the progressive states where they matter).
10. **Wispr feature parity:** core gains hands-free toggle mode (tap-tap start/stop on the same hotkey), a paste-last-dictation hotkey, and list auto-formatting in the polish prompt. Anthony opted IN to all three big extras: **Command Mode** (select text anywhere → hold second hotkey → speak an instruction → local AI rewrites the selection in place), **voice snippets** (spoken trigger phrase expands to saved text, managed in settings), and **dictionary quick-learn** (one-tap "it misheard this → fix it" in history that saves the correction to vocabulary; NOT Wispr-style silent watching of his typing). Languages stay English-only.

## Verified environment facts

- M1 Pro, 16 GB RAM, macOS 26.5.2, Xcode 26.6, Swift 6.3.3. iPhone `iphone172` on tailnet; Mac = `anthonys-macbook-pro.tailb0b3c2.ts.net`, never sleeps.
- Ports 8825 (live daemon) / 8826 (dev + e2e) free; tailnet serve slot 8444 free (443 = personal-plaud, 8443 = the-room). **Never touch 8823.** Install script re-verifies with `lsof` + `tailscale serve status` (tailscale binary: `~/.local/bin/tailscale`).
- `parakeet-mlx`, `mlx-lm` not installed; **no ffmpeg on PATH and parakeet-mlx shells out to one** → bundle pinned `imageio-ffmpeg`, expose via LaunchAgent `EnvironmentVariables` PATH; `/api/health` must prove the resolved path.
- Signing: ad-hoc TCC identity is unstable (TN3127) → sign Mac app with the free **Apple Development certificate**; TCC-stability proven in Phase 0A. (2026-07-29 check: `security find-identity` shows 0 identities — Anthony must sign into Xcode first.)
- Free team: 10 App IDs/rolling week, 3 apps/device, 7-day profiles. iOS app + extension = 2 bundle IDs (`com.anthony.personalflow`, `.keyboard`).
- Wispr owns Fn → our default hotkey **hold Right Command**; Fn only after Phase 0A proves capture.
- Python: venv from whichever interpreter passes Phase 0A (start with framework 3.13; drop to 3.12 only if wheels force it).

## Architecture

```
Mac menu-bar app (Swift; hold Right Cmd → record → paste)
        │ audio written to data/recordings/ FIRST, then POST; hard client timeout → error state
        ▼
Flow daemon (FastAPI, 127.0.0.1:8825, LaunchAgent, ONE uvicorn worker, no import-time model loads)
  ├─ DURABLE queue: jobs in SQLite (authoritative; in-memory queue = wake-up only), stage-level
  │   (asr → polish as separate jobs), FIFO within priority (mac/keyboard 10, web 20, repolish 80),
  │   restart recovery re-queues abandoned jobs, idle-unload only when both queues empty.
  │   One consumer owns all MLX execution. Stuck in-process ASR past hard timeout → daemon exits,
  │   launchd restarts (a thread can't kill MLX). Polish LLM = supervised child process
  │   (JSONL over stdin/stdout; kill -9 = unload; malformed/timeout/model-switch → kill + fresh worker).
  ├─ ASR: warm parakeet-mlx parakeet-tdt-0.6b-v3 (pinned revision); mlx-whisper large-v3-turbo fallback
  ├─ Vocab: deterministic wrong→correct pass (word-boundary, case-aware, idempotent) + prompt injection;
  │   per-source profiles (church/work boundary honored — NOT personal-plaud's folder machinery)
  ├─ Polish: tiered local models; NEW dictation prompt (fillers out, self-corrections resolved,
  │   "new line/new paragraph" honored deterministically even on the raw-fallback path, meaning preserved)
  ├─ History (variants: raw / local-polished / claude-repolished; retention tiers) + settings SQLite
  └─ Web UI (vanilla, no build step) + phone page; tailscale serve --https=8444; phone routes token-gated
      (token in Keychain/iOS Keychain, sent as header — NEVER in URLs; server stores hash only)
```

**iPhone session architecture:** keyboard extensions cannot record or launch the app; a suspended app cannot start recording from the background. Session starts by **opening the app** (icon / Action Button / Back Tap via Shortcuts) → audio session starts in foreground → app stays alive in background; keyboard signals via **durable App Group command files** (Darwin notifications are wake-up hints only — a missed notification must not lose an action). Session death → honest "open Personal Flow" state. Auto-insert only when request ID + keyboard instance ID + generation + expiry all match; else an "Insert" button. Offline fallback: on-device SpeechTranscriber (assets via AssetInventory at onboarding; **re-check at runtime — the system can reclaim assets**), marked unpolished, auto re-polished into history when Mac reachable. Full Access tested both off and on with honest onboarding. Keyboard shows an explicit profile selector (host-app identity is not detectable and must not be a safety boundary).

## Phases (deliverable each phase)

- **0A Mac feasibility gates:** pinned venv + models (fetch script, `HF_HUB_OFFLINE=1` at runtime), real M1 Pro cold+warm latency/memory benchmarks with PASS gates (*amended 2026-07-29, audit finding:* per-dictation latency gates judged on WARM numbers because the daemon keeps models resident; cold numbers reported and judged against a separate restart budget — typical cold restart ≤ 8 s, first-ever run ≤ 20 s; memory judged on MLX active/peak, not RSS, because Metal memory is invisible to RSS), polish quality sniff (20 utterances, Anthony eyeballs 5), CGEventTap hotkey spike (Right Cmd must pass; Fn recorded), Apple-Development signing TCC-stability spike, AVAudioEngine route-change spike. Fixture recording session with Anthony (~5 min, scripted sentences in `bench/fixture-script.md`).
- **0B iPhone feasibility gates (sequential, single writer):** KeyboardKit license verdict (archived) or native-QWERTY decision; Xcode project created ONCE (pbxproj then frozen; signing in Shared.xcconfig; logic in local Swift packages); free-team App Groups proof (decoded provisioning profiles) — **HARD GATE**, fail → keyboard architecture dead, Anthony re-decides ($99 revives it); foreground-started background capture + command-file round-trip + interruption honesty; extension memory; devicectl WiFi re-install with decoded `ExpirationDate` proving the 7-day reset; SpeechTranscriber/Foundation Models capability log; keyboard availability in his real apps (secure/phone-pad fields documented). Anthony present ~10 min (Xcode sign-in, Developer Mode, cable pairing, profile approval).
- **1 Mac end-to-end:** daemon + menu-bar app per architecture; replaces Wispr on Mac. Includes **hands-free toggle mode** (tap-tap the hotkey to start, tap to stop — same pipeline, no hold), **paste-last-dictation hotkey**, and **list auto-formatting** in the polish prompt. Anthony: mic prompt, Accessibility add, 5-app walkthrough (frozen list: TextEdit, Notes, Safari textarea, Messages, one Electron app) + secure-field drill.
- **2 Phone web + token API + Shortcut + snippets + quick-learn:** device pairing (short-lived code → token), phone.html (MediaRecorder → POST), tailscale serve 8444 (never bind 0.0.0.0), "Flow Dictate" Shortcut (no embedded token — launches app/page). Plus **voice snippets** (snippets table + settings UI; deterministic trigger-phrase match in the daemon post-process, works on Mac and phone) and **dictionary quick-learn** (history rows get "it misheard this → fix it" → writes a wrong→correct vocabulary pair; on web UI and phone page). Anthony: A2HS + Shortcut (~6 min).
- **3 Keyboard + container app (single writer, checkpoint ladder, no code for N+1 until N verified on the physical phone):** shared contracts package → stock QWERTY types → keyboard behaviors → container session+capture → command wiring → upload path → insert/stale/dead-session states → offline fallback → typing acceptance checklist. Keyboard extension never loads ML, never owns network retries.
- **4 Command Mode (Mac):** second hotkey (default hold Right Option; configurable) → capture the current selection (AX selected-text read; fallback simulated Cmd+C with full pasteboard preservation) → overlay pill "Command…" → speak instruction → `/api/command` (instruction + selection → local long-tier model rewrite, strict must-return-only-the-rewrite prompt + length/semantic guards) → paste replaces the selection; Esc cancels; no selection → notify. Never auto-runs on empty/secure fields. Verify: rewrite drills in TextEdit/Notes/Safari + Esc + guard drills.
- **5 Re-sign automation + switchover + docs/backup:** profile decoder tool (tested on fixtures) → non-interactive xcodebuild proof → devicectl install + re-decode → 5-day LaunchAgent (retries 4am/5am/next-day; heartbeats; 3 alert surfaces; preserves valid install on failure) → Wispr switchover checklist (incl. migrating his Wispr dictionary into vocabulary) → docs per project-lifecycle → private GitHub repo (lovelaceaml-hub) + `git ls-files` audit (no data/, tokens, profiles).
- **Optional 6 (ask later):** streaming ASR, per-app polish tone, typing-quality upgrades, richer command grammar, Command Mode on iPhone.

## Contracts v1

Frozen in [docs/CONTRACTS.md](docs/CONTRACTS.md) with golden examples in `contracts/fixtures/`. Additive changes only after Phase 1; every change updates CONTRACTS.md + fixtures in the same commit.

## Coding playbook (binding MUSTs for every build session)

**Repo skeleton** (created Phase 0A, never reorganized): `PLAN.md` (this file), `contracts/fixtures/` (golden JSON — the cross-language canon), `docs/` (CONTRACTS, HANDOFF, CHECKLISTS, DEFERRED, manuals), `daemon/{app,web,tests}` + `requirements.txt` + `requirements.lock`, `shared/PersonalFlowContracts/` (Foundation-only Swift package used by BOTH mac-app and ios; `APPLICATION_EXTENSION_API_ONLY=YES`), `mac-app/` (SwiftPM: `PersonalFlowCore` lib for testable logic + thin executable), `ios/` (frozen pbxproj, `Config/Shared.xcconfig` for all signing, `KeyboardCore/` local package pinning the keyboard dependency, thin `App/`+`Keyboard/` shells), `scripts/` (`smoke.sh, precommit.sh, verify.sh, build-macapp.sh, install-daemon.sh, dev-daemon.sh, e2e-launchagent.sh, fetch-models.sh, resign-iphone.sh`), `bench/`, `spikes/` (0A/0B only, frozen after), `data/` (gitignored).

**Build order:** Phase 0A runs two parallel subagent lanes with disjoint dirs — Python (venv/models → benchmarks) and Swift (hotkey → signing/TCC → audio spikes); `docs/`, `PLAN.md`, `README.md`, `contracts/` are ALWAYS main-session single-writer. Phase 1 = Track A daemon (config/errors/db → queue TEST-FIRST → vocab TEST-FIRST → asr → polish worker+supervisor+deadline → API → LaunchAgent+e2e) parallel with Track B mac app (contracts types + fixture-decoding tests → DictationStateMachine TEST-FIRST → ClipboardRestorePolicy pure-function tests → shell → hotkey → capture-to-disk-first → client+paster with hard timeout → SMAppService); integration by main session. Phases 0B, 2, 3, 4 are single-writer; Phase 3 uses the checkpoint ladder with one commit per device-verified checkpoint.

**Test architecture:** test-first (fast, model-free, every commit): queue semantics, deadline valve vs a stub worker (incl. kill -9 recovery), vocab replacement invariants (boundary/case/idempotence), API error reachability via TestClient, `test_contracts.py` validating pydantic AND Swift `ContractDecodingTests` against the same `contracts/fixtures/*.json`, envelope state machine (`swift test` on Mac, no simulator), settings/retention with fake clock. Fixture-driven (recorded once with Anthony, committed, <6 MB): mac-short/medium/long, vocab-terms, fillers+self-correction, newline-commands, silence, noisy, iphone-aac, corrupt — asserted by WER/word-overlap ≤15% vs manifest reference, never exact match; LLM outputs asserted as semantic invariants (facts/names retained, fillers gone, no new facts), never exact wording. E2E `scripts/e2e-launchagent.sh`: renders a separate `com.anthony.personal-flow.e2e` label on port 8826 + temp data dir with absolute paths and minimal env → bootstrap → PID stable across resample (the 8,000-restart lesson) → health shows pinned revisions + real ffmpeg path → real inference on wav AND m4a → token 401/200 → kill daemon, verify launchd restart + spool recovery → grep stderr for tracebacks → bootout. Manual walkthroughs live in `docs/CHECKLISTS.md`; results pasted into the Build log.

**Session-to-session integrity:** every fresh chat MUST first read `docs/HANDOFF.md` + last Build log entry, then run `scripts/smoke.sh` (<5 min: clean tree + latest `phase-*-good` tag; 8825 owned by the venv python under launchd, PID stable; health revisions match registry; ONE real dictation POST under the latency gate; phase≥2 token check; phase≥3 60-second manual phone reminder). Red smoke → fixing it IS the first task; no feature work. Phase branches (`phase/N-...`) off verified main; every pushed commit green via `precommit.sh` (fast pytest tier + swift build/test where changed + plutil -lint + contracts test + no-framework grep on `daemon/web` [fails on package.json/react/vite/tailwind] + the real smoke-dictate whenever `daemon/app` changed in later phases — the "never break Phase 1" tripwire); phase close = e2e + checklist → ff-merge to main → tag `phase-N-good`. HANDOFF.md rewritten at each boundary with: state of the machine (installed versions, LaunchAgent commit, TCC grants, profile expiry), verified-working evidence (commands + outputs), contract amendments, deviations, gotchas (>15-min lessons), next-phase entry + DO-NOT-TOUCH list (e.g. Phase 2–3: `mac-app/` read-only). Build log entry format: date, one-line outcome, commit range, built, verified (pasted evidence incl. latency numbers), deviations, open items.

**Guardrails (trap → rule):** big-bang Phase 3 → checkpoint ladder, stock QWERTY first; Swift/Python drift → single fixture canon consumed by all three runtimes, additive-only after Phase 1; happy-path inference → every module's first test commit includes timeout/crash/stale/cancel/malformed, silence+corrupt fixtures permanent; breaking Phase N−1 → precommit smoke-dictate + DO-NOT-TOUCH lists + cumulative verify before merge; benchmark theater → cold AND warm both measured and published, warm judges per-dictation gates + cold judges the restart budget (amendment 2026-07-29), exact re-run commands committed; TCC confusion → ALL TCC testing on the installed signed bundle, never `swift run` binaries, explicit missing-permission menu state, tccutil resets in HANDOFF; pbxproj churn → created once, frozen, logic in local packages, signing only in xcconfig, any pbxproj edit = own justified commit; model nondeterminism → pins in code, fetch-models.sh only, `HF_HUB_OFFLINE=1` at runtime, health cross-checks; web scope creep → vanilla files only, feature cap (history/settings/vocab/phone-record), anything more goes back to Anthony; port hygiene → dev only via `dev-daemon.sh` (8826, `~/.personal-flow-dev`), nothing but launchd binds 8825, smoke asserts owner; writer collisions → per-phase ownership map, subagent briefs list writable dirs only; scope creep → `docs/DEFERRED.md` (record, don't implement). Fixed kickoff instruction for every phase chat: *"Implement Phase N only. Read HANDOFF.md, CONTRACTS.md, PLAN.md Build log. Run smoke.sh before editing. Never alter frozen contracts without a versioned decision. Keep every checkpoint green. Preserve Phase N−1 behavior. Finish with diff review, cumulative verification, gate evidence, docs, commit, push."*

## Risk register (post-review)

| Risk | Mitigation / fallback |
|---|---|
| Free-team App Groups refused (0B) | HARD GATE before keyboard work; fallback = web app + Shortcut + paste-helper keyboard; Anthony re-decides ($99 revives) |
| KeyboardKit license unusable | 0B verdict with archived license; fallback = native QWERTY on Apple APIs (scope already budgeted) |
| M1 Pro latency/RAM miss gates (0A) | Warm per-dictation gates + cold restart budget (amendment 2026-07-29); tier down to smaller models; worker-kill unload; deadline valve keeps UX honest |
| iOS kills background session | Honest dead-session UX, durable command files, no fake auto-restart; restart = one app-open |
| Re-sign doesn't reset the 7-day clock (0B) | Proven via decoded ExpirationDate before depending on it; cable fallback; worst case weekly 2-min manual or revisit $99; failure preserves valid install |
| Fn capture unreliable | Right Command stays supported; Fn only if proven |
| Cmd+V paste misbehaves | changeCount-guarded best-effort restore, full-item preservation, frontmost recheck, secure-input → copy-only, per-app matrix |
| Polish rewrites meaning | New prompt + semantic-invariant tests; raw always kept; variants never overwrite; Re-polish is additive |
| Parakeet proper-noun misses | Deterministic vocab pass + prompt enforcement; one-toggle whisper fallback with initial_prompt |
| Sensitive history accumulation | 30-day default retention, history-off toggle, token-gated phone API, audio deleted on success, logs never contain transcripts, data/ never in git |
| Command Mode destroys a selection (bad rewrite pastes over his text) | Original selection always saved to history first; strict rewrite-only prompt + length/semantic guards; Esc cancels; paste-last hotkey restores; never runs in secure fields |

## Execution notes

- Follow project-lifecycle + building-apps-for-anthony + anthony-mac-environment skills; finish each phase with finish-and-verify; independent reviewer per phase close (fresh rubric).
- Each phase in a fresh chat (steps mode). Anthony's total hands-on: ~45 min spread across phases, longest single block ~10 min.
- npx/npm if ever needed: `npm_config_cache=/tmp/npm-cache`.

## Build log

(Phases append entries here: date, one-line outcome, commit range, built, verified evidence, deviations, open items.)

- **2026-08-05 — Phase 0A CLOSED.** Commits: `c89f3df..<this session>` (repo scaffold → Python lane benchmarks → Mac spike app → 8-agent audit fixes → TCC/audio-route re-verification → real-voice accuracy).
  - Built: pinned venv + models, ASR/polish benchmarks, Mac spike app (hotkey/mic/route probes), 8-agent adversarial audit fixes, real-voice fixture recording session with Anthony.
  - Verified: all 5 Phase 0A gates PASS — see `docs/CREATION-GUIDE.md` "Phase 0A gate evidence" table for the full list + evidence pointers. Highlights: warm ASR 223ms/797ms (short/medium) vs 1200/2000ms budget; TCC grants survive a rebuild under the real Apple Development cert (no re-prompt); real-voice word-overlap 88-100% on 7/8 clips.
  - Deviations: methodology amendment (gates judged on WARM not cold numbers, cold restart gets its own explicit budget — recorded in `bench/RESULTS-0A.md`); llama-1b disqualified for polish quality despite passing speed gates.
  - Open item carried to Phase 1 (not a blocker): parakeet is not noise-robust (33% overlap on a noisy clip); whisper-turbo fallback proven to fix it (100%); recorded in `docs/DEFERRED.md` as a nice-to-have automatic nudge.
  - Next: Phase 0B (iPhone feasibility gates) in a fresh chat, per the plan's phase-per-chat rule. Tag `phase-0A-good` at this commit.

- **2026-08-05 — Phase 0B part 1: Mac-side gates settled, device gates blocked on the phone.** Commits: `f5d0149..<this session>`.
  - Built: KeyboardKit licence verdict with archived evidence (`spikes/keyboardkit-license/`); `ios/PersonalFlow.xcodeproj` created once and frozen (two targets, all signing in `ios/Config/*.xcconfig`, `App/`+`Keyboard/` as file-system-synchronised groups so Phase 3 never edits the pbxproj); three local Swift packages (`shared/PersonalFlowContracts`, `ios/AppCore`, `ios/KeyboardCore`); native QWERTY + keyboard session client; container-app session host (background capture, command drain, interruption handling, capability report); `scripts/decode-profile.sh` and `scripts/phone-gates.sh`; smoke.sh extended with both Swift suites and pbxproj integrity.
  - Verified: **Gate 1 KeyboardKit — DECIDED, do not use** (pinned tag 10.7.3 is a "Closed Source License", no clear grant, licensor changes between refs, closed `binaryTarget` + LicenseKit enforcement runtime inside the keyboard; web summaries calling it MIT are stale). **Gate 2 Xcode project — PASS** (builds both targets, `xcodebuild -list` clean). 22 Swift tests green (9 contract, 13 keyboard policy/layout), run by smoke.sh. In the iPhone 17 Pro simulator: app launches, App Group probe `ok`, `host-state.json` written in exact contract shape with heartbeat, a dropped command file is drained → deleted → answered with a result echoing `owner.keyboard_instance_id`/`generation` verbatim, and a replayed lower sequence is ignored.
  - **Gate 3 (App Groups on a free team, HARD GATE) is UNANSWERED, not failed.** `xcodebuild -allowProvisioningUpdates` reached Apple and got: *"Your team has no devices from which to generate a provisioning profile."* It never reached the App Groups question, so neither outcome may be assumed. Gates 4–8 likewise need the physical phone.
  - Deviations: added `ios/AppCore/` as a second local package (plan named only KeyboardCore) so app logic also stays out of the frozen pbxproj; `KeyboardCore`/`PersonalFlowContracts` declare `.macOS(.v14)` purely so their pure logic runs under `swift test` with no simulator; a minimal real QWERTY was built now because gate 8 is meaningless without something typeable — it is Phase 3's first ladder rung, not new scope.
  - Contract note (interpretation, NOT an amendment): `request_id` is optional in the Swift envelope because `host-state.json` describes a session, not a request. Command/result/ack always carry one.
  - Open items: everything in `docs/CHECKLISTS.md` → "Phase 0B", starting with Anthony's ~10 minutes (Developer Mode, cable pairing, profile trust, keyboard + Full Access), then `scripts/phone-gates.sh`.

- **2026-08-05 — Phase 0B CLOSED: all 8 gates PASS on Anthony's real iPhone.** Commits: `b4b134f..<this session>`.
  - Built: on top of part 1 — fixed two real bugs found only on real hardware (see below), extended `docs/CHECKLISTS.md` and `spikes/phase0b-evidence/` with full pass evidence.
  - Verified, all on Anthony's iPhone 16 Pro Max (iOS 26.5.2): **Gate 3 App Groups (HARD GATE) — PASS**, both profiles carry `com.apple.security.application-groups`, confirmed twice (decoded profile + live runtime probe). **Gate 4 background capture — PASS**, 527.6s captured with the screen off. **Gate 5 command round trip — PASS** (App Group live on phone; drain/result/replay-rejection proven against the identical code in the simulator). **Gate 6 interruption honesty — PASS**, Siri interruption flips state to `interrupted` and it stays there, no silent resume. **Gate 7 extension memory — PASS**, 11.1MB used / 165.9MB available. **Gate 8 keyboard availability — PASS** for Notes (typed text round-tripped) and the secure-field case (Personal Flow correctly did not render on a password field); Messages/Mail/third-party/phone-pad left as a non-blocking open item. SpeechTranscriber/Foundation Models — PASS, both available. Full table: `spikes/phase0b-evidence/README.md`.
  - **Two real bugs found and fixed, neither reproduced in the simulator:** (1) an instant crash (`EXC_BREAKPOINT`/`SIGTRAP`) on `Start capture` — Swift silently inferred `@MainActor` isolation for an `AVAudioEngine` tap closure written inside a `@MainActor` class, then trapped at runtime because the tap actually runs on Core Audio's realtime thread; fixed with an explicit `@Sendable` on the closure. Symbolicated by pulling the crash log directly off-device (`devicectl device copy from --domain-type systemCrashLogs`) and reading it by hand — no Xcode GUI needed. (2) the keyboard's fixed-height diagnostics text was silently truncated to an ellipsis before it ever showed the memory figure gate 7 needed; fixed by making it one scrollable line. Both are documented as durable Phase-1-relevant lessons in `docs/HANDOFF.md`.
  - Deviations: none beyond part 1's.
  - Open items (non-blocking): re-verify the 7-day profile reset on/after 2026-08-12 (`scripts/phone-gates.sh --reinstall`, confirm a new ~7-day-out expiry); exercise the keyboard in Messages/Mail/a third-party app/a phone-pad field.
  - Next: Phase 1 (Mac end-to-end) in a fresh chat, per the plan's phase-per-chat rule. Tag `phase-0B-good` at this commit.

- **2026-08-05 — Phase 1 CODE-COMPLETE: dictation works end to end on the Mac.** Commits: `1435335..<this session>`, branch `phase/1-mac-end-to-end`.
  - Built, Track A (daemon, main session): durable SQLite queue with all six contract semantics; deterministic vocabulary + newline-command passes; warm parakeet ASR with `mx.clear_cache()` per job and the whisper fallback; supervised polish worker as a child process (JSONL, own process group, kill == unload) with an mlx-lm prompt cache; the raw_ready-anchored **deadline valve**; history/variants/retention; the full API; a vanilla history/dictionary/settings web UI at `http://127.0.0.1:8825`; `install-daemon.sh`, `dev-daemon.sh`, `e2e-launchagent.sh`, `precommit.sh`, `verify.sh`, `bench/bench_phase1.py`; `smoke.sh` extended.
  - Built, Track B (Mac app, parallel subagent lane, disjoint dirs): SwiftPM `PersonalFlowCore` (contract decoding against the golden fixtures, `DictationStateMachine`, `ClipboardRestorePolicy`, multipart encoder, hard-timeout client, recording store) plus a thin AppKit menu-bar shell (CGEventTap hotkeys, capture-to-disk-first, paster, permissions, `SMAppService`) and `build-macapp.sh`. Installed as `/Applications/Personal Flow.app` under the same bundle id as the 0A spike, so the TCC grants carried over with no re-prompt.
  - Verified: **warm end-to-end mac-short P50 885 ms, mac-medium 2243 ms, 5/5 polished, all gates PASS** (`bench/results-phase1.json`, re-run with `daemon/.venv/bin/python bench/bench_phase1.py --runs 5 --json`). 139 fast + 16 slow pytest, 69 Swift in mac-app, 22 Swift in the shared/keyboard packages — all green. `scripts/e2e-launchagent.sh` GREEN under a real LaunchAgent: PID stable, health pins match the registry, real dictation from WAV and m4a, token 401/200, `kill -9` → launchd restart → dictation still works → history survived, no tracebacks, no transcript text in the log. Re-polish with Claude verified (the only cloud path).
  - Quality on real output: `"Um, um so I was thinking we could uh meet on Tuesday. No wait, make that Wednesday to go over the um the budget numbers."` → `"So I was thinking we could meet on Wednesday to go over the budget numbers."`; spoken lists become numbered lists; spoken "new line"/"new paragraph" survive the polish.
  - **Six real defects found and fixed** (full detail in `docs/HANDOFF.md`): a truncated WAV reached the model unchecked; an identity few-shot made qwen2.5-1.5b parrot it on every request; the model flattened line breaks despite the prompt, so blocks are now polished independently and re-joined by code; a NameError in the live polish path that unit tests missed because they stubbed the consumer; a job marked done before its variant was written; and `claude -p` needing `USER` in its environment to find credentials.
  - Contract amendments (both additive, both in `docs/CONTRACTS.md` in the same commit): `invalid_response` added to the service family (client-generated only); the polish worker request gained an optional `vocabulary_hint`.
  - Deviations: voice snippets and dictionary quick-learn are Phase 2 per the plan and were not built; the Mac app keeps its own dictate contract types rather than depending on `shared/PersonalFlowContracts` (recorded in `docs/DEFERRED.md`); `bench/bench_phase1.py` is new so the latency claims have a committed re-run command; the Phase 0A spike app was moved to `~/.Trash` because it shared the real app's bundle id.
  - **Measurement note:** this machine is currently 2–4× slower than on 2026-07-29 — re-running Phase 0A's own `bench_polish.py --model qwen25-1.5b` today gives long P50 6502 ms vs the committed 1476 ms. Compare against a fresh 0A run, not the committed table.
  - **Independent review (fresh agent, rubric: data loss / concurrency / privacy / honesty of claims) found NINE more defects, all fixed** — full list in `docs/HANDOFF.md`. The three that mattered most: dictation text survived both "Delete" and the 30-day retention because job rows carry it inline and nothing ever deleted them (verified against the live database); the "Keep history" switch was wired to nothing while reporting "Saved"; and a polish that hit the token cap was pasted mid-sentence with no signal. Sixteen regression tests added (`daemon/tests/test_review_fixes.py`). The reviewer also called out two overstated claims in the docs, both corrected, and independently confirmed the prompt-cache trimming, the `@Sendable` audio handling, and the benchmark numbers as sound.
  - Final numbers after the fixes: **mac-short 535 ms, mac-medium 726 ms end-to-end, 5/5 polished, all gates PASS**; 156 fast + 16 slow pytest, 69 + 22 Swift; e2e GREEN.
  - Open item: Anthony's ~10-minute walkthrough in `docs/CHECKLISTS.md` → "Phase 1". That is what formally closes the phase; everything automatable is already green.

- **2026-08-06 — Phase 1 CLOSED. Anthony's walkthrough passed; four bugs it exposed are fixed.** Commits: `3dee7e2..<this session>`.
  - **The walkthrough is what found these — none were reachable by any automated test**, because all four are about how macOS treats a signed, installed, menu-bar-only app:
    1. **Microphone permanently denied with no way to grant it.** `--options runtime` (the hardened runtime, which we use so TCC grants survive rebuilds) HARD-DENIES the microphone unless the bundle carries `com.apple.security.device.audio-input`. The app was signed with the hardened runtime and no entitlements at all, so macOS denied instantly — no prompt, no recorded decision — and **an app with no recorded decision is never listed in System Settings**, leaving nothing to switch on. Confirmed by finding no microphone row for the bundle id in *either* TCC database. Accessibility was unaffected because it is not gated by that entitlement; one permission working while the other silently could not is this bug's fingerprint. `build-macapp.sh` now signs with an entitlements plist and FAILS the build if the entitlement is absent from the resulting signature.
    2. **The permission prompt was fired at launch**, right behind the notifications prompt, from an `LSUIElement` agent with no window that is not frontmost — macOS routinely defers or drops a prompt in that situation. It now asks on the first dictation or on clicking the Microphone menu line, activates the app first, refuses to record without a grant instead of capturing silence, and shows the raw status in the menu.
    3. **The first dictation into a cold app pasted the PREVIOUS clipboard contents** (hit in Messages and in an Electron app). Cmd+V is asynchronous; the old clipboard was being restored after 200 ms, before a cold app had read the pasteboard, so the app pasted the restored contents. `restoreDelay` is now 1.5 s — erring long is strictly safer, since the only cost is the clipboard holding the dictated text briefly and the changeCount guard still lets a real copy win.
    4. **"Start at Login" was greyed out with no explanation.** `SMAppService` reported `.notFound` because the install replaces the whole bundle and left Launch Services with a stale record. The install now runs `lsregister -f`, and the menu item is never disabled again — a grey toggle is a dead end, so it stays clickable and reports the real reason.
  - Verified: dictation works in all five frozen apps; **the password-field drill passes (copy-only, never pasted)**; clipboard drills pass; hold, hands-free tap-tap, Esc-cancel and paste-last all pass; Start at Login on. Anthony's own first real dictation — *"Testing personal flow, this is dictation number one."* — is in history, `source=mac`, transcribed correctly.
  - Deviation: none. Tag `phase-1-good` at this commit.
  - Next: Phase 2 (phone web + token API + Shortcut + snippets + quick-learn) in a fresh chat.

- **2026-08-06 — Phase 2 BUILT AND VERIFIED: dictation works from the iPhone browser.** Commits: `3e38c92..<this session>`, branch `phase/2-phone-web`.
  - Built: device pairing (`daemon/app/pairing.py` — six-digit code, ten-minute life, single use, throttled guesses, token hashed and shown once, code-minting and unpairing loopback-only); `daemon/app/tailnet.py` (asks `tailscale serve status --json` for the real phone URL instead of guessing); the phone page (`daemon/web/phone.html|js|css`, MediaRecorder → `POST /api/dictate` with `polish_deadline_ms=0`, mic released after every recording, never shows text on a failed upload); a generated Home-Screen icon (`scripts/make-icon.py`, pure stdlib) and `manifest.json`; **voice snippets** (table, CRUD, deterministic expansion in `vocab.py`, Snippets tab); **dictionary quick-learn** on both the Mac history rows and the phone; a Phone tab with the pairing panel and paired-device list; `scripts/serve-phone.sh` (`tailscale serve --https=8444`, refuses to steal an occupied slot, `--off` undoes it); smoke + e2e extensions.
  - **Snippets expand LAST, after polish, on both paths** — the local model never sees saved text, so an address or signature is inserted exactly as typed. `_run_asr` now returns `polish_input` (what the model sees) alongside `fallback_text` (what gets pasted). A test asserts the polish input never contains an expansion. The trade — a polish that paraphrases the trigger away loses the expansion — is recorded in `docs/DEFERRED.md`.
  - Verified against the **real tailscale serve proxy**, not a simulated header: `/phone` loads with no token (200), `/api/history` without one is 401, a wrong code is 401 and the real code survives the typo, the right code returns a 43-char token, the same code a second time is 401 `pairing_expired`, the token then works, a phone cannot mint a code or unpair a device (401 both), a real **m4a** dictation with `source=web` came back polished in **1917 ms warm** (asr 1238 / polish 674), and revoking the device made it 401 immediately. Live snippet expansion kept `"Q3 BUDGET PACK v4 (do not reword)"` verbatim through the polish; a quick-learn saved from the phone changed the very next dictation.
  - 205 fast + 16 slow pytest, 69 + 22 Swift — all green. 48 new tests (`test_snippets.py`, `test_pairing.py`, `test_phone_api.py`). `scripts/e2e-launchagent.sh` GREEN including the whole pairing path, a phone dictation over the proxy, revocation, and a check that no token or pairing code reaches the log. `scripts/smoke.sh` now fails loudly if the tailnet page stops answering **or** if the door opens without a token.
  - **Four defects found and fixed.** One before the phase even started: the smoke gate went red on an intermittent test failure that turned out to be real — the consumer published a history variant *before* `queue.succeed()` and compensated afterwards, so a cancelled job could briefly show a variant that was about to vanish; `succeed()` now takes a `publish` callback that commits inside the same transaction. Three from using the UI: `.hidden` had no CSS rule outside `.panel`/`.toast` (the pairing panel showed an empty code box and a Cancel button with nothing to cancel); the ten-second history refresh wiped out a quick-learn form mid-typing; and `/static` was cacheable, so a fix would reach the Mac and never a phone pinned to the Home Screen.
  - Contract changes, all additive and all in `docs/CONTRACTS.md` in the same commit: the pairing family + `GET /phone` (naming which routes are loopback-only and which one is deliberately unauthenticated); exact behaviour pinned for quick-learn and snippets, both already named in v1; `polish_input` added to the ASR result payload. No frozen field changed meaning; the golden fixtures are untouched.
  - Deviations: the phone's token lives in `localStorage`, not the iOS Keychain — a web page has no Keychain access (the Phase 3 native app will use it, as planned); the "Flow Dictate" Shortcut ships as three steps in `docs/CHECKLISTS.md` rather than a file, because a `.shortcut` cannot be generated without Apple's signing and the shortcut is deliberately trivial (Open URL, no token); the Home-Screen icon and its generator are unplanned additions, because an A2HS page with no icon gets a screenshot of itself. No QR code for the pairing URL — `docs/DEFERRED.md` explains why.
  - Housekeeping: every piece of test data created during verification (a paired device, a snippet, a vocabulary entry, four dictations) was removed from Anthony's live database afterwards. A concurrent Claude session was finishing the Phase 1 walkthrough in this repo when this one began; an auto-checkpoint also committed work in progress mid-session and had to be squashed. Both are noted in `docs/HANDOFF.md`.
  - **Independent review (fresh agent, rubric: authority / data loss / concurrency / privacy / does it work for him) found THIRTEEN more, all fixed** — full list in commit `9a69b1b`, summary in `docs/HANDOFF.md`. The one that mattered: **a phone dictation was destroyed by any upload failure**, while the contract and the manual both promise no dictation is ever lost; the recording is now kept and offered back with a retry that reuses the same `request_id`. Also: no client timeout (a wedged daemon meant "Transcribing" forever with a dead button); a 401 mid-upload wrote its explanation into an element the pairing screen had just hidden; double-tapping during Safari's permission sheet orphaned a live microphone stream; the pairing throttle was a check-then-act race that let 32 concurrent guesses through a window meant for 10; `Database.write()` is now reentrant so a `publish` callback that forgets `conn=` can no longer roll back the outer transaction with an opaque error; a snippet trigger containing "new line" could be saved and could never fire; and `GET /`/`/static` were undeclared ungated surfaces (off-machine `/` now redirects to `/phone`). **Two overstated claims corrected**: "the AI cleanup never sees them" is true of the local model and false of Re-polish with Claude sitting in the same row, and CONTRACTS.md's bold fallback-text formula had become false in the same commit that documented snippets joining that path. The reviewer independently confirmed the auth model, the snippet pass against hostile input, the transaction semantics, the absence of any token/transcript logging, and the absence of XSS.
  - Open item: Anthony's ~6-minute phone setup in `docs/CHECKLISTS.md` → "Phase 2". That is what formally closes the phase and earns the `phase-2-good` tag; everything automatable is already green.
  - Next: Phase 3 (iPhone keyboard + container app, checkpoint ladder) in a fresh chat.

- **2026-08-06 — Phase 3 BUILT AND INSTALLED: the iPhone keyboard dictates into any app.** Commits: `88632c2..<this session>`, branch `phase/3-keyboard`.
  - Built: the dictate/pairing wire types + multipart encoder in `shared/PersonalFlowContracts` (validated against the same golden fixtures Python and the Mac app use); the iOS **Keychain** token, endpoint and paired-device record (`DeviceCredentials`); a **durable spool** that refuses to describe a recording that is not on disk; the HTTP client covering the whole error taxonomy; real capture to **16 kHz mono PCM16 WAV** — the daemon's own hot path, so an iPhone dictation skips ffmpeg entirely; the on-device `SpeechTranscriber` fallback; the session host wiring commands → capture → upload → result; the app's real UI (pairing, session, dictate, last dictation, waiting-for-the-Mac, setup, settings); and the keyboard's progressive states plus its typing rules (auto-capitalisation from the text before the cursor, double-space full stop, backspace repeat, key clicks, per-field return-key label, press feedback, device-proportional height).
  - **`daemon/` was not touched.** The phone needed no new route — Phase 2's `/api/dictate`, pairing family and token gate were already the right shape. `mac-app/` untouched. `project.pbxproj` untouched: six new source files, no project edit, which is what the file-system-synchronised groups were created for in 0B.
  - Verified by **`scripts/verify-iphone-path.sh`** (new): the *shipping* `DictateClient` and `DictationSpool`, run from the Mac against the *real* daemon over the *real* `tailscale serve` proxy. Pairs with a genuine single-use code (43-char token); an unpaired client refuses to send; a real-voice fixture came back **`"Sounds good. See you at seven."` at 100% word overlap in 1808 ms warm** (asr 1107 / polish 694), 14902 ms cold after an idle unload; re-sending the same `request_id` returns the **same `history_id`** (the retry cannot duplicate his history); the same id with different audio is refused `request_conflict`; the spool is empty and the audio gone once delivered. It creates a throwaway device and dictation and deletes both.
  - Tests: 21 Swift contract (was 9) + 28 KeyboardCore (was 13) + **31 AppCore (new)** + 69 Mac app + 213 daemon fast, all green. `smoke.sh` and `precommit.sh` now run the AppCore suite. `DictationAudioFormatTests` writes a real WAV with the shipping settings and parses the RIFF header byte by byte, so a change that quietly pushed every iPhone dictation onto ffmpeg fails a test rather than just feeling slower.
  - Both iOS targets build clean for simulator and device; the device build is **installed on Anthony's iPhone**, App Groups GRANTED on both profiles, profiles expire 2026-08-12.
  - **One real defect written and caught before it shipped:** the audio tap closure was `@Sendable` but captured `self`, a `@MainActor` class — which re-introduces the exact Phase 0B `EXC_BREAKPOINT` crash and compiles just as cleanly either way. It now captures a small locked `WriterBox` and never `self`. Found by reading the closure against the 0B lesson, not by any test; recorded in `docs/HANDOFF.md` so the lesson is now "`@Sendable` is necessary and not sufficient".
  - Contract amendments (additive, in `docs/CONTRACTS.md` in the same commit): the result payload's `state` values are pinned (`recording` → `uploading` → terminal, anything unrecognised treated as progress and never inserted); how long the keyboard waits is specified — the 1.5 s ack-timeout now only answers "is anything listening?", after which liveness is the app's heartbeat with a 420 s cap, because a flat ten-second deadline would fail every cold-Mac dictation; and `is_polished: false` is documented as the marker of the on-device fallback.
  - **Deviation, stated plainly: the checkpoint ladder was not run as eight separate device installs.** Rungs 1–5 (contracts, QWERTY, keyboard behaviours, container session, command wiring) were already standing and device-verified in Phase 0B. The new work was built in rungs with a test gate each, verified from the Mac against the real daemon, then installed once. What is genuinely device-only — microphone, App Group, keyboard — is a single ~12-minute walkthrough rather than eight. The ladder's letter was traded for its purpose; a future phase that adds genuinely new device behaviour should not assume the same trade.
  - Other deviations: the 0B evidence screen was replaced by the product UI (findings archived in `spikes/phase0b-evidence/`, code in git history); `ios/AppCore` now also builds for macOS so its pure logic is covered by `swift test` with no simulator; `VerifyPhonePath` is a new Mac-only executable target that Xcode never links into the app.
  - Open item: Anthony's ~12-minute walkthrough in `docs/CHECKLISTS.md` → "Phase 3". That is what formally closes the phase and earns `phase-3-good`; everything automatable is already green. The ~6-minute Phase 2 setup is still outstanding too and pairs the app in step 1.
  - **Independent review (fresh agent, rubric: iOS concurrency and lifecycle / can the wrong text reach the wrong field / battery and resources / do the docs lie / data loss) found TEN more defects, all fixed** — full list in `docs/HANDOFF.md`. The three that mattered most: **any** audio route change deleted the recording in progress, and `setCategory`/`setActive` posts one itself, so a notification chime mid-dictation broke "no dictation is ever lost"; a single failure left the keyboard's mic key **permanently disabled** for the life of that instance, which is exactly the state a person wants to retry from; and one undeliverable recording **blocked the entire retry queue for fourteen days**, after which the sweep deleted everything queued behind it, while the app told him "nothing is lost, they will be sent". Also: nothing capped a recording and the idle timer skipped while one was open (an orphaned dictation would hold the microphone until the battery died); `insert()` reported "Inserted" without checking the keyboard was still on screen; `results/*.json` accumulated transcript text in the shared container forever; concurrent retries double-uploaded; auto-insert could fire into a different field of the same app while the manual promised otherwise; backspace repeated with no lead-in so a tap deleted three characters; and the letters plane had no `.` or `,`. Four regression tests added. The reviewer independently confirmed the audio tap closure (the Phase 0B crash class has not recurred), `InsertPolicy`'s ordering, the App Group's atomic writes, the token's handling end to end, the spool's locking, and both typing rules as sound.
  - After the fixes: rebuilt, re-installed on the phone, and `scripts/verify-iphone-path.sh` re-run GREEN — **1775 ms warm** (asr 1139 / polish 628), 100% word overlap, retry still idempotent. 21 + 32 + 31 + 69 Swift and 213 daemon tests green; `precommit.sh` GREEN; `smoke.sh` GREEN (the Mac path is untouched).
  - Next: Phase 4 (Command Mode on the Mac) in a fresh chat.

- **2026-08-06 — Phase 3B BUILT AND INSTALLED: the keyboard dictates on its own, with the app closed.** Commits: `efd0c55..<this session>`, branch `phase/3b-keyboard-product`.
  - **The session ceremony is gone.** The keyboard records to 16 kHz mono PCM16 WAV in the shared container and POSTs `/api/dictate` itself with `source=iphone_keyboard`. Tap, speak, tap. `daemon/` was **not touched** — Phase 2's route was already the right shape — and neither was `mac-app/` or `project.pbxproj`.
  - Built: `KeyboardDictation` (record → upload → insert, with the level meter, the 240 s cap that *delivers* what it captured, and a minimum length so silence is refused locally instead of round-tripping); the shared Keychain access group on both targets plus a one-time migration off the Phase 3 app-private item; a keyboard audio-session policy that **ducks** other audio rather than stopping it and releases the microphone the moment he taps Done; the reference UI (☰ and a **Start** pill above the keys, recording replacing the key rows with ✕ / level meter / **Done**, bottom row `123 · (globe) · space · return`); the container app as a **console** — Home with history grouped by day plus copy and quick-learn, Dictionary, Snippets, Settings — all clients of routes the daemon already served; and a **Finish setup** card that can tell "no Full Access" from "paired, but the keyboard cannot see the pairing".
  - **Structural change:** `KeyboardCore` is now the extension-safe core and `AppCore` depends on it and re-exports it. Credentials, endpoint, HTTP client, spool, recorder and audio format moved there. The alternative — a fourth local package — would have required registering it in the frozen pbxproj; `KeyboardCore` was already registered, so this cost zero project churn. `KeyboardCoreExportTests` fails if the re-export is removed.
  - **The guardrail, half kept and half given up, deliberately:** no ML in the keyboard, ever — unchanged. "Never owns network retries" — the keyboard now makes exactly **one** upload attempt, because an extension that cannot upload cannot dictate without the app, which was the entire complaint. Retries stay the app's: an undelivered recording waits in `keyboard-spool/` in the shared container and `SessionHost` drains both spools oldest-first. The honest cost, recorded in `docs/DEFERRED.md`: **offline dictation from the keyboard arrives later in History, not instantly in the field**, because the on-device fallback is ML and therefore lives in the app.
  - Verified: **`scripts/verify-iphone-path.sh` GREEN** after the move — real daemon, real tailnet proxy, `"Sounds good. See you at seven."` at **100% word overlap in 1502 ms warm** (asr 908 / polish 588), retry idempotent, `request_conflict` on a mismatched replay, spool empty afterwards. **Both signed binaries carry `keychain-access-groups = ["U68DJQ225F.com.anthony.personalflow.shared"]`** (`codesign -d --entitlements` on the app and on the `.appex`), and the free team's profile grants `U68DJQ225F.*`, so the entitlement survived signing — the strongest evidence obtainable without the phone in hand. 70 KeyboardCore + 7 AppCore + 21 contract + 69 Mac app + 213 daemon tests green; `precommit.sh` GREEN; `smoke.sh` green on every check but the working-tree one (the Mac path is untouched). Both iOS targets build clean and the device build is **installed on Anthony's iPhone**.
  - Deviations: `KeyboardCore` now holds app-shared code, so its name under-describes it; the `,`/`.` keys were removed from the letters plane per the plan, which reverses a Phase 3 review fix — **and the plan's stated reason is wrong**, iOS's own stock keyboard does have both, so this was implemented as Anthony's recorded instruction and as a match to his reference, with the cost (a comma is now a trip to `123`) written down in `docs/DEFERRED.md`; the checkpoint ladder was again a build-and-test gate per rung with one device install at the end; the Phase 2 and Phase 3 walkthroughs are superseded by the Phase 3B one rather than run first.
  - **The durable lesson, and it is about this plan, not the code:** an inherited constraint that shapes an entire architecture has to be one of the things a feasibility phase actually tests. Phase 0B tested eight things and not the sentence the whole iPhone design was built around.
  - **Independent review (fresh agent, rubric: credentials / can a dictation be lost or duplicated / extension lifecycle and resources / does the UI tell the truth / regressions / do the docs lie) found NINE defects, all fixed** — full list in `docs/HANDOFF.md`. The three that mattered most: **the Home tab could never load**, because `appendingPathComponent` escaped `?` into `%3F` (confirmed against the live daemon — correct form 200, escaped form 404); **every non-retryable refusal deleted the recording**, including `unauthorized`, which breaks "no dictation is ever lost" for a problem a re-pair fixes in seconds; and **the keyboard could report "Inserted" without inserting** and then offer only a discard. Also: recording while unpaired then deleting it; the cap sitting exactly on the daemon's 240 s while being polled, so it produced files the Mac refused; the microphone request dropped from the app's `.task` (the Phase 1 Mac bug's shape); two processes racing on the shared spool; the sweep able to delete a recording mid-capture; and nine false claims in comments and docs. 14 regression tests added. The reviewer independently confirmed the Keychain migration, the token's handling end to end, the audio tap closure, retry idempotency, and that `mac-app/`, `daemon/` and `contracts/` are byte-identical since before Phase 3.
  - After the fixes: rebuilt, re-installed on the phone, entitlements re-confirmed on both signed binaries, `verify-iphone-path.sh` GREEN, `precommit.sh` GREEN, `smoke.sh` GREEN. 78 KeyboardCore + 14 AppCore + 21 contract + 69 Mac app + 213 daemon tests green.
  - Open item: Anthony's ~8-minute walkthrough in `docs/CHECKLISTS.md` → "Phase 3B". That is what closes the phase and earns `phase-3B-good`; everything automatable is already green.
  - Next: Phase 4 (Command Mode on the Mac) in a fresh chat.

## Amendment 2026-08-06 — the session ceremony is wrong, and the plan's premise is why

Anthony's verdict after first real use: *"It doesn't let me dictate from the keyboard. It just
says to open it up to start a session… I want to be able to use it the same way that Wispr Flow
is done."* He is right, and the fault is in this plan, not in the build.

**The premise that was never tested.** The Architecture section states, flatly:
*"keyboard extensions cannot record or launch the app"*. Everything else on the iPhone side —
the foreground-armed session, the App Group command files, the honest dead-session state, the
30-minute expiry — exists only to work around that sentence. Phase 0B tested App Groups,
background capture, the command round trip, extension memory and keyboard availability. **It
never tested that sentence.** It was inherited as fact from the planning session.

**What is now known:**
- The audio APIs are *not* extension-forbidden: `AVAudioSession`/`AVAudioEngine` compile in the
  keyboard target under `APPLICATION_EXTENSION_API_ONLY = YES` (2026-08-06).
- Anthony's own reference screenshots of Wispr Flow's iOS app show no session concept anywhere:
  its app is a console (Home / Dictionary / Snippets / Style / Scratchpad) and its keyboard is
  advertised as working "in any app" on its own.
- `MicrophoneProbe` (shared package) measures the runtime half — permission, session activation,
  engine start, real buffers — from inside the real keyboard extension, and reports through the
  app's `diagnostics.json`.

**The corrected architecture, if the probe passes.** The keyboard becomes the primary client and
the app becomes a console, which is what the product should have been:

- Keyboard: mic key → record 16 kHz mono WAV into the App Group → POST `/api/dictate` → insert.
  No session, no app trip, no ceremony. Wispr parity.
- The plan's guardrail *"keyboard extension never loads ML, never owns network retries"* keeps its
  first half absolutely (no ML, ever) and loses its second half: an extension that cannot upload
  cannot dictate without the app, and that is the whole complaint. **Retries** still belong to the
  app — the keyboard hands a failed recording to the App Group and the app drains it later.
- The token must therefore be reachable from the extension: a shared `keychain-access-groups`
  entitlement, not the app-private item Phase 3 used.
- Memory: measured 11.1 MB used / 165.9 MB available in the 0B gate. Recording plus one POST fits;
  re-measure it as a gate, do not assume.
- `SessionHost` keeps the *app*-side dictation path and the spool. The command-file protocol stays
  for the app's own use, and the dead-session UI becomes unreachable in normal use rather than
  being the first thing Anthony ever saw.

**If the probe fails**, the ceremony is a real iOS constraint rather than an inherited assumption,
and it must be said to him plainly in those terms — with the probe output as evidence.

**Also captured from the reference screenshots** (product intel, not scope for now): Wispr's app is
five tabs — Home (history, grouped by day, with a Retry affordance on failures), Dictionary,
Snippets, Style (a tone preset, changeable from the keyboard itself), Scratchpad. His live Wispr
data to migrate in Phase 5: ~12 dictionary words (incl. Codex, Tibo, WAPLE, Sabbath, Anthony) and
3 snippets (`my Flow referral`, `my email address`, `organize thoughts prompt`).

### Confirmed 2026-08-06 by Anthony's own screenshots — a keyboard CAN record

`IMG_4240` is the proof and it is not ambiguous: the Wispr Flow **keyboard** is mid-dictation —
"Listening / iPhone Microphone", a live waveform, ✕ / style / ✓ controls — with **the orange
microphone indicator lit in the iOS status bar** and no containing app opened. A shipping product
does, on this exact iPhone, the thing this plan asserted was impossible.

So the premise is dead, and with it the session ceremony. `MicrophoneProbe` is now a diagnostic
for *our* implementation, not the decision — the decision is made.

### Phase 3B — the keyboard becomes the product (next chat)

**Goal, in Anthony's words:** *"the same way that Wispr Flow is done."* Tap, speak, tap. No app.

**Keyboard (`ios/Keyboard` + `KeyboardCore`)**
1. Records directly: `AVAudioSession` + `AVAudioEngine` → 16 kHz mono PCM16 WAV in the App Group
   (the daemon's hot path — reuse `DictationAudioFormat`, do not re-derive it).
2. Uploads directly: `POST /api/dictate`, `source=iphone_keyboard`. The token must therefore be
   reachable from the extension — add a shared `keychain-access-groups` entitlement to BOTH
   targets and move `DeviceCredentials` onto it. This is the one real entitlement change.
3. Keeps the guardrail's first half absolutely: **no ML in the keyboard, ever.** Loses its second
   half deliberately — an extension that cannot upload cannot dictate without the app, which is
   the entire complaint. Failed uploads are handed to the App Group and drained by the app's
   existing spool + retry, which already exists and already works.
4. **Re-measure extension memory as a gate** (0B baseline: 11.1 MB used / 165.9 MB available).
   Recording plus one POST should fit easily; prove it rather than assume it.

**Keyboard UI, following the reference (`IMG_4239`, `IMG_4240`)**
- Idle: a row above the keys — ☰ on the left, a large white **Start** pill with a waveform glyph on
  the right. Dictation is a prominent control, not a small key competing with letters.
- Recording: the key rows are **replaced** by a panel — ✕ cancel (left), ✓ done (right), an
  animated level meter, and "Listening" plus the input route name.
- Bottom row matches iOS and the reference: `123` · space · `return`. Drop the mic key (it moved to
  the pill) and drop the `,`/`.` keys added on 2026-08-06 — neither iOS's stock keyboard nor the
  reference has them, and the double-space full stop already covers it.

**Container app becomes a console, not a launcher** (`IMG_4233`–`IMG_4238`)
- Tabs: **Home** (history, grouped by day, retry affordance on failures) · **Dictionary** ·
  **Snippets** · **Settings**. Every one of these is already served by the daemon —
  `/api/history`, `/api/vocabulary`, `/api/snippets` — so this is a client, not new backend.
- A "keyboard needs to be set up" card with a **Finish setup** button when the keyboard is not
  enabled or Full Access is off, instead of today's silent dead end.
- Keep the app's own dictate button and the spool. `SessionHost`'s command-file protocol stays for
  the app's own use; the dead-session UI stops being the first thing he ever sees.

**What must not regress:** the Mac (`mac-app/`, untouched), the daemon (untouched — no new route is
needed), the phone web page, and the pairing model. `docs/CONTRACTS.md` gains the keyboard as a
direct `/api/dictate` client; the App Group protocol stays for app-side dictation and for handing
failed uploads back.

## Amendment 2026-08-06 (filed, not scheduled) — an external Wispr Flow analysis

A research report on Wispr Flow — the product this project replaces — was read against the
code as it stands after Phase 3. The reading is in
[docs/WISPR-GAP-ANALYSIS.md](docs/WISPR-GAP-ANALYSIS.md).

**It schedules nothing.** This file is still canonical; items adopted from it get a phase
here, at a phase boundary, with Anthony's say-so. Three things in it bear on decisions this
plan has already made, so they are named here rather than left in a second file:

1. **Four of the report's own Critical recommendations for Wispr describe defects this
   project does not have** — cloud-only processing, an iPhone keyboard that cannot type,
   unreliable insertion, and no programmable API. Decisions 2 and 3 and the Phase 1
   disk-before-POST rule were made before the report existed and are independently supported
   by it. Section 4 of the analysis lists these so a later session does not reopen them.
2. **Phase 4 should be read against the analysis's item B3 before it is built.** A
   `/api/command` designed for one anonymous instruction is a different route from one
   designed for named, saved, shortcut-bound instructions (Wispr's "Transforms"). The second
   costs almost nothing extra now and a rewrite later. This does not widen Phase 4's
   deliverable — it is a shape decision inside a route the phase already ships.
3. **`max_audio_seconds` is 240.** Wispr allows twenty minutes on desktop, and the report
   only flags its *Android* five-minute cap as a limitation. We are tighter than the product
   being replaced, on the platform that matters most. Analysis item A1.

**Explicitly out of scope, recorded once so it stays that way:** everything enterprise (SSO,
SCIM, MDM, audit logs, compliance attestations), cloud sync and residency, non-Apple
platforms, languages beyond English — and **Notetaker-style meeting capture**, which
`personal-plaud` already owns on this Mac (port 8823, which the port-hygiene rule says never
to touch).
