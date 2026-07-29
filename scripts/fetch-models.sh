#!/bin/bash
# Personal Flow — model fetcher with pinned revisions (Phase 0A).
# Downloads every model the daemon may load, at EXPLICIT revision SHAs, into the
# standard Hugging Face cache (~/.cache/huggingface/hub), then verifies that every
# snapshot resolves OFFLINE (HF_HUB_OFFLINE=1) — which is how the daemon runs.
#
# Revisions resolved from each repo's `main` on 2026-07-29. To bump a pin: change the
# SHA here AND in daemon/app/models.py in the same commit.
#
# Usage: scripts/fetch-models.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$REPO_ROOT/daemon/.venv/bin/python"
[ -x "$PY" ] || { echo "ERROR: daemon/.venv missing — create it from framework Python 3.13 first." >&2; exit 1; }

# repo|revision_sha|approx_size_gb   (pinned 2026-07-29)
MODELS=(
  "mlx-community/parakeet-tdt-0.6b-v3|ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15|2.51"       # ASR primary
  "mlx-community/whisper-large-v3-turbo|a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb|1.61"     # ASR fallback
  "mlx-community/Qwen3-4B-Instruct-2507-4bit|50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b|2.28" # polish long
  "mlx-community/Llama-3.2-1B-Instruct-4bit|08231374eeacb049a0eade7922910865b8fce912|0.71"  # polish short cand. A
  "mlx-community/Qwen2.5-1.5B-Instruct-4bit|8b403126fc14f14cfc99bb4cfa72ecbc129ea677|0.88"  # polish short cand. B
)

echo "== Personal Flow model fetch (pinned revisions) =="
AVAIL_GB=$(df -g / | awk 'NR==2 {print $4}')
echo "Free disk: ${AVAIL_GB} GB"
if [ "$AVAIL_GB" -lt 12 ]; then
  echo "WARNING: less than 12 GB free — watch disk during download." >&2
fi

for entry in "${MODELS[@]}"; do
  repo="${entry%%|*}"; rest="${entry#*|}"; sha="${rest%%|*}"; size="${rest#*|}"
  echo ""
  echo "-- $repo @ $sha (~${size} GB)"
  "$PY" - "$repo" "$sha" <<'PYEOF'
import sys
from huggingface_hub import snapshot_download
repo, sha = sys.argv[1], sys.argv[2]
path = snapshot_download(repo, revision=sha)
print(f"   downloaded -> {path}")
PYEOF
done

echo ""
echo "== Offline verification (HF_HUB_OFFLINE=1, how the daemon runs) =="
FAIL=0
for entry in "${MODELS[@]}"; do
  repo="${entry%%|*}"; rest="${entry#*|}"; sha="${rest%%|*}"
  if HF_HUB_OFFLINE=1 "$PY" - "$repo" "$sha" <<'PYEOF'
import sys
from huggingface_hub import snapshot_download
repo, sha = sys.argv[1], sys.argv[2]
path = snapshot_download(repo, revision=sha)  # must resolve from cache only
print(f"   OK offline: {repo} @ {sha}")
PYEOF
  then :; else
    echo "   FAIL offline: $repo @ $sha" >&2
    FAIL=1
  fi
done

[ "$FAIL" -eq 0 ] && echo "" && echo "All pinned snapshots resolve offline. Done." || { echo "Some snapshots failed offline verification." >&2; exit 1; }
