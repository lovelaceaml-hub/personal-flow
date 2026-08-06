# HANDOFF — state as of Phase 1 CLOSE (2026-08-06)

**Phase 1 is CLOSED.** Dictation works end to end on the Mac and Anthony's walkthrough
passed in his own five apps, including the password-field drill. Phase 2 starts in a fresh
chat.

**Anthony is now using this daily.** Anything that breaks the Mac dictation path breaks his
actual workflow — run `scripts/smoke.sh` before touching code, and `mac-app/` is read-only
for Phase 2.

## State of the machine
- Repo at `~/Projects/personal-flow`, `main`, pushed, tagged **`phase-1-good`**.
- **Start at Login is ON.** The daemon LaunchAgent also has `RunAtLoad`, so both halves come
  back by themselves after a reboot.
- **Daemon installed and running**: LaunchAgent `com.anthony.personal-flow`, port 8825,
  data in `~/.personal-flow/`. Reinstall with `scripts/install-daemon.sh` (idempotent).
- **Menu-bar app installed**: `/Applications/Personal Flow.app`, bundle id
  `com.anthony.personal-flow-menubar`, signed `Apple Development: alovelace144@gmail.com
  (KV5DSY76JL)`, team `U68DJQ225F`.
- **The Phase 0A spike app was moved to `~/.Trash`** — it carried the SAME bundle id as the
  real app, which confuses TCC. Rebuildable from `spikes/macspike` via
  `scripts/build-macspike.sh` if ever needed.
- Accessibility + Microphone grants carried over from the spike (same bundle id, same
  signing identity) — the event tap was created on first launch with no prompt.
- Python venv `daemon/.venv` (3.13.12), pinned models, ffmpeg shim — unchanged from 0A.
- iOS project and phone: unchanged from 0B. Profiles still expire **2026-08-12**.
- Ports: 8825 = live daemon (launchd only), 8826 = dev + e2e. **8823 belongs to
  personal-plaud — never touch it.**

## Verified working (Phase 1)

**Warm end-to-end latency, real fixtures, live daemon** (`bench/bench_phase1.py`,
results in `bench/results-phase1.json`):

| Fixture | ASR P50 | Polish P50 | TOTAL P50 | Polished | Gate |
|---|---|---|---|---|---|
| mac-short | 309 ms | 226 ms | **535 ms** | 5/5 | PASS (asr ≤1200, total ≤4000) |
| mac-medium | 439 ms | 287 ms | **726 ms** | 5/5 | PASS (asr ≤2000, total ≤5000) |

(An earlier run on a busier machine gave 885 ms and 2243 ms — also passing. The spread
between those two runs is machine load, not code; see the measurement note below.)

Reproduce: `daemon/.venv/bin/python bench/bench_phase1.py --runs 5 --json`

**Tests:** 139 fast (model-free) + 16 slow (real inference on Anthony's own recorded voice)
+ 69 Swift in `mac-app` + 22 Swift in the contracts/keyboard packages. All green.

**`scripts/e2e-launchagent.sh` — GREEN.** Under a real LaunchAgent on 8826: PID stable,
health pins match the code registry, real dictation from WAV *and* m4a (proving the ffmpeg
shim), token 401/200, `kill -9` → launchd restart → dictation still works → history
survived, and no tracebacks. The privacy check greps the log for **every content word from
the fixtures that run dictated** — a real check, but scoped to those fixtures, not a
general proof that no transcript can ever be logged.

**Quality, judged on real output, not vibes:**
- `"Um, um so I was thinking we could uh meet on Tuesday. No wait, make that Wednesday to go
  over the um the budget numbers."` → `"So I was thinking we could meet on Wednesday to go
  over the budget numbers."` (self-correction resolved, fillers gone)
- Spoken list → real numbered list.
- Spoken "new line"/"new paragraph" → real breaks that survive the polish.
- Re-polish with Claude verified working end to end (the only cloud path).

## Six real defects found and fixed during Phase 1 — all worth knowing

1. **A truncated WAV reached the model unchecked.** A recording cut short by a crash keeps a
   valid-looking header advertising frames that were never written, so every validation
   passed. `audio.py:is_target_wav` now verifies the promised bytes exist; a short file is
   routed through ffmpeg, which salvages the intact audio rather than losing the dictation.
2. **An identity few-shot taught the model to parrot it.** The polish prompt had an example
   whose output equalled its input (`"First point.\nSecond point."`). qwen2.5-1.5b then
   answered that string to *every* request — deterministically, on real dictations. **Never
   put an identity mapping in a few-shot for a small model.**
3. **The model flattened line breaks no matter what the prompt said.** Instruction plus
   worked example did not hold. Blocks are now polished independently and the separators
   re-joined by code (`consumer.py:_polish_preserving_breaks`), so the model never sees the
   structure it was destroying.
4. **A NameError in the live polish path.** Survived the unit tests because `test_api.py`
   substitutes a stub consumer, so the real `Consumer._run_polish` had no coverage.
   `tests/test_consumer.py` now drives the actual consumer with a fake worker.
5. **A job was marked done before its variant was written.** A client polling on "done"
   could read an incomplete record. Both stages now write history first and compensate if
   the job turns out to have been cancelled.
6. **`claude -p` cannot find its credentials without `USER` in the environment.** It answers
   *"Not logged in · Please run /login"* under a stripped env even when the same command
   works in a shell. `HOME` alone is not enough. Bisected; fixed in `consumer.py`.

## Nine more defects found by the independent reviewer — all fixed

A fresh reviewer with a different rubric (data loss, concurrency, privacy, honesty of
claims) read the whole diff. It found things the builder's own tests did not:

1. **Transcripts survived deletion and retention.** `jobs.input_ref` and `jobs.result_json`
   hold the dictation text inline, and nothing ever deleted a job row. Pressing **Delete**
   in the web UI, and the 30-day retention pass, both left the text in the database —
   verified against the live DB (87 job rows for 42 dictations). Deletion and retention now
   purge job rows, and finished jobs are purged on a 60-second cycle regardless.
2. **`history_enabled` was a dead switch.** The UI offered "Keep history", saved it, and
   nothing read it. A privacy toggle that does nothing is worse than no toggle. Now wired:
   with it off the dictation is still delivered, then the record, its variants and its job
   rows are removed; already-stored history is never touched (decision log §7).
3. **A polish that hit the token cap was pasted mid-sentence.** No completeness check
   existed. The worker now reports `finish_reason`, and a truncated rewrite — or one that
   lost more than half the words — falls back to the unpolished text.
4. **The transcript was passed to `claude` in argv**, readable by any process via `ps`.
   Now on stdin. (Found independently and fixed before the review landed.)
5. **A dying polish worker's reader thread could poison its replacement's queue**, killing a
   freshly loaded worker. The queue is now captured at spawn instead of read from `self`.
6. **`wait_for_job` leaked a `threading.Event` on every missed deadline** — unbounded on a
   Mac that never sleeps.
7. **`/api/health` was not token-gated**, and Phase 2 puts a tailnet proxy in front of it.
8. **Back-to-back dictations could restore the previous dictation as "his clipboard"** — the
   second `deliver` snapshotted our own text while the first restore was still pending.
   `Paster` now carries the real snapshot forward and supersedes the stale restore.
9. Smaller: cancelling a delivered dictation rewrote its state; `polish_model` was set on a
   dictation whose delivered text was unpolished (contradicting the contract);
   `Worker.ensure` ignored the revision, so a pin bump would not force a reload.

Sixteen regression tests in `daemon/tests/test_review_fixes.py` pin all of it.

**Two claims the reviewer called overstated, both now corrected:** the e2e privacy check
greps a fixture-scoped word list rather than proving no transcript can ever be logged; and
`/api/history/last` is NOT wired to the Mac app's paste-last (which replays an in-memory
copy). Both docstrings and this file now say so.

The reviewer also confirmed as genuinely sound: the mlx-lm prompt-cache trimming (verified
against the installed `mlx_lm/generate.py` in every termination branch), the `@Sendable`
audio-tap handling, the write-then-succeed ordering, the variant cascade, the vocabulary
pass's idempotence, `FlowLog`'s privacy-by-construction API, the web UI escaping, a clean
`git ls-files`, and that the benchmark numbers match `bench/results-phase1.json` exactly.

## The microphone bug (2026-08-05, after Phase 1 close) — read this before touching signing

Symptom: the menu said the microphone was missing, and clicking through to System Settings
showed **no Personal Flow row at all**, so there was nothing to switch on.

**Cause: `--options runtime` (the hardened runtime) HARD-DENIES the microphone unless the
app is signed with `com.apple.security.device.audio-input`.** The app was signed with the
hardened runtime and no entitlements file. macOS therefore denied instantly — no prompt, no
recorded decision — and **an app with no recorded decision is not listed in System
Settings**. Both TCC databases were checked and held no microphone row for the bundle id.

Accessibility was granted the whole time because it is not gated by that entitlement. One
permission working while the other silently could not is the fingerprint of this bug.

`scripts/build-macapp.sh` now writes an entitlements plist, signs with it, and **fails the
build** if the entitlement is missing from the resulting signature. Re-signing did not
change the designated requirement, so the existing Accessibility grant survived.

A second, independent bug was fixed on the way (it would have bitten once the entitlement
was in place): the app requested the microphone **at launch**, immediately behind the
notifications prompt, from an `LSUIElement` agent that is not frontmost — macOS routinely
defers or drops a prompt in that situation. The request now happens on the first dictation
or on clicking the Microphone menu line, the app activates itself first, `AudioRecorder`
refuses to record without a grant instead of capturing silence, and the menu shows the raw
status (`never asked` / `denied` / `granted`).

**Diagnostic recipe worth keeping.** Both TCC databases are readable without sudo:
```
sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" \
  "select service, client, auth_value from access where client like '%personal-flow%';"
sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
  "select service, client, auth_value from access where client like '%personal-flow%';"
```
`auth_value` 2 = allowed, 0 = denied. **No row at all means macOS never got to ask** — look
at entitlements and the hardened runtime, not at the permission UI.

## Gotchas for the next session

All Phase 0A and 0B gotchas still apply. New ones:

- **`python -` reads its script from stdin, so it cannot also receive piped data there.**
  `curl ... | python - <<'PY'` silently gets the wrong stdin. Use `python -c "$(cat <<'PY' ... PY
  )"`. This bit three scripts.
- **`launchctl bootout` is asynchronous.** Bootstrapping again too soon gives
  `Bootstrap failed: 5: Input/output error`. Both install scripts now poll until the job
  is really gone.
- **The prompt cache is load-bearing for the deadline.** The system + few-shot prefix is
  ~560 tokens and re-processing it cost 1–2 s of the 2.5 s budget. `polish_worker.py` keeps
  an mlx-lm prompt cache across requests, trimming generated tokens off afterwards. A slow
  test asserts the cached path produces **byte-identical** output to the uncached path —
  keep that test; a mis-trimmed cache does not crash, it quietly produces different text.
- **This machine is currently 2–4× slower than it was on 2026-07-29.** Re-running Phase 0A's
  own `bench/bench_polish.py --model qwen25-1.5b` today gives long-transcript P50 6502 ms
  where 0A recorded 1476 ms. Personal-plaud's daemon is resident on 8823 and the system has
  swapped heavily (641k pageouts). **Compare against a fresh 0A bench run, not the committed
  0A table, before concluding anything is a regression.**
- **The MLX memory rules from 0A are enforced in code and must stay**: `mx.clear_cache()`
  after every job, `mlx.core.get_active_memory()` for memory (RSS is blind to Metal).
- **Model KEYS are settings; model PINS are code.** `settings.set("asr_primary", ...)`
  rejects anything not in `app/models.py`. A test pins this.

## Contracts

`docs/CONTRACTS.md` v1, with two **additive** Phase 1 changes, both documented in the file:
1. `invalid_response` added to the service family — client-generated only, for "200 with a
   body the client cannot parse". The daemon never emits it. A hard client timeout is
   reported as `busy_timeout`.
2. The polish worker request gained an optional `vocabulary_hint` field.

Interpretations, not amendments:
- `timings_ms` always carries five integers. A stage that did not run emits `0`, never
  `null`. The Mac app decodes all five as required and a test pins it.
- `error.request_id` is nullable in practice — a request rejected before parsing has no id
  to echo.

## Deviations from plan
- **Voice snippets and dictionary quick-learn were NOT built.** The plan assigns both to
  Phase 2; the Phase 1 web UI has manual dictionary CRUD only. Correct per the plan, noted
  here because the Phase 1 bullet's "list auto-formatting" sits next to them.
- The Mac app does not depend on `shared/PersonalFlowContracts`; the dictate types are
  Mac/daemon-only and that package is App-Group/extension focused. Cost: the snake_case
  coding convention is expressed twice. A future phase may consolidate.
- `bench/bench_phase1.py` is new (the plan named no Phase 1 bench). It exists so the
  latency claims above have a committed, re-runnable command.

## Next phase entry
- Current: **Phase 2 (phone web + token API + Shortcut + snippets + quick-learn)** in a
  fresh chat.
- **DO-NOT-TOUCH in Phase 2:** `mac-app/` is read-only. `contracts/` and `docs/CONTRACTS.md`
  are frozen (additive only). `ios/PersonalFlow.xcodeproj/project.pbxproj` is frozen.
- The device-token machinery Phase 2 needs already exists: the `devices` table, the
  `X-Forwarded-For` + `X-Device-Token` check, and 401/200 e2e coverage. Phase 2 adds the
  pairing UI, `phone.html`, and `tailscale serve --https=8444`.
- **Hotkey pairing to respect in Phase 4:** paste-last is **double-tap Right Option**, and
  Command Mode is planned as **hold Right Option**. They coexist by construction
  (`DoubleTapDetector` refuses to treat a hold as the first tap) — do not re-bind blind.
- Open item from 0B, now due: re-verify the 7-day profile reset on or after **2026-08-12**
  with `scripts/phone-gates.sh --reinstall`.
- Open item from 0B: exercise the iPhone keyboard in Messages/Mail/a third-party app.
- **Anthony's hands-on for Phase 1:** the 5-app walkthrough + secure-field drill in
  `docs/CHECKLISTS.md`. About 10 minutes. Nothing else is blocking.
