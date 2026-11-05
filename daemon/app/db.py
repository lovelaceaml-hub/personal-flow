"""SQLite access — one file, WAL, thread-local connections.

Why SQLite is the authoritative store and not just a cache: PLAN.md's queue design says
"SQLite is authoritative; the in-memory queue is only a wake-up mechanism". If the daemon
is killed mid-job, everything needed to recover is on disk.

Threading model: uvicorn runs our sync endpoints on a thread pool and the MLX consumer
runs on its own thread, so connections are thread-local. WAL lets readers run while the
consumer writes. A single process-wide write lock keeps multi-statement updates atomic
without depending on SQLite's own busy handling.
"""

from __future__ import annotations

import sqlite3
import threading
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

SCHEMA_VERSION = 1

SCHEMA = """
CREATE TABLE IF NOT EXISTS settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS vocabulary (
    id         INTEGER PRIMARY KEY,
    wrong      TEXT NOT NULL,
    correct    TEXT NOT NULL,
    profile_id TEXT NOT NULL DEFAULT 'general',
    enabled    INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    UNIQUE(profile_id, wrong)
);

-- One row per dictation. `delivered_text` is what the client actually pasted; it is
-- written once and never rewritten, because the contract says pasted text is never
-- auto-replaced. Later polish lands in `variants`, not here.
CREATE TABLE IF NOT EXISTS dictations (
    id                    INTEGER PRIMARY KEY,
    request_id            TEXT NOT NULL UNIQUE,
    source                TEXT NOT NULL,
    -- 'dictation' | 'command'. Phase 4's Command Mode is a dictation whose spoken text
    -- happened to be an instruction, plus two extra variants (the original selection and
    -- the rewrite), so it reuses this table rather than growing a parallel one. Without
    -- this column the history list would show a command as a dictation of the words
    -- "make this more formal", which is true and useless.
    kind                  TEXT NOT NULL DEFAULT 'dictation',
    profile_id            TEXT NOT NULL DEFAULT 'general',
    audio_sha256          TEXT NOT NULL,
    audio_path            TEXT,
    audio_seconds         REAL,
    state                 TEXT NOT NULL,
    delivered_text        TEXT,
    delivered_polished    INTEGER NOT NULL DEFAULT 0,
    polish_skipped_reason TEXT,
    asr_model             TEXT,
    polish_model          TEXT,
    error_code            TEXT,
    timings_json          TEXT,
    created_at            REAL NOT NULL,
    updated_at            REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_dictations_created ON dictations(created_at DESC);

-- Additive-only history: raw / local_polished / claude_repolished all coexist.
CREATE TABLE IF NOT EXISTS variants (
    id           INTEGER PRIMARY KEY,
    dictation_id INTEGER NOT NULL REFERENCES dictations(id) ON DELETE CASCADE,
    kind         TEXT NOT NULL,
    text         TEXT NOT NULL,
    model        TEXT,
    created_at   REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_variants_dictation ON variants(dictation_id);

-- The durable queue. `sequence` is a global monotonic counter so FIFO ordering within a
-- priority survives a restart (rowid would too, but an explicit column makes the
-- ordering contract readable and testable).
CREATE TABLE IF NOT EXISTS jobs (
    job_id           TEXT PRIMARY KEY,
    request_id       TEXT NOT NULL,
    stage            TEXT NOT NULL,
    priority         INTEGER NOT NULL,
    sequence         INTEGER NOT NULL,
    input_ref        TEXT NOT NULL,
    model_key        TEXT,
    not_after        REAL,
    attempt          INTEGER NOT NULL DEFAULT 0,
    state            TEXT NOT NULL,
    result_json      TEXT,
    error_code       TEXT,
    cancel_requested INTEGER NOT NULL DEFAULT 0,
    created_at       REAL NOT NULL,
    started_at       REAL,
    finished_at      REAL
);
CREATE INDEX IF NOT EXISTS idx_jobs_ready ON jobs(state, priority, sequence);
CREATE INDEX IF NOT EXISTS idx_jobs_request ON jobs(request_id);

CREATE TABLE IF NOT EXISTS counters (
    name  TEXT PRIMARY KEY,
    value INTEGER NOT NULL
);

-- Phase 2 lands the pairing UI; the table exists in v1 so the schema does not churn.
CREATE TABLE IF NOT EXISTS devices (
    id         INTEGER PRIMARY KEY,
    name       TEXT NOT NULL,
    token_hash TEXT NOT NULL UNIQUE,
    created_at REAL NOT NULL,
    last_seen  REAL
);

-- Phase 2. A pairing code is a short-lived, single-use bearer of authority: whoever types
-- it into the phone page gets a device token. At most one is ever outstanding (issuing a
-- new one deletes the old), it expires in minutes, and the row is DELETED the moment it
-- is claimed or expires — so a live code is never sitting in the database.
--
-- The code is stored in the clear on purpose. It is six digits, so a hash would be
-- brute-forced in milliseconds by anyone who could read this file, and storing it plainly
-- lets the Mac's own settings page redisplay it after a refresh. What actually protects
-- pairing is the short life, the single use, the tailnet-only reachability, and the
-- failed-attempt throttle in pairing.py.
CREATE TABLE IF NOT EXISTS pairings (
    id         INTEGER PRIMARY KEY,
    code       TEXT NOT NULL,
    created_at REAL NOT NULL,
    expires_at REAL NOT NULL
);

-- Phase 2 voice snippets: a spoken trigger phrase expands to saved text. Deterministic,
-- like vocabulary — a lookup table always fires, a language model sometimes does.
CREATE TABLE IF NOT EXISTS snippets (
    id             INTEGER PRIMARY KEY,
    trigger_phrase TEXT NOT NULL,
    expansion      TEXT NOT NULL,
    profile_id     TEXT NOT NULL DEFAULT 'general',
    enabled        INTEGER NOT NULL DEFAULT 1,
    created_at     REAL NOT NULL,
    UNIQUE(profile_id, trigger_phrase)
);
"""

# docs/CONTRACTS.md "Settings keys". Seeded on first run; snake_case; values are TEXT
# in SQLite and coerced on read, so the UI never has to know the storage type.
DEFAULT_SETTINGS: dict[str, object] = {
    "schema_version": SCHEMA_VERSION,
    "polish_enabled": True,
    "polish_deadline_ms": 2500,
    "polish_tier_threshold_chars": 250,
    "polish_max_tokens_short": 400,
    "polish_max_tokens_long": 1200,
    "asr_primary": "parakeet-v3",
    "asr_fallback": "whisper-turbo",
    "polish_short": "qwen-short",
    "polish_long": "qwen-long",
    "idle_unload_seconds": 300,
    "history_enabled": True,
    "history_retention": "30d",
    "max_audio_seconds": 240,
    "failed_audio_ttl_hours": 24,
    "hotkey": "right_command",
    "profile_default": "general",
    # Phase 4, Command Mode. The selection is sent to the model verbatim, so its size IS
    # the prompt's size; the cap is a latency judgement rather than a correctness one,
    # which is why it lives here and not in code beside the guards.
    "command_max_selection_chars": 8000,
    "command_max_tokens": 1200,
}

#: Columns added after v1, applied to an existing database by `_migrate`. `CREATE TABLE IF
#: NOT EXISTS` does nothing to a table that already exists, so a new column in SCHEMA above
#: reaches a fresh install and never Anthony's live database — it needs both.
ADDED_COLUMNS: list[tuple[str, str, str]] = [
    ("dictations", "kind", "TEXT NOT NULL DEFAULT 'dictation'"),
]


class Database:
    def __init__(self, path: Path) -> None:
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._local = threading.local()
        self._write_lock = threading.RLock()
        self._migrate()

    # -- connections -------------------------------------------------------

    @property
    def conn(self) -> sqlite3.Connection:
        conn = getattr(self._local, "conn", None)
        if conn is None:
            conn = sqlite3.connect(self.path, timeout=30.0, isolation_level=None)
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA journal_mode=WAL")
            conn.execute("PRAGMA synchronous=NORMAL")
            conn.execute("PRAGMA foreign_keys=ON")
            conn.execute("PRAGMA busy_timeout=30000")
            self._local.conn = conn
        return conn

    @contextmanager
    def write(self) -> Iterator[sqlite3.Connection]:
        """Serialize multi-statement writes across threads and commit as one unit.

        **Reentrant.** A nested `write()` on the same thread joins the transaction already
        open instead of starting a second one, and only the outermost block commits. The
        lock alone is not enough for that — it is reentrant, so a nested call used to sail
        past it and then fail on `BEGIN IMMEDIATE`, rolling back the OUTER transaction and
        leaving the caller with a mysterious retry rather than an error pointing at the
        real mistake. `JobQueue.succeed()` hands a caller-supplied callback a live
        connection, so this is a mistake worth making impossible rather than documenting.
        """
        with self._write_lock:
            depth = getattr(self._local, "write_depth", 0)
            conn = self.conn
            if depth:
                self._local.write_depth = depth + 1
                try:
                    yield conn
                finally:
                    self._local.write_depth = depth
                return
            conn.execute("BEGIN IMMEDIATE")
            self._local.write_depth = 1
            try:
                yield conn
            except BaseException:
                conn.execute("ROLLBACK")
                raise
            finally:
                self._local.write_depth = 0
            conn.execute("COMMIT")

    def close(self) -> None:
        conn = getattr(self._local, "conn", None)
        if conn is not None:
            conn.close()
            self._local.conn = None

    # -- schema ------------------------------------------------------------

    def _migrate(self) -> None:
        with self._write_lock:
            self.conn.executescript(SCHEMA)
            for table, column, definition in ADDED_COLUMNS:
                self._add_column_if_missing(table, column, definition)
            self.conn.execute(
                "INSERT OR IGNORE INTO counters(name, value) VALUES ('job_sequence', 0)"
            )
            for key, value in DEFAULT_SETTINGS.items():
                self.conn.execute(
                    "INSERT OR IGNORE INTO settings(key, value) VALUES (?, ?)",
                    (key, _encode_setting(value)),
                )

    def _add_column_if_missing(self, table: str, column: str, definition: str) -> None:
        """Idempotent `ALTER TABLE … ADD COLUMN`.

        Asked rather than attempted-and-caught: `sqlite3.OperationalError` covers a dozen
        real problems, and swallowing all of them to tolerate one would hide a broken
        migration behind a silently missing column.
        """
        existing = {
            row["name"] for row in self.conn.execute(f"PRAGMA table_info({table})").fetchall()
        }
        if column in existing:
            return
        self.conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {definition}")

    def next_sequence(self) -> int:
        """Monotonic counter for FIFO ordering. Callers already hold the write lock."""
        with self._write_lock:
            row = self.conn.execute(
                "UPDATE counters SET value = value + 1 WHERE name = 'job_sequence' "
                "RETURNING value"
            ).fetchone()
            return int(row["value"])


def _encode_setting(value: object) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)
