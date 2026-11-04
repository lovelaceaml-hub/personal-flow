# Personal Flow

> **Status, 2026-11-03 review:** dormant. Anthony uses Wispr Flow for daily dictation and
> the Mac background job (LaunchAgent) has been retired, so the "LIVE on this Mac" and
> "installed on the iPhone" lines below are history, not current state. The newer
> relaunch plan and handoff live on branch `phase/4-command-mode` (PR #3), not on `main`.
> See [docs/reviews/2026-11-03-review.md](docs/reviews/2026-11-03-review.md).

## Quick links

- [AGENTS.md](AGENTS.md): the runtime-neutral project contract every writer reads first
- **Website:** **LIVE on this Mac** — history, dictionary, snippets, phone pairing and settings at [http://127.0.0.1:8825](http://127.0.0.1:8825)
- **App:** `/Applications/Personal Flow.app` — hold **Right Command**, speak, let go
- **iPhone keyboard:** the **Personal Flow** app is installed on Anthony's iPhone — open it, tap **Start a session**, then dictate straight into any app from the keyboard's mic key
- **iPhone browser:** [https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone](https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone) — tap, speak, tap; pair it once from the Phone tab (tailnet only, needs Tailscale on)
- **Status:** **Working on the Mac, from the iPhone browser, and from the iPhone keyboard** — Phase 3 built 2026-08-06 and installed on the phone; its Mac-provable half is verified against the real service (`scripts/verify-iphone-path.sh`, warm 1.8 s end to end). Waiting on Anthony: the ~6-minute [Phase 2 phone setup](docs/CHECKLISTS.md#phase-2--anthonys-phone-setup-about-6-minutes-all-on-the-iphone) and the ~12-minute [Phase 3 iPhone walkthrough](docs/CHECKLISTS.md#phase-3--anthonys-iphone-walkthrough-about-12-minutes-all-on-the-iphone). Next: Phase 4 (Command Mode on the Mac)
- **Docs:**
  - [User Manual](docs/USER-MANUAL.md) — how to use it
  - [Setup Guide](docs/SETUP-GUIDE.md) — how to install or run it
  - [Creation Guide](docs/CREATION-GUIDE.md) — how it was built
  - [Handoff](docs/HANDOFF.md) — where the build is right now, read this first
  - [Checklists](docs/CHECKLISTS.md) — the hands-on steps for Anthony
  - [Wispr gap analysis](docs/WISPR-GAP-ANALYSIS.md) — what the product we're replacing has that we don't, and what to do about it
  - [All documents →](docs/)

Personal Flow is Anthony's private replacement for Wispr Flow: hold a key on the Mac (or use the iPhone keyboard), speak, and AI-polished text appears where the cursor is. Everything runs locally — speech never leaves his hardware except the explicit "Re-polish with Claude" button.

The build plan, decisions, contracts, and build log live in [PLAN.md](PLAN.md).
