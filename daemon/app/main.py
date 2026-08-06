"""Daemon entry point: `python -m app.main`.

ONE uvicorn worker, bound to loopback only. Nothing here loads a model at import time —
the consumer thread loads them on first use and unloads them when idle, which is what
keeps a restart cheap (Phase 0A: ~3.4–4.7 s typical cold restart).

Binding: 127.0.0.1 always. The phone reaches this daemon in Phase 2 through
`tailscale serve --https=8444`, which terminates on the tailnet and proxies to loopback.
We never bind 0.0.0.0.
"""

from __future__ import annotations

import logging
import os
import sys

os.environ.setdefault("HF_HUB_OFFLINE", "1")


def main() -> int:
    import uvicorn

    from .api import create_app
    from .config import CONFIG

    CONFIG.ensure_dirs()
    logging.basicConfig(
        level=logging.DEBUG if CONFIG.dev else logging.INFO,
        # Log lines carry request ids and error codes only — never transcript text.
        format="%(asctime)s %(levelname)s %(name)s %(message)s",
        stream=sys.stderr,
    )
    log = logging.getLogger("personal-flow")
    log.info("starting on 127.0.0.1:%s (dev=%s, data=%s)", CONFIG.port, CONFIG.dev, CONFIG.data_dir)

    uvicorn.run(
        create_app(),
        host="127.0.0.1",
        port=CONFIG.port,
        workers=1,
        log_level="debug" if CONFIG.dev else "info",
        access_log=CONFIG.dev,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
