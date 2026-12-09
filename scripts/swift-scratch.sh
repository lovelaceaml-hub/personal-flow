#!/usr/bin/env bash
# Where SwiftPM keeps its build databases. Sourced, never run.
# Always place scratch directories outside ~/Projects (/tmp/pf-swiftpm) to avoid
# SwiftPM's SQLite disk I/O error under ~/Projects.

PF_SCRATCH_ROOT="${PF_SCRATCH_ROOT:-/tmp/pf-swiftpm}"

# Usage: pf_scratch <package-dir-name> -> prints the scratch path for that package
pf_scratch() {
  printf '%s/%s' "$PF_SCRATCH_ROOT" "$1"
}

# Usage: pf_swift <package-dir-name> build|test [args...] (run from the package directory)
pf_swift() {
  local name="$1"; shift
  local scratch
  scratch="$(pf_scratch "$name")"
  mkdir -p "$scratch"
  if [ -n "${PF_SWIFT_JOBS:-}" ]; then
    swift "$@" --jobs "$PF_SWIFT_JOBS" --scratch-path "$scratch"
  else
    swift "$@" --scratch-path "$scratch"
  fi
}
