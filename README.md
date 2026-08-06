# Personal Flow

## Quick links

- **Website:** **LIVE on this Mac** — history, dictionary, snippets, phone pairing and settings at [http://127.0.0.1:8825](http://127.0.0.1:8825)
- **App:** `/Applications/Personal Flow.app` — hold **Right Command**, speak, let go
- **iPhone keyboard:** installed on Anthony's iPhone — switch to the **Personal Flow** keyboard in any app, tap **Start**, speak, tap **Done**. No app to open, nothing to keep running
- **iPhone browser:** [https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone](https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone) — tap, speak, tap; pair it once from the Phone tab (tailnet only, needs Tailscale on)
- **Status:** **Working on the Mac, from the iPhone browser, and from the iPhone keyboard on its own** — Phase 3B built and installed on the phone 2026-08-06; the keyboard now records and uploads without the app (the session step is gone). Everything provable from the Mac is verified against the real service (`scripts/verify-iphone-path.sh`, warm 1.5 s end to end). Waiting on Anthony: the ~8-minute [Phase 3B walkthrough](docs/CHECKLISTS.md#phase-3b--the-keyboard-on-its-own-about-8-minutes-all-on-the-iphone), which supersedes the Phase 2 and Phase 3 ones. Next: Phase 4 (Command Mode on the Mac)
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
