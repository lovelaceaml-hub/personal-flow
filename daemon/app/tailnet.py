"""What the phone URL actually is, according to tailscale itself.

The settings page has to tell Anthony the exact address to open on his iPhone. Guessing it
from a hostname would be a lie waiting to happen — the URL only works if `tailscale serve`
is really proxying our port, and that is a separate thing that can be off, pointed
somewhere else, or lost after an update.

So we ask. `tailscale serve status --json` is the source of truth, the answer is cached
briefly, and every failure mode returns a plain-language message rather than an exception:
a settings page that cannot reach the tailscale binary should say so, not go blank.

Nothing here ever changes the serve configuration. Setting it up is `scripts/serve-phone.sh`,
which Anthony runs once and which asks before it touches anything.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import time
from pathlib import Path

from .config import CONFIG

# The plan pins 8444: 443 is personal-plaud, 8443 is the-room. Never 8823.
SERVE_PORT = 8444
PHONE_PATH = "/phone"
_CACHE_SECONDS = 20.0
_TIMEOUT_S = 5.0

_cache: tuple[float, dict] | None = None


def tailscale_binary() -> str | None:
    """Anthony's tailscale CLI. The App-Store build puts it here, not on PATH."""
    override = os.environ.get("PF_TAILSCALE_BIN", "").strip()
    if override:
        return override if Path(override).exists() else None
    candidates = [
        Path.home() / ".local" / "bin" / "tailscale",
        Path("/Applications/Tailscale.app/Contents/MacOS/Tailscale"),
        Path("/usr/local/bin/tailscale"),
    ]
    for candidate in candidates:
        if candidate.exists():
            return str(candidate)
    found = shutil.which("tailscale")
    return found or None


def serve_info(*, now: float | None = None) -> dict:
    """{serving, url, port, message} — cached, never raising."""
    global _cache
    now = time.time() if now is None else now
    if _cache is not None and now - _cache[0] < _CACHE_SECONDS:
        return _cache[1]
    info = _probe()
    _cache = (now, info)
    return info


def clear_cache() -> None:
    global _cache
    _cache = None


def _probe() -> dict:
    binary = tailscale_binary()
    if binary is None:
        return _result(False, None, "Tailscale's command-line tool isn't where we expect it.")
    try:
        proc = subprocess.run(
            [binary, "serve", "status", "--json"],
            capture_output=True, text=True, timeout=_TIMEOUT_S,
        )
    except (OSError, subprocess.SubprocessError):
        return _result(False, None, "Couldn't ask Tailscale about the phone address.")
    if proc.returncode != 0:
        return _result(False, None, "Tailscale isn't answering. Is it signed in?")

    try:
        status = json.loads(proc.stdout or "{}")
    except json.JSONDecodeError:
        return _result(False, None, "Tailscale's answer couldn't be read.")

    host = _host_from(status)
    target = f"http://127.0.0.1:{CONFIG.port}"
    serving = False
    for hostport, entry in (status.get("Web") or {}).items():
        if not hostport.endswith(f":{SERVE_PORT}"):
            continue
        for handler in (entry.get("Handlers") or {}).values():
            if str(handler.get("Proxy", "")).rstrip("/") == target:
                serving = True
                host = hostport.rsplit(":", 1)[0] or host
    if not serving:
        return _result(
            False, None,
            f"Not sharing port {CONFIG.port} yet — run scripts/serve-phone.sh on this Mac.",
        )
    if not host:
        return _result(False, None, "Tailscale is sharing the port but didn't report a name.")
    return _result(True, f"https://{host}:{SERVE_PORT}{PHONE_PATH}", None)


def _host_from(status: dict) -> str | None:
    """The MagicDNS name serve is published under, from whichever key this version uses."""
    for key in ("Self", "CertDomains"):
        value = status.get(key)
        if isinstance(value, list) and value:
            return str(value[0])
        if isinstance(value, dict) and value.get("DNSName"):
            return str(value["DNSName"]).rstrip(".")
    for hostport in (status.get("Web") or {}):
        return str(hostport).rsplit(":", 1)[0]
    return None


def _result(serving: bool, url: str | None, message: str | None) -> dict:
    return {"serving": serving, "url": url, "port": SERVE_PORT, "message": message}
