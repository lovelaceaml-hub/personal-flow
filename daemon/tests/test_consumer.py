"""The REAL consumer, driven with a fake worker and a fake transcriber.

Why this file exists: test_api.py substitutes a stub consumer, so until this was written
nothing exercised `Consumer._run_polish` itself — and a dangling variable in it shipped
straight to the live daemon on 2026-08-05, where every polish job raised NameError. The
dictation still delivered its fallback (the design held), but the defect should not have
reached a real run. These tests run the actual consumer code path.

Still no MLX: the ASR engine is monkeypatched and the polish worker is tests/fake_worker.py.
"""

from __future__ import annotations

import json
import sys
import threading
import time
from pathlib import Path

import pytest

from app.consumer import Consumer
from app.history import KIND_LOCAL, KIND_RAW, History
from app.polish import PolishSupervisor
from app.queue import JobQueue

FAKE = str(Path(__file__).resolve().parent / "fake_worker.py")


@pytest.fixture
def consumer(db, tmp_path, monkeypatch):
    from app import consumer as consumer_module

    queue = JobQueue(db)
    instance = Consumer(db, queue)
    instance.polisher = PolishSupervisor(hard_timeout=10.0, worker_argv=[sys.executable, FAKE, "echo"])

    # ASR: no model, no audio decoding — return whatever the test planted.
    instance.transcript = "sounds good see you at seven"
    monkeypatch.setattr(instance.asr, "transcribe", lambda *a, **k: instance.transcript)
    monkeypatch.setattr(consumer_module, "decode_to_wav16k", lambda src, dest, **k: src)
    monkeypatch.setattr(consumer_module, "wav_duration_seconds", lambda path: 2.5)

    instance.start()
    yield instance
    instance.stop()
    instance.join(timeout=5)


def run_dictation(consumer: Consumer, tmp_path, *, transcript: str, timeout=20.0) -> dict:
    """Submit an ASR job the way the API does, then a polish job, and wait for both."""
    history = History(consumer.db)
    consumer.transcript = transcript
    audio = tmp_path / "a.wav"
    audio.write_bytes(b"RIFF")

    request_id = f"req-{time.monotonic_ns()}"
    dictation_id = history.create(
        request_id=request_id, source="mac", profile_id="general",
        audio_sha256="x", audio_path=str(audio), audio_seconds=2.5,
    )
    asr_job = consumer.queue.submit(
        request_id=request_id, stage="asr", priority=10, input_ref=str(audio)
    )
    state, asr_result, error = consumer.queue.wait_for_job(asr_job.job_id, timeout)
    assert state == "done", f"asr {state} {error}"

    polish_job = consumer.queue.submit(
        request_id=request_id, stage="polish_local", priority=10,
        input_ref=json.dumps({
            "dictation_id": dictation_id,
            "text": asr_result["fallback_text"],
            "profile_id": "general",
        }),
    )
    pstate, presult, perror = consumer.queue.wait_for_job(polish_job.job_id, timeout)
    return {
        "dictation_id": dictation_id, "asr": asr_result,
        "polish_state": pstate, "polish": presult, "polish_error": perror,
        "variants": {v["kind"]: v["text"] for v in history.variants(dictation_id)},
    }


# -- the path that broke ----------------------------------------------------

def test_a_polish_job_completes_and_records_a_variant(consumer, tmp_path):
    """The exact code path where a NameError shipped to the live daemon."""
    out = run_dictation(consumer, tmp_path, transcript="sounds good see you at seven")
    assert out["polish_state"] == "done", f"polish failed: {out['polish_error']}"
    assert out["polish"]["text"] == "SOUNDS GOOD SEE YOU AT SEVEN"  # fake worker uppercases
    assert out["polish"]["polish_ms"] >= 0
    assert out["variants"][KIND_LOCAL] == "SOUNDS GOOD SEE YOU AT SEVEN"
    assert out["variants"][KIND_RAW] == "sounds good see you at seven"


def test_no_traceback_reaches_the_log_on_a_normal_dictation(consumer, tmp_path, caplog):
    run_dictation(consumer, tmp_path, transcript="sounds good see you at seven")
    assert not [r for r in caplog.records if r.levelname == "ERROR"], (
        "the consumer logged an error on the happy path"
    )


# -- line breaks ------------------------------------------------------------

def test_spoken_breaks_survive_the_polish_verbatim(consumer, tmp_path):
    """The model never sees the separators, so it cannot flatten them.

    Real qwen2.5-1.5b did flatten them (2026-08-05), which is why blocks are polished
    independently and the separators are re-joined by code.
    """
    out = run_dictation(
        consumer, tmp_path,
        transcript="First point. New line. Second point. New paragraph. Final thoughts go here.",
    )
    assert out["asr"]["fallback_text"] == "First point.\nSecond point.\n\nFinal thoughts go here."
    assert out["polish_state"] == "done"
    polished = out["polish"]["text"]
    assert polished.count("\n") == 3, f"break structure changed: {polished!r}"
    # "First point." and "Second point." are two words each, so the too_short rule skips
    # them per block — the same rule that protects one-liners from being mangled. Only the
    # last block was long enough to polish, and the separators are untouched either way.
    assert polished == "First point.\nSecond point.\n\nFINAL THOUGHTS GO HERE."


def test_a_single_block_takes_the_one_generation_fast_path(consumer, tmp_path):
    out = run_dictation(consumer, tmp_path, transcript="one continuous sentence with no breaks")
    assert "\n" not in out["polish"]["text"]


# -- failure handling -------------------------------------------------------

def test_a_dead_polish_worker_fails_the_job_without_killing_the_consumer(db, tmp_path, monkeypatch):
    from app import consumer as consumer_module

    queue = JobQueue(db)
    instance = Consumer(db, queue)
    instance.polisher = PolishSupervisor(hard_timeout=5.0, worker_argv=[sys.executable, FAKE, "error"])
    instance.transcript = "sounds good see you at seven"
    monkeypatch.setattr(instance.asr, "transcribe", lambda *a, **k: instance.transcript)
    monkeypatch.setattr(consumer_module, "decode_to_wav16k", lambda src, dest, **k: src)
    monkeypatch.setattr(consumer_module, "wav_duration_seconds", lambda path: 2.5)
    instance.start()
    try:
        out = run_dictation(instance, tmp_path, transcript="sounds good see you at seven")
        assert out["polish_state"] == "failed"
        assert out["polish_error"] == "polish_failed"
        # The raw variant is still there — a failed polish never costs the dictation.
        assert out["variants"][KIND_RAW] == "sounds good see you at seven"
        assert instance.is_alive(), "the consumer thread must survive a failed job"
        # And it keeps working afterwards.
        assert instance.queue.snapshot()["depth"] == 0
    finally:
        instance.stop()
        instance.join(timeout=5)


def test_audio_longer_than_the_cap_is_rejected(consumer, tmp_path, monkeypatch):
    from app import consumer as consumer_module

    monkeypatch.setattr(consumer_module, "wav_duration_seconds", lambda path: 9999.0)
    history = History(consumer.db)
    audio = tmp_path / "long.wav"
    audio.write_bytes(b"RIFF")
    history.create(request_id="too-long", source="mac", profile_id="general",
                   audio_sha256="x", audio_path=str(audio), audio_seconds=None)
    job = consumer.queue.submit(
        request_id="too-long", stage="asr", priority=10, input_ref=str(audio)
    )
    state, _, error = consumer.queue.wait_for_job(job.job_id, 15.0)
    assert (state, error) == ("failed", "audio_too_long")


def _blocking_transcriber(consumer, monkeypatch):
    """Pin the consumer inside ASR until the test lets go.

    The earlier version of these tests submitted a job and cancelled it on the next line,
    assuming the consumer had not finished in between. With an instant fake transcriber it
    often HAD finished — a completed dictation keeping its variant is correct behaviour,
    not a bug, so the test failed intermittently (caught by smoke, 2026-08-05). Blocking
    inside ASR makes "cancelled while running" a fact instead of a hope.
    """
    running = threading.Event()
    release = threading.Event()

    def transcribe(*_args, **_kwargs):
        running.set()
        release.wait(10.0)
        return consumer.transcript

    monkeypatch.setattr(consumer.asr, "transcribe", transcribe)
    return running, release


def test_a_cancel_while_running_discards_the_result(consumer, tmp_path, monkeypatch):
    """Semantic 3, second half: the computed result is thrown away, variant included."""
    running, release = _blocking_transcriber(consumer, monkeypatch)
    history = History(consumer.db)
    audio = tmp_path / "c.wav"
    audio.write_bytes(b"RIFF")
    dictation_id = history.create(request_id="cancel-me", source="mac", profile_id="general",
                                  audio_sha256="x", audio_path=str(audio), audio_seconds=2.0)

    job = consumer.queue.submit(request_id="cancel-me", stage="asr", priority=10,
                                input_ref=str(audio))
    assert running.wait(10.0), "the consumer never picked the job up"
    consumer.queue.cancel_request("cancel-me")
    release.set()

    state, _, error = consumer.queue.wait_for_job(job.job_id, 10.0)
    assert (state, error) == ("cancelled", "cancelled")
    assert history.variants(dictation_id) == []


def test_a_cancel_before_the_job_starts_never_runs_it(consumer, tmp_path, monkeypatch):
    """Semantic 3, first half: a queued job that is cancelled is retired, never claimed."""
    running, release = _blocking_transcriber(consumer, monkeypatch)
    history = History(consumer.db)
    busy = tmp_path / "busy.wav"
    busy.write_bytes(b"RIFF")
    history.create(request_id="busy", source="mac", profile_id="general",
                   audio_sha256="x", audio_path=str(busy), audio_seconds=2.0)
    consumer.queue.submit(request_id="busy", stage="asr", priority=10, input_ref=str(busy))
    assert running.wait(10.0), "the consumer never picked the blocking job up"

    # The consumer is now stuck inside ASR, so this one is provably still queued.
    audio = tmp_path / "c.wav"
    audio.write_bytes(b"RIFF")
    dictation_id = history.create(request_id="cancel-me", source="mac", profile_id="general",
                                  audio_sha256="x", audio_path=str(audio), audio_seconds=2.0)
    job = consumer.queue.submit(request_id="cancel-me", stage="asr", priority=10,
                                input_ref=str(audio))
    consumer.queue.cancel_request("cancel-me")
    release.set()

    state, _, error = consumer.queue.wait_for_job(job.job_id, 10.0)
    assert (state, error) == ("cancelled", "cancelled")
    assert history.variants(dictation_id) == []
    assert consumer.queue.get(job.job_id).state == "cancelled"


# -- vocabulary -------------------------------------------------------------

def test_the_consumer_applies_anthonys_vocabulary_to_the_fallback(consumer, tmp_path):
    with consumer.db.write() as conn:
        conn.execute(
            "INSERT INTO vocabulary(wrong, correct, profile_id, enabled, created_at) "
            "VALUES ('anse hong', 'Ahnsahnghong', 'general', 1, 0)"
        )
    out = run_dictation(consumer, tmp_path, transcript="we discussed anse hong's teachings today")
    assert "Ahnsahnghong's" in out["asr"]["fallback_text"]
