# Personal Flow

> **Status, 2026-11-03 review:** dormant. Anthony uses Wispr Flow for daily dictation and
> the Mac background job (LaunchAgent) has been retired, so the "LIVE on this Mac" and
> "installed on the iPhone" lines below are history, not current state. The newer
> relaunch plan and handoff live on branch `phase/4-command-mode` (PR #3), not on `main`.
> See [docs/reviews/2026-11-03-review.md](docs/reviews/2026-11-03-review.md).

## Quick links

- **Local console:** [http://127.0.0.1:8825](http://127.0.0.1:8825) — the daemon currently responds here, but the browser console is a legacy diagnostic surface, not the finished private app.
- **Installed Mac app:** `/Applications/Personal Flow.app` — historical Mac dictation/Command Mode build. Its current signature and hardware walkthrough are not release-verified.
- **iPhone:** the archived free profiles expired on **2026-08-12**. A custom keyboard can neither use the microphone nor generally open its containing app through a supported public API, so the previous direct-keyboard path is not an approved architecture; do not treat the native phone build as working.
- **Emergency phone web:** [tailnet route](https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone) — existing experimental fallback, not confidential-ready. The relaunch plan will harden it and make it disabled by default.
- **Status:** **Relaunch planning is complete and independently reviewed; implementation has not started.** The local-first core has strong pieces, but transactional recovery, retry/idempotency, encryption, signing, iPhone architecture, and current real-device evidence are release blockers. Keep Wispr and do not use Personal Flow for confidential or patient data yet.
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
