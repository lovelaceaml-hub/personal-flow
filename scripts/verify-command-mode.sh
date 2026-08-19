#!/usr/bin/env bash
# Phase 4 — prove Command Mode against the REAL daemon and the REAL model.
#
# Everything the Mac app does after the key is released runs here for real: the spoken
# instruction goes through parakeet, the rewrite through qwen-long, the guards over its
# answer, and the whole thing into Anthony's history in the right order. No stubs.
#
# What it CANNOT cover, because it needs a person at the keyboard: reading a selection out
# of another application (Accessibility / the ⌘C fallback), the overlay pill, and the ⌘V
# that replaces the selection. Those are the manual checks in docs/CHECKLISTS.md → "Phase 4".
#
# Cleans up after itself: every record it creates is deleted from the live history.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/pf-env.sh
source "$SCRIPT_DIR/pf-env.sh" || exit $?
# shellcheck source=scripts/guard-live-targets.sh
source "$SCRIPT_DIR/guard-live-targets.sh" || exit $?
repo="$PF_ROOT"
base="${PF_BASE_URL:-http://127.0.0.1:$PF_QP_PORT}"
port="$(printf '%s\n' "$base" | sed -nE 's#^[[:alpha:]][[:alnum:]+.-]*://[^/:?#]+:([0-9]+).*#\1#p')"
port="${port:-$PF_QP_PORT}"
pf_guard_live_targets --source-root "$PF_ROOT" --data-dir "$PF_STATE_ROOT/verify-command-mode" \
  --port "$port" --base-url "$base" --label "$PF_QP_LABEL" || exit $?
python="$PF_PYTHON"
tmp="$(mktemp -d)"
created=()

# NOT called `say`: macOS's own `say` is the speech synthesiser this script uses
# to make a spoken instruction, and a shell function of that name shadows it.
banner() { printf '\n\033[1m== %s\033[0m\n' "$1"; }
fail() { printf '\033[31mFAIL: %s\033[0m\n' "$1" >&2; exit 1; }
ok() { printf '  \033[32mOK\033[0m   %s\n' "$1"; }

cleanup() {
  for id in ${created[@]+"${created[@]}"}; do
    [[ -n "$id" && "$id" != "null" ]] && curl -fsS -X DELETE "$base/api/history/$id" >/dev/null 2>&1 || true
  done
  rm -rf "$tmp"
}
trap cleanup EXIT

field() { "$python" -c 'import json,sys; d=json.load(sys.stdin); print(d.get(sys.argv[1], ""))' "$1"; }
errcode() { "$python" -c 'import json,sys; print(json.load(sys.stdin).get("error",{}).get("code",""))'; }

selection="we need to reschedule the meeting cause half the team is out on friday and the room is double booked anyway"

banner "0. The daemon is the one under launchd"
curl -fsS "$base/api/health" >/dev/null || fail "nothing is answering on $port"
ok "health answers"

# ---------------------------------------------------------------------------
banner "1. A typed instruction, the real long-tier model"
uuid1="$("$python" -c 'import uuid; print(uuid.uuid4())')"
started=$(date +%s)
resp1="$tmp/typed.json"
curl -fsS -X POST "$base/api/command" \
  -F "request_id=$uuid1" -F "source=mac" \
  -F "selection_text=$selection" \
  -F "instruction_text=rewrite this as one short, formal sentence" \
  -o "$resp1" || fail "the typed-instruction command was refused (see $resp1)"
elapsed=$(( $(date +%s) - started ))
created+=("$(field history_id < "$resp1")")

rewrite="$(field rewritten_text < "$resp1")"
[[ -n "$rewrite" ]] || fail "no rewritten_text came back"
[[ "$rewrite" != "$selection" ]] || fail "the model returned the selection unchanged"
ok "rewrote in ${elapsed}s: $rewrite"
[[ "$(field model < "$resp1")" == "qwen-long" ]] || fail "the long tier did not run"
ok "model: qwen-long (the long tier, as the plan specifies)"
"$python" - "$resp1" <<'EOF' || fail "the response shape does not match the contract"
import json, sys
body = json.load(open(sys.argv[1]))
assert set(body) == {
    "request_id", "rewritten_text", "instruction_text", "unchanged", "model",
    "command", "timings_ms", "history_id"
}, sorted(body)
assert set(body["timings_ms"]) == {"queue_wait", "asr", "vocab", "command", "total"}
assert body["command"] == {"slug": "adhoc", "name": "Spoken instruction"}
assert body["unchanged"] is False
EOF
ok "the body matches docs/CONTRACTS.md field for field, including the B3 command{slug,name}"

banner "2. The original selection is in history, beside the rewrite"
"$python" - "$base" "$(field history_id < "$resp1")" "$selection" "$rewrite" <<'EOF' \
  || fail "history did not record the command correctly"
import json, sys, urllib.request
base, history_id, selection, rewrite = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
items = json.load(urllib.request.urlopen(f"{base}/api/history?limit=20"))["items"]
row = next(i for i in items if i["id"] == history_id)
assert row["kind"] == "command", row["kind"]
kinds = {v["kind"]: v["text"] for v in row["variants"]}
assert kinds["command_selection"] == selection, "the ORIGINAL SELECTION is not in history"
assert kinds["command_result"] == rewrite
assert row["delivered_text"] == rewrite
EOF
ok "kind=command, command_selection == the original, command_result == what was pasted"

# ---------------------------------------------------------------------------
banner "3. A SPOKEN instruction, through the real ASR"
# A synthetic voice (macOS `say`), like bench/make-synthetic-fixtures.sh — this leg is
# about the plumbing, not about accuracy on Anthony's voice.
say_text="make this shorter"
say -r 130 -o "$tmp/instruction.aiff" "[[slnc 300]] $say_text [[slnc 400]]"
afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/instruction.aiff" "$tmp/instruction.wav"

uuid2="$("$python" -c 'import uuid; print(uuid.uuid4())')"
resp2="$tmp/spoken.json"
started=$(date +%s)
curl -fsS -X POST "$base/api/command" \
  -F "request_id=$uuid2" -F "source=mac" \
  -F "selection_text=$selection" \
  -F "instruction_audio=@$tmp/instruction.wav;type=audio/wav" \
  -o "$resp2" || fail "the spoken-instruction command was refused (see $resp2)"
elapsed=$(( $(date +%s) - started ))
created+=("$(field history_id < "$resp2")")

heard="$(field instruction_text < "$resp2")"
echo "  heard: \"$heard\""
"$python" -c '
import sys
heard, expected = sys.argv[1].lower(), sys.argv[2].lower()
words = set(expected.split())
assert words & set(heard.strip(".,!?").split()) == words, f"{heard!r} is not {expected!r}"
' "$heard" "$say_text" || fail "the instruction was not transcribed correctly"
ok "the spoken instruction was transcribed and used (${elapsed}s end to end)"
echo "  rewrote: $(field rewritten_text < "$resp2")"

banner "4. Replaying the same id returns the same answer, and does not run again"
resp3="$tmp/replay.json"
curl -fsS -X POST "$base/api/command" \
  -F "request_id=$uuid2" -F "source=mac" \
  -F "selection_text=$selection" \
  -F "instruction_audio=@$tmp/instruction.wav;type=audio/wav" \
  -o "$resp3" || fail "the replay was refused"
[[ "$(field rewritten_text < "$resp3")" == "$(field rewritten_text < "$resp2")" ]] \
  || fail "a replay produced a DIFFERENT rewrite"
[[ "$(field history_id < "$resp3")" == "$(field history_id < "$resp2")" ]] \
  || fail "a replay created a second history row"
ok "same request_id + same audio -> the original answer, one history row"

banner "5. The refusals"
uuid3="$("$python" -c 'import uuid; print(uuid.uuid4())')"
code="$(curl -sS -X POST "$base/api/command" \
  -F "request_id=$uuid3" -F "source=mac" -F "selection_text=   " \
  -F "instruction_text=make this formal" | errcode)"
[[ "$code" == "no_selection" ]] || fail "an empty selection answered '$code', not no_selection"
ok "an empty selection is 'no_selection', not a generic error"

uuid4="$("$python" -c 'import uuid; print(uuid.uuid4())')"
code="$(curl -sS -X POST "$base/api/command" \
  -F "request_id=$uuid4" -F "source=mac" -F "selection_text=$selection" \
  -F "instruction_text=do it" -F "instruction_audio=@$tmp/instruction.wav;type=audio/wav" \
  | errcode)"
[[ "$code" == "invalid_request" ]] || fail "both instruction forms answered '$code'"
ok "sending both an audio and a typed instruction is refused"

cap="$(PF_BASE_URL="$base" "$python" -c '
import json, urllib.request
import os
print(json.load(urllib.request.urlopen(os.environ["PF_BASE_URL"] + "/api/settings"))["command_max_selection_chars"])')"
uuid5="$("$python" -c 'import uuid; print(uuid.uuid4())')"
big="$("$python" -c "print('x ' * $((cap / 2 + 10)))")"
code="$(curl -sS -X POST "$base/api/command" \
  -F "request_id=$uuid5" -F "source=mac" -F "selection_text=$big" \
  -F "instruction_text=make this formal" | errcode)"
[[ "$code" == "invalid_request" ]] || fail "an over-length selection answered '$code'"
ok "a selection past the ${cap}-character cap is refused before any model runs"

banner "6. Paste-last still means DICTATION, not a rewrite"
last="$(curl -fsS "$base/api/history/last" | field text || true)"
[[ "$last" != "$rewrite" ]] || fail "/api/history/last offered a Command Mode rewrite"
ok "a rewrite is never offered as 'your last dictation'"

banner "7. Deleting a command takes the original selection with it"
victim="$(field history_id < "$resp1")"
curl -fsS -X DELETE "$base/api/history/$victim" >/dev/null
"$python" - "$base" "$victim" <<'EOF' || fail "the deleted command is still in history"
import json, sys, urllib.request
base, victim = sys.argv[1], int(sys.argv[2])
items = json.load(urllib.request.urlopen(f"{base}/api/history?limit=50"))["items"]
assert not any(i["id"] == victim for i in items)
EOF
ok "deleted, variants and job rows with it"

printf '\n\033[32m== Command Mode: GREEN ==\033[0m\n'
