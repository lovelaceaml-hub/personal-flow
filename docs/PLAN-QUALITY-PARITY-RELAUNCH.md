# Personal Flow — quality-parity relaunch plan

- **Status:** Planning complete and independently reviewed; **Step 1 complete (2026-08-19, commit `160acba`); Step 1A is next** — see the canonical `## Build log`.
- **Owner:** Anthony.
- **Implementation lane:** Codex only, one fresh Codex task per section.
- **Plan date:** 2026-08-17.
- **Supersedes for future work:** the implementation sequence in `PLAN.md`; the prior phase history remains evidence, not the active plan.
- **Required reading:** [audit](AUDIT-2026-08-16.md), [research](RESEARCH-VOICE-DICTATION-2026-08-16.md), [product brief](PRODUCT-BRIEF.md), [journeys](USER-JOURNEYS.md), [design gate](DESIGN.md), [hosting boundary](HOSTING-DECISION.md).

## Desired result

Personal Flow becomes Anthony's dependable, private replacement for everyday typing on his Mac and iPhone. It delivers faithful final text, survives interruptions without re-speaking, provides a real full iPhone keyboard, and proves its local/confidential boundary. It does not become a public product, meeting app, voice operating system, or HIPAA tool.

## Locked product contract

- Single-person, English-only, Mac+iPhone; reliable 20-minute sessions.
- Everyday cross-app writing is primary; final text only, no live partial insertion.
- Conservative local cleanup with semantic guards; raw output wins when uncertain.
- Encrypted 30-day transcript history with pin/export; local audio playback for 14 days.
- General profile first; user-created profiles, Mac per-app mapping, iPhone remembered manual picker.
- Bounded nearby-field context, local only, visible, capped, denylisted, and excluded from secure fields. No Screen OCR.
- Temporary Mac pill with route, waveform, elapsed/cap, Stop, Cancel; rebindable keys/mouse; hold/toggle.
- Saved transforms/examples with diff, Accept/Undo/Copy/Retry. Local transforms may auto-apply; cloud never does.
- Anthropic and OpenAI BYOK are previewed, confirmed egress with Keychain keys and content-free audit events.
- Personalization sync is an encrypted local replica over Tailscale, Mac-authoritative; no iCloud history/audio.
- Touch ID/Face ID/device passcode app lock with short re-lock.
- Free weekly iPhone signing remains accepted; automation and an honest emergency fallback are mandatory.
- A custom keyboard cannot use the microphone or generally open its containing app through a supported public API. iPhone capture must start through an approved public app/Action Button/Control Center/Shortcut entry; the keyboard may arm a request but cannot promise to launch the app.
- Existing tracked voice fixtures remain in the private repository by Anthony's explicit exception. New personal benchmark audio is encrypted and local-only.
- Confidential-ready target for ordinary personal/company text. Real patient data/PHI remains prohibited.

## Explicit exclusions

Public launch, Windows, Android, iPad, Apple Watch, meetings/Notetaker, Notes/Scratchpad, MCP/agents, Screen OCR, live partial text insertion, PHI/HIPAA claims, automatic cloud processing, and automatic publication/deployment.

## Runtime and review policy

Every section starts in a **fresh Codex task**. The task reads this plan, its canonical `## Build log`, and the closest `AGENTS.md`, completes only its section, updates evidence/docs, receives the required independent review, commits, pushes, and stops. A section never silently absorbs a later section. The `## Build log` near the end of this plan is the only authoritative cross-section status table; each section's local `### Section record` is supporting detail. Each normal completed section uses two commits: an implementation commit `I` containing the reviewed product/docs/evidence change, followed by a metadata-only handoff commit `H` that updates the Section record and canonical row together with `I`, exact verification/review status, and any gate. Step 10 may first create the reviewed, content-safe direction checkpoint `D10` so Anthony chooses from immutable evidence before prototype work. Step 15B is the explicit no-product-change trial exception and uses the reviewed content-free protocol checkpoint `T0`, daily checkpoints `T1`–`T7`, and handoff `H15B`. Later sections validate the prior `H` at branch HEAD and its referenced implementation/candidate ancestor; they never infer status from an impossible self-referential hash.

**Model / effort / agent / reviewer choices**

- **Controller and architecture:** tuned `planner_sol` role: Codex `gpt-5.6-sol` at pinned `max` effort; fallback `gpt-5.6-terra` at `high` only when Sol is unavailable, recorded in the Build log.
- **Implementation:** tuned `executor_luna` production role from a Sol-approved capsule; fallback Terra at `high`, explicitly recorded.
- **Independent code review:** native Codex `/review` with Sol for every section; `reviewer_terra` may be added for concurrency/reliability adversarial review.
- **Second-family review:** read-only Claude Opus at high effort where the section says `Review: Sol + Opus`. Build a new owner-only (`0700`) temporary review repository under `/private/tmp/personal-flow-opus-review-<step>-<short-commit>/` containing only `review-brief.md`, the explicitly named plan/contract excerpts, `diff.patch`, content-free verification results, and `manifest.sha256`. Leak-scan and manually enumerate it; it may contain no credentials, corpus/audio, history, transcripts, personal vocabulary, signing profiles, or other payload data. **Step 10's separately authorized visual-review bundle is the sole exception to the text-only file list:** it may also contain the exact privacy-safe rendered PNG state boards/contact sheets and self-contained static prototype files named in its manifest, with fictional content only, no external network references, and no executable file/system access. Opus must actually inspect the rendered images; if the selected CLI/model cannot read them, the visual review remains pending. Obtain Anthony's explicit authorization for that exact manifest and the destination **Claude Opus by Anthropic**. Run Claude with that temporary repository as its working directory and only that directory in `--add-dir`, plus `--safe-mode`, `--no-session-persistence`, `--tools Read`, `--strict-mcp-config`, an empty MCP configuration, and `--permission-mode plan`; never point Claude at `/Users/anthony/Projects/personal-flow` or its worktree. Before sending the real bundle, run a content-free permission probe and require a denied read of a harmless sentinel outside the temporary repository; if the CLI cannot prove that boundary, do not invoke Opus and leave review pending. Record the exact command flags and denial evidence, then delete the temporary bundle after recording its manifest hash and verdict. Failure, missing authorization, or an unproven sandbox leaves the gate pending with a complete copy-paste brief; it is not silently waived.
- **User decisions:** Anthony is asked at the explicit product choice/freeze gates in Steps 5, 10, and 15; before each bounded Rule 15 production-maintenance window for exclusive ML/model evidence; whenever a `Sol + Opus` section needs authorization for its exact temporary review bundle; or when implementation discovers a materially different product fork. Review authorization is a privacy gate, not a reopened product decision.

Runtime mapping for every setup card:

- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)

## Global rules and release gates

1. Never test benchmark fixtures against the live database or overwrite Anthony's live history/settings.
2. No new transcript, audio, credential, token, signing profile, or private payload enters Git, logs, screenshots, or review prompts.
3. Every accepted recording has exactly one request identity and durable delivery state. Automatic insertion is at-most-once; if a client dies after the OS may have inserted text but before acknowledgement is durable, the request becomes `insertion-uncertain`, never auto-replays, and presents retained text plus manual Compare/Copy/Mark inserted/Insert anyway recovery.
4. Raw ASR is immutable. Cleanup, correction, delivered text, and cloud output are separate variants with provenance.
5. UI implementation Steps 11–13 cannot start until Step 10 records Anthony's approved direction and frozen clickable prototype in [DESIGN.md](DESIGN.md).
6. “Confidential-ready” remains false until Step 3's controls and Step 15A's independent verification pass. “HIPAA-ready” is always false in this plan.
7. Wispr remains installed/paid until Step 15B's one-week side-by-side trial passes and Anthony explicitly chooses the switchover in Step 15C.
8. `main` is not merged and no release tag is created until Step 15C. Each normal implementation section uses the recoverable `I` then metadata-only `H` commit sequence defined above and pushes both only to the authorized private repository. Step 10 may add reviewed direction checkpoint `D10` before Anthony selects. Step 15B is the trial exception: it makes no product/source change and may add reviewed content-free protocol checkpoint `T0`, daily trial checkpoints `T1`–`T7`, and its metadata-only `H15B` summary.
9. No private API, responder-chain trick, or undocumented extension escape may be used to launch Personal Flow from the iPhone keyboard. Step 10 must show Anthony the supported initiation choices before freezing the phone journey.
10. Step 1's first mutation creates branch `codex/personal-flow-quality-parity` from the exact reviewed planning commit and checks it out as the canonical implementation worktree at `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity`; every Step 1 source/doc/script edit then occurs there. It creates a dependency-only pinned Python environment at `/Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv`, adds `.worktrees/` and `.toolchains/` to the root checkout's local exclude before creation and to the worktree's tracked allow-list in `I`, and records branch/base/lock hashes in `H`. Steps 1A–15C execute only worktree source until Step 15A installs an immutable candidate outside it; their absolute paths below deliberately point there. The shared toolchain may provide executables and installed packages only, must import Personal Flow source from the worktree, and is never the production LaunchAgent runtime. The root checkout and live daemon remain on their last verified source/runtime until Step 15A performs an explicit backup, migration, immutable release-candidate install, and bounded cutover.
11. Every pre-release iPhone build in Steps 1A–14 uses isolated development identities: visible app name `Personal Flow Quality Parity`, visible keyboard name `Personal Flow Quality Parity`, an obvious non-production test icon marker, app `com.anthony.personalflow.qualityparity`, keyboard `com.anthony.personalflow.qualityparity.keyboard`, App Group `group.com.anthony.personalflow.qualityparity`, shared Keychain access group `$(AppIdentifierPrefix)com.anthony.personalflow.qualityparity.shared`, and service `com.anthony.personalflow.qualityparity.device`. Settings, the Home Screen/App Library, and the keyboard picker must make the production and test entries unmistakable. Quality-parity code must not query, migrate, delete, or fall back to production Keychain groups/services, bundle IDs, App Group, installed artifacts, or containers. Step 15A alone may build a production-identity candidate after a verified backup and explicit cutover gate.
12. Pre-release Mac/iPhone tailnet tests use only launchd label `com.anthony.personal-flow.quality-parity`, loopback daemon port `8827`, tailnet HTTPS port `9444`, and ignored state root `/Users/anthony/Projects/personal-flow/.quality-parity-state`. Step 1 reserves and fail-closes these values without mutating Tailscale. A section that needs tailnet access snapshots and canonically normalizes Serve state, adds only `9444 → 127.0.0.1:8827`, verifies the existing `8444 → 127.0.0.1:8825` identity/backend/config hash is unchanged, and removes only the quality-parity route/agent at section end unless the Build log explicitly hands it forward. No pre-release task may bind, proxy, stop, or reconfigure production ports 8825/8444 except the temporary exclusive-model maintenance protocol in Rule 15, which never changes production source, state, or Serve configuration.
13. A `Sol + Opus` section may implement and run local verification before review authorization. Before invoking Claude, it must enumerate the exact temporary bundle/manifest/hash in the task and obtain Anthony's explicit authorization for that payload and **Claude Opus by Anthropic**. Missing authorization or failed sandbox proof leaves the next gated commit uncreated and the section pending. After each review, delete its bundle and record manifest/hash, authorization/destination, sandbox-denial evidence, exact safe-mode command, verdict, and deletion. Normally the review precedes implementation commit `I`, which is followed by metadata-only `H`. Three staged exceptions are explicit: Step 10 reviews and commits direction evidence as `D10` before Anthony selects and before prototype work; Step 15A completes pre-`I15A` source reviews, creates `I15A`, builds/installs exact `I15A`, then completes a second separately authorized content-free post-install evidence review before `H15A`; Step 15B completes a separately authorized pre-trial protocol/checkpoint-schema Opus+Sol review, commits the exact reviewed method as content-free `T0`, then creates only `T1`–`T7` checkpoints pinned to `T0` and completes a second post-trial Opus+Sol summary review before `H15B`. None may silently change lane, weaken a review, or create the next gated commit early.
14. Every pre-release Mac package uses app name `Personal Flow Quality Parity`, bundle/preferences identifier `com.anthony.personal-flow-menubar.quality-parity`, install path `/Applications/Personal Flow Quality Parity.app`, disabled login item, forced endpoint `http://127.0.0.1:8827`, and isolated client state/log root `/Users/anthony/Projects/personal-flow/.quality-parity-state/mac-client`. Its build/install/quit scripts must reject the production app name, bundle/preferences, login item, process, `/Applications/Personal Flow.app`, port 8825, and `~/.personal-flow`. Global trigger listeners are disabled by default. Hardware tests may enable only the reserved non-overlapping chords Control-Option-Command-D (dictate), Control-Option-Command-E (command), and Control-Option-Command-V (paste last), then must prove the production Right Command/Right Option listeners did not react. If any OS/app conflict prevents that proof, obtain Anthony's explicit maintenance approval, snapshot/quit only the production menu app, run the test, disable the quality-parity listeners, restore the exact production app, and verify hashes/preferences/login identity plus no production-history delta. Step 15A alone builds and installs production identity.
15. MLX/Metal/model tests and benchmarks require exclusive machine ownership. Before each such gate, obtain Anthony's explicit maintenance approval, drain/verify no active production request, snapshot the exact production plist/launchd/health state, and **boot out the KeepAlive production LaunchAgent** without changing source/data/Serve. Prove its PID/listener are gone and no competing model process remains before starting the quality-parity daemon or model. After the gate, stop the quality-parity model/daemon, bootstrap and restore the exact snapshotted production LaunchAgent, and verify its PID/listener/health before any section can complete. Killing only the child process is forbidden because launchd would restart it. If restoration fails, stop and recover production; never collect latency/memory/thermal evidence with both daemons active. Step 15A may replace this maintenance protocol only after the production runtime itself honors a tested machine-wide model lease.

---

## Step 1 — Establish the truthful baseline and project contract

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol controller; executor_luna owns implementation; fresh Sol `/review` is read-only.

### Execution envelope

- **Project / unit:** Personal Flow — Step 1: Establish the truthful baseline and project contract.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/docs/HANDOFF.md`; `/Users/anthony/Projects/personal-flow/docs/AUDIT-2026-08-16.md`.
- **In scope:** bootstrap-only creation of `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity` from the exact planning commit; then `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`, its `.gitignore`, truthful project docs/index, test/dev configuration, canonical toolchain, `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/baseline-report.sh`, and existing worktree gate scripts named below.
- **Protected / out of scope:** no product feature, live database/history, installed app, signing mutation, Tailscale mutation, model download, merge/tag, or Steps 1A–15C work.
- **Acceptance:** every item under this section's Acceptance evidence, including the supported iPhone-initiation record.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/baseline-report.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`; `git -C /Users/anthony/Projects/personal-flow/.worktrees/quality-parity diff --check`.
- **Completion output:** Build-log facts; changed files/behavior; exact command results and unavailable gates; Sol review status; commit/push status; limitations/deviations; Step 1A handoff.

### Outcome

The repository tells the truth, has one active plan, protects live data from tests and in-progress implementation, and can produce a reproducible baseline report without implying the expired iPhone or historical verification is current.

### Work

1. Before any source/doc/script edit, verify the root checkout is the exact reviewed planning commit, add `.worktrees/` and `.toolchains/` only to that checkout's local `.git/info/exclude`, create branch `codex/personal-flow-quality-parity` from that commit, and check it out at `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity`. Abort if the branch/worktree already exists with a different base. Perform every remaining mutation and command from the worktree; the root checkout stays frozen for the live KeepAlive daemon.
2. In the worktree, add `!/AGENTS.md`, `.worktrees/`, and `.toolchains/` to the repository's allow-list `.gitignore`; also add the exact Step 10 root artifacts `!/package.json`, `!/package-lock.json`, `!/design-contract.config.mjs`, `!/design-fidelity.config.mjs`, `!/performance-quality.config.mjs`, and the parent/child rules needed to track `!/tests/design-fidelity/approved/` while continuing to ignore generated test results. Then create and track top-level `AGENTS.md` with project boundary, active-plan path, live ports/data warnings, fixture exception, verification commands, and one-lane rule. Prove every named future design/performance path is visible to `git check-ignore` before Step 1 closes.
3. Mark legacy `PLAN.md`, old Phase 3 keyboard sections, stale comments/manual claims, and old gap items as historical or superseded; preserve phase evidence.
4. Build a nonmutating `scripts/baseline-report.sh` that reports commit/branch, remote privacy, daemon/port status, signing/profile expiry, data modes, model availability, test capabilities, and open gates without transcript/audio contents.
5. Enforce test/dev data isolation in worktree configuration and scripts; prevent global `CONFIG.recordings_dir` or default ports from reaching live state in tests. The live root source is neither edited nor reloaded.
6. Fix gate scripts that mask build failures or trust stale artifacts. Document environment-limited vs source failures precisely.
7. Close the iPhone initiation feasibility question from current Apple documentation/SDK evidence: record that the keyboard cannot generally launch the container, inventory the supported app/Action Button/Control Center/Shortcut entries, and carry those real options into Step 10.
8. Freeze the production LaunchAgent's current source/commit evidence; create `/Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv` from the pinned lock; and require every later task to run worktree source. Prove the shared environment imports `app` from the worktree, not the root checkout. Add a fail-closed guard that rejects test/dev/migration commands when their source path or data/port targets the live LaunchAgent, `~/.personal-flow`, 8825, or 8444.
9. Reserve and guard the quality-parity test plane—launchd label `com.anthony.personal-flow.quality-parity`, loopback 8827, tailnet HTTPS 9444, and ignored state root `/Users/anthony/Projects/personal-flow/.quality-parity-state`—without creating a Serve route yet. Baseline fails if any is occupied, points at production, or if later route tooling cannot prove 8444 unchanged and remove only 9444.

### Acceptance evidence

- The canonical worktree is created from the exact planning commit before the first edit; root checkout HEAD/diff/source hash and live LaunchAgent source remain unchanged through Step 1. Closest worktree `AGENTS.md` is tracked (`git ls-files --error-unmatch AGENTS.md`), points to this plan, and can orient a fresh task without chat history.
- A clean synthetic profile proves all automated tests/benchmarks write outside `~/.personal-flow` and ports 8825/8444.
- Baseline report exits nonzero for expired profiles, invalid signing, non-private permissions, or stale artifacts and never reads content fields.
- README, HANDOFF, USER-MANUAL, CHECKLISTS, CONTRACTS, gap report, and project index agree on current release status and iPhone architecture.
- The supported iPhone initiation decision record contains no unproven keyboard-launch promise and gives Step 10 two or more viable public-API journeys to prototype.
- The canonical worktree plus dependency-only toolchain proves code/schema edits and isolated launchd tests import worktree source and cannot change or migrate the live daemon's source, database, recordings, ports, or process; the guard fails on each live target.
- The test-plane reservation is content-free and inactive: ports 8827/9444 and label `com.anthony.personal-flow.quality-parity` are available or reported as a blocker, `.quality-parity-state` is ignored, and a dry-run Serve mutation/cleanup plan identifies 8444 as immutable.
- Fast tests and all source-build checks available in the real environment are rerun; unavailable hardware/Metal checks remain explicitly pending.

### Rollback / stop

Worktree/toolchain plus documentation/script changes only. Remove the new worktree/toolchain only through the recorded recoverable cleanup if Step 1 fails; revert `I`/`H` on their branch. Stop immediately if the root checkout, any live process/database, installed app, Tailscale Serve rule, or signing state changes. Do not reinstall yet.

### Section record

- Status: **complete** (2026-08-19).
- Lane: Codex via the `codex-dispatch` flow from a Claude Code coordinator chat (Fable coordinating; `gpt-5.6-luna` executor at max effort, thread `01a01918-d449-7581-a30b-beb58362ff5e`, one attempt with three resume follow-ups; no lane switch). Fallback models were not needed.
- Implementation commit `I`: `160acba766b1fc8f92c2bae1395a7e3c162f7c5a` on `codex/personal-flow-quality-parity` (35 files, 1825+/147−).
- Handoff commit `H`: the commit that carries this record and the Build-log row.
- Bootstrap facts (Rule 10): worktree `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity` created from planning commit `02905cfede316acfabbf7df7f5c8962c5af5d16c`; branch `codex/personal-flow-quality-parity` base `02905cf`; root `.git/info/exclude` gained `.worktrees/` and `.toolchains/` before creation; toolchain `/Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv` = Python 3.13.12 (`/Library/Frameworks/Python.framework/Versions/3.13`), `pip freeze` == `daemon/requirements.lock`, lock sha256 `bfd35bd722775790cbeecd27b4a91762e7ebd668735c500acc55462ab85a5714`, `bin/ffmpeg` shim → imageio-ffmpeg binary; production LaunchAgent evidence frozen: label `com.anthony.personal-flow`, `WorkingDirectory=/Users/anthony/Projects/personal-flow/daemon`, `ProgramArguments[0]=/Users/anthony/Projects/personal-flow/daemon/.venv/bin/python`, root HEAD `02905cf`, clean before and after Step 1.
- Verification (outside any sandbox, 2026-08-19): `scripts/guard-live-targets.sh --self-test` 22/22 expected, exit 0; `scripts/quality-parity-plane.sh check` exit 0 (8827/9444 free, label absent, Serve `8444 → http://127.0.0.1:8825` proven via `serve status --json`, no 9444, state root created 0700); `scripts/baseline-report.sh` exit 1 with 30 OK / 11 FAIL / 8 PEND — FAILs are the truthful baseline (iPhone profiles expired 2026-08-12, no current profile evidence, live data 755/644, installed Mac app provenance unverifiable), recorded in [BASELINE-2026-08-19.md](BASELINE-2026-08-19.md); fast pytest tier 291 passed (incl. new `test_isolation.py`); `scripts/precommit.sh` GREEN at `I` (pytest, 4 Swift suites, plists, framework-free web, privacy, guard, diff-check, tracked AGENTS.md); `scripts/smoke.sh` read-only with 1 PEND (live dictation forbidden); `git diff --check` clean; refusal exits: build-macspike/serve-phone/install-daemon/phone-gates(production identifiers)/PF_SCRATCH_ROOT-into-live-root all exit 3, `verify.sh` exits 2 PENDING; synthetic-profile proof: tests + guard under a fresh `$HOME` created no `~/.personal-flow`, and no live `~/.personal-flow` entry (excluding logs) changed during any run; no listener appeared on 8827/9444.
- Reviews: Claude/Opus read-only code review (Claude grades Codex code) — 1 P0, 3 P1, 5 P2, several P3, all fixed in follow-up 2 (`set -u` empty-array crash, swallowed scratch refusal, fail-open port/path parsing, unguarded pairing endpoint, source-root subpath, `--reinstall` stamp, broad `!/tests/`, stale HANDOFF line); Sol read-only critique (`gpt-5.6-sol`, high) — 19 objections: accepted and fixed #1–#4, #7–#15, #17–#19 (identity/config refusal in phone-gates, build-macspike refusal, allow-list guard for data dir/base URL, Rule 15 preconditions on the three model benchmarks, evidence moved to the ignored state root, App Group PARTIAL/FAIL exit, verify PENDING verdict, baseline signing/provenance/origin-derived privacy/no profile payload, narrowed `tests/` allow-list, canonical Serve JSON parsing, AGENTS.md Rule 12/toolchain wording, decision-record claims limited to what the SDK proves). Deliberately deferred (recorded, not silently dropped): Sol #6 — full Rule 15 snapshot/drain/bootout/restore automation belongs to the first section that actually runs a model gate (scripts now refuse without approval + booted-out production and print the restore requirement); Sol #5 beyond the precondition — reworking `bench_asr.py`/`bench_polish.py`/`real_voice_asr.py` (they also write tracked result files) is Step 5's measurement-harness work; Sol #16's stricter reading was resolved by limiting the decision record to proven public-API "opens the app" journeys (Action Button App Shortcut, Control Center control, widget deep link) and marking `AudioRecordingIntent` as a candidate to measure.
- Deviations from the plan text: (a) worktree/branch/toolchain bootstrap and the venv `pip install` were performed by the coordinator (the sandboxed executor has no network and cannot mutate git), then every source/doc/script edit was executor work in the worktree; (b) SwiftPM scratch moved to `$HOME/Library/Caches/personal-flow-quality-parity/swiftpm` (outside both `~/Projects`, which triggers SwiftPM's disk-I/O failure, and the live `~/.personal-flow`); (c) `.quality-parity-state` is created lazily, mode 0700, by `quality-parity-plane.sh check` — it now exists on this Mac; (d) the executor's first run hit the 60-minute dispatch ceiling while re-running its transcript and was resumed (same thread) for the final message — logged in the orchestrator ledger.
- Unresolved / carried forward: iPhone profiles remain expired and no signed device baseline exists (Step 1A); Swift verification is environment-limited only inside the Codex sandbox (it passed for real on this Mac); Metal/model tiers untested (Rule 15); installed Mac app cannot prove its source commit (Step 15A); `/Users/anthony/Projects/README.md` index row was already truthful and was not edited.

---

## Step 1A — Restore the minimal signed Mac+iPhone device-test baseline

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns the signing boundary; executor_luna owns build/install automation; Opus reviews user-facing expiry/recovery; Sol `/review` is required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 1A: Restore the minimal signed Mac+iPhone device-test baseline.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/HANDOFF.md`.
- **In scope:** Xcode account/Apple Development identity diagnosis; separate quality-parity iPhone bundle/App Group/Keychain configuration; clean app+keyboard build/sign/install; profile/entitlement/App Group/Keychain evidence; a minimal separately signed `Personal Flow Quality Parity` Mac shell with isolated state/endpoint and disabled-by-default triggers; TCC/microphone/Accessibility/hotkey test controls; fail-closed stale-artifact checks; minimal expiry status/alert/reinstall automation; synthetic device-test harness.
- **Protected / out of scope:** production iPhone bundle IDs/App Group/Keychain, production Mac app/bundle/preferences/login item/state/process/hotkeys, their installed artifacts/containers/data, product features, schema/model/UI redesign, private API, $99 purchase, live-data deletion, iCloud history/audio, Tailscale mutation, or Steps 2–15C behavior.
- **Acceptance:** fresh non-stale free-team profiles, valid identities, clean current-source Mac+iPhone builds installed beside production under isolated identities/state, real-device iPhone App Group/Keychain smoke proof, signed Mac TCC/microphone/Accessibility capture smoke proof, non-conflicting trigger evidence, development-data-preserving update, and honest advance-expiry/reinstall status.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/signing-baseline-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/mac-signing-baseline-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/phone-gates.sh --reinstall`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; exact identity/profile/build/install/device results; Sol+Opus status (or pending brief); commit/push; any Anthony-only Xcode/phone action; limitations; Step 2 handoff.

### Prerequisite

Step 1 must be complete, and this work must run from the isolated worktree recorded there—not the live LaunchAgent source path.

### Outcome

Isolated quality-parity Mac and iPhone shells can be built, signed, installed beside production, and exercised on Anthony's real hardware without opening production state or consuming production triggers, so later security, model, capture, and personalization sections do not depend on stale signing or unproven TCC/device behavior.

### Work

1. Diagnose the missing Apple Development identity and Xcode account/team state. If Anthony must sign in, unlock Keychain, enable Developer Mode, trust the Mac, or connect the phone, stop with one exact action; do not invent or export credentials.
2. Add a reviewable development configuration using visible app and keyboard name `Personal Flow Quality Parity`, an obvious test-only icon marker, app `com.anthony.personalflow.qualityparity`, keyboard `com.anthony.personalflow.qualityparity.keyboard`, App Group `group.com.anthony.personalflow.qualityparity`, shared Keychain group `$(AppIdentifierPrefix)com.anthony.personalflow.qualityparity.shared`, and service `com.anthony.personalflow.qualityparity.device`. Inject these values—including App Group paths, Keychain names, Darwin notification names, display names, and diagnostics subsystems—rather than reusing hard-coded production constants; disable and test-block every production credential migration/fallback in quality-parity builds.
3. Repair `phone-gates.sh`/build handling as needed so any failed build, expired profile, mismatched source commit, invalid development/production entitlement, or stale `.build-device` artifact fails closed.
4. Produce a clean development build, decode both new profiles, verify identity/team/development App Group/Keychain entitlements, install it beside the production app, and prove launch plus a synthetic App Group/Keychain round trip. If free-team identifier quota prevents the separate install, stop; do not overwrite or uninstall the production app.
5. Add the minimal weekly development-signing lifecycle needed for later test sections: profile expiry/status, advance warning, clean rebuild/reinstall command, development-data-preserving update proof, and an honest blocked state after expiry. Full user-facing signing UX remains Step 12.
6. Build and sign the smallest reviewable Mac test shell under Rule 14's separate name, bundle/preferences identity, install path, endpoint, and isolated state/log root. Keep its global listeners off by default; provide only the reserved non-overlapping test chords when explicitly enabled. Prove microphone and Accessibility TCC prompts/denials, capture/write into isolated state, and production non-reaction. If the non-overlap proof cannot be made, use Rule 14's approved production-menu-app pause/restore protocol rather than letting both apps listen to the same keys.
7. Record the exact Mac/iPhone hardware, OS, Xcode, identities, profiles, entitlement/TCC state, installed-artifact hashes, trigger configuration, and commit baseline without storing profiles, private identifiers, credentials, signing files, personal app content, or live history in Git/review prompts.

### Acceptance evidence

- `security find-identity` exposes a valid Apple Development identity and both decoded embedded profiles are fresh, match the source/team/development bundle/App Group contract, and are not stale build residue.
- A real-device install/launch and synthetic app↔keyboard App Group/Keychain smoke test pass in the separate development container/credential namespace; the Home Screen/App Library, Settings, and keyboard picker visibly distinguish both quality-parity entries from production; production identifiers/services are absent, production pairing remains unchanged, and the production container/Keychain item is neither opened, migrated, nor deleted.
- A development-data-preserving reinstall is proven; failure injection for expired/invalid/mismatched artifacts stops before install.
- Expiry reporting gives the exact date and an actionable command; it never says an expired app can be revived without a new valid profile.
- The separately installed signed Mac shell uses only `/Users/anthony/Projects/personal-flow/.quality-parity-state/mac-client` and 8827, passes microphone/Accessibility allow+deny smoke checks, starts with listeners disabled, and proves the reserved test chords do not invoke production or add a production-history row. Any approved production-menu-app pause is fully restored with before/after hash/preferences/login/history evidence.

### Rollback / stop

Never uninstall, overwrite, open, migrate, or reuse triggers/state from a production app/container in this section. If identity restoration needs an unapproved purchase, certificate export, identifier-quota change, destructive action, or production-data access, stop and ask Anthony; the later real-device gates remain blocked.

### Section record

- Status: pending (Step 1 complete 2026-08-19; run from the canonical worktree)
- Implementation commit `I` / handoff commit `H` / identity / profiles / install / device evidence / reviewers: pending

---

## Step 2 — Make requests atomic, idempotent, bounded, and recoverable

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol architecture; executor_luna owns daemon/contracts/tests; reviewer_terra attacks concurrency and fault injection; Opus reviews the payload-safe durable-data/API contract bundle; Sol `/review` closes the section.

### Execution envelope

- **Project / unit:** Personal Flow — Step 2: Make requests atomic, idempotent, bounded, and recoverable.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/CONTRACTS.md`.
- **In scope:** daemon request/history/queue/database/API/error contracts; shared Swift contracts/fixtures; iOS spool lease contract; focused daemon/contract tests and isolated e2e harness.
- **Protected / out of scope:** no encryption/UI/model/signing/live-data migration; no Steps 3–15 behavior; preserve external response compatibility through a versioned migration; never edit or execute from the production LaunchAgent source path.
- **Acceptance:** all state, concurrency, replay, cancellation, History-off, input-bound, fault-injection, migration, and rollback evidence in this section.
- **Verify:** `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/daemon && /Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv/bin/pytest -q tests/test_request_ledger.py tests/test_api.py tests/test_queue.py tests/test_settings.py`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/e2e-launchagent.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; schema/API/state changes; exact tests/results; Sol+Opus+Terra review status (or pending safe-bundle brief); migration/rollback evidence; commit/push; limitations; Step 3 handoff.

### Outcome

One durable request ledger owns capture acceptance, audio references, job state, client delivery, acknowledgement, retry, cancellation, and content purge across Mac, iPhone app, keyboard, and emergency web clients.

### Prerequisite

Steps 1 and 1A must be complete. The section runs in the recorded isolated worktree; its daemon, data, ports, migrations, and launchd label are synthetic and cannot reach the production LaunchAgent or `~/.personal-flow`.

### Work

1. Design/migrate an explicit request-state machine: accepting → durable → queued → transcribing → raw-ready → cleaning → ready → insertion-pending → acknowledged, with `insertion-uncertain`, retryable, cancelled, expired, and purged states. Persist insertion intent before invoking the OS target; if the client dies after the side effect may have occurred but before acknowledgement, recovery must never guess.
2. Atomically commit request manifest/history intent/initial job, reconcile orphan files and rows, and handle crash recovery at every transition.
3. Replace check-then-create with transactional claims; return typed `202/state` responses for active/failed work; add explicit retry/requeue and acknowledgement endpoints.
4. Implement cross-process iOS spool leases/CAS, request-owner/source snapshots, cancellation ordering, fair bounded queues, active deadlines, and late-result rules.
5. Stream uploads into bounded **synthetic-only** spool files behind the storage-protection interface that Step 3 will encrypt; cap bytes, duration, selections, instructions, queue depth, retries, and rate before ffmpeg/model work. Freeze every error, including malformed JSON and decode timeout.
6. Define and test History-off lifecycle semantics with synthetic content: non-browseable recovery plus a content-free tombstone, durable duplicate prevention after content purge, and explicit expiry. Step 3 supplies and proves encryption, Data Protection, and deletion across the real artifact set. For `insertion-uncertain`, retain the exact synthetic result through the recovery grace and expose manual Compare/Copy/Mark inserted/Insert anyway actions with an explicit duplicate-risk warning.
7. Make multi-key settings updates all-or-nothing: parse and validate every key/value before the first write, apply the complete accepted set in one database transaction, and return the frozen Personal Flow error envelope without mutating any setting when one item is invalid.

### Acceptance evidence

- Deterministic kill injection between every write/transition produces no orphan or impossible state. A kill in the irreducible post-insertion/pre-acknowledgement window produces `insertion-uncertain`, retains the result, and performs no automatic replay.
- Concurrency tests cover two simultaneous first submissions, in-flight replay, failed replay/requeue, app+keyboard claim race, cancel-vs-success, cancel-vs-restart, timeout-then-late-completion, and History-off replay.
- Property/state-machine tests prove at-most-once **automatic** insertion, explicit human authorization for any uncertain replay, and no impossible transition.
- Oversized/malformed inputs produce bounded frozen errors without high memory/disk/model use.
- A mixed valid+invalid multi-key settings request returns the frozen error shape and leaves every pre-request setting unchanged; focused settings/API tests prove there is no partial commit.
- Migration backup, integrity check, forward migration, rollback compatibility, and old-data preservation pass on synthetic copies.

### Rollback / stop

Ship migration behind a schema/feature gate and retain read compatibility with the pre-section database. Stop if the new ledger cannot be proven against injected process kills; do not adapt UI clients yet beyond contract tests.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 3 — Build the confidential local data plane

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol security plan; executor_luna owns storage/auth hardening; reviewer_terra threat-models locally; read-only Opus and Sol `/review` are required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 3: Build the confidential local data plane.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/AUDIT-2026-08-16.md`.
- **In scope:** local storage/permissions/encryption/key lifecycle; device auth; local/tailnet auth; retention/purge; personalization-only backup; content-free audit; security tests/report.
- **Protected / out of scope:** never use real PHI/confidential history in tests; no public host/Funnel; no cloud-provider implementation, UI redesign, model work, or deletion of existing live data.
- **Acceptance:** every artifact/network/auth/restore/delete/device-lock gate in this section and a dated “not PHI/HIPAA” security report.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/security-gates.sh`; `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/daemon && /Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv/bin/pytest -q tests/test_security.py tests/test_retention.py tests/test_pairing.py`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; threat model and changed paths; artifact/network/test results; Sol+Opus status (or pending brief); backup/rollback proof; commit/push; limitations; Step 4 handoff.

### Outcome

The isolated quality-parity candidate can prove the technical controls needed for ordinary confidential personal/company text, while continuing to forbid PHI and explicitly excluding cloud actions from that boundary. Production remains **not confidential-ready** until Step 15A cuts over those exact controls and the required post-install reviews pass.

### Prerequisite

Step 1A's fresh signed **development-identifier** Mac+iPhone baseline must be cited before accepting Mac TCC/file-permission evidence or iPhone Data Protection, Keychain, and device-lock evidence. Mac tests use only the separately signed package and isolated client state; every iPhone test remains in the isolated quality-parity App Group. All migrations and artifact tests use encrypted synthetic copies in the isolated worktree, and the production container/database is cut over only in Step 15A.

### Work

1. Enforce owner-only directories/files, reject unsafe symlinks/shared roots, verify FileVault expectation, and apply appropriate iOS Data Protection/App Group classes.
2. Select and implement local encryption for database/WAL/audio/spools/temp/backup with Keychain/Secure Enclave key lifecycle, device-auth app lock, short re-lock, rotation, and recovery design.
3. Replace `X-Forwarded-For` presence trust with validated request-client/trusted-proxy identity; require scoped credentials on every sensitive route. The sole exception is the deliberately narrow Mac-initiated, rate-limited, single-use, short-lived pairing claim defined in Step 8, which grants no read/action authority before a successful claim. For real-device tests, run only label `com.anthony.personal-flow.quality-parity` on 8827 and add temporary Serve `9444 → 127.0.0.1:8827`; snapshot/compare the Serve configuration, verify ACL/no Funnel, then remove only 9444 and boot out only the quality-parity agent. Port 8444 and the production agent remain unchanged.
4. Harden browser/static responses with no-store, CSP, frame/referrer controls; replace long-lived `localStorage` bearer behavior for emergency web access.
5. Implement retention across all artifacts: transcript 30 days with pin/export, audio 14 days, retry grace, jobs/audit/temp/WAL/backups, reliable periodic sweeps, and all-content purge/deletion evidence.
6. Add encrypted personalization-only backup/restore; explicitly exclude history/audio. Keep the existing tracked fixture exception documented and block new voice/private artifacts from Git.
7. Add content-free, integrity-protected audit events for unlock, settings/admin, read/export/delete, pairing, egress confirmation, and result state—never transcript/token text.

### Acceptance evidence

- Synthetic artifact inventory after normal use, crash, kill, deletion, restore, and uninstall finds no plaintext content or unprotected temp/orphan/WAL copy.
- Permissions, Data Protection class, Keychain access class, device-lock behavior, and key destruction are verified on real Mac/iPhone.
- Network capture in local-only mode shows no unapproved DNS or data egress; BYOK is blocked from automatic execution.
- Auth tests cover direct loopback, spoofed headers, trusted Serve proxy on 9444, revoked/expired token, browser cache/XSS/static tamper, and tailnet ACL denial; cleanup evidence proves 9444/8827 are closed and the pre-test 8444 Serve snapshot is unchanged.
- Security reviewer signs a dated “quality-parity candidate confidential-control readiness” report that says **not production confidential-ready** and **not PHI/HIPAA**, and lists every operational assumption still gated on Step 15A.

### Rollback / stop

Take an encrypted verified synthetic backup before migration. Stop if encryption corrupts or silently drops live data, if emergency recovery would require storing a plaintext key, or if current hardware cannot support the selected protection. Never test with real PHI.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 4 — Make reliability observable and verification reproducible

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol defines evidence; executor_luna owns metrics/test harnesses; Sol `/review` verifies no content leakage.

### Execution envelope

- **Project / unit:** Personal Flow — Step 4: Make reliability observable and verification reproducible.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/AUDIT-2026-08-16.md`.
- **In scope:** content-free metrics/events, diagnostics/support bundle, log rotation, watchdog/process checks, isolated reliability harnesses, verification reports.
- **Protected / out of scope:** no third-party telemetry, transcript/selection/audio text in metrics, UI redesign, engine choice, live-data benchmark, or later product features.
- **Acceptance:** diagnostic localization, leak scans, bounded logs, orphan-process proof, isolated reproducibility, and explicit untested-gate reporting.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/observability-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/e2e-launchagent.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; metrics/schema and support-bundle behavior; exact tests/results; Sol review; commit/push; limitations; Step 5 handoff.

### Outcome

Anthony can tell whether Personal Flow is fast and reliable from content-free local evidence, and a fresh task can reproduce tests without touching live state.

### Work

1. Record local stage timings, request source, model/version, retries, insertion outcome, audio route, queue wait, memory/thermal/reclaim, and error codes—no content.
2. Add a backend/CLI diagnostic and export report with redacted event history, current model/signing/storage/privacy state, and a support-bundle manifest/preview contract. Defer the native presentation to Step 11 after the design is frozen.
3. Rotate/bound logs and audit storage; add daemon liveness/watchdog coverage for non-ASR hangs and assert no orphan MLX/polish processes.
4. Create isolated synthetic e2e harnesses for launchd restart, full disk, sleep/wake, network transitions, stale lease, database corruption/migration, and insertion adapters.
5. Separate fast CI/source gates, target-Metal model tests, simulator checks, and real-device acceptance; make every report state exactly what it did not test.

### Acceptance evidence

- A failed synthetic request can be diagnosed to capture/ASR/cleanup/insert/signing without reading its text.
- Logs and bundles pass transcript/token/selection/fixture leak scans and bounded-retention tests.
- Watchdog tests prove no orphan model process after forced exit/restart.
- A fresh clean profile reproduces the fast/e2e report and cannot access the production DB or ports.

### Rollback / stop

Metrics remain local and content-free. Remove any metric whose privacy or utility cannot be demonstrated. Do not add third-party analytics.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 5 — Run the 100-utterance model and competitor bakeoff

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol freezes protocol; executor_luna owns harness/scoring; Anthony records the structured corpus; Opus reviews only the explicitly authorized payload-safe methodology/aggregate bundle; Sol `/review` audits methodology.

### Execution envelope

- **Project / unit:** Personal Flow — Step 5: Run the 100-utterance model and competitor bakeoff.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/RESEARCH-VOICE-DICTATION-2026-08-16.md`.
- **In scope:** encrypted local corpus tooling/protocol; ASR/cleanup adapters solely for measurement; target-device benchmark harness; aggregate decision records at `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/ENGINE-DECISION.md` and `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/SEMANTIC-CORPUS-DECISION.md`; synthetic competitor subset.
- **Protected / out of scope:** corpus/raw output never enters Git/review prompts/cloud; no production engine switch or cancellation; no competitor install, account creation, trial, or spend without Anthony's separate approval for the exact product and cost.
- **Acceptance:** pinned reproducible measurements, privacy boundary, device/resource/semantic/20-minute results, fallback ladder, and Anthony's recorded engine decision.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/benchmark-gates.sh --profile quality-parity`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/privacy-artifact-scan.sh`; `git -C /Users/anthony/Projects/personal-flow/.worktrees/quality-parity status --short`.
- **Completion output:** Build-log facts; both named aggregate decision files; exact benchmark commands/results; Sol+Opus methodology review status (or pending safe-bundle brief); Anthony decision; commit/push; limitations; Step 6 handoff.

### Outcome

The ASR and cleanup engines are selected from target-device evidence rather than benchmarks, memory, or vendor claims.

### Prerequisite

Step 1A's current signed development-identifier iPhone baseline and Step 4's isolated benchmark harness must be complete. Device measurements must identify the exact signed build/profile/commit rather than relying on the expired August 6 evidence, and may not use the production App Group.

### Work

1. Create a local encrypted corpus protocol (~100 utterances plus one 20-minute session): quiet/noisy, AirPods/built-in, car/fan/background speech, quiet/numeric first words, rapid sessions, names, dates, currency, negation, URLs, code/tool terms, lists, self-correction, and long-form.
2. Benchmark current Personal Flow, Apple SpeechAnalyzer/DictationTranscriber where available, Parakeet candidates, Whisper candidates, and practical cleanup candidates with deterministic normalization.
3. Measure cold/warm first result/final latency, accuracy/WER, entity/number/negation/code preservation, silence hallucination, first/last-word retention, peak unified memory, battery/thermal, model preload/reclaim, and device support on M1 Pro/16 GB and representative iPhones.
4. Run representative product bakeoff tasks against installed Wispr, Apple native, and installed Google Eloquent without uploading the local corpus where a service would retain it; use an approved synthetic subset for cloud systems. Superwhisper is a direct lane only if Anthony separately approves its exact install/account/cost; otherwise mark that product lane unavailable and keep its vendor/independent research clearly separate from measured results.
5. Create `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/ENGINE-DECISION.md` with the scored engine/fallback decision and `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/SEMANTIC-CORPUS-DECISION.md` with content-free semantic categories, thresholds, and aggregate results. Ask Anthony to approve both before Step 6; record their commit/hash and approval in the canonical Build log.

### Acceptance evidence

- Raw audio, references, outputs, and scores remain encrypted/local and outside Git; Git contains only schema, harness, content-free aggregate results, and synthetic public examples.
- Every candidate uses pinned version/model/hash and declares local/cloud path.
- Engine choice meets accuracy, semantic, memory, device, and 20-minute constraints; Apple/Parakeet/Whisper fallback rules are explicit.
- Anthony's approval and date are recorded in the decision file and Build log.

### Rollback / stop

No production model switch in this section. Stop and narrow candidates if thermal/memory risk threatens device stability or if the corpus/protocol leaks personal content.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / Anthony decision: pending

---

## Step 6 — Build durable 20-minute capture, ASR routing, and smart warm lifecycle

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns architecture; executor_luna owns audio/ASR/lifecycle; reviewer_terra attacks long-session and resource failure; Opus reviews the payload-safe user-facing durability contract; Sol `/review` closes.

### Execution envelope

- **Project / unit:** Personal Flow — Step 6: Build durable 20-minute capture, ASR routing, and smart warm lifecycle.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/ENGINE-DECISION.md`.
- **In scope:** Mac/iPhone audio chunk/manifest lifecycle; ASR routing/fallback; model warm/unload/resource controls; aligned deadlines/cancellation; focused model/audio/fault tests.
- **Protected / out of scope:** no partial insertion, UI redesign, cleanup semantics, profiles, cloud, signing automation, or unapproved model substitution.
- **Acceptance:** 20-minute durability, first/last/quiet/noise cases, proven fallback, memory/thermal/battery/reclaim budget, and no orphan work.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/capture-asr-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/benchmark-gates.sh --profile selected-engines`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; engine/lifecycle implementation; exact device/fault/benchmark results; Sol+Opus+Terra review status (or pending safe-bundle brief); commit/push; limitations; Step 7 handoff.

### Outcome

Mac and iPhone accepted recordings survive interruptions and produce one authoritative final raw transcript for sessions up to 20 minutes.

### Prerequisite

Step 1A's current signed development-identifier Mac+iPhone baseline and Step 5's approved engine decision must be cited. All daemon/schema/model work remains in the isolated worktree, development App Group, and synthetic data plane until Step 15A cutover.

### Work

1. Implement append-only encrypted audio chunks/manifest, pre-roll for headset wake/quiet starts, VAD only where it cannot discard valid speech, finalization checks, and recoverable 20-minute cap/warning.
2. Route through the Step 5 primary/fallback ladder with real quality/failure triggers—not the currently unused setting—and preserve exact model/version/timing provenance.
3. Add “instant-first smart warm”: prewarm after launch/wake/use, keep selected ASR/short cleanup resident for a measured activity window, respond to memory pressure, and expose cold/warm state.
4. Keep final text authoritative. If internal progressive analysis is used, volatile ranges are diagnostic only and never inserted or committed as final.
5. Bound all timeouts end-to-end and ensure client deadlines, daemon job deadlines, retries, cancellation, and model unload agree.

### Acceptance evidence

- 20-minute Mac/iPhone sessions pass start/end/chunk integrity, crash/restart/lock/sleep/interruption/full-disk tests without re-speaking.
- First-word, last-word, quiet/numeric, rapid-repeat, AirPods wake, background speech, and noise corpus gates meet the Step 5 thresholds.
- Automatic fallback actually runs under injected primary failure/quality condition and is visible in provenance.
- Peak memory, thermal, battery, cold/warm latency, and reclaim meet the frozen device budget; no orphan process remains.

### Rollback / stop

Feature-flag the new engine/lifecycle and retain the last proven local engine until the section passes. Do not enable streaming insertion or silently extend beyond 20 minutes.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 7 — Make cleanup faithful, reversible, and semantically guarded

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns semantic contract; executor_luna owns local cleanup/guards; Opus adversarially reviews prompt meaning preservation; Sol `/review` is required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 7: Make cleanup faithful, reversible, and semantically guarded.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/SEMANTIC-CORPUS-DECISION.md`.
- **In scope:** deterministic cleanup, variant/provenance model, semantic extraction/guards/confidence, versioned prompts/examples, regression scoring/tests.
- **Protected / out of scope:** immutable raw text, no UI redesign, profiles/transforms/BYOK, ASR replacement, or relaxed invariants for cosmetic quality.
- **Acceptance:** zero unapproved high-risk semantic changes, measured readability gain/latency, raw fallback on uncertainty, diff/undo contract, adversarial instruction boundary.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/semantic-gates.sh`; `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/daemon && /Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv/bin/pytest -q tests/test_prompts.py tests/test_semantic_guard.py tests/test_variants.py`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; semantic contract/prompt versions; exact corpus results; Sol+Opus status (or pending brief); commit/push; limitations; Step 8 handoff.

### Outcome

Automatic cleanup improves readability without silently changing names, numbers, dates, negation, URLs, code/tool tokens, quoted text, lists, or intent.

### Work

1. Preserve immutable raw, normalized, cleaned, corrected, delivered, and cloud variants with provenance/diff.
2. Build deterministic spoken punctuation/list/self-correction cleanup before generative cleanup where practical.
3. Extract semantic invariants from raw and candidate output; block or downgrade on entity/number/date/currency/negation/URL/code changes unless the selected transform explicitly permits them.
4. Add calibrated confidence/reason codes and the approved rule: when uncertain, deliver raw and retain the candidate for review.
5. Version prompts/models/examples and regression-test every OS/model update against the frozen semantic corpus.

### Acceptance evidence

- Zero unapproved semantic-invariant changes on the frozen high-risk corpus.
- Filler/punctuation/list gains meet the Step 5 target without increasing insertion latency beyond the trial gate.
- Every cleaned result can show raw↔clean diff and undo/copy; automatic cleanup never overwrites raw.
- Adversarial prompts such as “delete,” “ignore,” or instruction-like dictated text cannot make the model answer instead of transcribe.

### Rollback / stop

Cleanup remains independently disableable. If the semantic gate is uncertain or unavailable, paste raw; never relax invariants to improve a cosmetic score.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 8 — Build local personalization and safe correction learning

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns data/conflict model; executor_luna owns personalization; Opus reviews privacy/user-facing learning; Sol `/review` closes.

### Execution envelope

- **Project / unit:** Personal Flow — Step 8: Build local personalization and safe correction learning.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PRODUCT-BRIEF.md`.
- **In scope:** headless dictionary/phonetics/snippets/import/export contracts; profile/app-mapping and remembered-picker state; encrypted personalization replica/conflicts; post-insertion learning state machine; focused API/native data models/tests.
- **Protected / out of scope:** no production UI or visual interaction implementation before Step 10, history/audio/iCloud sync, broad keystroke observation, transforms/BYOK, or automatic rule creation without confirmation.
- **Acceptance:** offline parity/convergence, 1,000-item atomic import round trip, learning privacy/provenance/undo, and encrypted personalization-only artifact/network proof.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/personalization-gates.sh`; `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/daemon && /Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv/bin/pytest -q tests/test_vocab.py tests/test_snippets.py tests/test_profiles.py tests/test_replica.py`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; data/conflict behavior; exact offline/import/privacy results; Sol+Opus status (or pending brief); commit/push; limitations; Step 9 handoff.

### Outcome

The shared personalization/data layer can improve both devices offline without silent surveillance or sync conflict; its visible Mac and iPhone surfaces remain deferred to Steps 11–13 after design approval.

### Prerequisite

Step 1A's current signed development-identifier iPhone baseline and Step 3's protected data plane must be complete before real-device replica or learning evidence is accepted; real-device evidence remains in the isolated development App Group through Step 14.

### Work

1. Implement dictionary and rich-snippet domain/API contracts for edit/search/sort/star, deterministic trigger conflicts, and atomic CSV/JSON import/export. Expose deterministic preview, validation, duplicate-report, and reversible-operation payloads through headless tests only; Step 10 designs and Steps 11–13 implement the visible controls.
2. Add General profile plus user-created profile data, Mac per-app mapping rules, remembered iPhone picker state, and local model/prompt/context/format settings without inventing the production picker/settings UI.
3. Build encrypted Mac-authoritative personalization replica over Tailscale with version vectors or equivalent conflict-safe protocol; no history/audio/iCloud sync. Define a normal remote policy that permits scoped authenticated replica endpoints **plus one narrowly scoped credential-bootstrap route**: a Mac-initiated, rate-limited, single-use, short-lived pairing claim over validated tailnet proxy identity. No unpaired device may read replica/history/settings or enable emergency UI, and every emergency web/recording/static/history route remains disabled. Real-device first-pair, re-pair after revocation, and recovery after Keychain loss use only the reserved 9444→8827 quality-parity route and close it afterward with unchanged-8444 evidence; Step 15A maps the proven API-only-plus-pairing policy to production 8444.
4. Add a bounded post-insertion learning state machine: compare only the just-delivered range, ignore unrelated/late/secure/denylisted edits, discard nearby context immediately, and emit explicit confirm/provenance/undo/delete states. Exercise those states in a non-production test harness; the visible learning window is designed in Step 10 and implemented in Steps 11–13.
5. Use deterministic vocabulary/phonetic boosting before LLM rewrite; test technical terms separately from general WER.

### Acceptance evidence

- Offline Mac and iPhone apply the same approved rules; reconnect converges without lost or duplicated edits.
- Import/export survives 1,000 items, malformed/duplicate/conflict cases, and round trip; no partial commit.
- Learning tests prove unrelated clipboard/typing/selection changes are never stored and every learned item is visible/reversible.
- Privacy artifact/network scan confirms personalization only and encrypted transfer/storage; normal-mode remote tests prove fresh pairing, revoked-token re-pair, and Keychain-loss recovery through the narrow bootstrap while all other unpaired requests fail and emergency UI/recording/static/history routes remain unavailable.

### Rollback / stop

Automatic observation remains off outside the brief explicit window. Disable replica sync independently if conflict or encryption proof fails; local personalization must keep working.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 9 — Complete Voice Edit, transforms, and explicit BYOK egress

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns command/egress contract; executor_luna owns implementation; Opus reviews prompts/provider disclosure; Sol `/review` is required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 9: Complete Voice Edit, transforms, and explicit BYOK egress.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/USER-JOURNEYS.md`.
- **In scope:** headless transform definitions/examples/versioning; safe selection/clipboard/late-result contracts; Anthropic/OpenAI Keychain adapters; confirmation-receipt/No Cloud/audit state models; focused tests and non-production harnesses.
- **Protected / out of scope:** no production UI or visible interaction implementation before Step 10, automatic cloud call, unconfirmed context, PHI claim, iPhone keyboard expansion, or provider without stated terms.
- **Acceptance:** selection/focus/clipboard matrix, semantic permissions, local no-egress proof, exact confirmed BYOK payload, provider failure/recovery, and Keychain/revocation evidence.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/transform-egress-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/verify-command-mode.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; transform/provider behavior; exact matrix/network/test results; Sol+Opus status (or pending brief); commit/push; limitations; Step 10 handoff.

### Prerequisite

Step 1A's separately signed Mac package, isolated state/endpoint, microphone/Accessibility TCC baseline, and non-conflicting disabled-by-default trigger evidence must be current. Step 3's protected data/Keychain boundary and Step 7's semantic contract must also be complete; no command or BYOK evidence may come from the production app/state.

### Outcome

The transform and provider layer safely models saved/spoken transformations, diff/recovery, and explicit egress; Steps 11–13 implement Anthony's approved visible controls after Step 10 freezes them.

### Work

1. Build saved transform slots, names/instructions/examples, local model selection, a non-production contract test surface, auto-apply eligibility, versioning, and profile/app mapping.
2. Make original selection durable before work; revalidate app/field/selection identity; refuse replacement when verification is unavailable rather than relying on same-app guesses.
3. Define and test the diff/action state contract for Accept/Undo/Copy/Retry, clipboard fallback with ownership-safe restore, timeout/cancel/late-result handling, and no automatic late apply; defer the rendered diff to Steps 11–13.
4. Add Anthropic and OpenAI BYOK keys in Keychain; each headless action names provider/model, produces the exact fields/payload preview and content-free usage estimate/receipt, and requires a valid confirmation receipt before egress. Steps 11–13 render that preview and confirmation.
5. Provide the persisted/API contract for a hard global No Cloud switch and per-profile/provider controls; redact or refuse secure/denylisted context. Visible settings are deferred to the frozen UI.

### Acceptance evidence

- Selection/focus/clipboard race matrix passes across AppKit, browsers, Electron, terminals, rich text, changed focus, and clipboard managers.
- Transform semantic permissions are explicit; generic rewrites retain Step 7 invariants.
- Packet capture proves local transforms do not egress; BYOK sends only the confirmed payload to the selected provider.
- Keychain, revocation, invalid key, provider timeout, rate limit, cost/usage, and late response all have recovery without content loss.

### Rollback / stop

Cloud adapters are independent feature flags and default off. If provider terms/retention cannot be stated, that provider stays unavailable. Never call BYOK output confidential-local or PHI-safe.

### Section record

- Status: pending
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 10 — Select and freeze the Mac+iPhone design

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol directs product design; executor_luna may build bounded prototypes; Opus reviews usability/distinctiveness; Sol `/review` closes after Anthony approval.

### Execution envelope

- **Project / unit:** Personal Flow — Step 10: Select and freeze the Mac+iPhone design.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/DESIGN.md`.
- **In scope:** `docs/DESIGN-CANDIDATES.json`; copied design-contract, design-fidelity, and performance-quality gate packages; references/assets; two or three direction artifacts; reviewed preselection checkpoint `D10`; supported iPhone-entry comparison; clickable prototype; native and emergency-web design tokens/states; approved PNG/hash fidelity manifest; Anthony approval and unfamiliar-tester records.
- **Protected / out of scope:** no production UI code, private API, unlicensed asset, static-only approval, reference replacement to hide mismatch, or unsupported keyboard launch.
- **Acceptance:** approved/frozen `PF-QUALITY-PARITY-UI`, interactive decisive/recovery states on both viewports, usability/accessibility/distinctiveness evidence, committed hashes/manifest.
- **Verify:** `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity && node scripts/design-contract.mjs`; `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity && npm run design:approve`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/design-prototype-gates.sh`; `git -C /Users/anthony/Projects/personal-flow/.worktrees/quality-parity diff --check`.
- **Completion output:** Build-log facts; reviewed `D10` direction checkpoint and Anthony approval chronology; prototype/fidelity/accessibility evidence; Sol+Opus status (or pending brief); final `I`/`H` commit/push; limitations; Step 11 handoff.

### Outcome

Anthony chooses one materially distinctive, accessible, clickable Mac+iPhone direction. The committed prototype, states, tokens, assets, and fidelity manifest become the frozen target `PF-QUALITY-PARITY-UI` before production UI work.

### Work

1. Complete [DESIGN.md](DESIGN.md), [ASSET-SOURCES.md](ASSET-SOURCES.md), and `docs/DESIGN-CANDIDATES.json`. The manifest must classify exactly all seven gate categories—layout templates, components, icons, typography, photography, illustration, and motion—marking each relevant or giving a specific irrelevance reason. Every relevant category records at least five direct reference links, five exact adoption candidates with cost/license/performance/phone/desktop evidence, and only one to three auditioned finalists; use assets only when they have a real product job and verified terms.
2. Copy the design-contract package from `/Users/anthony/Projects/app-design-system/skill/build-polished-apps/assets/design-contract/` into the worktree as `design-contract.config.mjs` and `scripts/design-contract.mjs`. Copy the fidelity package from `/Users/anthony/Projects/app-design-system/skill/build-polished-apps/assets/design-fidelity/` as `design-fidelity.config.mjs`, `scripts/design-fidelity.mjs`, the documented package scripts/development dependencies, and tracked `tests/design-fidelity/approved/` references. Copy the performance package from `/Users/anthony/Projects/app-design-system/skill/build-polished-apps/assets/performance-quality/` as `performance-quality.config.mjs`, `scripts/performance-quality.mjs`, and its documented package script/development dependency for the emergency web surface; native Mac/iPhone budgets remain in their platform gate scripts. Keep the source READMEs as implementation guidance; do not copy `.DS_Store`.
3. Produce two or three **materially different** directions—different density, navigation, capture shape, type voice, color/material, phone/desktop composition—not theme swaps. Keep “quiet, immediate, trustworthy” as the interview foundation. Each direction must have interactive phone and desktop artifacts. For the separately authorized Step 10 Opus review, build the explicit visual exception defined by the second-family review policy: privacy-safe rendered PNG state boards/contact sheets plus the minimal self-contained static prototype files, all fictional and individually named in the leak-scanned manifest. Require evidence that Opus inspected the rendered images; source-only or patch-only review cannot pass. Run the direction-level contract/privacy/license checks plus Sol+Opus review, then create and push content-safe checkpoint `D10` containing those exact direction artifacts, source/license evidence, and review record before asking Anthony to select.
4. Prototype the supported iPhone initiation choices from Step 1 (for example app icon, Action Button, Control Center, or Shortcut) with the real interaction burden; show Anthony the full-size Mac/iPhone artifacts from exact `D10`, then record the chosen concept/revision and phone entry before selected-prototype work. Any material direction change after `D10` requires a new reviewed `D10` checkpoint and a fresh explicit selection.
5. Build a committed clickable prototype covering Mac dictation, iPhone host capture/return, history/correction, transform diff, settings/privacy, the disabled-by-default emergency recorder/diagnostic web journey, at least four primary-journey moments, and unique empty/loading/error/success states on 390×844 and 1440×900.
6. Run `node scripts/design-contract.mjs` before approval; it must validate the seven-category manifest, two-or-three direction count, interactive control/state behavior, approved motion plus reduced motion, and the selected prototype contract. A static, inert, duplicate-state, inferred-selection, or incomplete-candidate result fails closed.
7. Conduct no-instructions usability, keyboard/VoiceOver, reduced-motion, long-content/narrow-screen, and product-distinctiveness reviews with Anthony and at least one person unfamiliar with Personal Flow. Iterate with Anthony. Only after he explicitly selects the revision, record `approvedBy`, date, revision, and specific note, then run `npm run design:approve` to create and commit the dedicated approved PNG/hash manifest under `tests/design-fidelity/approved/`; freeze those references in DESIGN.md and this plan before any production UI work.

### Acceptance evidence

- Anthony's approval date, note, selected direction, stable target ID, and exact reviewed `D10` ancestor are recorded; Git proves `D10` preceded the selection record and prototype commit.
- Anthony's chosen supported public iPhone capture entry is recorded; no keyboard-launch claim remains.
- Clickable prototype completes decisive journeys on 390×844 and 1440×900 without spoken guidance.
- Static-only approval is rejected; errors/recovery/Undo and iPhone manual-return fallback are interactive.
- `docs/DESIGN-CANDIDATES.json` passes the copied design-contract validator for all seven categories and exactly two or three directions; both viewport artifacts and every required state/control pass.
- No-instructions evidence records Anthony plus one unfamiliar tester, including confusion/failure and accepted corrections rather than only a pass label.
- `npm run design:approve` runs only after Anthony's explicit selection; UI quality report records prototype evidence, and approved manifest/PNG hashes under `tests/design-fidelity/approved/` are committed and reproducible.
- Steps 11–13 are updated to cite exact approved files/commit before they start.

### Rollback / stop

No production UI code in this section. If Anthony does not approve a direction, iterate here; do not choose for him or start implementation. Material later revisions return to this gate.

### Section record

- Status: pending
- Direction checkpoint `D10` / implementation commit `I` / handoff commit `H` / direction / approval / prototype commit / reviewers: pending

---

## Step 11 — Build the frozen native Mac experience

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns frozen-target fidelity; executor_luna owns Mac app/native IPC; Opus reviews UX/accessibility; Sol `/review` is required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 11: Build the frozen native Mac experience.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/DESIGN.md` with frozen target/commit.
- **In scope:** isolated `Personal Flow Quality Parity` Mac package/configuration; native Mac history/settings window and private IPC; ordinary/command pills; triggers; context boundary; microphone/permissions/insertion adapters; Mac tests/evidence.
- **Protected / out of scope:** production `/Applications/Personal Flow.app`, process, bundle/preferences/login item, endpoint 8825, frozen design references, iPhone code, emergency web, ASR/semantic contracts except integration, live data, merge/tag, and later release work.
- **Acceptance:** frozen fidelity, real target-app matrix, VoiceOver/keyboard/reduced-motion/no-focus-theft, signed packaged performance/privacy/crash/20-minute gates.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/mac-product-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/design-fidelity.sh --mac`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; changed Mac behavior/files; exact packaged/app/accessibility/fidelity results; Sol+Opus status (or pending brief); commit/push; limitations; Step 12 handoff.

### Prerequisite

[DESIGN.md](DESIGN.md) target `PF-QUALITY-PARITY-UI` must be frozen with Anthony approval, prototype commit, and manifest. Cite those exact values here before work starts.

### Outcome

The browser console is replaced as the primary experience by an app-locked native Mac window, while the menu app and temporary nonactivating pills provide complete, safe cross-app dictation and Voice Edit.

### Work

1. Implement approved native history/search/stats, raw/corrected/delivered/audio playback, retry/copy/export/delete/undo, personalization, profiles, transforms, settings, privacy, and the Step 4 diagnostics/support-bundle contract via private local IPC.
2. Implement approved ordinary dictation pill: waveform/level, input route, elapsed/20-minute cap, stage, Stop, Cancel, no focus theft, position behavior, keyboard/VoiceOver/reduced-motion semantics.
3. Add rebindable keyboard and extra-mouse bindings for PTT, toggle, Command, paste/copy last, cancel, and open window; detect conflicts/reserved/secure input.
4. Implement bounded visible local field context, secure exclusion, denylist, hard cap, preview/indicator, and exact capture timing.
5. Complete microphone picker/wake behavior, first-use permissions, insertion adapters, clipboard-safe fallback, target revalidation, and one acknowledged paste.
6. Extend Step 1A's fail-closed pre-release package without weakening its isolation: app `Personal Flow Quality Parity`, bundle/preferences identifier `com.anthony.personal-flow-menubar.quality-parity`, `/Applications/Personal Flow Quality Parity.app`, login disabled, endpoint 8827, and client state/log root `/Users/anthony/Projects/personal-flow/.quality-parity-state/mac-client`. The quality-parity build/install/quit scripts must reject the production app path, bundle/preferences/login item, process, endpoint, and `~/.personal-flow`; prove the production app remains installed/running/unchanged before and after the signed-package gate.
7. Keep quality-parity listeners disabled by default. Exercise only Rule 14's reserved Control-Option-Command test chords, prove production Right Command/Right Option listeners and production History do not react, and use the approved production-menu-app pause/restore protocol if the non-overlap proof cannot be made safely.

### Acceptance evidence

- Design fidelity ≤1% for frozen decisive Mac cases or approved documented accessibility adaptation.
- Real target-app matrix passes AppKit, Safari/Chrome, Electron, Slack/messages, rich text, terminal, non-QWERTY, changed focus, clipboard manager, secure fields.
- VoiceOver/keyboard-only/reduced-motion/no-instructions journey passes; no focus theft or late overwrite.
- Performance, privacy, crash/retry, signing, and 20-minute gates pass in the separately named/signed quality-parity package using only its isolated state/log root; default listeners are off, reserved test chords cause no production action/history delta, and the production app/process/hash/preferences/login item and port remain unchanged.

### Rollback / stop

Keep the old web console available only as developer diagnostics until Step 15A, but do not call it primary. Feature-flag native window/pill if necessary; never replace frozen references to hide fidelity mismatches.

### Section record

- Status: blocked on Step 10
- Implementation commit `I` / handoff commit `H` / frozen target / evidence / reviewers: pending

---

## Step 12 — Build the iPhone host app, protected replica, and free-signing lifecycle

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns iOS/signing architecture; executor_luna owns app/automation; Opus reviews user-facing recovery; Sol `/review` is required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 12: Build the iPhone host app, protected replica, and free-signing lifecycle.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/DESIGN.md` with frozen iPhone entry/target.
- **In scope:** approved public capture entry; host capture/recovery/offline model controls; protected replica; App Intents/Shortcuts where approved; production-quality expiry/reinstall UX built on Step 1A; real-device evidence.
- **Protected / out of scope:** no keyboard-to-app launch trick, keyboard typing implementation, $99 purchase, iCloud history/audio, private API, live-data loss, production bundle IDs/App Group/container, or Step 13 work.
- **Acceptance:** real-device offline/interruption/20-minute protection, signing fail-closed/advance warning/fresh install, entitlements/App Group/Keychain/Data Protection/replica, frozen fidelity/accessibility.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/phone-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/iphone-host-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/design-fidelity.sh --iphone-host`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; app/signing behavior; exact profile/device/offline/fidelity results; Sol+Opus status (or pending brief); commit/push; limitations; Step 13 handoff.

### Prerequisite

Frozen `PF-QUALITY-PARITY-UI` evidence and Step 1A's current development-identifier identity/profile/install baseline must be cited here. All Step 12 real-device work remains in the isolated development bundles/App Group; production identity and data cutover remain Step 15A-only.

### Outcome

The containing iPhone app is the durable microphone/ASR/recovery owner, works offline with protected personalization, exposes the Anthony-approved public capture entry, and makes free-profile expiry honest and manageable.

### Work

1. Build the approved supported app/Action Button/Control Center/Shortcut entry and host capture flow with device-auth lock, route/level/time/cap, Stop/Cancel, encrypted spool, local ASR/cleanup, retry, and result handoff.
2. Implement offline model install/update/availability controls and the Step 5 device fallback ladder; no hidden network dependency.
3. Implement the frozen iPhone host surfaces for protected local history, dictionary/snippets/import, profiles and remembered picker, learning confirmation/undo, transform diff/actions, BYOK preview/confirmation, No Cloud, and personalization replica behavior; preserve conflict-safe sync and no iCloud history/audio.
4. Turn Step 1A's minimal development-signing lifecycle into the frozen user-facing experience: profile decode/expiry state, early alerts, clean rebuild/reinstall, stale-artifact rejection, verification, protected development-app data preservation, and emergency fallback instructions. Do not invent a non-existent revive/rollback promise after expiry.
5. Re-verify the current development identity/profile and installed entitlements, isolated App Group, Data Protection, Keychain sharing, device auth, and development-data update preservation against the final host build; identity restoration itself is not deferred here and production identity remains untouched.

### Acceptance evidence

- Real-device capture passes airplane mode, lock/unlock, interruptions, app kill/relaunch, low storage/full disk, model missing/reclaim, and 20-minute session without re-speaking.
- Signing automation fails closed on expired/stale/invalid artifacts and gives advance warning; fresh free-profile install is verified on device.
- Development App Group/Keychain/Data Protection/replica tests pass; production identifiers/container are untouched, with no plaintext or unintended cloud sync.
- Frozen iPhone host screens pass fidelity, VoiceOver, Dynamic Type, reduced motion, and no-instructions journey.

### Rollback / stop

Preserve app data before reinstall. If free signing cannot be made reliable enough, keep the honest emergency web path for later Step 14; do not spend $99/year without Anthony's explicit decision.

### Section record

- Status: blocked on Steps 1A, 3, 5, 6, 8, 10
- Implementation commit `I` / handoff commit `H` / frozen target / signing evidence / device evidence / reviewers: pending

---

## Step 13 — Build the primary full iPhone keyboard and return flow

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol owns keyboard/return contract; executor_luna owns app+extension; Opus reviews accessibility and manual-return clarity; Sol `/review` is required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 13: Build the primary full iPhone keyboard and return flow.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/DESIGN.md` with frozen keyboard/entry/return target.
- **In scope:** full keyboard behavior/accessibility; thin request arm/status; approved public capture handoff; app/keyboard leases/result retention/return/insertion; real-device matrix.
- **Protected / out of scope:** no microphone or ML in extension, private launch API, secure/phone-field bypass, system-keyboard removal, host-app redesign, model/daemon redesign, or emergency web.
- **Acceptance:** target-app/field/no-Full-Access/offline matrix, correct semantic Return, supported initiation/return/no-loss/no-duplicate journey, frozen fidelity/accessibility, useful voice-unavailable typing.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/iphone-keyboard-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/design-fidelity.sh --iphone-keyboard`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; keyboard/app handoff behavior; exact device/accessibility/fidelity results; Sol+Opus status (or pending brief); commit/push; limitations; Step 14 handoff.

### Prerequisite

Frozen `PF-QUALITY-PARITY-UI` evidence and Step 12's proven host app/signing lifecycle must be cited here.

### Outcome

Personal Flow is a useful full keyboard first. Its voice control safely arms or explains the approved public capture entry without pretending the extension can launch the app; after host capture, automatic return is preferred and one clear swipe/tap back is the accepted fallback.

### Work

1. Honor the host's `returnKeyType` for field-specific Return/Send/Go/Search labeling and test the public `UITextDocumentProxy` behavior in each real target app. Use only supported proxy input: where UIKit/that host cannot dispatch the advertised semantic action, label the key honestly as Return and document the limitation instead of claiming unsupported Send/Go behavior. Also implement shift/standalone “I”/sentence capitalization, correction/autocorrect policy, suggestions where safe, double-space period, backspace/word delete, cursor trackpad, haptics, multi-touch order, edge behavior, Undo/Redo, next-keyboard access, and the frozen quick profile/Voice Edit entries backed by Steps 8–9.
2. Keep the extension thin and useful without microphone access; clearly state Full Access/shared-container needs and secure/phone-field/system-keyboard limitations.
3. Implement keyboard request arm/status → Anthony-approved public app/Action Button/Control Center/Shortcut capture entry → host capture → automatic return where supported → one manual return fallback → target revalidation → single Insert/Copy recovery. Persist the result through app switch, lock, crash, or host-field loss; a post-insertion/pre-ack crash becomes `insertion-uncertain` and requires manual reconciliation rather than automatic replay.
4. Resolve cross-process leases/state/source races and ensure app/keyboard never upload/insert the same request twice.
5. Implement VoiceOver, Dynamic Type where applicable, Reduce Motion, textual input-level/state alternatives, and mobility/RSI no-fine-motor recovery. Voice, recovery, navigation, and other decisive controls require at least 44×44-point targets. Dense alphabetic keyboard keys use a documented platform-appropriate geometry/spacing exception because ten non-overlapping 44-point-wide keys cannot fit a 390-point viewport; prove usability with the real-device mistap/edge/multi-touch matrix instead of claiming the exception meets 44×44.

### Acceptance evidence

- Messages, Mail, Notes, Slack, browser fields, rich text, non-QWERTY, changed focus, secure/phone fields, no-Full-Access, offline, and app-disallowed-keyboard matrix pass on real device.
- In each tested host, the key's label matches the action the public proxy actually performs; Send/Go/Search is claimed only when the real-device host executes it, and any host limited to Return/newline is recorded without a false semantic label.
- Public capture initiation, auto-return, and manual one-action return are timed and no-instructions tested; the result never disappears or inserts automatically twice, and the irreducible acknowledgement crash window has a tested manual reconciliation state.
- Frozen keyboard/host journey passes fidelity and accessibility; all non-dense decisive controls meet 44×44, the dense-key exception and measured geometry are recorded, real-device typing/edge/mistap evidence passes, and typing remains functional when voice is unavailable.

### Rollback / stop

Keep a system-keyboard escape key accessible. If initiation or automatic return is OS/app-specific, present the approved public entry/manual fallback honestly; never simulate unsupported private APIs, keyboard-to-app launch, or universal microphone access.

### Section record

- Status: blocked on Steps 10 and 12
- Implementation commit `I` / handoff commit `H` / frozen target / real-device matrix / reviewers: pending

---

## Step 14 — Harden the disabled-by-default emergency web fallback

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol defines emergency-only boundary; executor_luna owns web hardening; Opus reviews accessibility/security copy; Sol `/review` closes.

### Execution envelope

- **Project / unit:** Personal Flow — Step 14: Harden the disabled-by-default emergency web fallback.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/DESIGN.md` with frozen target `PF-QUALITY-PARITY-UI` and emergency-web references.
- **In scope:** explicit Serve enable/disable; scoped credentials/proxy/ACL/no-Funnel; server-durable accepted recording; emergency web recovery/security/accessibility; local diagnostics web semantics.
- **Protected / out of scope:** default remains disabled; no public host, native parity claim, offline-browser claim, token in URL/localStorage, native redesign, model change, or confidential claim without Step 3 proof.
- **Acceptance:** network/auth/browser/page-kill tests, accepted-recording recovery, frozen-target fidelity for every emergency state, WCAG/VoiceOver/keyboard/zoom/reduced-motion, and verified route shutdown/audit.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/emergency-web-gates.sh`; `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity && npm run design:verify`; `cd /Users/anthony/Projects/personal-flow/.worktrees/quality-parity && npm run performance:verify`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/security-gates.sh --web`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`.
- **Completion output:** Build-log facts; emergency boundary/behavior; exact security/accessibility/recovery results; Sol+Opus status (or pending brief); commit/push; limitations; Step 15A handoff.

### Outcome

The phone web recorder is a safe, explicitly enabled emergency route when free signing is unavailable—not a silent second product or a claim of native parity.

### Work

1. Keep the production 8444 route untouched. Implement normal API-only replica mode plus emergency enable/disable and all pre-release tests on the reserved `9444 → 127.0.0.1:8827` quality-parity route with scoped expiring credentials, trusted proxy identity, ACL verification, no Funnel, visible emergency shutdown, pre/post Serve snapshots, and cleanup that removes only 9444/quality-parity launchd state.
2. Persist accepted browser recordings into the server's encrypted request ledger immediately; page reload/Safari kill cannot be the only copy after acceptance.
3. Add reconnect/retry/copy/discard, signing-status explanation, session expiry, rate/size limits, no-store/CSP, clipboard behavior, and safe token lifecycle.
4. Implement the exact `PF-QUALITY-PARITY-UI` emergency recorder/diagnostic references and states; fix semantic tabs/labels/live regions/focus/reduced motion/zoom/touch targets/destructive Undo without inventing a second visual system.
5. Make the emergency boundary obvious: tailnet and Mac required; no offline browser transcription. Before release this is candidate confidential-control testing only; the production confidential-ready badge remains unavailable until Step 15A installs and independently verifies the exact controls.

### Acceptance evidence

- Tailnet ACL/no-Funnel/direct-LAN/spoofed-header/expired-token/XSS/cache/network-loss/page-kill tests pass.
- Recording accepted before page death is recoverable; unaccepted in-memory capture is described honestly.
- Frozen-reference hashes remain unchanged and `npm run design:verify` passes the emergency recorder/diagnostic decisive, empty, loading, error, recovery, and success states; `npm run performance:verify` passes the configured production-artifact and representative-load budgets; VoiceOver/keyboard/zoom/reduced-motion/axe/manual WCAG 2.2 AA also pass.
- Pre-release cleanup leaves no quality-parity listener on 9444/8827 and preserves the exact pre-test 8444 configuration. Within the tested policy, disabling emergency mode closes only web/recording/static/history surfaces while authenticated replica sync remains available; both transitions are content-free auditable.

### Rollback / stop

Default remains disabled. If identity/proxy/storage proof fails, remove the emergency recorder and retain only local diagnostic pages rather than weakening the boundary.

### Section record

- Status: pending after Steps 2–4
- Implementation commit `I` / handoff commit `H` / evidence / reviewer / unresolved: pending

---

## Step 15A — Cut, review, and install the immutable release candidate

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol controls the candidate; executor_luna fixes only accepted pre-candidate findings; reviewer_terra attacks release/concurrency/recovery; Opus and Sol `/review` are required.

### Execution envelope

- **Project / unit:** Personal Flow — Step 15A: Cut, review, and install the immutable release candidate.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/UI-QUALITY-REPORT.md`.
- **In scope:** final pre-candidate fixes; complete verification/review; required four-system bakeoff plus conditional Superwhisper lane; 40-dictation gate; encrypted backup/migration/rollback rehearsal; immutable snapshot of the exact prior runtime and dependencies; reviewed candidate commit; exact production-identity artifact build; immutable bounded-trial install; `docs/RELEASE-CANDIDATE.md` and manifest.
- **Protected / out of scope:** no seven-day trial, merge/tag, final docs/status claim, Wispr cancellation, credential/corpus/history commit, public deployment, PHI claim, or billing action.
- **Acceptance:** all prior sections complete; reviewed `I15A`; exact commit/artifact/model/config manifest; clean hardware/security/privacy/fidelity/accessibility/performance/20-minute/40-dictation/bakeoff gates; verified encrypted backup and rollback; immutable production-identity install; `H15A` only after exact installed candidate passes.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/release-gates.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/privacy-artifact-scan.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`; `git -C /Users/anthony/Projects/personal-flow/.worktrees/quality-parity status --short`.
- **Completion output:** `I15A`/`H15A` and candidate-manifest facts; exact build/install/backup/rollback/test/review results; immutable runtime path; limitations; Step 15B handoff.

### Outcome

One reviewed commit becomes one immutable, production-identity candidate installed outside every development worktree. The candidate is fixed before Anthony's seven-day trial begins.

### Work

1. Run full pre-candidate verification in the isolated worktree: unit/property/concurrency/fault/e2e, exclusive Metal/model, signed Mac, signed iPhone/App Group/keyboard, security/privacy artifact/network, accessibility, design fidelity, performance, migration/backup/restore, signing-expiry, emergency fallback, and all earlier section gates. Fix only accepted findings here, then rerun affected/full gates before candidate review.
2. Run the required four-system representative bakeoff: Personal Flow candidate working tree, Wispr, Apple native, and installed Google Eloquent. Add Superwhisper only when Step 5 records Anthony's separate install/account/cost approval and measured availability; otherwise preserve the explicit declined/unavailable exception. Record actual versions/devices/paths and separate observations from vendor claims.
3. Complete 40 ordinary candidate dictations—20 Mac, 20 iPhone—with zero lost/misplaced/duplicate text; require at least 90% cleaned delivery within three seconds on the frozen representative set and successful 20-minute recovery cases.
4. Rehearse migration/restore on a verified encrypted synthetic/live-metadata-only copy; take and restore-test an encrypted pre-cutover production backup. Before cutover, also prove a versioned encrypted **candidate-era rollback bridge**: quiesce a synthetic migrated candidate, snapshot it, export every post-cutover history/correction/profile/pin/audio/request-state delta with provenance into an encrypted, locally readable recovery store, restore the prior runtime with only its pre-cutover data, and prove a separate Step-3-hardened test runtime can import/merge the delta without duplicate request identities or lost fields. **Never import candidate-era confidential payload into the legacy plaintext runtime.** If the prior schema cannot represent a field, keep it readable in the encrypted recovery store and prove deterministic merge into the next Step-3-hardened candidate; an inaccessible sealed bundle does not pass. Finish independent Terra, payload-safe authorized Opus, and native Sol **source/candidate** reviews. Create reviewed implementation commit `I15A` only after accepted corrections and clean gates; no later source/product change may be folded into the trial.
5. From exact `I15A`, build production-identity Mac/iPhone artifacts and prove their unsigned payload/source/model/config hashes differ from the tested development artifacts only in declared signing, bundle/App Group/Keychain/app/preferences/login/endpoint metadata. Before changing the LaunchAgent, stage the exact pre-cutover daemon source, Python environment/dependencies, Mac app, plist/config, model manifest, and required support files in a separately versioned immutable rollback path outside every checkout; hash it, launch it against an isolated restored backup, and prove the rollback LaunchAgent can target that path without reading future root-checkout source. Record both candidate and prior-runtime manifests in `docs/RELEASE-CANDIDATE.md` and a machine-readable manifest.
6. Under an explicit cutover window, stop the old live runtime, install exact `I15A` into an immutable versioned path outside all worktrees, migrate under the verified backup, keep `8444 → 127.0.0.1:8825` tailnet-only as API-only personalization transport with scoped authenticated replica routes plus the narrow Mac-initiated pairing bootstrap, keep emergency web/recording/static/history surfaces disabled, and prove rollback points the LaunchAgent to the immutable prior-runtime path, restores pre-cutover data/Serve, and preserves every candidate-era delta only in the tested encrypted recovery store until a Step-3-hardened runtime imports it. Leave the candidate active only when post-install integrity, smoke, privacy, fresh-pair/re-pair, replica, signing, and candidate-era recovery checks pass.
7. Build a second, separately authorized payload-safe review bundle containing only the content-free artifact/signing-normalization manifest, installed-runtime lineage, migration/backup/rollback results, Serve-state hashes, and post-install checks. Fresh Terra, Opus, and native Sol reviewers must accept that evidence before `H15A`; any product/source finding returns to the source-review/candidate cycle.
8. Create metadata-only `H15A` naming `I15A`, both review-stage manifests/verdicts, exact artifact hashes, installed immutable path, backup/rollback evidence, profile expiries, and Step 15B start conditions. Any defect found before `H15A` cannot be relabeled as trial evidence.

### Acceptance evidence

- Every global and earlier section gate is linked from the signed/dated candidate manifest; all required reviews are resolved.
- `I15A` is the exact source of the production-identity artifacts and immutable installed runtime; no unreviewed content sits between the commit and build.
- Independent post-install evidence review covers the exact signing-normalization manifest, installed runtime, migration, backup/restore, rollback, Serve policy, and post-install checks before `H15A` can start the trial.
- Production LaunchAgent points to the immutable release-candidate path, not a writable worktree; the separately immutable prior-runtime manifest and isolated launch proof are recorded; backup/migration/rollback and the pre-cutover Serve snapshot restore cleanly; and a post-cutover synthetic delta survives in the encrypted readable recovery store without entering the legacy plaintext runtime, then imports without loss/duplication into a Step-3-hardened candidate.
- Production 8444 remains tailnet-only/no-Funnel and normal mode exposes only scoped authenticated replica APIs plus the narrow Mac-initiated, rate-limited, single-use pairing claim; emergency UI/recording/static/history routes are unavailable.
- Clean installed builds reproduce the frozen Mac/iPhone journeys and pass 40 dictations, latency, 20-minute, privacy, security, accessibility, and fidelity gates.
- Repository remains private and contains no new credential, corpus, history/audio, profile, regulated, or client payload; the tracked fixture exception remains explicit.

### Rollback / stop

Any lost/misplaced/duplicate text, confidentiality failure, failed review, signing mismatch, migration/restore failure, or manifest drift blocks candidate install. Restore the exact prior runtime/data/Serve state and keep Wispr.

### Section record

- Status: blocked on Steps 1–14
- Implementation commit `I15A` / handoff commit `H15A` / candidate manifest / install / backup / rollback / reviewers: pending

---

## Step 15B — Run the resumable seven-day side-by-side trial

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol verifies immutability/evidence; no implementation agent writes product/source; Opus reviews the payload-safe trial method/summary; Sol `/review` closes the evidence.

### Execution envelope

- **Project / unit:** Personal Flow — Step 15B: Run the resumable seven-day side-by-side trial.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/RELEASE-CANDIDATE.md`.
- **In scope:** reviewed content-free protocol checkpoint `T0`; seven complete 24-hour days on exact installed `I15A` and one frozen macOS/iOS/runtime-asset environment; local content-free metrics; repeated same-source free-profile refresh whenever either profile has less than 48 hours remaining; daily immutable-state/OS/speech-asset checks and checkpoints; `docs/TRIAL-REPORT.md`; trial review and `H15B`.
- **Protected / out of scope:** no source/product/model/config change, migration, merge/tag, release-status docs, Wispr cancellation, private-content Git evidence, or new implementation commit.
- **Acceptance:** reviewed durable `T0`; seven verified days on one source/model/config payload; every required data-preserving re-sign; no lost/misplaced/duplicate text; content-free trial report; passed reviews; no candidate drift.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/trial-checkpoint.sh --verify-candidate`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/privacy-artifact-scan.sh`; `git -C /Users/anthony/Projects/personal-flow/.worktrees/quality-parity diff --check`.
- **Completion output:** `T0` protocol plus day-by-day `T1`–`T7` checkpoint IDs, candidate/profile hashes, exact no-drift/re-sign/metric results, `docs/TRIAL-REPORT.md`, Sol+Opus verdicts, `H15B`, limitations, Step 15C handoff.

### Outcome

Anthony uses one unchanged candidate beside Wispr for seven complete days, with resumable, content-free evidence and no ambiguity about what build was tested.

### Work

1. Confirm `H15A`, `docs/RELEASE-CANDIDATE.md`, installed runtime, artifacts, models, config, database schema, and profile hashes match before Day 1. Record exact macOS/iOS build numbers, device models, SpeechAnalyzer/SpeechTranscriber availability, installed speech-asset identifiers/versions where the public API exposes them, and a content-free capability/probe hash when it does not. Define the exact content-free trial ledger/checkpoint schema, OS/asset drift stop fields, day-boundary rules, and re-sign comparison in `docs/TRIAL-PROTOCOL.md`. Put only that method in a separately authorized payload-safe bundle; complete Opus and native Sol pre-trial review, commit and push the exact accepted content-free method as `T0`, and delete the bundle before Day 1 or `T1` is permitted.
2. Run seven complete 24-hour days side by side. Measure failures, retries, insertion certainty, model/stage latency, usage counts/time saved, signing state, and pain/typing reduction using local content-free summaries. Wispr remains installed/paid and no default is changed.
3. At each day boundary verify candidate source/model/config/artifact hashes, exact `T0`, macOS/iOS build numbers, and speech-asset/capability-probe identity; take and restore-probe an encrypted candidate-era snapshot, then create one content-free checkpoint commit `T1` through `T7`. This is the only exception to the normal `I`/`H` rule. The checkpoint records only environment and snapshot/bridge hashes/results, never content. A missed day pauses the count without inventing evidence. Any OS build or system speech-asset/capability drift stops the trial, returns to Step 15A for requalification on that environment, and restarts Day 1; it cannot be folded into one seven-day result.
4. At install record both free-profile expiries. Before every day begins and whenever a paused trial resumes, if either profile has less than 48 hours remaining, rebuild/re-sign exact `I15A`, prove the unsigned app payload/source/model/config manifest is unchanged and only signature/provisioning metadata differs, run the Step 12 data-preserving reinstall, and verify history/replica/trial counters before resuming. Repeat as often as needed; Day 5 is the planned minimum refresh in an uninterrupted trial. Each refresh is added to checkpoint lineage. This does not reset the trial; any source/product/model/config delta does.
5. If a blocking defect appears, quiesce the candidate, take and restore-probe a final encrypted candidate-era snapshot, run the Step 15A rollback bridge to export every post-cutover delta into the encrypted readable recovery store, verify counts/request identities/provenance and readable recovery for non-representable fields, then point the LaunchAgent to the immutable prior runtime with only its pre-cutover data. Return to Step 15A for a new reviewed Step-3-hardened `I15A`, import/merge the preserved deltas there, and restart Day 1. Do not import protected trial payload into the legacy plaintext runtime, patch during 15B, discard/strand trial-era data, or represent mixed-candidate/OS days as a trial.
6. After Day 7, create `docs/TRIAL-REPORT.md` with content-free daily evidence, exact hashes, re-sign proof, failures/recoveries, limitations, and no switchover recommendation beyond the observed criteria. Complete payload-safe Opus and native Sol review, then create metadata-only `H15B`; there is no `I15B`.

### Acceptance evidence

- Reviewed content-free `T0` contains the exact protocol, schema, stop rules, day boundaries, re-sign comparison, OS builds, and speech-asset/capability-probe identity used from Day 1; every `T1`–`T7` checkpoint and `H15B` names `T0` and one unchanged `I15A` source/model/config payload plus exact installed runtime/OS/asset lineage.
- No Day 1 evidence or `T1` checkpoint exists before `T0`; `H15B` exists only after the separately authorized post-trial summary review.
- No trial recording is lost, misplaced, or blindly duplicated; any `insertion-uncertain` event is manually reconciled and counted.
- Every threshold-triggered same-source refresh preserves app data and trial evidence; repeated refreshes cover pauses, and both profiles remain valid through the final timestamp. Daily and pre-rollback encrypted candidate-era snapshots plus the tested recovery store preserve every post-cutover delta without exposing it to the legacy plaintext runtime. OS/speech-asset drift cannot appear inside one accepted seven-day lineage.
- Trial evidence is content-free, private, and independently reviewed; no transcript/audio/private app-name payload enters Git or review bundles.

### Rollback / stop

A product/source/model/config change invalidates the trial and returns to Step 15A. A signing gap pauses or rolls back; it cannot be omitted. Preserve Wispr and prior runtime until Step 15C.

### Section record

- Status: blocked on Step 15A
- Trial protocol `T0` / checkpoints `T1`–`T7` / handoff `H15B` / candidate / re-sign lineage / report / reviewers: pending

---

## Step 15C — Finalize documentation and decide the Wispr switchover

- **Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol + Opus**
- **Claude:** Opus 5 · high (fallback: Sonnet 5 · high)
- **Codex:** gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
- **Antigravity:** gemini-3.1-pro-high · high (fallback: gemini-3.6-flash-high · high)
- **Agents:** Sol controls final evidence/status; executor_luna may edit documentation only; Opus and Sol `/review` review the payload-safe final handoff; Anthony alone chooses keep/switch/stop.

### Execution envelope

- **Project / unit:** Personal Flow — Step 15C: Finalize documentation and decide the Wispr switchover.
- **Lane:** Codex.
- **Read first:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`; `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/TRIAL-REPORT.md`.
- **In scope:** final UI/security/recovery/release/docs/provenance status; private backup verification; Anthony's keep/switch/stop decision; docs-only `I15C`; metadata `H15C`; only if Anthony says switch, merge/tag exact approved `H15C` lineage and mark exact `I15A` artifact final.
- **Protected / out of scope:** no product/source/model/config fix, no repeated/mixed trial, no default merge/tag/cancellation, no public deployment/PHI claim, no billing action without exact authorization, and no concealment of failed/pending evidence.
- **Acceptance:** completed docs/manifests; passed final reviews; private backup; exact lineage; Anthony's recorded decision; conditional merge/tag only for switch.
- **Verify:** `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/release-gates.sh --docs-only`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/privacy-artifact-scan.sh`; `bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/precommit.sh`; `git -C /Users/anthony/Projects/personal-flow/.worktrees/quality-parity status --short`.
- **Completion output:** `I15C`/`H15C`, final evidence/docs/private-backup results, exact candidate/trial lineage, Anthony decision, conditional merge/tag/install-final status, and at most one Anthony billing action.

### Outcome

The project tells the exact final truth, is privately backed up, and follows Anthony's explicit decision without changing the tested product after the trial.

### Work

1. Confirm `H15A`, `H15B`, `docs/RELEASE-CANDIDATE.md`, `docs/TRIAL-REPORT.md`, candidate/runtime hashes, frozen OS/speech-asset lineage, profile validity, latest encrypted candidate-era snapshot, immutable prior-runtime manifest, and the tested rollback/export/import bridge. If a product defect needs a fix, preserve all post-cutover deltas in the encrypted recovery store, return to Step 15A, import them only into a Step-3-hardened candidate, and rerun the trial; no product fix belongs here.
2. Prepare the final [UI-QUALITY-REPORT.md](UI-QUALITY-REPORT.md), USER-MANUAL, SETUP, HANDOFF, README, checklists, project index, security report, release notes, model/asset provenance, recovery runbook, and decision-specific status as an uncommitted draft. Preserve every limitation and the not-PHI/HIPAA boundary.
3. Show Anthony the passed/failed trial evidence and ask him to record exactly one decision: **keep side by side**, **switch**, or **stop**. That dated choice must exist before final review or commits. Apply it to the final docs: keep leaves candidate/Wispr unchanged; stop first snapshots every candidate-era delta into the encrypted recovery store, then restores the immutable prior runtime with pre-cutover data while holding protected deltas for the next Step-3-hardened candidate; switch names exact `I15A` artifacts and the conditional exact-tree merge gate. No choice itself authorizes Wispr billing cancellation.
4. Run docs/security/privacy/repository checks, complete payload-safe Opus and native Sol reviews over the decision-bearing final draft, verify the authorized GitHub repository is private, then create docs/status implementation commit `I15C` followed by metadata-only `H15C` naming Anthony's decision, all evidence, and exact `I15A`/`H15B` lineage.
5. For **switch** only, fetch the private remote immediately before merge. Require `origin/main` to be an ancestor of `H15C`; update main only with a fast-forward to exact `H15C`, then verify the resulting main tree hash equals `H15C^{tree}` before tagging and marking exact `I15A` artifacts final. If main diverged, do not merge/rebase/cherry-pick/tag: incorporate the new main work through a new Step 15A candidate and rerun Step 15B. Give Anthony the current exact Wispr cancellation link/instructions only after the exact-tree gate; cancellation remains his external billing action unless separately authorized.
6. After the production daemon is confirmed to run only from the immutable runtime and every worktree is clean, refresh `/Users/anthony/Projects/personal-flow` as the canonical local checkout for **every** decision. For switch, check out updated `main` at exact `H15C`. For keep/stop, create or fast-forward a decision branch `codex/personal-flow-final-<decision>` to exact `H15C` and check it out at the root while leaving the implementation worktree registered on its own branch. Prove the root HEAD/tree, `AGENTS.md`, active plan, README, and HANDOFF match `H15C`; never leave the root on the stale planning commit or make the immutable runtime depend on either checkout.

### Acceptance evidence

- Final documentation links every required gate, `I15A` candidate, `H15B` trial, artifact/backup/rollback hash, and review verdict without overstating confidential/HIPAA readiness.
- Private Git backup is verified; credentials, local corpus, history/audio, profiles, and regulated/client data are absent except the explicitly listed old tracked-fixture exception.
- Anthony's keep/switch/stop decision is dated and exact. Merge/tag happens only for switch and only on the approved lineage; no default action cancels Wispr.
- A switch records the fresh remote fetch, `origin/main` ancestor check, fast-forward-only update, and main=`H15C` tree-hash equality before tag; divergence returns to 15A/15B rather than combining untested trees.
- For switch, keep, and stop, `/Users/anthony/Projects/personal-flow` is refreshed to a named decision-bearing branch at exact `H15C`, contains the current `AGENTS.md` and active docs, and is not the production runtime path.
- The production LaunchAgent/runtime and 8444 API-only transport match the recorded decision and rollback runbook.

### Rollback / stop

Any product fix or main-branch divergence returns to Step 15A and invalidates the prior trial. Failed docs/review/backup leaves 15C pending. Keep Wispr until Anthony explicitly chooses switch; billing cancellation is never inferred.

### Section record

- Status: blocked on Step 15B
- Documentation commit `I15C` / handoff `H15C` / backup / final reviews / Anthony decision / merge/tag: pending

---

## Planning review record

- **2026-08-16/17 — first native Codex Sol review:** found one P1 and two P2 defects: unsupported keyboard-to-app launch wording, Step 1 reading a not-yet-created `AGENTS.md`, and missing section-specific execution envelopes. All three were accepted and corrected across the plan, research, journeys, audit/front doors, and kickoff.
- **2026-08-17 — second native Codex Sol review:** found three P1 defects: development was not isolated from the live KeepAlive LaunchAgent, signing restoration came after sections needing real-iPhone evidence, and the post-insertion/pre-acknowledgement crash window had no honest state. The plan now mandates isolated worktrees until explicit Step 15A cutover, adds unblocked Step 1A for signing/device baseline, and defines `insertion-uncertain` with no automatic replay and manual reconciliation.
- **2026-08-17 — third native Codex Sol review:** found four sequencing/contract defects: later absolute commands still targeted the live checkout, native diagnostics preceded the design freeze, the user trial preceded immutable candidate cutover, and README claimed completion while review remained pending. The plan now names one canonical worktree/toolchain, defers native diagnostic UI to Step 11, installs the immutable candidate before the bounded trial, and keeps public status pending until review closes.
- **2026-08-17 — fourth native Codex Sol review:** found that pre-release iPhone builds could still open the production App Group and that Step 2 claimed encryption while excluding it. The plan now reserves separate quality-parity bundle/App Group identifiers through Step 14, makes production container cutover Step 15A-only, and assigns synthetic lifecycle semantics to Step 2 and artifact encryption/deletion proof to Step 3.
- **2026-08-17 — fifth native Codex Sol review:** found that the allow-list `.gitignore` would omit the required project `AGENTS.md` and that setup cards conflicted with pinned reviewer/runtime efforts. Step 1 now requires `!/AGENTS.md` plus a tracked-file gate, and every setup card/kickoff matches `planner_sol` max, `executor_luna` max, Opus high, and Terra high.
- **2026-08-17 — sixth native Codex Sol review:** found four privacy/operability gaps: Opus could see the whole private repository, Opus authorization was absent from the user-gate policy, no isolated tailnet endpoint was reserved, and a seven-day free-signed trial had no mid-trial renewal. The plan now uses an explicitly authorized, leak-scanned temporary review repository; names authorization as a privacy gate; reserves 8827/9444 plus an isolated launchd label/state root with exact cleanup; and requires a same-commit day-5 data-preserving re-sign.
- **2026-08-17 — seventh native Codex Sol review:** found three fresh-task contract defects: two competing Build-log concepts, unnamed Step 5 decision artifacts in Steps 6–7, and missing cross-family review on the durable-data, private-corpus, and recording-durability sections. The plan now has one canonical `## Build log`, local Section records that must update atomically with it, fixed `ENGINE-DECISION.md` and `SEMANTIC-CORPUS-DECISION.md` paths created by Step 5, and required payload-safe Opus gates for Steps 2, 5, and 6 alongside Terra where applicable.
- **2026-08-17 — eighth native Codex Sol review:** found eight isolation/execution defects: Step 1 edited live-root source before worktree creation, quality-parity iOS reused production Keychain identity, Step 11's Mac package could replace production, removing 8444 would break personalization sync, parallel ML daemons would invalidate model evidence, one-commit self-hashing was impossible, Terra was encoded in an unsupported Review value, and optional Superwhisper became a required release gate. The plan now creates the worktree before edits; isolates iOS Keychain and Mac package identity; keeps 8444 as API-only replica transport with emergency surfaces disabled; requires approved exclusive-model maintenance; uses reviewed `I` plus metadata `H` commits; keeps Terra under Agents; and carries a recorded Superwhisper unavailable-lane exception.
- **2026-08-17 — ninth native Codex Sol review:** found seven final contract gaps: signed Mac/TCC evidence was deferred until after Mac-dependent sections; the pre-release app could consume production hotkeys/state; the release trial could absorb code changes; multi-key settings updates lacked an atomic acceptance gate; the mandatory design-contract/fidelity artifacts and unfamiliar tester were absent; the audit/research still required optional Superwhisper; and one journey still called insertion idempotent. The plan now folds the isolated signed Mac shell into Step 1A with separate state and non-overlapping disabled-by-default triggers; makes settings updates transactional; copies and runs both design gate packages with seven-category evidence and an unfamiliar tester; splits release into immutable candidate 15A, no-code seven-day trial 15B, and final decision/docs 15C; makes Superwhisper conditional; and states insertion as at-most-once plus manual uncertain recovery.
- **2026-08-17 — tenth native Codex Sol review:** found four release-sequencing defects: trial checkpoint commits conflicted with Opus-before-commit policy, `H15C` preceded Anthony's decision, a normal merge could combine untested divergent main changes, and post-install candidate evidence was not independently reviewed before `H15A`. The plan now authorizes only reviewed-schema `T1`–`T7` after a separate pre-trial review, requires a second post-trial review before `H15B`, obtains Anthony's decision before final docs/reviews/commits, blocks anything except a fresh-fetch fast-forward with exact tree equality, and adds a second post-install Terra+Opus+Sol evidence review before `H15A`.
- **2026-08-17 — eleventh native Codex Sol review:** found seven boundary/evidence defects: normal replica mode had no credential bootstrap, `--add-dir` did not sandbox Opus, the trial protocol disappeared before Day 1, design selection preceded durable direction evidence, test iOS builds were visually indistinguishable, emergency web lacked frozen-design fidelity, and one Day-5 refresh could expire during a paused trial. The plan now keeps a narrow Mac-initiated pairing claim in normal mode; runs Opus only after safe-mode/empty-MCP/no-session/read-only/out-of-root denial proof; commits reviewed `D10` directions and `T0` trial protocol; gives test iOS builds distinct visible names/icons; includes emergency web in `PF-QUALITY-PARITY-UI` and its fidelity gate; and repeats same-source profile refresh whenever either profile has less than 48 hours remaining.
- **2026-08-17 — twelfth native Codex Sol review:** found three execution defects: killing the production daemon would let its KeepAlive LaunchAgent restart during exclusive model evidence; Steps 8–9 implemented visible UI before Step 10's required design freeze; and a literal 44×44 target for every dense QWERTY key was impossible on the 390-point viewport. Rule 15 now boots out and exactly restores the production LaunchAgent around approved exclusive-model gates; Steps 8–9 create headless contracts/state/test harnesses while Steps 11–13 own the frozen visible surfaces; and Step 13 applies 44×44 to decisive controls while documenting and real-device-testing a platform-appropriate dense-key geometry exception.
- **2026-08-17 — thirteenth native Codex Sol review:** found three final handoff defects: rollback could discard or strand post-cutover trial data; every final decision could leave the root canonical checkout frozen at the planning commit; and Step 3 claimed production confidential readiness before Step 15A. The plan now requires encrypted candidate-era snapshots plus a tested rollback export/import bridge, refreshes the root checkout to exact decision-bearing `H15C` for switch/keep/stop, and limits Step 3's readiness claim to the isolated candidate until post-install verification passes. The required performance-quality package and emergency-web production gate are now also explicit.
- **2026-08-17 — fourteenth native Codex Sol review:** found two Step 10 blockers and one frozen-design conflict: the repository allow-list would hide the required root Node/config/reference files, Opus could be asked to judge visual directions without receiving rendered visuals, and DESIGN.md's blanket 44×44 rule contradicted the planned dense-key exception. Step 1 now allow-lists and verifies the exact package/config/reference paths; Step 10 has a tightly scoped, separately authorized privacy-safe visual bundle and must prove Opus inspected it; and the design contract scopes 44×44 to decisive/non-dense controls while requiring measured real-device evidence for dense keys.
- **2026-08-17 — fifteenth native Codex Sol review:** found three rollback/trial defects: candidate-era confidential data could be imported into the legacy plaintext runtime, the legacy runtime itself was not staged immutably before the root checkout later moved, and OS/speech-asset drift could mix trial environments. Rollback now holds every post-cutover delta in an encrypted readable recovery store and imports only into a Step-3-hardened candidate; Step 15A stages and launch-tests an immutable prior runtime/dependency path; and `T0` through `T7` freeze OS builds plus speech-asset/capability identity, restarting the trial after any drift.
- **Claude Opus review:** attempted but blocked because sending the private project documents to a separate external model lacked explicit payload authorization. It is **not counted as passed**. Future `Sol + Opus` section gates must follow the review-safe manifest/authorization rule above.
- **2026-08-17 — final post-correction native Codex Sol review:** reran `codex review --uncommitted` with `gpt-5.6-sol` at max effort against the complete planning package, historical plan/handoff, source evidence, current environment, design-system packages, Apple SDK contracts, and local Markdown links. Verdict: documentation/planning changes only; Markdown references and diff formatting clean; no actionable defect found.

## Build log

| Step | Status | Implementation `I` / handoff `H` | Verification | Review | Anthony gate / note |
| ---: | --- | --- | --- | --- | --- |
| 1 | **Complete** 2026-08-19 | `I` = `160acba766b1fc8f92c2bae1395a7e3c162f7c5a`; `H` = this commit (metadata only) on `codex/personal-flow-quality-parity`, base `02905cf`; worktree `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity`; toolchain `/Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv` (lock sha256 `bfd35bd7…5714`) | guard self-test 22/22 · plane check OK · baseline-report exit 1 (truthful: profiles expired, live modes 755/644, Mac app provenance unverifiable) → [BASELINE-2026-08-19.md](BASELINE-2026-08-19.md) · pytest 291 · precommit GREEN at `I` · smoke read-only · diff --check clean · root HEAD/diff and live LaunchAgent unchanged | Opus read-only code review (fixed) + Sol read-only critique (19; fixed/deferred per Section record); Codex lane via codex-dispatch | No Anthony gate; see Section record for deferred Rule 15 automation |
| 1A | Pending (unblocked by 1) | | | | Restore signed Mac+iPhone baseline — run from the worktree |
| 2 | Pending | | | | |
| 3 | Pending | | | | Not PHI/HIPAA |
| 4 | Pending | | | | |
| 5 | Pending | | | | Engine selection |
| 6 | Pending | | | | |
| 7 | Pending | | | | |
| 8 | Pending | | | | |
| 9 | Pending | | | | |
| 10 | Pending | | | | Design direction + frozen prototype |
| 11 | Blocked on 10 | | | | |
| 12 | Blocked on 1A/3/5/6/8/10 | | | | Free signing retained |
| 13 | Blocked on 10/12 | | | | Manual one-action return accepted |
| 14 | Pending | | | | Emergency-only |
| 15A | Blocked on 1–14 | | | | Immutable candidate/install |
| 15B | Blocked on 15A | | | | Seven-day no-code trial |
| 15C | Blocked on 15B | | | | Final Wispr decision |

## Fresh-task kickoff format

Step 1 is the only section that reads existing files instead of the not-yet-created project `AGENTS.md`. Start it with this exact prompt after Anthony confirms Steps mode:

```text
Implement Personal Flow — Step 1: Establish the truthful baseline and project contract — at /Users/anthony/Projects/personal-flow/docs/PLAN-QUALITY-PARITY-RELAUNCH.md

Project: /Users/anthony/Projects/personal-flow
Read first: /Users/anthony/Projects/personal-flow/docs/PLAN-QUALITY-PARITY-RELAUNCH.md (including its canonical ## Build log), /Users/anthony/Projects/personal-flow/docs/HANDOFF.md, and /Users/anthony/Projects/personal-flow/docs/AUDIT-2026-08-16.md.

Setup: frontier · max (fallback: balanced · high) · Lane: Codex · Review: Sol
Codex controller: gpt-5.6-sol · max (fallback: gpt-5.6-terra · high)
Implementation: executor_luna · max (fallback: gpt-5.6-terra · high, recorded)
Agents: Sol controller; executor_luna writer; fresh Sol /review.

Use Step 1's complete Execution envelope verbatim. Confirm the canonical Build log still shows Step 1 pending. Before any source/doc/script edit, create the canonical branch/worktree from this exact planning commit and continue only there. Complete only Step 1, run its exact verification and Sol review, create reviewed implementation commit `I`, then create metadata-only handoff commit `H` updating Step 1's Section record and the canonical Build-log row with `I` and all evidence. Push both to the verified private repository and stop. Do not touch live Personal Flow data, ports, signing, installed apps, Tailscale rules, models, or external billing.
```

For Steps 1A–15C, start the fresh task in `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity`, carry the exact unit header into the first line, and use the plan path `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`. Read that plan (including its canonical `## Build log`), `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/AGENTS.md`, and that section's named third absolute file. Copy the section's setup card and complete Execution envelope into the task capsule verbatim. The fresh task must stop if the canonical worktree is missing/mismatched, the production LaunchAgent points into it, the named third file does not exist, or the preceding canonical Build-log row is not complete at handoff commit `H`. After accepted verification/review, use the section's exact commit protocol: normal sections create reviewed `I` then metadata-only `H`; Step 10 additionally creates reviewed preselection `D10`; Step 15B creates reviewed protocol `T0`, content-free `T1`–`T7`, and `H15B`. Push the permitted commits and stop.
