# Creation Guide — Personal Flow

How this project is built and why. Written as we go; finalized in Phase 5.

## What it is
A private Wispr Flow replacement: hold a key on the Mac (or use the iPhone keyboard), speak, and AI-polished text appears at the cursor. Everything runs locally on Anthony's M1 Pro; the iPhone reaches the Mac over Tailscale.

## Architecture
See [PLAN.md](../PLAN.md) — the approved plan is the architecture document until this guide is finalized.

## Phase 0A gate evidence — ALL GATES PASS (closed 2026-08-05)

| Gate | Evidence | Verdict |
|---|---|---|
| Benchmarks (latency + memory, synthetic audio) | `bench/RESULTS-0A.md` — warm ASR/polish, cold restart, resident memory, all within budget on the shipped models (parakeet-v3, qwen25-1.5b short tier) | PASS |
| Hotkey capture (Right Command) | `spikes/macspike/spike-log.txt` — CGEventTap + NSEvent global monitor both fire cleanly on rightCmd down/up | PASS |
| Signing/TCC stability | Rebuilt + resigned the spike app under the real Apple Development cert (same designated requirement); on relaunch Accessibility stayed trusted and mic recorded with **no re-prompt** — ad-hoc-identity TCC churn (TN3127) does not apply here | PASS |
| Audio route-change | `spikes/macspike/spike-log.txt` line 38 — `AVAudioEngineConfigurationChange` fired mid-session (48kHz→24kHz), engine recovered and kept recording | PASS |
| Real-voice ASR accuracy | `bench/RESULTS-0A.md` real-voice section + `bench/real_voice_asr.py` — 7/8 fixtures ≥88% word-overlap; the 1 failure (background noise) has a proven working fallback (whisper-turbo, 100% on the same clip) | PASS |

## Phase 1 — the three decisions that shaped the Mac build

**1. The deadline valve is a *wait* timeout, not a *job* timeout.** When polish misses its
2.5-second budget the request stops waiting and returns the tidied raw text — but the polish
job keeps running and lands in history as a variant. Killing the job at the deadline would
have been simpler and would have thrown away the cleanup Anthony was promised. The deadline
is measured from `raw_ready` (transcription finishing), not from the start of the request,
so a two-minute dictation still gets polished.

**2. Killing the process is the only reliable way to unload a model.** The polish model runs
in a supervised child process with its own process group. A timeout, a crash, malformed
output, or a model switch all end the same way: `SIGKILL` the group and start fresh. A thread
cannot be cancelled once it is inside a Metal kernel, and MLX memory cannot be reclaimed from
inside the process. The same logic drives the ASR watchdog: a wedged transcription exits the
whole daemon and lets launchd restart it, because there is no gentler option that actually works.

**3. Structure the model cannot see is structure it cannot destroy.** qwen2.5-1.5b flattened
Anthony's dictated line breaks no matter how the prompt was worded. Rather than keep tuning
the wording, the text is split on its breaks, each block is polished separately, and the
separators are re-joined by code. The same instinct runs through the vocabulary pass (a lookup
table, not a request to the model) and the meta-text stripper (code, not a plea in the prompt).

Latency evidence: `bench/results-phase1.json` — warm end-to-end 885 ms (short) and 2243 ms
(medium), fully polished. Re-run with `daemon/.venv/bin/python bench/bench_phase1.py`.

Chosen model pins: see `daemon/app/models.py` (parakeet-v3 primary ASR, whisper-turbo fallback, qwen-short/qwen-long polish tiers — SHAs pinned in code, never in settings).

Permanent fixtures for Phase 1 tests: `daemon/tests/fixtures/audio/*.wav` (real voice, Anthony, 2026-08-05) + `manifest.json` (reference transcripts).
