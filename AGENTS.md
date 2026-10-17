# personal-flow: agent contract

## Full-suite testing requires Anthony's explicit approval (2026-10-17)

This rule applies to every agent and project, including delegated agents, CI,
release wrappers and scheduled jobs. It supersedes any older instruction below
that says to run a full suite by default.

- Run a full repository or project test suite only when Anthony's current prompt
  explicitly requests full-suite testing, or after recommending the exact suite
  and receiving his explicit approval immediately before executing it.
- Approval covers only the named project, suite and run. A generic request to
  test, verify, finish, release or deploy is not approval for a full suite.
- Keep focused checks tied to the change: selected test files or cases, syntax,
  types, lint, guards and limited smoke checks. Do not recreate a full suite by
  splitting it into several supposedly focused commands.
- Full suites must not start automatically on pushes, pull-request updates,
  merges or schedules. In workflows, use a manual dispatch and an explicit
  `full_suite_approved` input that defaults to false. Agents may set it true only
  for the current user-authorized run; a release request alone does not qualify.
- Pass this rule and the precise approved scope to every helper. Before invoking
  a script, package command, deploy hook or workflow, inspect what it runs. Report
  focused evidence and any full suite left unrun without claiming a full pass.

## What this project is
Personal Flow is Anthony's private, English-only Mac and iPhone replacement
for everyday Wispr Flow dictation. It is not a public product or a
PHI/HIPAA system. (README.md:23)

## Canonical contract
This file is the canonical contract; the repository has no `CLAUDE.md`.
Read `docs/HANDOFF.md` first, then `README.md`.

## Hard boundaries
- Relaunch planning is complete and independently reviewed; implementation
  has not started. Do not treat the 18-section relaunch plan's features as
  shipped. (README.md:9)
- Not confidential-ready and not evidence-backed for current daily iPhone
  use; keep Wispr and do not use Personal Flow for confidential or patient
  data yet. (docs/HANDOFF.md:5; README.md:9)
- Live local data was observed with non-private filesystem modes and
  request/retry/history-off atomicity has verified defects; do not use real
  confidential or patient data. (docs/HANDOFF.md:20)
- Branch `phase/4-command-mode` is pushed but stays ahead of `main`; do not
  merge or tag it as a release. (docs/HANDOFF.md:16)
- The direct-keyboard recorder path is not an approved architecture; do not
  treat the native phone build as working. (README.md:7)
- Anthony uses the Mac daemon daily; anything that breaks Mac dictation
  breaks his real workflow. (docs/HANDOFF.md:40)

## Commands
- Smoke test before touching code: `scripts/smoke.sh` (docs/HANDOFF.md:40)
- Pre-commit check: `scripts/precommit.sh` (docs/HANDOFF.md:229)
- Reinstall the daemon (idempotent): `scripts/install-daemon.sh`
  (docs/HANDOFF.md:167)
- Command Mode verification: `scripts/verify-command-mode.sh`
  (docs/HANDOFF.md:91)

## Where the docs are
- `README.md` Quick links (top of file)
- `docs/HANDOFF.md`, read this first
- Open plan: `docs/PLAN-QUALITY-PARITY-RELAUNCH.md`, the active 18-section
  Steps plan and Build log (README.md:9-10; docs/HANDOFF.md:9). The root
  `PLAN.md` is preserved as historical Phase 0-4 evidence. (README.md:25)

## What not to do
- Implementation begins with Step 1 only, in a fresh task; one section
  completes, gets its required review, updates the Build log, commits, and
  pushes before the next section starts. (docs/HANDOFF.md:23)
- Do not merge or tag `phase/4-command-mode` as a release. (docs/HANDOFF.md:16)
- Do not use real confidential or patient data anywhere in this project.
  (docs/HANDOFF.md:20; README.md:23)
