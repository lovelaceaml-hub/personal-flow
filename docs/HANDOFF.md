# HANDOFF — state as of Phase 1 close (2026-08-05)

**Phase 1 is CODE-COMPLETE and running.** Dictation works end to end on the Mac. The one
thing outstanding is Anthony's own hands-on walkthrough (`docs/CHECKLISTS.md` → "Phase 1"),
which is what closes the phase formally. Phase 2 may start in a fresh chat.

## State of the machine
- Repo at `~/Projects/personal-flow`, branch `phase/1-mac-end-to-end`.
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
| mac-short | 456 ms | 465 ms | **885 ms** | 5/5 | PASS (asr ≤1200, total ≤4000) |
| mac-medium | 1607 ms | 581 ms | **2243 ms** | 5/5 | PASS (asr ≤2000, total ≤5000) |

Reproduce: `daemon/.venv/bin/python bench/bench_phase1.py --runs 5 --json`

**Tests:** 139 fast (model-free) + 16 slow (real inference on Anthony's own recorded voice)
+ 69 Swift in `mac-app` + 22 Swift in the contracts/keyboard packages. All green.

**`scripts/e2e-launchagent.sh` — GREEN.** Under a real LaunchAgent on 8826: PID stable,
health pins match the code registry, real dictation from WAV *and* m4a (proving the ffmpeg
shim), token 401/200, `kill -9` → launchd restart → dictation still works → history
survived, no tracebacks, and **no transcript text in the log**.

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
