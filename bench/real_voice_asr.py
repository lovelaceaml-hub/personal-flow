"""Phase 0A real-voice accuracy check — parakeet-tdt-0.6b-v3 on Anthony's own voice.

The benchmarks in RESULTS-0A.md prove LATENCY on synthetic (macOS `say`) audio.
This script proves ACCURACY on real recordings (bench/real-voice-wav/, sourced
from bench/fixture-script.md). Judged by word-overlap ratio vs the known-correct
reference sentence, not exact match (filler words / self-corrections are expected
to survive verbatim in the RAW transcript — polish handles cleanup later).

Run:
    cd /Users/anthony/Projects/personal-flow
    daemon/.venv/bin/python bench/real_voice_asr.py
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

def require_rule15():
    if os.environ.get("PF_RULE15_MAINTENANCE_APPROVED") != "1":
        print("REFUSED: model benchmarks need PF_RULE15_MAINTENANCE_APPROVED=1 and a booted-out production LaunchAgent (plan Rule 15)", file=sys.stderr)
        sys.exit(3)
    probe = subprocess.run(
        ["launchctl", "print", f"gui/{os.getuid()}/com.anthony.personal-flow"],
        capture_output=True,
    )
    if probe.returncode == 0:
        print("REFUSED: model benchmarks need PF_RULE15_MAINTENANCE_APPROVED=1 and a booted-out production LaunchAgent (plan Rule 15)", file=sys.stderr)
        sys.exit(3)

require_rule15()

REPO = Path(__file__).resolve().parents[1]
VENV_BIN = REPO / "daemon" / ".venv" / "bin"
WAV_DIR = REPO / "bench" / "real-voice-wav"

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["PATH"] = f"{VENV_BIN}:{os.environ.get('PATH', '/usr/bin:/bin')}"

sys.path.insert(0, str(REPO / "daemon"))
from app.models import MODELS  # noqa: E402

REFERENCE = {
    "mac-short": "Sounds good, see you at seven.",
    "mac-medium": "Um, so I was thinking we could, uh, meet on Tuesday — no wait, make that Wednesday — to go over the, um, the budget numbers.",
    "mac-long": "Hi team. Quick update on this week. The reports are almost ready, and I want to walk through three things before Friday. First, the summary page now updates on its own, so nobody needs to copy numbers by hand anymore. Second, I noticed a few claims that need a second look, and I'll send those in a separate message this afternoon. Third, and this is the important one, please double check your sections before Thursday evening, because I'd like to send the final version out first thing Friday morning. Thanks everyone.",
    "vocab-terms": "At Zion this Sabbath we discussed Ahnsahnghong's teachings, and afterward I emailed the OptimuMedicine billing team.",
    "newline-commands": "First point. New line. Second point. New paragraph. Final thoughts go here.",
    "list-test": "We need three things. One, the projector. Two, the cables. Three, the schedule for Sunday.",
    "noisy": "Sounds good, see you at seven.",
}
# "silence" has no reference — it must transcribe to (near-)nothing.


def norm(s: str) -> list[str]:
    s = s.lower()
    s = re.sub(r"[^a-z0-9' ]", " ", s)
    return [w for w in s.split() if w]


def word_overlap(ref: str, hyp: str) -> float:
    r, h = norm(ref), norm(hyp)
    if not r:
        return 1.0 if not h else 0.0
    from collections import Counter
    rc, hc = Counter(r), Counter(h)
    matched = sum(min(rc[w], hc[w]) for w in rc)
    return matched / len(r)


def main():
    from huggingface_hub import snapshot_download
    from parakeet_mlx import from_pretrained

    repo, sha = MODELS["parakeet-v3"]
    path = snapshot_download(repo, revision=sha)
    model = from_pretrained(path)

    results = {}
    print(f"{'fixture':<20} {'overlap':>8}  {'gate':<6}  transcript")
    print("-" * 100)
    for wav in sorted(WAV_DIR.glob("*.wav")):
        name = wav.stem
        text = model.transcribe(str(wav)).text.strip()
        if name == "silence":
            gate_pass = len(norm(text)) <= 2  # near-empty
            overlap = None
            gate_str = "PASS" if gate_pass else "FAIL"
        else:
            ref = REFERENCE.get(name, "")
            overlap = word_overlap(ref, text)
            gate_pass = overlap >= 0.85  # <=15% word-overlap miss, per plan's WER gate
            gate_str = "PASS" if gate_pass else "FAIL"
        results[name] = {"transcript": text, "overlap": overlap, "pass": gate_pass}
        ov_str = f"{overlap:.0%}" if overlap is not None else "n/a"
        print(f"{name:<20} {ov_str:>8}  {gate_str:<6}  {text}")

    out = REPO / "bench" / "results-real-voice.json"
    out.write_text(json.dumps(results, indent=2))
    print(f"\nWritten: {out}")
    failed = [k for k, v in results.items() if not v["pass"]]
    if failed:
        print(f"FAILED gates: {failed}")
        sys.exit(1)
    print("ALL GATES PASS")


if __name__ == "__main__":
    main()
