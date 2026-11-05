"""Durable inference queue.

The six semantics below are pinned by docs/CONTRACTS.md and by tests/test_queue.py. If a
change breaks one of those tests, the contract changed — that needs a decision, not a
test edit.

1. Exactly ONE consumer owns all MLX execution; strict FIFO within priority
   (mac/keyboard 10, web 20, repolish 80).
2. A job whose `not_after` passed before it starts fails `busy_timeout` without running.
3. Cancel before start -> `cancelled`; cancel after start -> the computed result is
   DISCARDED (stale-result rejection).
4. Restart recovery: abandoned `running` jobs re-queue, or fail terminally by attempt count.
5. Idle-unload fires only when the SQLite queue and the in-memory wake-up queue are
   verifiably empty for `idle_unload_seconds`; a job arriving mid-unload waits for reload.
6. Stuck in-process ASR past its hard timeout -> the daemon exits and launchd restarts it
   (a Python thread cannot kill work running inside MLX). That watchdog lives in
   consumer.py; the queue's part is making the restart recoverable (see 4).

SQLite is authoritative. The in-memory piece is only a threading.Event used to wake the
consumer promptly — losing it costs latency, never a job.
"""

from __future__ import annotations

import json
import threading
import time
import uuid
from dataclasses import dataclass
from typing import Any, Callable

from .db import Database

# docs/CONTRACTS.md: mac/keyboard 10, web 20, repolish 80. Lower number runs first.
PRIORITY_BY_SOURCE: dict[str, int] = {
    "mac": 10,
    "iphone_app": 10,
    "iphone_keyboard": 10,
    "web": 20,
    "shortcut": 20,
}
PRIORITY_REPOLISH = 80
DEFAULT_PRIORITY = 20

STAGES = {"asr", "polish_local", "repolish", "command"}
MAX_ATTEMPTS = 2  # one automatic retry; the second abandonment is terminal


@dataclass(frozen=True)
class Job:
    job_id: str
    request_id: str
    stage: str
    priority: int
    sequence: int
    input_ref: str
    model_key: str | None
    not_after: float | None
    attempt: int
    state: str

    @classmethod
    def from_row(cls, row: Any) -> "Job":
        return cls(
            job_id=row["job_id"],
            request_id=row["request_id"],
            stage=row["stage"],
            priority=row["priority"],
            sequence=row["sequence"],
            input_ref=row["input_ref"],
            model_key=row["model_key"],
            not_after=row["not_after"],
            attempt=row["attempt"],
            state=row["state"],
        )


def priority_for(source: str, stage: str) -> int:
    if stage == "repolish":
        return PRIORITY_REPOLISH
    return PRIORITY_BY_SOURCE.get(source, DEFAULT_PRIORITY)


class JobQueue:
    def __init__(self, db: Database) -> None:
        self.db = db
        self._wake = threading.Event()
        # Set when the consumer has verified an empty queue; used by the idle-unload rule.
        self._last_activity = time.monotonic()
        # Per-job completion events. These are a WAITING convenience for the API thread,
        # never a source of truth — a lost event costs a caller its fast path, and it then
        # falls back to reading the job row, which is authoritative.
        self._done_events: dict[str, threading.Event] = {}
        self._events_lock = threading.Lock()

    # -- producer side -----------------------------------------------------

    def submit(
        self,
        *,
        request_id: str,
        stage: str,
        priority: int,
        input_ref: str,
        model_key: str | None = None,
        not_after: float | None = None,
        now: float | None = None,
    ) -> Job:
        if stage not in STAGES:
            raise ValueError(f"unknown stage: {stage}")
        now = time.time() if now is None else now
        job_id = str(uuid.uuid4())
        with self.db.write() as conn:
            sequence = self._next_sequence(conn)
            conn.execute(
                "INSERT INTO jobs(job_id, request_id, stage, priority, sequence, input_ref, "
                "model_key, not_after, attempt, state, cancel_requested, created_at) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 'queued', 0, ?)",
                (job_id, request_id, stage, priority, sequence, input_ref, model_key, not_after, now),
            )
        self._last_activity = time.monotonic()
        self._wake.set()
        return self.get(job_id)  # type: ignore[return-value]

    def cancel_request(self, request_id: str, *, now: float | None = None) -> int:
        """Cancel every job for a request. Queued jobs die now; running jobs get a flag
        so `succeed()` discards whatever they compute (semantic 3)."""
        now = time.time() if now is None else now
        with self.db.write() as conn:
            cancelled_ids = [
                row["job_id"]
                for row in conn.execute(
                    "SELECT job_id FROM jobs WHERE request_id = ? AND state = 'queued'",
                    (request_id,),
                ).fetchall()
            ]
            queued = conn.execute(
                "UPDATE jobs SET state = 'cancelled', error_code = 'cancelled', finished_at = ? "
                "WHERE request_id = ? AND state = 'queued'",
                (now, request_id),
            ).rowcount
            running = conn.execute(
                "UPDATE jobs SET cancel_requested = 1 WHERE request_id = ? AND state = 'running'",
                (request_id,),
            ).rowcount
        for job_id in cancelled_ids:
            self._notify(job_id)
        self._wake.set()
        return queued + running

    # -- consumer side -----------------------------------------------------

    def next(self, *, now: float | None = None) -> Job | None:
        """Claim the next runnable job, applying semantics 1–3 as it scans.

        Jobs that must not run (cancelled, or past `not_after`) are retired here rather
        than by a sweeper, so there is exactly one place that decides what runs.
        """
        now = time.time() if now is None else now
        while True:
            with self.db.write() as conn:
                row = conn.execute(
                    "SELECT * FROM jobs WHERE state = 'queued' "
                    "ORDER BY priority ASC, sequence ASC LIMIT 1"
                ).fetchone()
                if row is None:
                    return None
                if row["cancel_requested"]:
                    conn.execute(
                        "UPDATE jobs SET state = 'cancelled', error_code = 'cancelled', "
                        "finished_at = ? WHERE job_id = ?",
                        (now, row["job_id"]),
                    )
                    self._notify(row["job_id"])
                    continue
                if row["not_after"] is not None and now >= row["not_after"]:
                    # Semantic 2: it waited too long behind other work; never runs.
                    conn.execute(
                        "UPDATE jobs SET state = 'failed', error_code = 'busy_timeout', "
                        "finished_at = ? WHERE job_id = ?",
                        (now, row["job_id"]),
                    )
                    self._notify(row["job_id"])
                    continue
                conn.execute(
                    "UPDATE jobs SET state = 'running', started_at = ? WHERE job_id = ?",
                    (now, row["job_id"]),
                )
                self._last_activity = time.monotonic()
                claimed = conn.execute(
                    "SELECT * FROM jobs WHERE job_id = ?", (row["job_id"],)
                ).fetchone()
                return Job.from_row(claimed)

    def succeed(
        self,
        job_id: str,
        result: dict,
        *,
        publish: Callable[[Any], None] | None = None,
        now: float | None = None,
    ) -> bool:
        """Record a result. Returns False when the job was cancelled while running, in
        which case the result is DISCARDED and nothing downstream may use it.

        `publish` is the caller's own writes — the history variant, the dictation state —
        executed on THIS transaction's connection and only when the result is accepted.
        Passing them in rather than writing them beforehand is what makes acceptance and
        publication one atomic step:

        - written first and compensated afterwards, a cancelled job briefly published a
          variant that it then deleted, and a reader could see it (caught by an
          intermittent test failure, 2026-08-06);
        - written afterwards, a client polling on `done` could read a job with no variant
          yet (the Phase 1 defect that put the writes first in the first place).

        One transaction has neither window. The callback runs inside `db.write()`, so it
        must use the connection it is handed and must not open a nested transaction.
        """
        now = time.time() if now is None else now
        with self.db.write() as conn:
            row = conn.execute("SELECT * FROM jobs WHERE job_id = ?", (job_id,)).fetchone()
            if row is None:
                return False
            if row["cancel_requested"] or row["state"] == "cancelled":
                conn.execute(
                    "UPDATE jobs SET state = 'cancelled', error_code = 'cancelled', "
                    "finished_at = ? WHERE job_id = ?",
                    (now, job_id),
                )
                rejected = True
            else:
                if publish is not None:
                    publish(conn)
                conn.execute(
                    "UPDATE jobs SET state = 'done', result_json = ?, finished_at = ?, "
                    "error_code = NULL WHERE job_id = ?",
                    (json.dumps(result), now, job_id),
                )
                rejected = False
        if rejected:
            self._notify(job_id)
            return False
        self._last_activity = time.monotonic()
        self._notify(job_id)
        return True

    def fail(
        self,
        job_id: str,
        error_code: str,
        *,
        retry: bool = False,
        now: float | None = None,
    ) -> bool:
        """Terminal failure, or a requeue when `retry` and attempts remain.

        Returns True when the job was requeued.
        """
        now = time.time() if now is None else now
        with self.db.write() as conn:
            row = conn.execute("SELECT * FROM jobs WHERE job_id = ?", (job_id,)).fetchone()
            if row is None:
                return False
            attempt = row["attempt"] + 1
            if retry and attempt < MAX_ATTEMPTS and not row["cancel_requested"]:
                conn.execute(
                    "UPDATE jobs SET state = 'queued', attempt = ?, started_at = NULL, "
                    "error_code = ? WHERE job_id = ?",
                    (attempt, error_code, job_id),
                )
                requeued = True
            else:
                conn.execute(
                    "UPDATE jobs SET state = 'failed', attempt = ?, error_code = ?, "
                    "finished_at = ? WHERE job_id = ?",
                    (attempt, error_code, now, job_id),
                )
                requeued = False
        self._last_activity = time.monotonic()
        if requeued:
            self._wake.set()
        else:
            self._notify(job_id)
        return requeued

    def recover(self, *, now: float | None = None) -> dict[str, int]:
        """Semantic 4. Called once at startup: whatever was `running` when the daemon
        died is either retried or failed terminally by attempt count."""
        now = time.time() if now is None else now
        requeued = failed = 0
        with self.db.write() as conn:
            rows = conn.execute("SELECT * FROM jobs WHERE state = 'running'").fetchall()
            for row in rows:
                attempt = row["attempt"] + 1
                if attempt < MAX_ATTEMPTS and not row["cancel_requested"]:
                    conn.execute(
                        "UPDATE jobs SET state = 'queued', attempt = ?, started_at = NULL, "
                        "error_code = 'worker_crashed' WHERE job_id = ?",
                        (attempt, row["job_id"]),
                    )
                    requeued += 1
                else:
                    conn.execute(
                        "UPDATE jobs SET state = 'failed', attempt = ?, "
                        "error_code = 'worker_crashed', finished_at = ? WHERE job_id = ?",
                        (attempt, now, row["job_id"]),
                    )
                    failed += 1
        if requeued:
            self._wake.set()
        return {"requeued": requeued, "failed": failed}

    # -- introspection -----------------------------------------------------

    def get(self, job_id: str) -> Job | None:
        row = self.db.conn.execute("SELECT * FROM jobs WHERE job_id = ?", (job_id,)).fetchone()
        return Job.from_row(row) if row else None

    def result(self, job_id: str) -> tuple[str, dict | None, str | None]:
        """(state, result payload, error_code) for a job."""
        row = self.db.conn.execute(
            "SELECT state, result_json, error_code FROM jobs WHERE job_id = ?", (job_id,)
        ).fetchone()
        if row is None:
            return ("missing", None, None)
        payload = json.loads(row["result_json"]) if row["result_json"] else None
        return (row["state"], payload, row["error_code"])

    def jobs_for(self, request_id: str) -> list[Job]:
        rows = self.db.conn.execute(
            "SELECT * FROM jobs WHERE request_id = ? ORDER BY sequence ASC", (request_id,)
        ).fetchall()
        return [Job.from_row(row) for row in rows]

    def snapshot(self) -> dict[str, Any]:
        rows = self.db.conn.execute(
            "SELECT state, stage, COUNT(*) AS n FROM jobs GROUP BY state, stage"
        ).fetchall()
        by_state: dict[str, int] = {}
        by_stage: dict[str, int] = {}
        for row in rows:
            by_state[row["state"]] = by_state.get(row["state"], 0) + row["n"]
            if row["state"] in {"queued", "running"}:
                by_stage[row["stage"]] = by_stage.get(row["stage"], 0) + row["n"]
        depth = by_state.get("queued", 0) + by_state.get("running", 0)
        return {"depth": depth, "by_state": by_state, "pending_by_stage": by_stage}

    def purge_request(self, request_id: str) -> int:
        """Delete every job row for a request, payloads included.

        `input_ref` and `result_json` hold the dictation text inline, so a job row is a
        second copy of it. When a dictation is deleted, this is what stops that copy
        surviving the deletion (found by review, 2026-08-05).
        """
        with self.db.write() as conn:
            return conn.execute("DELETE FROM jobs WHERE request_id = ?", (request_id,)).rowcount

    def purge_terminal(self, *, max_age_seconds: float = 300.0, now: float | None = None) -> int:
        """Delete finished job rows once nothing can still be reading them.

        Terminal jobs are pure history duplicates: the text they carry is already in
        `variants`, which retention governs. Keeping them would make "Delete" and the
        30-day retention both incomplete. The age floor is far longer than any API wait,
        so a caller can never lose the result it is about to read.
        """
        now = time.time() if now is None else now
        with self.db.write() as conn:
            return conn.execute(
                "DELETE FROM jobs WHERE state IN ('done', 'failed', 'cancelled') "
                "AND COALESCE(finished_at, created_at) < ?",
                (now - max_age_seconds,),
            ).rowcount

    def has_pending(self) -> bool:
        row = self.db.conn.execute(
            "SELECT 1 FROM jobs WHERE state IN ('queued', 'running') LIMIT 1"
        ).fetchone()
        return row is not None

    # -- wake-up + idle ----------------------------------------------------

    def wait_for_work(self, timeout: float) -> bool:
        """Block until a submit/requeue happens or `timeout` elapses."""
        woken = self._wake.wait(timeout)
        self._wake.clear()
        return woken

    def poke(self) -> None:
        self._wake.set()

    def wait_for_job(self, job_id: str, timeout: float) -> tuple[str, dict | None, str | None]:
        """Block until a job reaches a terminal state or `timeout` elapses.

        Returns the same tuple as `result()`. A timeout is NOT an error here — the API's
        deadline valve calls this expecting to give up sometimes, and the job carries on.
        """
        deadline = time.monotonic() + timeout
        event = self._event_for(job_id)
        while True:
            state, payload, error = self.result(job_id)
            if state in {"done", "failed", "cancelled", "missing"}:
                self._drop_event(job_id)
                return (state, payload, error)
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                # Drop the event here too. Every dictation whose polish misses the
                # deadline takes this path, and the daemon runs for weeks on a Mac that
                # never sleeps — leaking one Event per missed deadline adds up.
                self._drop_event(job_id)
                return (state, payload, error)
            event.wait(min(remaining, 0.25))
            event.clear()

    def _event_for(self, job_id: str) -> threading.Event:
        with self._events_lock:
            event = self._done_events.get(job_id)
            if event is None:
                event = threading.Event()
                self._done_events[job_id] = event
            return event

    def _drop_event(self, job_id: str) -> None:
        with self._events_lock:
            self._done_events.pop(job_id, None)

    def _notify(self, job_id: str) -> None:
        with self._events_lock:
            event = self._done_events.get(job_id)
        if event is not None:
            event.set()

    def idle_seconds(self) -> float:
        """Seconds since the last queue activity — 0.0 while anything is pending.

        Semantic 5: an unload decision needs BOTH stores verifiably empty. Checking
        has_pending() here (not just the timer) is what makes it verifiable.
        """
        if self.has_pending():
            return 0.0
        return time.monotonic() - self._last_activity

    # -- internals ---------------------------------------------------------

    @staticmethod
    def _next_sequence(conn) -> int:
        row = conn.execute(
            "UPDATE counters SET value = value + 1 WHERE name = 'job_sequence' RETURNING value"
        ).fetchone()
        return int(row["value"])
