"""History, variants, retention, and the audio lifecycle.

Rules this file enforces, all from the plan's privacy decisions:

- **Variants never overwrite.** raw / local_polished / claude_repolished coexist forever.
  `delivered_text` records what the client actually pasted and is written once, because
  "pasted text is never auto-replaced" is a contract rule, not a preference.
- **Audio is deleted on successful transcription.** A failed dictation keeps its audio for
  `failed_audio_ttl_hours` so Anthony can retry, then it goes too.
- **Retention** defaults to 30 days, tiers 7d / 30d / 3m / forever. History-off affects
  NEW dictations only — turning it off never deletes what is already there.
- Every function that reasons about time takes `now`, so tests drive a fake clock.
"""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

from .db import Database
from .settings import RETENTION_SECONDS

KIND_RAW = "raw"
KIND_LOCAL = "local_polished"
KIND_CLAUDE = "claude_repolished"

# Phase 4, Command Mode. A command row's `raw` variant is the spoken instruction; these
# three carry the rest of the story.
KIND_COMMAND_SELECTION = "command_selection"  # what he had highlighted, stored FIRST
KIND_COMMAND_RESULT = "command_result"        # the rewrite that was pasted
KIND_COMMAND_REJECTED = "command_rejected"    # a rewrite the guards refused; NEVER pasted
KIND_COMMAND_SPEC = "command_spec"            # {"slug","name"} — WHICH command ran

RECORD_DICTATION = "dictation"
RECORD_COMMAND = "command"


class History:
    def __init__(self, db: Database) -> None:
        self.db = db

    # -- writes ------------------------------------------------------------

    def create(
        self,
        *,
        request_id: str,
        source: str,
        profile_id: str,
        audio_sha256: str,
        audio_path: str | None,
        audio_seconds: float | None,
        kind: str = RECORD_DICTATION,
        now: float | None = None,
    ) -> int:
        now = time.time() if now is None else now
        with self.db.write() as conn:
            cursor = conn.execute(
                "INSERT INTO dictations(request_id, source, kind, profile_id, audio_sha256, "
                "audio_path, audio_seconds, state, created_at, updated_at) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, 'queued', ?, ?)",
                (request_id, source, kind, profile_id, audio_sha256, audio_path, audio_seconds,
                 now, now),
            )
            return int(cursor.lastrowid)

    def set_state(
        self,
        dictation_id: int,
        state: str,
        *,
        now: float | None = None,
        conn: Any | None = None,
        **fields: Any,
    ) -> None:
        """Update a dictation's state.

        `conn` joins an open transaction instead of starting one — used by the consumer so
        that publishing a result and accepting its job commit together (see
        `JobQueue.succeed`). `db.write()` cannot nest, so this is how a caller shares it.
        """
        now = time.time() if now is None else now
        allowed = {
            "delivered_text", "delivered_polished", "polish_skipped_reason", "asr_model",
            "polish_model", "error_code", "audio_path", "audio_seconds", "timings_json",
        }
        unknown = set(fields) - allowed
        if unknown:
            raise ValueError(f"unknown dictation fields: {sorted(unknown)}")
        assignments = ", ".join(f"{key} = ?" for key in fields)
        clause = f", {assignments}" if assignments else ""
        sql = f"UPDATE dictations SET state = ?, updated_at = ?{clause} WHERE id = ?"
        params = (state, now, *fields.values(), dictation_id)
        if conn is not None:
            conn.execute(sql, params)
            return
        with self.db.write() as owned:
            owned.execute(sql, params)

    def set_timings(self, dictation_id: int, timings: dict[str, int], *, now: float | None = None) -> None:
        now = time.time() if now is None else now
        with self.db.write() as conn:
            conn.execute(
                "UPDATE dictations SET timings_json = ?, updated_at = ? WHERE id = ?",
                (json.dumps(timings), now, dictation_id),
            )

    def add_variant(
        self, dictation_id: int, kind: str, text: str, *, model: str | None = None,
        now: float | None = None, conn: Any | None = None,
    ) -> int:
        """Add a variant. `conn` joins an open transaction — see `set_state`."""
        now = time.time() if now is None else now
        sql = (
            "INSERT INTO variants(dictation_id, kind, text, model, created_at) "
            "VALUES (?, ?, ?, ?, ?)"
        )
        params = (dictation_id, kind, text, model, now)
        if conn is not None:
            return int(conn.execute(sql, params).lastrowid)
        with self.db.write() as owned:
            return int(owned.execute(sql, params).lastrowid)

    def mark_delivered(
        self, dictation_id: int, text: str, *, polished: bool, now: float | None = None
    ) -> None:
        """Write the delivered text exactly once. A later, better polish becomes a
        variant — it must never rewrite what was already pasted."""
        now = time.time() if now is None else now
        with self.db.write() as conn:
            conn.execute(
                "UPDATE dictations SET delivered_text = ?, delivered_polished = ?, "
                "updated_at = ? WHERE id = ? AND delivered_text IS NULL",
                (text, 1 if polished else 0, now, dictation_id),
            )

    # -- reads -------------------------------------------------------------

    def by_request(self, request_id: str) -> dict | None:
        row = self.db.conn.execute(
            "SELECT * FROM dictations WHERE request_id = ?", (request_id,)
        ).fetchone()
        return dict(row) if row else None

    def by_id(self, dictation_id: int) -> dict | None:
        row = self.db.conn.execute(
            "SELECT * FROM dictations WHERE id = ?", (dictation_id,)
        ).fetchone()
        return dict(row) if row else None

    def variants(self, dictation_id: int) -> list[dict]:
        rows = self.db.conn.execute(
            "SELECT * FROM variants WHERE dictation_id = ? ORDER BY id ASC", (dictation_id,)
        ).fetchall()
        return [dict(row) for row in rows]

    def variant(self, dictation_id: int, kind: str) -> dict | None:
        row = self.db.conn.execute(
            "SELECT * FROM variants WHERE dictation_id = ? AND kind = ? ORDER BY id DESC LIMIT 1",
            (dictation_id, kind),
        ).fetchone()
        return dict(row) if row else None

    def recent(self, *, limit: int = 50, offset: int = 0) -> list[dict]:
        rows = self.db.conn.execute(
            "SELECT * FROM dictations ORDER BY created_at DESC LIMIT ? OFFSET ?",
            (max(1, min(limit, 500)), max(0, offset)),
        ).fetchall()
        out = []
        for row in rows:
            item = dict(row)
            item["variants"] = self.variants(item["id"])
            item["timings"] = json.loads(item["timings_json"]) if item["timings_json"] else None
            out.append(item)
        return out

    def latest_delivered(self) -> dict | None:
        """The last thing that was DICTATED, for paste-last.

        Command Mode results are excluded on purpose: a rewrite is already sitting in the
        document it replaced, so offering it as "your last dictation" would be both
        confusing and, on the phone, a way to paste a stranger's-looking paragraph into an
        unrelated app. The rewrite is still in history, and the command's own row carries
        the original selection beside it.
        """
        row = self.db.conn.execute(
            "SELECT * FROM dictations WHERE delivered_text IS NOT NULL AND kind = ? "
            "ORDER BY created_at DESC LIMIT 1",
            (RECORD_DICTATION,),
        ).fetchone()
        return dict(row) if row else None

    # -- lifecycle ---------------------------------------------------------

    def delete(self, dictation_id: int) -> bool:
        """Delete a dictation and EVERY copy of its text.

        Variants cascade via the foreign key. Job rows do not — they carry the same text
        inline in `input_ref`/`result_json`, so they are purged explicitly. Without that,
        pressing Delete left the transcript in the database (found by review, 2026-08-05).
        """
        row = self.by_id(dictation_id)
        if row is None:
            return False
        _unlink(row.get("audio_path"))
        with self.db.write() as conn:
            conn.execute("DELETE FROM jobs WHERE request_id = ?", (row["request_id"],))
            conn.execute("DELETE FROM dictations WHERE id = ?", (dictation_id,))
        return True

    def discard_audio(self, dictation_id: int) -> None:
        """Called on successful transcription — the recording has done its job."""
        row = self.by_id(dictation_id)
        if row is None:
            return
        _unlink(row.get("audio_path"))
        with self.db.write() as conn:
            conn.execute("UPDATE dictations SET audio_path = NULL WHERE id = ?", (dictation_id,))

    def prune(
        self, *, retention: str, failed_audio_ttl_hours: int, now: float | None = None
    ) -> dict[str, int]:
        """Apply the retention tier and the failed-audio TTL. Safe to call repeatedly."""
        now = time.time() if now is None else now
        deleted = audio_removed = 0

        window = RETENTION_SECONDS.get(retention, RETENTION_SECONDS["30d"])
        if window is not None:
            cutoff = now - window
            rows = self.db.conn.execute(
                "SELECT id, request_id, audio_path FROM dictations WHERE created_at < ?", (cutoff,)
            ).fetchall()
            for row in rows:
                _unlink(row["audio_path"])
            with self.db.write() as conn:
                # Job rows carry the text too — retention has to reach them as well.
                for row in rows:
                    conn.execute("DELETE FROM jobs WHERE request_id = ?", (row["request_id"],))
                deleted = conn.execute(
                    "DELETE FROM dictations WHERE created_at < ?", (cutoff,)
                ).rowcount

        ttl_cutoff = now - failed_audio_ttl_hours * 3600
        rows = self.db.conn.execute(
            "SELECT id, audio_path FROM dictations "
            "WHERE audio_path IS NOT NULL AND created_at < ?",
            (ttl_cutoff,),
        ).fetchall()
        for row in rows:
            _unlink(row["audio_path"])
            audio_removed += 1
        if rows:
            with self.db.write() as conn:
                conn.execute(
                    "UPDATE dictations SET audio_path = NULL "
                    "WHERE audio_path IS NOT NULL AND created_at < ?",
                    (ttl_cutoff,),
                )
        return {"dictations_deleted": deleted, "audio_removed": audio_removed}


def _unlink(path: str | None) -> None:
    if not path:
        return
    try:
        Path(path).unlink(missing_ok=True)
    except OSError:
        pass
