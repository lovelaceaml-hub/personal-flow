# Personal Flow — project contract

## Project boundary

Personal Flow is a single-person private Mac+iPhone dictation project for Anthony. It is
not a public product, a HIPAA tool, or a confidential/PHI system. Do not put PHI in it.

## Active plan

The only active plan is
`/Users/anthony/Projects/personal-flow/.worktrees/quality-parity/docs/PLAN-QUALITY-PARITY-RELAUNCH.md`.
Its `## Build log` is the only authoritative status. `PLAN.md` and the lower half of
`docs/HANDOFF.md` are historical evidence, not current instructions.

## Canonical worktree and toolchain

- Worktree: `/Users/anthony/Projects/personal-flow/.worktrees/quality-parity`
- Project root checkout: `/Users/anthony/Projects/personal-flow` (frozen at `02905cf` for
  the live KeepAlive daemon until Step 15A)
- Branch: `codex/personal-flow-quality-parity`
- Dependency-only Python: `/Users/anthony/Projects/personal-flow/.toolchains/quality-parity-venv/bin/python`
- In the worktree the shared toolchain is mandatory; `scripts/pf-env.sh` refuses any other interpreter.
- Read this file, the active plan, and `docs/HANDOFF.md` before a fresh task.

## Live ports, data, and safety warnings

- `8825` is the live daemon and `8444` is the live Serve route; launchd owns production.
- `8823` belongs to personal-plaud and is never used here. `8826` is legacy development.
- Reserved quality-parity plane: `8827`, tailnet port `9444`, label
  `com.anthony.personal-flow.quality-parity`, state root
  `/Users/anthony/Projects/personal-flow/.quality-parity-state`.
- `~/.personal-flow` is live data: never test against it and never read its history content.
- Rule 15: MLX/model tests require Anthony's explicit maintenance approval and a
  booted-out production agent. Tailscale Serve is never mutated by pre-release tasks except the Rule 12 protocol: snapshot, add ONLY `9444 → 127.0.0.1:8827`, prove 8444 unchanged, remove ONLY 9444, compare to the snapshot.
- Rule 15 gates end only after the production LaunchAgent is restored from its snapshot and
  its PID/listener/health are verified.

## Fixtures and credentials

Tracked voice fixtures under `daemon/tests/fixtures/audio/`, `contracts/fixtures/`, and
`bench/` are Anthony's explicit fixture exception. Nothing new containing audio,
transcripts, tokens, profiles, or signing files enters git.

Credentials live in the macOS Keychain or provider-managed secret stores only; document a
credential's location, never its value.

`bench/bench_asr.py`, `bench_polish.py`, `real_voice_asr.py` are Rule-15-gated model
benchmarks; Step 5 reworks them.

## Verification commands

```bash
bash scripts/baseline-report.sh
bash scripts/precommit.sh
bash scripts/smoke.sh
bash scripts/guard-live-targets.sh --self-test
bash scripts/quality-parity-plane.sh check
cd daemon && $PF_PYTHON -m pytest -q -m "not slow"
git diff --check
bash scripts/signing-baseline-gates.sh
bash scripts/mac-signing-baseline-gates.sh
bash scripts/phone-gates.sh --reinstall
bash scripts/qp-macapp.sh status
```

## One-lane rule and commit protocol

The implementation lane is Codex; one lane and one runtime work on this project at a time.
Create a reviewed implementation `I` commit, then a metadata-only `H` handoff commit.
Do not merge to `main` or create tags until Step 15C.

## Do not touch

Do not touch the frozen root checkout, `~/.personal-flow`, ports `8825`, `8444`, or `8823`,
the production LaunchAgent/plist, `/Applications/Personal Flow.app`, production iOS
bundle IDs/App Group/Keychain group, Tailscale Serve, models, or external billing. The
only Mac bundle pre-release tasks may install is `/Applications/Personal Flow Quality Parity.app`;
production Right Command/Right Option must never be consumed by it.

## Step status

See the active plan's `## Build log`.
