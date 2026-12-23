#!/usr/bin/env bash
# Where SwiftPM keeps its build databases. Sourced, never run.
# Keep build products outside the checkout and isolate linked worktrees.
if [ -z "${PF_SCRATCH_ROOT:-}" ]; then
  pf_checkout="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
  pf_checksum="$(printf '%s' "$pf_checkout" | cksum)"
  PF_SCRATCH_ROOT="/tmp/pf-swiftpm/${pf_checksum%% *}"
fi

# Usage: pf_scratch <package-dir-name> -> prints the scratch path for that package
pf_scratch() {
  printf '%s/%s' "$PF_SCRATCH_ROOT" "$1"
}

# Usage: pf_swift <package-dir-name> build|test [args...] (run from the package directory)
# Tests run one at a time. Side by side, heavy ones hold the threads that live stream tests need to
# meet their deadlines, and those fail on a machine with few cores.
pf_swift() {
  local name="$1"; shift
  local scratch
  if [ "$1" = test ]; then shift; set -- test --no-parallel "$@"; fi
  scratch="$(pf_scratch "$name")"
  mkdir -p "$scratch"
  if [ -n "${PF_SWIFT_JOBS:-}" ]; then
    swift "$@" --jobs "$PF_SWIFT_JOBS" --scratch-path "$scratch"
  else
    swift "$@" --scratch-path "$scratch"
  fi
}
