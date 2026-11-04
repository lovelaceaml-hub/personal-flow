#!/usr/bin/env bash
# Where SwiftPM keeps its build databases. Sourced, never run.
#
# WHY THIS EXISTS (measured 2026-08-06, Phase 4). SwiftPM's build database is a SQLite file,
# and on this Mac it reliably fails with
#
#     error: accessing build database ".../.build/build.db": disk I/O error
#
# for any package under `~/Projects` — and only there. The same package, byte for byte,
# builds cleanly from `~/pf-copy-test` or `/tmp`. Plain SQLite writing 20,000 rows under
# `~/Projects` is fine, so it is specific to how SwiftPM opens that file, not to the disk.
#
# Why it mattered enough to fix rather than tolerate: the build still SUCCEEDS — the product
# is produced and correct — but `swift build` exits non-zero, so every script that trusts an
# exit code reports a failure that is not one. `scripts/smoke.sh` did exactly that at the
# start of the Phase 4 session (AppCore "FAIL" with all 14 of its tests passing), and
# `build-macapp.sh` aborted before installing anything. A green/red signal that is sometimes
# falsely red is worse than no signal, because the next session learns to ignore it.
#
# The fix is to put the scratch directory outside `~/Projects`. Nothing else changes: the
# products land in the same place relative to the scratch root, and the directory is
# machine-local state, which `~/.personal-flow` already is.
#
# If a future macOS or Xcode makes this unnecessary, delete this file and the `--scratch-path`
# flags; the tell is that `swift build` under `~/Projects` exits 0 with no `disk I/O` line.

PF_SCRATCH_ROOT="${PF_SCRATCH_ROOT:-$HOME/.personal-flow/swiftpm}"

# Usage: pf_scratch <package-dir-name>   ->  prints the scratch path for that package
pf_scratch() {
  printf '%s/%s' "$PF_SCRATCH_ROOT" "$1"
}

# Usage: pf_swift <package-dir-name> build|test [args...]   (run from the package directory)
pf_swift() {
  local name="$1"; shift
  local scratch
  scratch="$(pf_scratch "$name")"
  mkdir -p "$scratch"
  swift "$@" --scratch-path "$scratch"
}
