"""A fake polish worker for supervisor tests. Speaks the real JSONL protocol, loads no model.

Behaviour is chosen by argv[1]:
    echo      - answer normally, uppercasing the text so the round trip is visible
    hang      - read the request and never answer (tests the hard timeout + kill)
    garbage   - answer with a line that is not JSON (tests malformed-output handling)
    crash     - exit immediately after reading (tests worker death mid-request)
    error     - answer with ok:false
    slow:<s>  - answer after <s> seconds
"""

from __future__ import annotations

import json
import sys
import time


def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else "echo"
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except json.JSONDecodeError:
            request = {"job_id": None}

        if mode == "hang":
            time.sleep(3600)
        if mode == "crash":
            return 3
        if mode == "garbage":
            sys.stdout.write("this is not json\n")
            sys.stdout.flush()
            continue
        if mode.startswith("slow:"):
            time.sleep(float(mode.split(":", 1)[1]))

        ok = mode != "error"
        sys.stdout.write(
            json.dumps(
                {
                    "protocol_version": 1,
                    "job_id": request.get("job_id"),
                    "ok": ok,
                    "text": str(request.get("text", "")).upper() if ok else None,
                    "metrics": {"load_ms": 1, "generation_ms": 2},
                    "error": None if ok else "polish_failed:Deliberate",
                }
            )
            + "\n"
        )
        sys.stdout.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
