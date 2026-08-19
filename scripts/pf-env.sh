#!/usr/bin/env bash
# Shared Personal Flow paths and reserved quality-parity values. Source this file.

pf_env_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PF_ROOT="$(cd -- "$pf_env_script_dir/.." && git rev-parse --show-toplevel)"
PF_COMMON_GIT_DIR="$(git -C "$PF_ROOT" rev-parse --git-common-dir)"
if [[ "$PF_COMMON_GIT_DIR" != /* ]]; then
  PF_COMMON_GIT_DIR="$(cd -- "$PF_ROOT/$PF_COMMON_GIT_DIR" && pwd -P)"
else
  PF_COMMON_GIT_DIR="$(cd -- "$PF_COMMON_GIT_DIR" && pwd -P)"
fi
PF_PROJECT_ROOT="$(cd -- "$(dirname -- "$PF_COMMON_GIT_DIR")" && pwd -P)"

PF_SHARED_PYTHON="$PF_PROJECT_ROOT/.toolchains/quality-parity-venv/bin/python"
case "$PF_ROOT" in
  */.worktrees/*)
    if [[ -n "${PF_PYTHON:-}" ]]; then
      PF_PRESET_PYTHON_DIR="$(cd -- "$(dirname -- "$PF_PYTHON")" 2>/dev/null && pwd -P)" || PF_PRESET_PYTHON_DIR=""
      PF_PRESET_PYTHON="$PF_PRESET_PYTHON_DIR/$(basename -- "$PF_PYTHON")"
      if [[ "$PF_PRESET_PYTHON" != "$PF_SHARED_PYTHON" || ! -x "$PF_SHARED_PYTHON" ]]; then
        echo "ERROR: in the quality-parity worktree PF_PYTHON must be the shared toolchain" >&2
        return 2 2>/dev/null || exit 2
      fi
    fi
    [[ -x "$PF_SHARED_PYTHON" ]] || { echo "ERROR: no Python toolchain" >&2; return 2 2>/dev/null || exit 2; }
    PF_PYTHON="$PF_SHARED_PYTHON"
    ;;
  *)
    if [[ -n "${PF_PYTHON:-}" && -x "${PF_PYTHON}" ]]; then
      PF_PYTHON="$(cd -- "$(dirname -- "$PF_PYTHON")" && pwd -P)/$(basename -- "$PF_PYTHON")"
    elif [[ -x "$PF_ROOT/daemon/.venv/bin/python" ]]; then
      PF_PYTHON="$PF_ROOT/daemon/.venv/bin/python"
    elif [[ -x "$PF_SHARED_PYTHON" ]]; then
      PF_PYTHON="$PF_SHARED_PYTHON"
    else
      echo "ERROR: no Python toolchain" >&2
      return 2 2>/dev/null || exit 2
    fi
    ;;
esac
PF_VENV_BIN="$(cd -- "$(dirname -- "$PF_PYTHON")" && pwd -P)"

if [[ -z "${PF_SCRATCH_ROOT:-}" ]]; then
  case "$PF_ROOT" in
    */.worktrees/*) PF_SCRATCH_ROOT="$HOME/Library/Caches/personal-flow-quality-parity/swiftpm" ;;
    *) PF_SCRATCH_ROOT="$HOME/.personal-flow/swiftpm" ;;
  esac
fi
PF_REQUESTED_STATE_ROOT="${PF_STATE_ROOT:-}"
PF_STATE_ROOT="$PF_PROJECT_ROOT/.quality-parity-state"
if [[ -n "$PF_REQUESTED_STATE_ROOT" && "$PF_REQUESTED_STATE_ROOT" != "$PF_STATE_ROOT" ]]; then
  echo "WARNING: PF_STATE_ROOT is fixed to $PF_STATE_ROOT" >&2
fi
PF_QP_LABEL="com.anthony.personal-flow.quality-parity"
PF_QP_PORT="8827"
PF_QP_TAILNET_PORT="9444"
PF_PROD_LABEL="com.anthony.personal-flow"
PF_PROD_PORT="8825"
PF_PROD_TAILNET_PORT="8444"
PF_PROD_PLIST="$HOME/Library/LaunchAgents/com.anthony.personal-flow.plist"
PF_TAILSCALE="$HOME/.local/bin/tailscale"
PF_PROD_TAILNET_HOST="anthonys-macbook-pro.tailb0b3c2.ts.net"

export PF_ROOT PF_PROJECT_ROOT PF_PYTHON PF_VENV_BIN PF_SCRATCH_ROOT PF_STATE_ROOT
export PF_QP_LABEL PF_QP_PORT PF_QP_TAILNET_PORT PF_PROD_LABEL PF_PROD_PORT
export PF_PROD_TAILNET_PORT PF_PROD_PLIST PF_TAILSCALE PF_PROD_TAILNET_HOST

pf_import_check() {
  local imported
  imported="$(cd -- "$PF_ROOT/daemon" && env -u PYTHONPATH -u PYTHONSAFEPATH \
    "$PF_PYTHON" -c 'import app; print(app.__file__)')" || return 1
  printf '%s\n' "$imported"
  case "$imported" in
    "$PF_ROOT/daemon/app/"*) return 0 ;;
    *) return 1 ;;
  esac
}
