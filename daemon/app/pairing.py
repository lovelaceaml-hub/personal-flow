"""Device pairing — the only thing in Personal Flow that hands out authority.

The phone reaches this daemon through `tailscale serve`, which means every phone request
arrives with an `X-Forwarded-For` header and must carry a device token. This module is how
a phone gets one:

    Mac (loopback only)          Phone (tailnet)
    -------------------          ---------------
    issue()  -> 6-digit code --> claim(code) -> token, stored in the phone's browser
                                               and sent as X-Device-Token forever after

Design rules, all pinned by tests/test_pairing.py:

- **One outstanding code**, ten-minute life, single use. Issuing a new code invalidates
  the old one, and the row is DELETED on claim or expiry — a live code never lingers in
  the database.
- **Failed claims are throttled.** Six digits is a million guesses; without a limit, a
  device on the tailnet could walk the space. Ten failures in a minute closes the door for
  the rest of that minute, correct code included.
- **The token is shown once.** Only its SHA-256 is stored, so the database cannot hand
  anyone a working credential. Tokens are never logged and never go in a URL.

Every function takes `now`, so none of this depends on wall-clock sleeps in tests.
"""

from __future__ import annotations

import hashlib
import re
import secrets
import time

from .db import Database
from .errors import PFError

CODE_TTL_SECONDS = 600  # ten minutes: long enough to walk to the phone, short enough to matter
MAX_FAILED_CLAIMS = 10
FAILED_CLAIM_WINDOW_S = 60.0
MAX_DEVICE_NAME = 40
TOKEN_BYTES = 32

_CONTROL = re.compile(r"[\x00-\x1f\x7f]")


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


class Pairing:
    """One instance per daemon: the failed-claim throttle is in-process state.

    In-process is the right home for it. It resets on restart, which is fine — restarting
    the daemon is not an attack primitive when only Anthony's own tailnet can reach the
    endpoint at all — and it keeps failed guesses out of the database entirely.
    """

    def __init__(self, db: Database) -> None:
        self.db = db
        self._failures: list[float] = []

    # -- codes -------------------------------------------------------------

    def issue(self, *, now: float | None = None) -> dict:
        now = time.time() if now is None else now
        code = f"{secrets.randbelow(1_000_000):06d}"
        with self.db.write() as conn:
            conn.execute("DELETE FROM pairings")  # at most one outstanding code, ever
            conn.execute(
                "INSERT INTO pairings(code, created_at, expires_at) VALUES (?, ?, ?)",
                (code, now, now + CODE_TTL_SECONDS),
            )
        return {"code": code, "expires_at": now + CODE_TTL_SECONDS}

    def active(self, *, now: float | None = None) -> dict | None:
        """The outstanding code, or None. Expired rows are deleted, not just hidden."""
        now = time.time() if now is None else now
        self._prune(now)
        row = self.db.conn.execute(
            "SELECT code, expires_at FROM pairings ORDER BY id DESC LIMIT 1"
        ).fetchone()
        return {"code": row["code"], "expires_at": row["expires_at"]} if row else None

    def cancel(self) -> None:
        with self.db.write() as conn:
            conn.execute("DELETE FROM pairings")

    def claim(self, code: str, device_name: str, *, now: float | None = None) -> dict:
        """Trade a code for a device token. Raises rather than returning a failure."""
        now = time.time() if now is None else now
        if self._throttled(now):
            raise PFError(
                "unauthorized",
                message="Too many wrong codes. Wait a minute, then try again.",
            )

        self._prune(now)
        row = self.db.conn.execute(
            "SELECT * FROM pairings ORDER BY id DESC LIMIT 1"
        ).fetchone()
        if row is None:
            # Either nothing was issued or it timed out. Both mean the same thing to
            # whoever is holding a phone: get a fresh code from the Mac.
            self._note_failure(now)
            raise PFError("pairing_expired")
        if not secrets.compare_digest(str(row["code"]), str(code or "")):
            self._note_failure(now)
            raise PFError("unauthorized", message="That code doesn't match. Check the Mac.")

        token = secrets.token_urlsafe(TOKEN_BYTES)
        name = _clean_name(device_name)
        with self.db.write() as conn:
            conn.execute("DELETE FROM pairings WHERE id = ?", (row["id"],))  # single use
            cursor = conn.execute(
                "INSERT INTO devices(name, token_hash, created_at, last_seen) VALUES (?, ?, ?, NULL)",
                (name, token_hash(token), now),
            )
            device_id = int(cursor.lastrowid)
        return {"token": token, "device_id": device_id, "device_name": name}

    # -- devices -----------------------------------------------------------

    def devices(self) -> list[dict]:
        """Paired devices for the settings page. Deliberately selects columns by name so
        a token hash can never reach a response body by accident."""
        rows = self.db.conn.execute(
            "SELECT id, name, created_at, last_seen FROM devices ORDER BY id ASC"
        ).fetchall()
        return [dict(row) for row in rows]

    def device_for_token(self, token: str) -> dict | None:
        if not token:
            return None
        row = self.db.conn.execute(
            "SELECT id, name FROM devices WHERE token_hash = ?", (token_hash(token),)
        ).fetchone()
        return dict(row) if row else None

    def touch(self, device_id: int, *, now: float | None = None) -> None:
        now = time.time() if now is None else now
        with self.db.write() as conn:
            conn.execute("UPDATE devices SET last_seen = ? WHERE id = ?", (now, device_id))

    def revoke(self, device_id: int) -> bool:
        with self.db.write() as conn:
            return conn.execute("DELETE FROM devices WHERE id = ?", (device_id,)).rowcount > 0

    # -- internals ---------------------------------------------------------

    def _prune(self, now: float) -> None:
        with self.db.write() as conn:
            conn.execute("DELETE FROM pairings WHERE expires_at <= ?", (now,))

    def _note_failure(self, now: float) -> None:
        self._failures.append(now)
        del self._failures[:-MAX_FAILED_CLAIMS]

    def _throttled(self, now: float) -> bool:
        recent = [at for at in self._failures if now - at < FAILED_CLAIM_WINDOW_S]
        self._failures = recent
        return len(recent) >= MAX_FAILED_CLAIMS


def _clean_name(name: str) -> str:
    """A device name is display text Anthony will read in a list. Trim it, never reject it
    — a phone that cannot pair because its name was odd would be a silly failure."""
    cleaned = _CONTROL.sub(" ", str(name or "")).strip()
    cleaned = re.sub(r"\s+", " ", cleaned)[:MAX_DEVICE_NAME].strip()
    return cleaned or "Phone"
