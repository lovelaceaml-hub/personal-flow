#!/usr/bin/env bash
# Reservation checks for the quality-parity test plane; never mutates launchd or Tailscale.
set -u -o pipefail

plane_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$plane_dir/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$plane_dir/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/plane" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?

ok() { printf 'OK %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; PLANE_FAIL=1; }

plane_check() {
  local no_create=0 listeners status json hash plist="${HOME}/Library/LaunchAgents/${PF_QP_LABEL}.plist"
  PLANE_FAIL=0
  [[ "${1:-}" == --no-create ]] && no_create=1
  [[ $# -le 1 ]] || { echo "usage: quality-parity-plane.sh check [--no-create]" >&2; return 2; }

  listeners="$(lsof -nP -iTCP:"$PF_QP_PORT" -sTCP:LISTEN 2>/dev/null || true)"
  [[ -z "$listeners" ]] && ok "8827 is not listening" || fail "8827 listener exists"
  listeners="$(lsof -nP -iTCP:"$PF_QP_TAILNET_PORT" -sTCP:LISTEN 2>/dev/null || true)"
  [[ -z "$listeners" ]] && ok "9444 is not listening" || fail "9444 listener exists"

  if launchctl print "gui/$(id -u)/$PF_QP_LABEL" >/dev/null 2>&1; then
    fail "quality-parity LaunchAgent is loaded"
  elif [[ -e "$plist" ]]; then
    fail "quality-parity plist exists"
  else
    ok "label $PF_QP_LABEL is not loaded and plist is absent"
  fi

  if [[ ! -x "$PF_TAILSCALE" ]]; then
    fail "cannot prove Serve state"
  elif ! status="$("$PF_TAILSCALE" serve status 2>/dev/null)"; then
    fail "cannot prove Serve state"
  else
    if json="$("$PF_TAILSCALE" serve status --json 2>/dev/null)"; then
      serve_eval="$(printf '%s' "$json" | "$PF_PYTHON" -c '
import json, sys
data = json.load(sys.stdin)
tcp_ports = set(str(key) for key in data.get("TCP", {}))
web = data.get("Web", {})
def web_entries_for(port):
    suffix = ":" + str(port)
    return [entry for key, entry in web.items() if str(key).endswith(suffix)]
def proxies_for(entry):
    return [handler.get("Proxy") for handler in entry.get("Handlers", {}).values()
            if isinstance(handler, dict) and "Proxy" in handler]
def has_proxy_8827(value):
    if isinstance(value, dict):
        for key, child in value.items():
            if key == "Proxy" and isinstance(child, str):
                if child == "http://127.0.0.1:8827" or child.endswith(":8827"):
                    return True
            if has_proxy_8827(child):
                return True
    elif isinstance(value, list):
        return any(has_proxy_8827(child) for child in value)
    return False
entries_8444 = web_entries_for(8444)
entries_9444 = web_entries_for(9444)
handlers_8444 = len(entries_8444)
handlers_9444 = len(entries_9444) + (1 if "9444" in tcp_ports else 0)
print("handlers_8444=" + str(handlers_8444))
print("handlers_9444=" + str(handlers_9444))
print("proxy_8827=" + str(has_proxy_8827(web)))
print("8444_exact=" + str("8444" in tcp_ports and handlers_8444 == 1 and proxies_for(entries_8444[0]) == ["http://127.0.0.1:8825"]))
')"
      if [[ $? -ne 0 ]]; then
        fail "cannot parse Serve status JSON"
      else
        printf '%s\n' "$serve_eval"
        printf '%s\n' "$serve_eval" | grep -q '^handlers_9444=0$' && ok "no 9444 Serve handler" || fail "9444 Serve handler is present"
        printf '%s\n' "$serve_eval" | grep -q '^proxy_8827=False$' && ok "no quality-parity Serve proxy" || fail "quality-parity Serve proxy is present"
        if printf '%s\n' "$serve_eval" | grep -q '^handlers_8444=[1-9]'; then
          if printf '%s\n' "$serve_eval" | grep -q '^8444_exact=True$'; then
            ok ":8444 proxy target is immutable 127.0.0.1:8825"
          else
            fail ":8444 proxy target is not http://127.0.0.1:8825"
          fi
        else
          fail ":8444 handler is absent"
        fi
        hash="$(printf '%s' "$json" | "$PF_PYTHON" -c 'import hashlib,json,sys; print(hashlib.sha256(json.dumps(json.load(sys.stdin),sort_keys=True,separators=(",",":")).encode()).hexdigest())')"
        printf 'OK serve-snapshot-hash %s\n' "$hash"
      fi
    else
      fail "cannot parse Serve status JSON"
    fi
  fi

  if git -C "$PF_ROOT" check-ignore -q .quality-parity-state && \
     git -C "$PF_PROJECT_ROOT" check-ignore -q .quality-parity-state; then
    ok "quality-parity state is ignored in worktree and root"
  else
    fail "quality-parity state is not ignored in both checkouts"
  fi

  if [[ -e "$PF_STATE_ROOT" ]]; then
    if [[ ! -d "$PF_STATE_ROOT" ]]; then
      fail "state root is not a directory"
    else
      local_mode="$(stat -f '%Lp' "$PF_STATE_ROOT" 2>/dev/null || true)"
      local_owner="$(stat -f '%Su' "$PF_STATE_ROOT" 2>/dev/null || true)"
      if [[ "$local_mode" == 700 && "$local_owner" == "$USER" ]]; then
        ok "state root owner=$local_owner mode=$local_mode"
      else
        fail "state root must be owned by $USER with mode 700 (owner=$local_owner mode=$local_mode)"
      fi
    fi
  elif [[ $no_create -eq 1 ]]; then
    ok "state root absent (will be created on first use)"
  elif mkdir -p -m 700 "$PF_STATE_ROOT"; then
    chmod 700 "$PF_STATE_ROOT"
    ok "state root created mode=700"
  else
    fail "could not create state root"
  fi
  return "$PLANE_FAIL"
}

plane_plan() {
  printf '%s\n' \
    '1 snapshot: "$PF_TAILSCALE" serve status --json > <snapshot>' \
    '2 add only: "$PF_TAILSCALE" serve --bg --https=9444 http://127.0.0.1:8827' \
    '3 verify: compare canonical normalized serve status --json (sort_keys=True, separators=(",",":")); exactly one added 9444 handler; the 8444 handler text is byte-identical' \
    '4 cleanup: "$PF_TAILSCALE" serve --https=9444 off' \
    '5 post-check: canonical normalized serve status --json equals the snapshot' \
    '8444 → 127.0.0.1:8825 is immutable; never run tailscale serve reset, never edit or remove 8444.' # plan text
}

case "${1:-}" in
  check) shift; plane_check "$@"; exit $? ;;
  plan) [[ $# -eq 1 ]] || { echo "usage: quality-parity-plane.sh plan" >&2; exit 2; }; plane_plan; exit 0 ;;
  *) echo "usage: quality-parity-plane.sh {check [--no-create]|plan}" >&2; exit 2 ;;
esac
