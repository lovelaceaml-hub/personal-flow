"""API behaviour, including the deadline valve — all against a STUB consumer.

No MLX, no audio decoding, no network: a stub thread claims jobs and produces canned
results with a controllable delay. That is what lets us test the valve's timing honestly
in milliseconds instead of waiting on a real model.

What these tests pin:
- the 200 body matches contracts/fixtures/dictate_response_ok.json field for field;
- a slow polish returns the FALLBACK on time and the polish still lands in history;
- the error body shape, and that every taxonomy code is reachable in the shape clients expect;
- idempotency and conflict;
- auth: loopback exempt, forwarded requests rejected without a valid token.
"""

from __future__ import annotations

import json
import threading
import time
import uuid

import pytest
from conftest import CONTRACT_FIXTURES
from fastapi.testclient import TestClient

from app.api import create_app

WAV = b"RIFF$\x00\x00\x00WAVEfmt " + b"\x00" * 32  # never decoded — the stub short-circuits ASR


class StubConsumer(threading.Thread):
    """Stands in for the MLX consumer: same queue contract, canned results."""

    def __init__(self, queue, history, db, *, raw_text="sounds good see you at seven",
                 polish_delay=0.0, polish_fails=False, polish_echoes=False):
        super().__init__(daemon=True)
        self.queue = queue
        self.history = history
        self.db = db
        self.raw_text = raw_text
        self.polish_delay = polish_delay
        self.polish_fails = polish_fails
        # When True the "polish" returns its input unchanged. Used by tests that care
        # about what happens AROUND the model (snippet expansion) rather than to the text.
        self.polish_echoes = polish_echoes
        self.stop_flag = threading.Event()
        self.polished_at: float | None = None
        # Exactly what the polish stage was handed — the evidence that snippet expansions
        # never reach the model.
        self.seen_polish_input: str | None = None

    def run(self) -> None:
        from app.consumer import load_snippets, load_vocabulary
        from app.history import KIND_LOCAL, KIND_RAW
        from app.vocab import apply_snippets, deterministic_pass

        while not self.stop_flag.is_set():
            job = self.queue.next()
            if job is None:
                self.queue.wait_for_work(0.02)
                continue
            if job.stage == "asr":
                record = self.history.by_request(job.request_id)
                profile = record["profile_id"] if record else "general"
                # Mirrors the real consumer, including the split that keeps snippet
                # expansions away from the model: polish_input is vocabulary + newline
                # commands, fallback_text is that plus expansions.
                pairs = load_vocabulary(self.db, profile)
                polish_input = deterministic_pass(self.raw_text, pairs)
                fallback = apply_snippets(polish_input, load_snippets(self.db, profile))
                if self.queue.succeed(job.job_id, {
                    "raw_text": self.raw_text, "fallback_text": fallback,
                    "polish_input": polish_input,
                    "asr_model": "parakeet-v3", "asr_ms": 480, "vocab_ms": 1,
                    "audio_seconds": 2.5,
                }) and record:
                    self.history.add_variant(record["id"], KIND_RAW, self.raw_text, model="parakeet-v3")
                    self.history.set_state(record["id"], "raw_ready", asr_model="parakeet-v3")
            elif job.stage == "polish_local":
                time.sleep(self.polish_delay)
                payload = json.loads(job.input_ref)
                self.seen_polish_input = payload["text"]
                if self.polish_fails:
                    self.queue.fail(job.job_id, "polish_failed")
                    continue
                polished = payload["text"] if self.polish_echoes else "Sounds good, see you at seven."
                polished = apply_snippets(
                    polished, load_snippets(self.db, payload.get("profile_id", "general"))
                )
                if self.queue.succeed(job.job_id, {"text": polished, "polish_model": "qwen-short"}):
                    self.history.add_variant(payload["dictation_id"], KIND_LOCAL, polished,
                                             model="qwen-short")
                    self.polished_at = time.monotonic()


@pytest.fixture
def api(tmp_path):
    app = create_app(data_dir=tmp_path / "data", start_consumer=False)
    stubs: list[StubConsumer] = []

    def start(**kwargs) -> StubConsumer:
        stub = StubConsumer(app.state.queue, app.state.history, app.state.db, **kwargs)
        stub.start()
        stubs.append(stub)
        return stub

    with TestClient(app) as client:
        client.start_stub = start  # type: ignore[attr-defined]
        client.app_state = app.state  # type: ignore[attr-defined]
        yield client
    for stub in stubs:
        stub.stop_flag.set()


def post_dictate(client, **extra):
    request_id = extra.pop("request_id", str(uuid.uuid4()))
    data = {"request_id": request_id, "source": "mac", **extra}
    return client.post("/api/dictate", files={"audio": ("a.wav", WAV, "audio/wav")}, data=data)


# -- the 200 body -----------------------------------------------------------

def test_ok_response_matches_the_golden_fixture_shape(api):
    api.start_stub()
    response = post_dictate(api)
    assert response.status_code == 200
    body = response.json()

    golden = json.loads((CONTRACT_FIXTURES / "dictate_response_ok.json").read_text())
    assert set(body) == set(golden), "response fields drifted from the frozen contract"
    assert set(body["timings_ms"]) == set(golden["timings_ms"])
    assert body["polished"] is True
    assert body["polish_skipped_reason"] is None
    assert body["asr_model"] == "parakeet-v3"
    assert body["polish_model"] == "qwen-short"
    assert body["text"] == "Sounds good, see you at seven."
    assert body["raw_text"] == "sounds good see you at seven"
    assert isinstance(body["history_id"], int)


def test_fallback_response_matches_the_golden_fixture_shape(api):
    api.start_stub(polish_delay=1.0)
    response = post_dictate(api, polish_deadline_ms="200")
    body = response.json()

    golden = json.loads((CONTRACT_FIXTURES / "dictate_response_fallback.json").read_text())
    assert set(body) == set(golden)
    assert body["polished"] is False
    assert body["polish_skipped_reason"] == "deadline"
    assert body["polish_model"] is None


# -- the deadline valve -----------------------------------------------------

def test_slow_polish_returns_the_fallback_within_the_deadline(api):
    api.start_stub(polish_delay=2.0)
    started = time.monotonic()
    body = post_dictate(api, polish_deadline_ms="300").json()
    elapsed = time.monotonic() - started

    assert body["polished"] is False and body["polish_skipped_reason"] == "deadline"
    assert body["text"] == "sounds good see you at seven", "fallback must be the vocab-corrected raw"
    assert elapsed < 1.5, f"the valve did not release on time ({elapsed:.2f}s)"


def test_the_missed_polish_still_lands_in_history_and_never_rewrites_what_was_pasted(api):
    stub = api.start_stub(polish_delay=0.4)
    body = post_dictate(api, polish_deadline_ms="100").json()
    delivered = body["text"]
    assert body["polished"] is False

    deadline = time.monotonic() + 5
    while stub.polished_at is None and time.monotonic() < deadline:
        time.sleep(0.02)
    assert stub.polished_at is not None, "the polish job must keep running after the valve releases"

    state = api.get(f"/api/dictations/{body['request_id']}").json()
    kinds = {v["kind"]: v["text"] for v in state["variants"]}
    assert kinds["local_polished"] == "Sounds good, see you at seven."
    assert kinds["raw"] == "sounds good see you at seven"
    # The contract's hard rule: what was pasted is never auto-replaced.
    record = api.app_state.history.by_request(body["request_id"])
    assert record["delivered_text"] == delivered


def test_deadline_zero_waits_for_the_polish(api):
    api.start_stub(polish_delay=0.3)
    body = post_dictate(api, polish_deadline_ms="0").json()
    assert body["polished"] is True


def test_polish_off_skips_without_waiting(api):
    api.start_stub(polish_delay=5.0)
    started = time.monotonic()
    body = post_dictate(api, polish="off").json()
    assert body["polish_skipped_reason"] == "disabled"
    assert time.monotonic() - started < 1.0


def test_very_short_dictation_skips_polish_as_too_short(api):
    api.start_stub(raw_text="Sounds good.")
    body = post_dictate(api).json()
    assert body["polish_skipped_reason"] == "too_short"
    assert body["text"] == "Sounds good."


def test_a_failed_polish_reports_worker_error_and_still_delivers_text(api):
    api.start_stub(polish_fails=True)
    body = post_dictate(api).json()
    assert body["polished"] is False
    assert body["polish_skipped_reason"] == "worker_error"
    assert body["text"] == "sounds good see you at seven"


def test_polish_disabled_in_settings_is_honoured(api):
    api.start_stub()
    api.put("/api/settings", json={"polish_enabled": False})
    body = post_dictate(api).json()
    assert body["polish_skipped_reason"] == "disabled"


# -- errors -----------------------------------------------------------------

def test_error_body_matches_the_golden_fixture_shape(api):
    response = post_dictate(api, request_id="not-a-uuid")
    assert response.status_code == 400
    body = response.json()
    golden = json.loads((CONTRACT_FIXTURES / "dictate_response_error.json").read_text())
    assert set(body) == set(golden)
    assert set(body["error"]) == set(golden["error"])
    assert body["error"]["code"] == "invalid_request"


@pytest.mark.parametrize(
    "field,value,code",
    [
        ("source", "telepathy", "invalid_request"),
        ("polish", "maybe", "invalid_request"),
        ("polish_deadline_ms", "soon", "invalid_request"),
    ],
)
def test_bad_fields_are_rejected_with_contract_errors(api, field, value, code):
    body = post_dictate(api, **{field: value}).json()
    assert body["error"]["code"] == code


def test_missing_audio_is_invalid_request(api):
    response = api.post("/api/dictate", data={"request_id": str(uuid.uuid4()), "source": "mac"})
    assert response.json()["error"]["code"] == "invalid_request"


def test_empty_audio_is_audio_corrupt(api):
    response = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", b"", "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac"},
    )
    assert response.json()["error"]["code"] == "audio_corrupt"


def test_unknown_dictation_is_not_found(api):
    response = api.get(f"/api/dictations/{uuid.uuid4()}")
    assert response.status_code == 404
    assert response.json()["error"]["code"] == "not_found"


def test_every_error_code_in_the_catalog_renders_a_complete_body():
    from app.errors import CATALOG, PFError

    for code in CATALOG:
        body = PFError(code, request_id="abc").body()["error"]
        assert set(body) == {"code", "message", "request_id", "retryable", "user_action"}
        assert body["message"] and body["user_action"], f"{code} has an empty message"


def test_an_unknown_error_code_is_a_programming_error_not_a_response():
    from app.errors import PFError

    with pytest.raises(ValueError):
        PFError("something_new")


# -- idempotency ------------------------------------------------------------

def test_same_request_id_and_same_audio_returns_the_original_state(api):
    api.start_stub()
    request_id = str(uuid.uuid4())
    first = post_dictate(api, request_id=request_id).json()
    second = post_dictate(api, request_id=request_id).json()
    assert second["history_id"] == first["history_id"]
    assert second["text"] == first["text"]


def test_same_request_id_with_different_audio_is_a_conflict(api):
    api.start_stub()
    request_id = str(uuid.uuid4())
    post_dictate(api, request_id=request_id)
    response = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV + b"different", "audio/wav")},
        data={"request_id": request_id, "source": "mac"},
    )
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "request_conflict"


# -- auth (the Phase 2 door, closed correctly in Phase 1) -------------------

def test_loopback_requests_need_no_token(api):
    assert api.get("/api/settings").status_code == 200


def test_a_forwarded_request_without_a_token_is_unauthorized(api):
    response = api.get("/api/settings", headers={"X-Forwarded-For": "100.64.0.2"})
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "unauthorized"


def test_a_forwarded_request_with_an_unknown_token_is_unauthorized(api):
    response = api.get(
        "/api/settings",
        headers={"X-Forwarded-For": "100.64.0.2", "X-Device-Token": "guessed"},
    )
    assert response.status_code == 401


def test_a_forwarded_request_with_a_paired_token_is_allowed(api):
    import hashlib

    token = "a-real-paired-token"
    with api.app_state.db.write() as conn:
        conn.execute(
            "INSERT INTO devices(name, token_hash, created_at) VALUES (?, ?, ?)",
            ("iPhone", hashlib.sha256(token.encode()).hexdigest(), time.time()),
        )
    response = api.get(
        "/api/settings",
        headers={"X-Forwarded-For": "100.64.0.2", "X-Device-Token": token},
    )
    assert response.status_code == 200


# -- history / settings / vocabulary ---------------------------------------

def test_history_lists_the_dictation_with_its_variants(api):
    api.start_stub()
    post_dictate(api)
    items = api.get("/api/history").json()["items"]
    assert len(items) == 1
    assert {v["kind"] for v in items[0]["variants"]} == {"raw", "local_polished"}


def test_last_dictation_backs_the_paste_last_hotkey(api):
    api.start_stub()
    body = post_dictate(api).json()
    last = api.get("/api/history/last").json()
    assert last["text"] == body["text"] and last["history_id"] == body["history_id"]


def test_last_dictation_is_not_found_before_anything_is_dictated(api):
    assert api.get("/api/history/last").status_code == 404


def test_history_delete_removes_the_row(api):
    api.start_stub()
    body = post_dictate(api).json()
    assert api.delete(f"/api/history/{body['history_id']}").status_code == 200
    assert api.get("/api/history").json()["items"] == []


def test_settings_round_trip_and_reject_unknown_keys(api):
    assert api.get("/api/settings").json()["polish_deadline_ms"] == 2500
    assert api.put("/api/settings", json={"polish_deadline_ms": 1800}).json()["polish_deadline_ms"] == 1800
    assert api.put("/api/settings", json={"turbo_mode": True}).status_code == 400


def test_settings_reject_an_unpinned_model_key(api):
    response = api.put("/api/settings", json={"asr_primary": "whisper-tiny"})
    assert response.status_code == 400
    assert "Unknown model key" in response.json()["error"]["message"]


def test_vocabulary_crud_and_its_effect_on_the_fallback(api):
    api.start_stub(raw_text="I emailed the optimal medicine billing team today")
    api.post("/api/vocabulary", json={"wrong": "optimal medicine", "correct": "OptimuMedicine"})
    body = post_dictate(api, polish="off").json()
    assert "OptimuMedicine" in body["text"]

    entry = api.get("/api/vocabulary").json()["items"][0]
    assert api.delete(f"/api/vocabulary/{entry['id']}").status_code == 200
    assert api.get("/api/vocabulary").json()["items"] == []


def test_vocabulary_rejects_a_blank_pair(api):
    assert api.post("/api/vocabulary", json={"wrong": "", "correct": "x"}).status_code == 400


# -- cancel -----------------------------------------------------------------

def test_cancel_marks_an_in_flight_dictation_cancelled(api):
    """Cancel applies to a dictation still being worked on — no stub consumer runs here,
    so this one never gets past 'queued'."""
    request_id = str(uuid.uuid4())
    api.app_state.history.create(
        request_id=request_id, source="mac", profile_id="general",
        audio_sha256="x", audio_path=None, audio_seconds=1.0,
    )
    api.app_state.queue.submit(
        request_id=request_id, stage="asr", priority=10, input_ref="/tmp/a.wav"
    )
    assert api.post(f"/api/dictations/{request_id}/cancel").status_code == 200
    assert api.get(f"/api/dictations/{request_id}").json()["state"] == "cancelled"


def test_cancel_does_not_rewrite_a_dictation_that_already_delivered(api):
    """Pinning the review finding: history must not claim a delivered dictation was
    cancelled just because a late cancel arrived."""
    api.start_stub()
    body = post_dictate(api).json()
    assert api.post(f"/api/dictations/{body['request_id']}/cancel").status_code == 200
    state = api.get(f"/api/dictations/{body['request_id']}").json()
    assert state["state"] != "cancelled"
    assert state["text"] == body["text"]


# -- health -----------------------------------------------------------------

def test_health_reports_pins_ffmpeg_and_queue_depth(api):
    body = api.get("/api/health").json()
    assert set(body) >= {"ok", "uptime_s", "ffmpeg", "models", "queue", "consumer", "settings"}
    assert "parakeet-v3" in body["models"]
    assert body["models"]["parakeet-v3"]["revision"], "health must publish the pinned revision"
    assert "depth" in body["queue"]
