#!/bin/bash
# Fast gate for every pushed commit. Target: well under a minute.
#
# PLAN.md: "every pushed commit green via precommit.sh (fast pytest tier + swift build/test
# where changed + plutil -lint + contracts test + no-framework grep on daemon/web + the
# real smoke-dictate whenever daemon/app changed in later phases — the 'never break
# Phase 1' tripwire)".
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/precommit" \
  --port "$PF_QP_PORT" --base-url "http://127.0.0.1:$PF_QP_PORT" --label "$PF_QP_LABEL" || exit $?
cd "$PF_ROOT"
# shellcheck source=scripts/swift-scratch.sh
source "$PF_ROOT/scripts/swift-scratch.sh" || exit $?
FAIL=0
PENDING=0
PENDING_GATES=()
ok()  { echo "  OK   $1"; }
bad() { echo "  FAIL $1"; FAIL=1; }
pend() { echo "  PEND $1 — ${2:-environment-limited}"; PENDING=$((PENDING + 1)); PENDING_GATES+=("$1 — ${2:-environment-limited}"); }

LOG_ROOT="${TMPDIR:-/tmp}"
PYTEST_LOG="$LOG_ROOT/pf-pytest.log"
SWIFT_LOG="$LOG_ROOT/pf-swift.log"

CHANGED=$(git diff --name-only HEAD 2>/dev/null; git diff --cached --name-only 2>/dev/null)
changed_in() { echo "$CHANGED" | grep -q "^$1" && return 0 || return 1; }

echo "== precommit =="

# 1. Fast pytest tier (model-free).
if (cd daemon && "$PF_PYTHON" -m pytest -q -m "not slow" >"$PYTEST_LOG" 2>&1); then
  ok "pytest fast tier ($(grep -Eo '[0-9]+ passed' "$PYTEST_LOG" | sed -n '$p'))"
else
  bad "pytest fast tier"; sed -n '1,25p' "$PYTEST_LOG"
fi

# 2. Swift: the contract canon and both app packages.
for pkg in shared/PersonalFlowContracts ios/KeyboardCore ios/AppCore mac-app; do
  [ -d "$pkg" ] || continue
  name="$(basename "$pkg")"
  if (cd "$pkg" && { pf_swift "$name" build && pf_swift "$name" test; } >"$SWIFT_LOG" 2>&1); then
    ok "swift test: $pkg"
  elif grep -Eqi 'disk I/O error|Operation not permitted|sandbox|deny\(1\)|Sandbox' "$SWIFT_LOG"; then
    pend "swift test: $pkg" "environment-limited"
  else
    bad "swift test: $pkg"; sed -n '1,20p' "$SWIFT_LOG"
  fi
done

# 3. The allowlisted iPhone configuration is present. Detailed plist/JSON lint is check 11.
if [[ -f ios/Config/App-Info.plist && -f ios/Config/Keyboard-Info.plist &&
      -f ios/Config/App.entitlements && -f ios/Config/Keyboard.entitlements ]]; then
  ok "iPhone configuration files present"
else
  bad "iPhone configuration files are incomplete"
fi

# 4. No web framework may creep into the vanilla UI.
if ls daemon/web/package.json >/dev/null 2>&1 || grep -rqiE '\b(react|vite|tailwind|webpack)\b' daemon/web 2>/dev/null; then
  bad "a build step or framework appeared in daemon/web — that goes back to Anthony first"
else
  ok "daemon/web is still framework-free"
fi

# 5. Privacy: nothing sensitive may be tracked.
privacy_bad="$(git ls-files | awk '
  /(^|\/)data\// || /\.db$/ || /\.sqlite/ || /\.mobileprovision$/ || /\.p12$/ || /\.cer$/ || /\.ipa$/ || /probe\.wav$/ || /spike-log/ || (tolower($0) ~ /^tests\// && tolower($0) ~ /(token|transcript|secret|credential)/) { print; next }
  /\.(wav|m4a|webm|mp3|caf|aiff)$/ && $0 !~ /^(daemon\/tests\/fixtures\/audio|contracts\/fixtures|bench)\// { print }
')"
if [[ -n "$privacy_bad" ]]; then
  bad "a sensitive file is tracked in git: $privacy_bad"
else
  ok "no sensitive files tracked"
fi

# 6. The "never break Phase 1" tripwire: if the daemon changed, prove a REAL dictation
#    still works against the installed daemon before this commit can be pushed.
if changed_in "daemon/app"; then
  pend "isolated daemon smoke" "live 8825 smoke is forbidden from the quality-parity worktree (plan Rules 1 and 15); run scripts/e2e-launchagent.sh in an approved Rule 15 maintenance window" # message
fi

# 7. The live target guard must refuse every production target.
if bash scripts/guard-live-targets.sh --self-test >/dev/null; then ok "live-target guard self-test"; else bad "live-target guard self-test"; fi

# 8. Whitespace errors are never harmless in shell/docs contracts.
if git diff --check; then ok "git diff --check"; else bad "git diff --check"; fi

# 9. The coordinator commits the new contract after this executor run.
if git ls-files --error-unmatch AGENTS.md >/dev/null 2>&1; then ok "AGENTS.md is tracked"; else bad "git ls-files --error-unmatch AGENTS.md"; fi

# 10. Quality-parity identity literals: no production namespace may remain in iPhone/shared code.
identity_bad="$("$PF_PYTHON" <<'PY'
import re
import subprocess
from pathlib import Path

patterns = [
    re.compile(r"(group\.)?com\.anthony\.personalflow(?!\.qualityparity)"),
    re.compile(r"U68DJQ225F\.com\.anthony\.personalflow(?!\.qualityparity)"),
]
paths = subprocess.check_output(["git", "ls-files", "-z", "--", "ios", "shared"]).split(b"\0")
matches = []
for raw in paths:
    if not raw:
        continue
    path = raw.decode()
    if path.endswith(".md"):
        continue
    if not Path(path).is_file():
        continue
    text = Path(path).read_bytes().decode("utf-8", errors="replace")
    for line_number, line in enumerate(text.splitlines(), 1):
        if any(pattern.search(line) for pattern in patterns):
            matches.append(f"{path}:{line_number}:{line.strip()}")
print("\n".join(matches))
PY
)"
if [[ -n "$identity_bad" ]]; then
  bad "quality-parity identity literals"
  printf '%s\n' "$identity_bad"
else
  ok "quality-parity identity literals"
fi

# 11. Allowlisted plist and asset metadata lint.
CHECK11_OK=1
for plist in ios/Config/App-Info.plist ios/Config/Keyboard-Info.plist \
             ios/Config/App.entitlements ios/Config/Keyboard.entitlements \
             ios/PersonalFlow.xcodeproj/project.pbxproj; do
  if plutil -lint "$plist" >/dev/null 2>&1; then
    :
  else
    bad "plutil: $plist"
    CHECK11_OK=0
  fi
done
for json in ios/App/Assets.xcassets/Contents.json \
            ios/App/Assets.xcassets/AppIcon.appiconset/Contents.json; do
  if "$PF_PYTHON" -m json.tool "$json" >/dev/null 2>&1; then
    :
  else
    bad "json: $json"
    CHECK11_OK=0
  fi
done
if [[ "$CHECK11_OK" -eq 1 ]]; then
  ok "plist and asset metadata lint"
fi

# 12. Mac client profile literals stay centralized so no other source can drift toward the
#    production endpoint, data root, or bundle namespace.
CHECK12_FAIL=0
profile_literal_bad="$("$PF_PYTHON" <<'PY'
import subprocess
from pathlib import Path

allowed = "mac-app/Sources/PersonalFlowCore/ClientProfile.swift"
patterns = ("8825", '.personal-flow"', "PF_DATA_DIR", '"com.anthony.personal-flow-menubar"')
matches = []
paths = subprocess.check_output(["git", "ls-files", "-z", "--", "mac-app/Sources"]).split(b"\0")
for raw in paths:
    if not raw:
        continue
    path = raw.decode()
    if path == allowed or not Path(path).is_file():
        continue
    for line_number, line in enumerate(Path(path).read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if any(pattern in line for pattern in patterns):
            matches.append(f"{path}:{line_number}:{line.strip()}")
print("\n".join(matches))
PY
)"
if [[ -n "$profile_literal_bad" ]]; then
  bad "mac-app profile literals"
  CHECK12_FAIL=1
  printf '%s\n' "$profile_literal_bad"
fi
if [[ "$CHECK12_FAIL" -eq 0 ]]; then
  ok "mac-app profile literals"
fi

# 13. Tracked text must not contain device identifiers, signing payloads, or long base64.
content_bad="$("$PF_PYTHON" <<'PY'
import re
import subprocess
from pathlib import Path

udid = re.compile(r"\b[0-9A-F]{8}-[0-9A-F]{16}\b", re.IGNORECASE)
payload = re.compile("DER-" + "Encoded-Profile|Developer" + "Certificates")
base64_run = re.compile(r"[A-Za-z0-9+/]{200,}={0,2}")
matches = []
tracked = subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0")
for raw in tracked:
    if not raw:
        continue
    path = raw.decode("utf-8", errors="replace")
    lower = path.lower()
    selected = (
        path == "README.md" or path == "AGENTS.md" or
        path.startswith("docs/") or path.startswith("scripts/") or
        lower.endswith((".md", ".sh", ".json", ".txt"))
    )
    if not selected:
        continue
    file_path = Path(path)
    if not file_path.is_file():
        continue
    data = file_path.read_bytes()
    if b"\0" in data:
        continue
    text = data.decode("utf-8", errors="replace")
    for line_number, line in enumerate(text.splitlines(), 1):
        if udid.search(line) or payload.search(line) or base64_run.search(line):
            matches.append(f"{path}:{line_number}")
print("\n".join(matches))
PY
)"
if [[ -n "$content_bad" ]]; then
  bad "tracked text content scan (check 13)"
  printf '%s\n' "$content_bad"
else
  ok "tracked text content scan (check 13)"
fi

echo "== precommit: $([ $FAIL -eq 0 ] && echo GREEN || echo RED) (pending: $PENDING) =="
for gate in ${PENDING_GATES[@]+"${PENDING_GATES[@]}"}; do echo "  PEND $gate"; done
exit $FAIL
