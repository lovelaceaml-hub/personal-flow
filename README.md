# Personal Flow

## Quick links

- **Local console:** [http://127.0.0.1:8825](http://127.0.0.1:8825) — the daemon currently responds here, but the browser console is a legacy diagnostic surface, not the finished private app.
- **Installed Mac app:** `/Applications/Personal Flow.app` — historical Mac dictation/Command Mode build. Its current signature and hardware walkthrough are not release-verified.
- **Quality-parity test shells (pre-release only):** Mac `/Applications/Personal Flow Quality Parity.app` (menu bar item `QP`, endpoint 8827, state `/Users/anthony/Projects/personal-flow/.quality-parity-state/mac-client`) and iPhone app/keyboard `Personal Flow Quality Parity` (yellow `QP TEST` icon) — built only from the worktree; never replaces production.
- **iPhone:** the old free profiles expired **2026-08-12** and Step 1A now builds fresh 7-day quality-parity profiles (`scripts/signing-baseline-gates.sh` shows the current state). A custom keyboard can neither use the microphone nor generally open its containing app through a supported public API, so the previous direct-keyboard path is not an approved architecture; do not treat the production-identity native phone build as working.
- **Emergency phone web:** [tailnet route](https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone) — existing experimental fallback, not confidential-ready. The relaunch plan will harden it and make it disabled by default.
- **Canonical implementation worktree:** `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity` on branch `codex/personal-flow-quality-parity`; toolchain `/Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv/bin/python`; fresh-task contract [AGENTS.md](AGENTS.md).
- **Status:** planning complete; **Step 1 complete 2026-08-19; Step 1A in progress (device-test baseline); the root checkout stays frozen at 02905cf for the live daemon**. The local-first core has strong pieces, but transactional recovery, retry/idempotency, encryption, signing, iPhone architecture, and current real-device evidence are release blockers. Keep Wispr and do not use Personal Flow for confidential or patient data yet.
- **Docs:**
  - [Active relaunch plan](docs/PLAN-QUALITY-PARITY-RELAUNCH.md) — the 18-section Steps plan and Build log
  - [Current audit](docs/AUDIT-2026-08-16.md) — verified blockers and strengths
  - [Current research](docs/RESEARCH-VOICE-DICTATION-2026-08-16.md) — Wispr, competitors, Apple constraints, and approved decisions
  - [Product brief](docs/PRODUCT-BRIEF.md) · [User journeys](docs/USER-JOURNEYS.md) · [Design gate](docs/DESIGN.md)
  - [User Manual](docs/USER-MANUAL.md) — historical intended behavior; Step 1 must correct stale claims
  - [Setup Guide](docs/SETUP-GUIDE.md) — historical install/run guide; Step 1 must correct stale claims
  - [Creation Guide](docs/CREATION-GUIDE.md) — how it was built
  - [Handoff](docs/HANDOFF.md) — where the build is right now, read this first
  - [Checklists](docs/CHECKLISTS.md) — the hands-on steps for Anthony
  - [Wispr gap analysis](docs/WISPR-GAP-ANALYSIS.md) — what the product we're replacing has that we don't, and what to do about it
  - [All documents →](docs/)

Personal Flow is Anthony's private, English-only Mac+iPhone replacement for everyday Wispr Flow dictation. The approved relaunch targets faithful final text, durable local recovery, a real full iPhone keyboard, encrypted 30-day history, 14-day audio playback, and explicit Anthropic/OpenAI BYOK confirmation. It is not a public product or a PHI/HIPAA system.

The active decisions, implementation sequence, reviews, acceptance gates, and Build log live in [the quality-parity relaunch plan](docs/PLAN-QUALITY-PARITY-RELAUNCH.md). The root [PLAN.md](PLAN.md) is preserved as historical Phase 0–4 evidence.
