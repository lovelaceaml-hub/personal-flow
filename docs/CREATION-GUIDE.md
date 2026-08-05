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

Chosen model pins: see `daemon/app/models.py` (parakeet-v3 primary ASR, whisper-turbo fallback, qwen-short/qwen-long polish tiers — SHAs pinned in code, never in settings).

Permanent fixtures for Phase 1 tests: `daemon/tests/fixtures/audio/*.wav` (real voice, Anthony, 2026-08-05) + `manifest.json` (reference transcripts).
