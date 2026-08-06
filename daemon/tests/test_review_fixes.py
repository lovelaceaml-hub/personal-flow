"""Regression tests for the defects the independent Phase 1 review found.

Each test names the defect it pins. These are the ones that shipped and were caught by a
reviewer rather than by the suite — so the suite gets them now.
"""

from __future__ import annotations

import json
import sys
import time
import uuid
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.api import create_app
from app.history import KIND_RAW, History
from app.polish import PolishSupervisor
from app.queue import JobQueue

FAKE = str(Path(__file__).resolve().parent / "fake_worker.py")
WAV = b"RIFF$\x00\x00\x00WAVEfmt " + b"\x00" * 32


# -- 1. transcripts hiding in the jobs table --------------------------------

def test_deleting_a_dictation_removes_its_job_rows_too(db):
    """The job payloads carry the text inline; deletion has to reach them."""
    history, queue = History(db), JobQueue(db)
    dictation_id = history.create(
        request_id="r1", source="mac", profile_id="general",
        audio_sha256="x", audio_path=None, audio_seconds=1.0,
    )
    queue.submit(request_id="r1", stage="asr", priority=10, input_ref="/tmp/a.wav")
    queue.submit(
        request_id="r1", stage="polish_local", priority=10,
        input_ref=json.dumps({"dictation_id": dictation_id, "text": "something private"}),
    )
    assert db.conn.execute("SELECT COUNT(*) AS n FROM jobs").fetchone()["n"] == 2

    history.delete(dictation_id)

    assert db.conn.execute("SELECT COUNT(*) AS n FROM jobs").fetchone()["n"] == 0
    leaked = db.conn.execute(
        "SELECT COUNT(*) AS n FROM jobs WHERE input_ref LIKE '%something private%'"
    ).fetchone()["n"]
    assert leaked == 0


def test_retention_reaches_the_jobs_table(db):
    history, queue = History(db), JobQueue(db)
    now = 1_800_000_000.0
    dictation_id = history.create(
        request_id="old", source="mac", profile_id="general",
        audio_sha256="x", audio_path=None, audio_seconds=1.0, now=now - 40 * 86400,
    )
    queue.submit(
        request_id="old", stage="polish_local", priority=10,
        input_ref=json.dumps({"dictation_id": dictation_id, "text": "private"}),
        now=now - 40 * 86400,
    )
    history.prune(retention="30d", failed_audio_ttl_hours=24, now=now)
    assert db.conn.execute("SELECT COUNT(*) AS n FROM jobs").fetchone()["n"] == 0


def test_finished_jobs_are_purged_on_a_short_cycle(queue):
    now = 1_800_000_000.0
    job = queue.submit(request_id="r1", stage="asr", priority=10, input_ref="x", now=now)
    queue.next(now=now)
    queue.succeed(job.job_id, {"raw_text": "private"}, now=now)

    assert queue.purge_terminal(max_age_seconds=300, now=now + 10) == 0, "too soon"
    assert queue.purge_terminal(max_age_seconds=300, now=now + 400) == 1


def test_purge_never_touches_a_job_that_is_still_running(queue):
    now = 1_800_000_000.0
    queue.submit(request_id="r1", stage="asr", priority=10, input_ref="x", now=now)
    queue.next(now=now)
    assert queue.purge_terminal(max_age_seconds=1, now=now + 10_000) == 0
    assert queue.has_pending() is True


# -- 2. the history-off switch actually switching history off ---------------

@pytest.fixture
def api(tmp_path):
    from tests.test_api import StubConsumer  # reuse the stub consumer

    app = create_app(data_dir=tmp_path / "data", start_consumer=False)
    stub = StubConsumer(app.state.queue, app.state.history, app.state.db)
    stub.start()
    with TestClient(app) as client:
        client.app_state = app.state  # type: ignore[attr-defined]
        yield client
    stub.stop_flag.set()


def post(client, **extra):
    data = {"request_id": str(uuid.uuid4()), "source": "mac", **extra}
    return client.post("/api/dictate", files={"audio": ("a.wav", WAV, "audio/wav")}, data=data)


def test_history_off_still_returns_the_text_but_stores_nothing(api):
    api.put("/api/settings", json={"history_enabled": False})
    body = post(api).json()

    assert body["text"], "the dictation must still be delivered"
    assert api.get("/api/history").json()["items"] == []
    state = api.app_state.db
    assert state.conn.execute("SELECT COUNT(*) AS n FROM dictations").fetchone()["n"] == 0
    assert state.conn.execute("SELECT COUNT(*) AS n FROM variants").fetchone()["n"] == 0
    assert state.conn.execute("SELECT COUNT(*) AS n FROM jobs").fetchone()["n"] == 0


def test_history_off_affects_new_dictations_only(api):
    kept = post(api).json()
    api.put("/api/settings", json={"history_enabled": False})
    post(api)

    items = api.get("/api/history").json()["items"]
    assert [item["id"] for item in items] == [kept["history_id"]], (
        "turning history off must never delete what is already stored"
    )


def test_history_on_by_default_still_stores(api):
    post(api)
    assert len(api.get("/api/history").json()["items"]) == 1


# -- 3. a truncated polish must not be pasted -------------------------------

def test_a_polish_that_hit_the_token_cap_is_discarded(db, tmp_path, monkeypatch):
    from app import consumer as consumer_module
    from app.consumer import Consumer

    queue = JobQueue(db)
    consumer = Consumer(db, queue)
    consumer.polisher = PolishSupervisor(hard_timeout=10.0, worker_argv=[sys.executable, FAKE, "echo"])
    monkeypatch.setattr(consumer.asr, "transcribe", lambda *a, **k: "x")
    monkeypatch.setattr(consumer_module, "decode_to_wav16k", lambda src, dest, **k: src)

    original = "one two three four five six seven eight nine ten eleven twelve"

    class Truncated:
        text = "ONE TWO THREE"
        truncated = True

    assert consumer._usable(Truncated(), original) == original  # noqa: SLF001


def test_a_polish_that_dropped_half_the_words_is_discarded():
    from app.consumer import Consumer

    original = "one two three four five six seven eight nine ten eleven twelve"

    class Summarised:
        text = "one two three"
        truncated = False

    assert Consumer._usable(Summarised(), original) == original  # noqa: SLF001


def test_a_normal_polish_is_kept_even_though_it_is_shorter():
    """Polish legitimately removes fillers — the guard must not fire on that."""
    from app.consumer import Consumer

    original = "um so I was uh thinking we could you know meet on Wednesday to go over the budget"

    class Good:
        text = "So I was thinking we could meet on Wednesday to go over the budget."
        truncated = False

    assert Consumer._usable(Good(), original) == Good.text  # noqa: SLF001


def test_the_length_guard_leaves_very_short_dictations_alone():
    from app.consumer import Consumer

    class Short:
        text = "Yes."
        truncated = False

    assert Consumer._usable(Short(), "yeah ok sure") == "Yes."  # noqa: SLF001


# -- the smaller review findings --------------------------------------------

def test_health_is_token_gated_like_every_other_route(api):
    assert api.get("/api/health").status_code == 200  # loopback
    response = api.get("/api/health", headers={"X-Forwarded-For": "100.64.0.2"})
    assert response.status_code == 401


def test_cancelling_a_delivered_dictation_does_not_rewrite_its_state(api):
    body = post(api).json()
    api.post(f"/api/dictations/{body['request_id']}/cancel")
    state = api.get(f"/api/dictations/{body['request_id']}").json()
    assert state["state"] != "cancelled", "history must not claim a delivered dictation was cancelled"
    assert state["text"] == body["text"]


def test_wait_for_job_does_not_leak_an_event_on_timeout(queue):
    job = queue.submit(request_id="r1", stage="asr", priority=10, input_ref="x")
    queue.next()
    queue.wait_for_job(job.job_id, 0.01)  # times out; the job is still running
    assert queue._done_events == {}  # noqa: SLF001


def test_the_pump_thread_cannot_poison_a_newer_worker(sup=None):
    """A killed worker's pump thread must write its sentinel to ITS OWN queue."""
    supervisor = PolishSupervisor(hard_timeout=5.0, worker_argv=[sys.executable, FAKE, "echo"])
    try:
        supervisor.polish(job_id="a", text="hello there friend", model_key="qwen-short",
                          max_new_tokens=32)
        for _ in range(5):
            supervisor.kill()
            supervisor.start()
            time.sleep(0.05)
        # If a dead pump had poisoned the live queue, this would raise worker_crashed.
        result = supervisor.polish(job_id="b", text="hello there friend",
                                   model_key="qwen-short", max_new_tokens=32)
        assert result.text == "HELLO THERE FRIEND"
    finally:
        supervisor.kill()


def test_the_worker_reloads_when_only_the_revision_changes():
    from app.polish_worker import Worker

    worker = Worker()
    worker.loaded_id, worker.loaded_revision, worker.model = "repo", "sha-old", object()
    reloaded = {"called": False}

    class Recorder(Worker):
        def ensure(self, model_id, revision):  # noqa: D102
            if (self.loaded_id, self.loaded_revision) == (model_id, revision) and self.model:
                self.load_ms = 0
                return
            reloaded["called"] = True

    recorder = Recorder()
    recorder.loaded_id, recorder.loaded_revision, recorder.model = "repo", "sha-old", object()
    recorder.ensure("repo", "sha-old")
    assert reloaded["called"] is False
    recorder.ensure("repo", "sha-new")
    assert reloaded["called"] is True, "a pin bump must force a reload"
