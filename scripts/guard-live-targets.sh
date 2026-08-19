#!/usr/bin/env bash
# Fail-closed guard for live Personal Flow targets. Sourceable or executable.

guard_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$guard_script_dir/pf-env.sh" || return 2 2>/dev/null || exit 2

pf_guard_lexical_path() {
  local value="${1:-}" raw component normalized="" stack_count=0
  local -a parts stack=()
  [[ -n "$value" ]] || return 1
  if [[ "$value" == /* ]]; then
    raw="$value"
  else
    raw="$PWD/$value"
  fi
  IFS='/' read -r -a parts <<< "$raw" || return 1
  for component in ${parts[@]+"${parts[@]}"}; do
    case "$component" in
      ''|.) ;;
      ..)
        if (( stack_count > 0 )); then
          stack=("${stack[@]:0:stack_count-1}")
          stack_count=$((stack_count - 1))
        fi
        ;;
      *) stack+=("$component"); stack_count=$((stack_count + 1)) ;;
    esac
  done
  for component in ${stack[@]+"${stack[@]}"}; do
    normalized+="/$component"
  done
  printf '%s\n' "${normalized:-/}"
}

pf_guard_abs_path() {
  local value="$1" lexical probe resolved component suffix_count=0
  local -a suffix
  lexical="$(pf_guard_lexical_path "$value")" || return 1
  [[ -n "$lexical" ]] || return 1
  probe="$lexical"
  while [[ ! -d "$probe" && "$probe" != / ]]; do
    if (( suffix_count > 0 )); then
      suffix=("$(basename -- "$probe")" ${suffix[@]+"${suffix[@]}"})
    else
      suffix=("$(basename -- "$probe")")
    fi
    suffix_count=$((suffix_count + 1))
    probe="$(dirname -- "$probe")"
  done
  resolved="$(cd -- "$probe" && pwd -P)" || return 1
  if (( suffix_count > 0 )); then
    for component in ${suffix[@]+"${suffix[@]}"}; do
      resolved="${resolved%/}/$component"
    done
  fi
  printf '%s\n' "$resolved"
}

pf_guard_trim() {
  printf '%s' "${1:-}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

pf_guard_normalize_port() {
  local candidate
  candidate="$(pf_guard_trim "${1:-}")" || return 1
  [[ -n "$candidate" && "$candidate" =~ ^[0-9]+$ ]] || return 1
  if [[ "$candidate" =~ ^0*([0-9]+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    return 1
  fi
}

pf_guard_under_root() {
  local path="$1" root="$2"
  [[ "$path" == "$root" || "$path" == "$root/"* ]]
}

pf_guard_data_allowed() {
  local path="$1" root
  local -a roots=(
    "$PF_STATE_ROOT"
    "${TMPDIR:-/tmp}"
    "/tmp"
    "/private/tmp"
    "/private/var/folders"
    "/var/folders"
    "$HOME/Library/Caches/personal-flow-quality-parity"
  )
  for root in ${roots[@]+"${roots[@]}"}; do
    root="$(pf_guard_lexical_path "$root")" || return 1
    if pf_guard_under_root "$path" "$root"; then return 0; fi
  done
  return 1
}

pf_guard_live_targets() {
  local source_root="" data_dir="" port="" base_url="" label=""
  local source_set=0 data_set=0 port_set=0 base_set=0 label_set=0
  local abs lexical_abs workdir prod_repo hostport host scheme explicit_port normalized_port
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --source-root) [[ $# -ge 2 ]] || { echo "usage: --source-root DIR" >&2; return 2; }; source_root="$2"; source_set=1; shift 2 ;;
      --data-dir) [[ $# -ge 2 ]] || { echo "usage: --data-dir DIR" >&2; return 2; }; data_dir="$2"; data_set=1; shift 2 ;;
      --port) [[ $# -ge 2 ]] || { echo "usage: --port N" >&2; return 2; }; port="$2"; port_set=1; shift 2 ;;
      --base-url) [[ $# -ge 2 ]] || { echo "usage: --base-url URL" >&2; return 2; }; base_url="$2"; base_set=1; shift 2 ;;
      --label) [[ $# -ge 2 ]] || { echo "usage: --label L" >&2; return 2; }; label="$2"; label_set=1; shift 2 ;;
      *) echo "usage: guard-live-targets.sh [--source-root DIR] [--data-dir DIR] [--port N] [--base-url URL] [--label L]" >&2; return 2 ;;
    esac
  done

  if [[ $data_set -eq 1 ]]; then
    lexical_abs="$(pf_guard_lexical_path "$data_dir")" || { echo "REFUSED: cannot normalize path" >&2; return 3; }
    abs="$(pf_guard_abs_path "$data_dir")" || { echo "REFUSED: cannot normalize path" >&2; return 3; }
    [[ -n "$lexical_abs" && -n "$abs" ]] || { echo "REFUSED: cannot normalize path" >&2; return 3; }
    if ! pf_guard_data_allowed "$lexical_abs" || ! pf_guard_data_allowed "$abs"; then
      echo "REFUSED: data directory is outside the quality-parity private roots" >&2
      return 3
    fi
  fi

  if [[ $port_set -eq 1 ]]; then
    normalized_port="$(pf_guard_normalize_port "$port")" || { echo "REFUSED: unparseable port" >&2; return 3; }
    if [[ "$normalized_port" == 8825 || "$normalized_port" == 8444 || "$normalized_port" == 8823 ]]; then
      echo "REFUSED: port $port is a live or reserved-for-another-project target" >&2
      return 3
    fi
  fi

  if [[ $base_set -eq 1 ]]; then
    if [[ "$base_url" != *://* ]]; then
      echo "REFUSED: base URL is not an allowed quality-parity endpoint" >&2
      return 3
    fi
    scheme="$(printf '%s' "${base_url%%://*}" | tr '[:upper:]' '[:lower:]')"
    hostport="${base_url#*://}"
    hostport="${hostport%%[/?#]*}"
    hostport="${hostport##*@}"
    host=""; explicit_port=""
    if [[ "$hostport" == \[*\]:* ]]; then
      host="${hostport#\[}"
      host="${host%%\]:*}"
      explicit_port="${hostport##*]:}"
    elif [[ "$hostport" == *:* && "$hostport" != *:*:* ]]; then
      host="${hostport%:*}"
      explicit_port="${hostport##*:}"
    else
      echo "REFUSED: base URL is not an allowed quality-parity endpoint" >&2
      return 3
    fi
    host="$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')"
    normalized_port="$(pf_guard_normalize_port "$explicit_port")" || { echo "REFUSED: unparseable port" >&2; return 3; }
    if [[ "$scheme" == http && ( "$host" == 127.0.0.1 || "$host" == localhost || "$host" == ::1 ) && "$normalized_port" == 8827 ]]; then
      :
    elif [[ "$scheme" == https && "$host" == *.ts.net && "$normalized_port" == 9444 ]]; then
      :
    else
      echo "REFUSED: base URL is not an allowed quality-parity endpoint" >&2
      return 3
    fi
  fi

  if [[ $label_set -eq 1 && "$(printf '%s' "$label" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$PF_PROD_LABEL" | tr '[:upper:]' '[:lower:]')" ]]; then
    echo "REFUSED: label is the production LaunchAgent label" >&2
    return 3
  fi

  if [[ $source_set -eq 1 ]]; then
    lexical_abs="$(pf_guard_lexical_path "$source_root")" || { echo "REFUSED: cannot normalize path" >&2; return 3; }
    abs="$(pf_guard_abs_path "$source_root")" || { echo "REFUSED: cannot normalize path" >&2; return 3; }
    [[ -n "$lexical_abs" && -n "$abs" ]] || { echo "REFUSED: cannot normalize path" >&2; return 3; }
    workdir=""
    if [[ -r "$PF_PROD_PLIST" && -x /usr/libexec/PlistBuddy ]]; then
      workdir="$(/usr/libexec/PlistBuddy -c 'Print :WorkingDirectory' "$PF_PROD_PLIST" 2>/dev/null || true)"
    fi
    if [[ -z "$workdir" ]]; then
      case "$abs" in
        */.worktrees/*) ;;
        *) echo "REFUSED: cannot prove source root is not the live LaunchAgent source" >&2; return 3 ;;
      esac
    else
      workdir="$(pf_guard_abs_path "$workdir")" || { echo "REFUSED: cannot normalize path" >&2; return 3; }
      prod_repo="$(dirname -- "$workdir")"
      case "$abs" in
        "$prod_repo"|"$prod_repo"/*)
          [[ "$abs" == */.worktrees/* ]] || { echo "REFUSED: source root is the live LaunchAgent source" >&2; return 3; }
          ;;
      esac
    fi
  fi
  return 0
}

pf_guard_self_expect() {
  local expected="$1" name="$2" code
  shift 2
  pf_guard_live_targets "$@" >/dev/null 2>&1
  code=$?
  if [[ "$expected" == 3 && $code -eq 3 ]]; then
    printf 'expected REFUSED: %s\n' "$name"
  elif [[ "$expected" == 0 && $code -eq 0 ]]; then
    printf 'expected ALLOWED: %s\n' "$name"
  else
    printf 'UNEXPECTED exit=%s: %s\n' "$code" "$name"
    return 1
  fi
}

pf_guard_self_test() {
  local failures=0
  pf_guard_self_expect 3 'data live root' --data-dir "$HOME/.personal-flow" || failures=$((failures + 1))
  pf_guard_self_expect 3 'data live recordings' --data-dir "$HOME/.personal-flow/recordings" || failures=$((failures + 1))
  pf_guard_self_expect 3 'data root filesystem' --data-dir / || failures=$((failures + 1))
  pf_guard_self_expect 3 'data production project root' --data-dir /Users/anthony/Projects/personal-flow || failures=$((failures + 1))
  pf_guard_self_expect 3 'data production daemon' --data-dir /Users/anthony/Projects/personal-flow/daemon || failures=$((failures + 1))
  pf_guard_self_expect 3 'data traversal tail' --data-dir "$PF_ROOT/../../../../.personal-flow/reviewer-terra-does-not-exist/recordings" || failures=$((failures + 1))
  pf_guard_self_expect 0 'data temp root' --data-dir "${TMPDIR:-/tmp}/pf-guard-selftest" || failures=$((failures + 1))
  pf_guard_self_expect 3 'port 8825' --port 8825 || failures=$((failures + 1))
  pf_guard_self_expect 3 'port 8444' --port 8444 || failures=$((failures + 1))
  pf_guard_self_expect 3 'port 8823' --port 8823 || failures=$((failures + 1))
  pf_guard_self_expect 3 'port whitespace 8825' --port ' 8825' || failures=$((failures + 1))
  pf_guard_self_expect 3 'port plus 8825' --port '+8825' || failures=$((failures + 1))
  pf_guard_self_expect 3 'base live 8825' --base-url http://127.0.0.1:8825 || failures=$((failures + 1))
  pf_guard_self_expect 3 'base external https' --base-url https://external-host.example || failures=$((failures + 1))
  pf_guard_self_expect 3 'base legacy 8826' --base-url http://127.0.0.1:8826 || failures=$((failures + 1))
  pf_guard_self_expect 3 'base live 8444' --base-url https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone || failures=$((failures + 1))
  pf_guard_self_expect 0 'base safe https' --base-url https://example-host.tailb0b3c2.ts.net:9444 || failures=$((failures + 1))
  pf_guard_self_expect 3 'production source root' --source-root /Users/anthony/Projects/personal-flow || failures=$((failures + 1))
  pf_guard_self_expect 3 'production daemon source root' --source-root /Users/anthony/Projects/personal-flow/daemon || failures=$((failures + 1))
  pf_guard_self_expect 3 'production label' --label com.anthony.personal-flow || failures=$((failures + 1))
  pf_guard_self_expect 3 'production label uppercase' --label COM.ANTHONY.PERSONAL-FLOW || failures=$((failures + 1))
  pf_guard_self_expect 0 'safe quality-parity set' --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/daemon" --port 8827 --base-url http://127.0.0.1:8827 --label "$PF_QP_LABEL" || failures=$((failures + 1))
  return "$failures"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  if [[ "${1:-}" == --self-test ]]; then
    shift
    [[ $# -eq 0 ]] || { echo "usage: guard-live-targets.sh --self-test" >&2; exit 2; }
    pf_guard_self_test
    exit $?
  fi
  pf_guard_live_targets "$@"
  exit $?
fi
