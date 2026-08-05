# HANDOFF — state as of Phase 0A close (2026-08-05)

## State of the machine
- Repo at `~/Projects/personal-flow`, `main` branch, working tree clean at Phase 0A close.
- Apple Development signing identity now exists on this Mac: `Apple Development: alovelace144@gmail.com (KV5DSY76JL)`, team `U68DJQ225F`.
- Python venv `daemon/.venv` (3.13.12) with all models fetched and pinned (see `daemon/app/models.py`); `HF_HUB_OFFLINE=1` at runtime. ffmpeg shim symlinked at `daemon/.venv/bin/ffmpeg`.
- Mac spike app installed at `/Applications/Personal Flow Spike.app` (final bundle id `com.anthony.personal-flow-menubar`) — TCC grants (Accessibility + Microphone) already live under this identity; they will carry into the real Phase 1 menu-bar app. Delete this spike app once Phase 1 installs the real one.
- Ports 8825/8826 free; tailnet 8444 free. Wispr Flow still installed and owns Fn (unchanged).

## Verified working (Phase 0A — ALL 5 GATES PASS)
Full evidence table: `docs/CREATION-GUIDE.md` "Phase 0A gate evidence". Summary:
1. Benchmarks (latency/memory, synthetic audio) — PASS, `bench/RESULTS-0A.md`.
2. Hotkey capture (Right Command) — PASS, `spikes/macspike/spike-log.txt`.
3. Signing/TCC stability across a rebuild — PASS (no re-prompt after resigning with the same identity).
4. Audio route-change mid-recording — PASS (engine recovered after a live format change).
5. Real-voice ASR accuracy — PASS, `bench/RESULTS-0A.md` real-voice section + `bench/real_voice_asr.py`: 7/8 fixtures ≥88% word-overlap. The one failure (background noise, 33%) has a proven fix already in the architecture (whisper-turbo fallback scored 100% on the same clip) — not a blocker, logged in `docs/DEFERRED.md`.

Permanent Phase 1 test fixtures now committed: `daemon/tests/fixtures/audio/*.wav` (Anthony's real voice, 2026-08-05) + `manifest.json` (reference transcripts). Raw/intermediate copies (`bench/real-voice/`, `bench/real-voice-wav/`) are gitignored scratch — don't recreate work from them, the committed fixtures are canon.

## Contracts
- CONTRACTS.md v1 frozen 2026-07-29 with golden fixtures in `contracts/fixtures/`; amended once during the Phase 0A audit (polish_model nullable, envelope payload keys defined, `shortcut` source marked reserved, impossible fixture re-cut) — see `docs/CONTRACTS.md` and the audit-fix commit.

## Deviations from plan
- Gate methodology amendment: benchmarks judged on WARM numbers (resident daemon), not cold — cold restart got its own explicit budget instead. Recorded in `bench/RESULTS-0A.md`.
- llama-1b disqualified for polish despite passing speed gates (hallucinated rewrites); qwen25-1.5b ships as the short-tier model.

## Gotchas for the next session
- All Phase 0A gotchas from the original handoff still apply unchanged: ffmpeg shim naming, `mx.clear_cache()` after every MLX job, memory checks via `mlx.core.get_active_memory()` not psutil, polish prompt needs the numeric self-correction few-shot, qwen3-4b reload cost (~8.4s), first-ever cold run pays ~14s.
- New: parakeet is not noise-robust — if Phase 1/2 testing hits garbled transcripts in a loud room, that's expected; point Anthony at the `asr_fallback` whisper toggle rather than treating it as a bug.
- Rebuilding the Mac spike/menu-bar app with `scripts/build-macspike.sh` (or its Phase 1 successor) is safe for TCC as long as the same Apple Development identity signs it — proven, not theoretical.

## Next phase entry
- Current: **Phase 0B (iPhone feasibility gates)** — start in a FRESH chat per the plan's phase-per-chat rule. Read this file + `PLAN.md` Build log first, then run `scripts/smoke.sh`.
- DO-NOT-TOUCH: none yet outside the frozen `contracts/`, `docs/`, `PLAN.md`, `README.md` main-session-only convention. Phase 0B's own scope (KeyboardKit license verdict, Xcode project creation, App Groups proof) is a fresh sequential single-writer lane per the plan.
- Anthony's hands-on for 0B: ~10 min (Xcode sign-in already done in 0A; Developer Mode, cable pairing, profile approval remain).
