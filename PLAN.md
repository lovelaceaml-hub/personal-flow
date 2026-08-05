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
