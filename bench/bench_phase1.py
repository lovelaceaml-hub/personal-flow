"""Phase 1 end-to-end latency bench: real dictations against the LIVE daemon.

Unlike bench/bench_asr.py and bench/bench_polish.py (which measure the models in
isolation), this measures what Anthony actually waits for: HTTP in, queue, ASR, the
deterministic passes, polish, response out. Warm numbers judge the per-dictation gates —
the daemon keeps models resident, so a cold number is a restart cost, not a dictation cost
(PLAN.md methodology amendment, 2026-07-29).

Run (daemon must be installed and answering):
    daemon/.venv/bin/python bench/bench_phase1.py
    daemon/.venv/bin/python bench/bench_phase1.py --runs 10 --fixture mac-short
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import time
import urllib.request
import uuid
from pathlib import Path
from urllib.parse import urlparse

REPO = Path(__file__).resolve().parents[1]
FIXTURES = REPO / "daemon" / "tests" / "fixtures" / "audio"
BASE = os.environ.get("PF_BASE_URL", "http://127.0.0.1:8827")

# Warm per-dictation budgets. ASR budgets come from Phase 0A; `total` is the promise the
# product makes — perceived wait = ASR + at most the polish deadline.
GATES = {
    "mac-short": {"asr": 1200, "total": 4000},
    "mac-medium": {"asr": 2000, "total": 5000},
}


def post(fixture: Path, **fields: str) -> dict:
    request_id = str(uuid.uuid4())
    args = ["curl", "-fsS", "-m", "300",
            "-F", f"audio=@{fixture}", "-F", f"request_id={request_id}", "-F", "source=mac"]
    for key, value in fields.items():
        args += ["-F", f"{key}={value}"]
    args.append(f"{BASE}/api/dictate")
    started = time.perf_counter()
    out = subprocess.run(args, capture_output=True, text=True, check=True).stdout
    wall = round((time.perf_counter() - started) * 1000)
    body = json.loads(out)
    body["wall_ms"] = wall
    return body


def health() -> dict:
    with urllib.request.urlopen(f"{BASE}/api/health", timeout=10) as response:
        return json.load(response)


def main() -> int:
    try:
        parsed = urlparse(BASE)
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
    except ValueError:
        print(f"REFUSED: invalid benchmark base URL: {BASE}", file=sys.stderr)
        return 2
    print(f"base URL: {BASE}")
    if port in {8825, 8444, 8823}:  # REFUSED live-target list
        print("REFUSED: benchmarks never run against the live daemon (8825/8444/8823)", file=sys.stderr)
        sys.exit(3)
    parser = argparse.ArgumentParser()
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--fixture", default=None, help="one fixture name instead of all")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    try:
        info = health()
    except Exception as exc:  # noqa: BLE001
        print(f"daemon not answering on {BASE}: {exc}")
        return 1
    print(f"daemon up {info['uptime_s']}s, consumer={info['consumer']}")

    names = [args.fixture] if args.fixture else list(GATES)
    results: dict[str, dict] = {}
    failures = 0

    for name in names:
        fixture = FIXTURES / f"{name}.wav"
        print(f"\n== {name} ({args.runs} runs, one warm-up first)")
        post(fixture)  # warm-up: models resident, prompt cache primed
        rows = [post(fixture) for _ in range(args.runs)]

        asr = [row["timings_ms"]["asr"] for row in rows]
        polish = [row["timings_ms"]["polish"] for row in rows]
        total = [row["timings_ms"]["total"] for row in rows]
        polished = sum(1 for row in rows if row["polished"])

        results[name] = {
            "asr_p50": round(statistics.median(asr)), "asr_max": max(asr),
            "polish_p50": round(statistics.median(polish)), "polish_max": max(polish),
            "total_p50": round(statistics.median(total)), "total_max": max(total),
            "polished": f"{polished}/{len(rows)}",
            "text": rows[-1]["text"],
        }
        row = results[name]
        print(f"   asr    P50 {row['asr_p50']:5d} ms  max {row['asr_max']:5d} ms")
        print(f"   polish P50 {row['polish_p50']:5d} ms  max {row['polish_max']:5d} ms")
        print(f"   TOTAL  P50 {row['total_p50']:5d} ms  max {row['total_max']:5d} ms   polished {row['polished']}")
        print(f"   -> {row['text']!r}")

        gate = GATES.get(name)
        if gate:
            for field, limit in gate.items():
                value = row[f"{field}_p50"]
                verdict = "PASS" if value <= limit else "FAIL"
                if verdict == "FAIL":
                    failures += 1
                print(f"   gate {field:6} P50 {value:5d} <= {limit:5d}  {verdict}")

    if args.json:
        (REPO / "bench" / "results-phase1.json").write_text(json.dumps(results, indent=2))
        print("\nwrote bench/results-phase1.json")
    print(f"\n{'ALL GATES PASS' if failures == 0 else f'{failures} GATE(S) FAILED'}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
