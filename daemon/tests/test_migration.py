"""Opening a database that was written before Phase 4 must not break it.

This is the project's first schema change to a table that already exists on Anthony's Mac,
holding dictations he is using daily. `CREATE TABLE IF NOT EXISTS` does exactly nothing to
an existing table, so a new column in `SCHEMA` reaches a fresh install and never his — the
`ALTER TABLE` in `_migrate` is what reaches his, and this file is what proves it.

The old schema below is written out literally rather than derived from the current one. A
fixture of what actually shipped cannot drift into agreeing with the code by accident.
"""

from __future__ import annotations

import sqlite3

from app.db import ADDED_COLUMNS, Database
from app.history import History

# Exactly the `dictations` table as it shipped in Phases 1–3B: no `kind`.
PRE_PHASE4_DICTATIONS = """
CREATE TABLE dictations (
    id                    INTEGER PRIMARY KEY,
    request_id            TEXT NOT NULL UNIQUE,
    source                TEXT NOT NULL,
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
"""


def make_old_database(path):
    conn = sqlite3.connect(path)
    conn.executescript(PRE_PHASE4_DICTATIONS)
    conn.execute(
        "INSERT INTO dictations(request_id, source, audio_sha256, state, delivered_text, "
        "delivered_polished, created_at, updated_at) "
        "VALUES ('11111111-1111-1111-1111-111111111111', 'mac', 'abc', 'done', "
        "'Testing personal flow, this is dictation number one.', 1, 100.0, 100.0)"
    )
    conn.commit()
    conn.close()


def test_an_existing_database_gains_the_kind_column_without_losing_a_row(tmp_path):
    path = tmp_path / "flow.db"
    make_old_database(path)

    db = Database(path)
    columns = {row["name"] for row in db.conn.execute("PRAGMA table_info(dictations)")}
    assert "kind" in columns

    row = db.conn.execute("SELECT * FROM dictations").fetchone()
    assert row["delivered_text"] == "Testing personal flow, this is dictation number one."
    # Everything written before Command Mode existed is, correctly, a dictation.
    assert row["kind"] == "dictation"


def test_paste_last_still_finds_a_pre_phase4_dictation(tmp_path):
    """`latest_delivered` filters on `kind` now. A row that predates the column has to
    satisfy that filter, or Phase 4 would silently empty his paste-last."""
    path = tmp_path / "flow.db"
    make_old_database(path)
    history = History(Database(path))
    latest = history.latest_delivered()
    assert latest is not None
    assert latest["delivered_text"].startswith("Testing personal flow")


def test_migrating_twice_changes_nothing(tmp_path):
    path = tmp_path / "flow.db"
    make_old_database(path)
    Database(path).close()
    db = Database(path)  # a second open — the daemon restarts constantly
    assert db.conn.execute("SELECT COUNT(*) c FROM dictations").fetchone()["c"] == 1
    kinds = [row["name"] for row in db.conn.execute("PRAGMA table_info(dictations)")]
    assert kinds.count("kind") == 1


def test_a_fresh_database_already_has_every_added_column(tmp_path):
    """The two halves must agree: a column added to SCHEMA and forgotten in ADDED_COLUMNS
    would work on a new Mac and be missing on Anthony's, which is the worst of both."""
    db = Database(tmp_path / "fresh.db")
    for table, column, _definition in ADDED_COLUMNS:
        columns = {row["name"] for row in db.conn.execute(f"PRAGMA table_info({table})")}
        assert column in columns, f"{table}.{column} is in ADDED_COLUMNS but not in SCHEMA"


def test_new_settings_reach_an_existing_database(tmp_path):
    """Settings are seeded with INSERT OR IGNORE, so this one is free — but Command Mode
    reads `command_max_selection_chars` on every request and a null would be a 500."""
    path = tmp_path / "flow.db"
    make_old_database(path)
    from app.settings import Settings

    settings = Settings(Database(path))
    assert settings.get("command_max_selection_chars") == 8000
    assert settings.get("command_max_tokens") == 1200
