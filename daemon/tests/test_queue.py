"""Queue semantics — one test per numbered rule in docs/CONTRACTS.md.

These are the tests PLAN.md calls "pytest-pinned semantics". They are model-free and fast
(no MLX, no audio, no network). A failure here means the queue contract changed, which is
a decision to be made in the plan, not a test to be edited.

Every test drives time explicitly via `now=` so nothing sleeps.
"""

from __future__ import annotations

import pytest

from app.queue import MAX_ATTEMPTS, JobQueue, priority_for

T0 = 1_000_000.0


def submit(queue: JobQueue, *, request_id="r1", stage="asr", priority=10, not_after=None, now=T0):
    return queue.submit(
        request_id=request_id,
        stage=stage,
        priority=priority,
        input_ref=f"/tmp/{request_id}.wav",
        not_after=not_after,
        now=now,
    )


# -- semantic 1: strict FIFO within priority --------------------------------

def test_priority_table_matches_contract():
    assert priority_for("mac", "asr") == 10
    assert priority_for("iphone_keyboard", "asr") == 10
    assert priority_for("web", "asr") == 20
    # Stage wins over source: a repolish requested from the Mac is still background work.
    assert priority_for("mac", "repolish") == 80


def test_fifo_within_priority_and_priority_across(queue):
    web = submit(queue, request_id="web1", priority=20)
    mac1 = submit(queue, request_id="mac1", priority=10)
    mac2 = submit(queue, request_id="mac2", priority=10)
    repolish = submit(queue, request_id="rp", stage="repolish", priority=80)

    order = []
    while (job := queue.next(now=T0)) is not None:
        order.append(job.job_id)
        queue.succeed(job.job_id, {"ok": True}, now=T0)

    assert order == [mac1.job_id, mac2.job_id, web.job_id, repolish.job_id]


def test_sequence_is_monotonic_across_priorities(queue):
    a = submit(queue, request_id="a", priority=20)
    b = submit(queue, request_id="b", priority=10)
    assert b.sequence > a.sequence


# -- semantic 2: not_after expiry -------------------------------------------

def test_expired_job_fails_busy_timeout_without_running(queue):
    job = submit(queue, not_after=T0 + 5)
    assert queue.next(now=T0 + 6) is None
    state, result, error = queue.result(job.job_id)
    assert (state, result, error) == ("failed", None, "busy_timeout")
    # It never started — a job that failed this way must have no start timestamp.
    row = queue.db.conn.execute(
        "SELECT started_at FROM jobs WHERE job_id = ?", (job.job_id,)
    ).fetchone()
    assert row["started_at"] is None


def test_expired_job_is_skipped_but_the_next_one_still_runs(queue):
    stale = submit(queue, request_id="stale", not_after=T0 + 1)
    fresh = submit(queue, request_id="fresh")
    claimed = queue.next(now=T0 + 10)
    assert claimed is not None and claimed.job_id == fresh.job_id
    assert queue.result(stale.job_id)[2] == "busy_timeout"


def test_job_at_exactly_its_deadline_does_not_run(queue):
    job = submit(queue, not_after=T0 + 5)
    assert queue.next(now=T0 + 5) is None
    assert queue.result(job.job_id)[2] == "busy_timeout"


# -- semantic 3: cancel before / after start --------------------------------

def test_cancel_before_start_marks_cancelled_and_it_never_runs(queue):
    job = submit(queue)
    assert queue.cancel_request("r1", now=T0) == 1
    assert queue.next(now=T0) is None
    assert queue.result(job.job_id)[0] == "cancelled"


def test_cancel_after_start_discards_the_computed_result(queue):
    job = submit(queue)
    claimed = queue.next(now=T0)
    assert claimed is not None

    queue.cancel_request("r1", now=T0 + 1)
    # The worker finished anyway — that is the race this rule exists for.
    accepted = queue.succeed(job.job_id, {"text": "should never be delivered"}, now=T0 + 2)

    assert accepted is False
    state, result, _ = queue.result(job.job_id)
    assert state == "cancelled"
    assert result is None, "a cancelled job must not retain a usable result"


def test_cancel_cancels_every_stage_of_one_request(queue):
    submit(queue, request_id="r1", stage="asr")
    submit(queue, request_id="r1", stage="polish_local")
    assert queue.cancel_request("r1", now=T0) == 2
    assert queue.next(now=T0) is None


def test_cancelled_running_job_is_not_requeued_by_a_retry(queue):
    job = submit(queue)
    queue.next(now=T0)
    queue.cancel_request("r1", now=T0 + 1)
    assert queue.fail(job.job_id, "asr_failure", retry=True, now=T0 + 2) is False
    assert queue.result(job.job_id)[0] == "failed"


# -- semantic 4: restart recovery -------------------------------------------

def test_recover_requeues_an_abandoned_running_job(queue):
    job = submit(queue)
    queue.next(now=T0)
    assert queue.recover(now=T0 + 30) == {"requeued": 1, "failed": 0}

    again = queue.next(now=T0 + 31)
    assert again is not None and again.job_id == job.job_id
    assert again.attempt == 1


def test_recover_fails_terminally_once_attempts_run_out(queue):
    job = submit(queue)
    for _ in range(MAX_ATTEMPTS):
        queue.next(now=T0)
        queue.recover(now=T0 + 1)
    assert queue.result(job.job_id) == ("failed", None, "worker_crashed")
    assert queue.next(now=T0 + 2) is None


def test_recover_leaves_queued_and_finished_jobs_alone(queue):
    queued = submit(queue, request_id="queued")
    done = submit(queue, request_id="done")
    queue.next(now=T0)  # claims `queued` (lower sequence)
    queue.succeed(queued.job_id, {"ok": True}, now=T0)
    assert queue.recover(now=T0 + 5) == {"requeued": 0, "failed": 0}
    assert queue.result(queued.job_id)[0] == "done"
    assert queue.result(done.job_id)[0] == "queued"


def test_retry_requeues_then_fails_terminally(queue):
    job = submit(queue)
    queue.next(now=T0)
    assert queue.fail(job.job_id, "asr_failure", retry=True, now=T0 + 1) is True
    claimed = queue.next(now=T0 + 2)
    assert claimed is not None and claimed.attempt == 1
    assert queue.fail(job.job_id, "asr_failure", retry=True, now=T0 + 3) is False
    assert queue.result(job.job_id)[2] == "asr_failure"


# -- semantic 5: idle-unload gating -----------------------------------------

def test_idle_seconds_is_zero_while_anything_is_pending(queue):
    submit(queue)
    assert queue.idle_seconds() == 0.0
    job = queue.next(now=T0)
    assert job is not None
    assert queue.idle_seconds() == 0.0, "a running job must block idle-unload too"
    queue.succeed(job.job_id, {"ok": True}, now=T0)
    assert queue.idle_seconds() >= 0.0


def test_has_pending_tracks_both_queued_and_running(queue):
    assert queue.has_pending() is False
    job = submit(queue)
    assert queue.has_pending() is True
    queue.next(now=T0)
    assert queue.has_pending() is True
    queue.succeed(job.job_id, {"ok": True}, now=T0)
    assert queue.has_pending() is False


def test_submit_wakes_a_waiting_consumer(queue):
    assert queue.wait_for_work(0.01) is False
    submit(queue)
    assert queue.wait_for_work(0.01) is True


# -- durability -------------------------------------------------------------

def test_queue_state_survives_a_new_queue_object_on_the_same_db(db):
    first = JobQueue(db)
    job = first.submit(request_id="r1", stage="asr", priority=10, input_ref="/tmp/a.wav", now=T0)
    first.next(now=T0)

    # Simulates the daemon restarting: same database file, brand new in-memory queue.
    second = JobQueue(db)
    assert second.recover(now=T0 + 1)["requeued"] == 1
    claimed = second.next(now=T0 + 2)
    assert claimed is not None and claimed.job_id == job.job_id


def test_snapshot_reports_depth_by_state_and_stage(queue):
    submit(queue, request_id="a", stage="asr")
    submit(queue, request_id="b", stage="polish_local")
    queue.next(now=T0)
    snap = queue.snapshot()
    assert snap["depth"] == 2
    assert snap["by_state"] == {"running": 1, "queued": 1}
    assert snap["pending_by_stage"] == {"asr": 1, "polish_local": 1}


def test_unknown_stage_is_rejected_at_submit(queue):
    with pytest.raises(ValueError):
        queue.submit(request_id="r1", stage="translate", priority=10, input_ref="/tmp/a.wav")


def test_succeed_on_a_missing_job_is_false_not_a_crash(queue):
    assert queue.succeed("no-such-job", {"ok": True}) is False
    assert queue.fail("no-such-job", "asr_failure") is False
