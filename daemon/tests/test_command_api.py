"""`POST /api/command` — Phase 4 Command Mode, against a STUB consumer.

No MLX and no audio decoding: a stub thread claims the `asr` and `command` jobs and
produces canned answers, which is what makes the ordering guarantees testable in
milliseconds.

The guarantee these tests exist for is the plan's risk-register row *"Command Mode destroys
a selection"*. In order:

- the original selection reaches history BEFORE the model is asked anything, proven by
  making the model fail and finding the selection there anyway;
- a rewrite the guards refuse is answered `command_rejected` and delivers nothing;
- a replay of the same request id returns the original answer instead of running again.
"""

from __future__ import annotations

import json
import threading
import time
import uuid

import pytest
from fastapi.testclient import TestClient

from app.api import create_app
from app.history import (
    KIND_COMMAND_REJECTED,
    KIND_COMMAND_RESULT,
    KIND_COMMAND_SELECTION,
    KIND_COMMAND_SPEC,
    KIND_RAW,
)

WAV = b"RIFF$\x00\x00\x00WAVEfmt " + b"\x00" * 32  # never decoded — the stub short-circuits ASR

SELECTION = (
    "we need to reschedule the meeting because half the team is out on friday "
    "and the room is double booked anyway"
)
REWRITTEN = (
    "We need to reschedule the meeting: half the team is away on Friday, and the room is "
    "double booked in any case."
)


class StubConsumer(threading.Thread):
    """Same queue contract as the real consumer, canned answers.

    `command_answer` is what the "model" returns; `command_fails` makes the stage fail
    outright, which is how the "selection is stored first" test gets a failure it can look
    behind.
    """

    def __init__(self, queue, history, db, *, instruction="make this more formal",
                 command_answer=REWRITTEN, command_fails=False, rejected=None, delay=0.0):
        super().__init__(daemon=True)
        self.queue = queue
        self.history = history
        self.db = db
        self.instruction = instruction
        self.command_answer = command_answer
        self.command_fails = command_fails
        self.rejected = rejected
        self.delay = delay
        self.stop_flag = threading.Event()
        #: Exactly what the command stage was handed, so tests can assert on the payload.
        self.seen_command_payload: dict | None = None

    def run(self) -> None:
        from app.consumer import load_vocabulary
        from app.vocab import deterministic_pass

        while not self.stop_flag.is_set():
            job = self.queue.next()
            if job is None:
                self.queue.wait_for_work(0.02)
                continue
            if job.stage == "asr":
                record = self.history.by_request(job.request_id)
                profile = record["profile_id"] if record else "general"
                pairs = load_vocabulary(self.db, profile)
                polish_input = deterministic_pass(self.instruction, pairs)
                if self.queue.succeed(job.job_id, {
                    "raw_text": self.instruction, "fallback_text": polish_input,
                    "polish_input": polish_input, "asr_model": "parakeet-v3",
                    "asr_ms": 310, "vocab_ms": 1, "audio_seconds": 1.4,
                }) and record:
                    self.history.add_variant(
                        record["id"], KIND_RAW, self.instruction, model="parakeet-v3"
                    )
                    self.history.set_state(record["id"], "raw_ready", asr_model="parakeet-v3")
            elif job.stage == "command":
                time.sleep(self.delay)
                payload = json.loads(job.input_ref)
                self.seen_command_payload = payload
                if self.command_fails:
                    self.queue.fail(job.job_id, "worker_crashed", retry=False)
                    self.history.set_state(
                        payload["dictation_id"], "failed", error_code="worker_crashed"
                    )
                    continue
                if self.rejected:
                    if self.queue.succeed(job.job_id, {
                        "rejected": self.rejected, "message": "refused for the test",
                        "text": None, "model": "qwen-long", "command_ms": 5,
                    }):
                        self.history.add_variant(
                            payload["dictation_id"], KIND_COMMAND_REJECTED,
                            self.command_answer, model="qwen-long",
                        )
                        self.history.set_state(
                            payload["dictation_id"], "failed", error_code="command_rejected"
                        )
                    continue
                if self.queue.succeed(job.job_id, {
                    "rejected": None, "text": self.command_answer,
                    "unchanged": self.command_answer.strip() == payload["selection"].strip(),
                    "model": "qwen-long", "command_ms": 640,
                }):
                    self.history.add_variant(
                        payload["dictation_id"], KIND_COMMAND_RESULT,
                        self.command_answer, model="qwen-long",
                    )
                    self.history.set_state(
                        payload["dictation_id"], "done", polish_model="qwen-long"
                    )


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


def post_command(client, *, audio=WAV, request_id=None, **extra):
    data = {"request_id": request_id or str(uuid.uuid4()), "source": "mac",
            "selection_text": SELECTION, **extra}
    files = {"instruction_audio": ("i.wav", audio, "audio/wav")} if audio else None
    return client.post("/api/command", files=files, data=data)


def variants_of(api, history_id):
    return {v["kind"]: v["text"] for v in api.app_state.history.variants(history_id)}


# -- the happy path ---------------------------------------------------------

def test_a_spoken_instruction_rewrites_the_selection(api):
    api.start_stub()
    response = post_command(api)
    assert response.status_code == 200
    body = response.json()

    assert body["rewritten_text"] == REWRITTEN
    assert body["instruction_text"] == "make this more formal"
    assert body["unchanged"] is False
    assert body["model"] == "qwen-long"
    assert body["command"] == {"slug": "adhoc", "name": "Spoken instruction"}
    assert set(body["timings_ms"]) == {"queue_wait", "asr", "vocab", "command", "total"}
    assert body["timings_ms"]["command"] == 640
    assert isinstance(body["history_id"], int)


def test_a_typed_instruction_skips_transcription_entirely(api):
    api.start_stub()
    response = post_command(api, audio=None, instruction_text="  tighten this up  ")
    assert response.status_code == 200
    body = response.json()
    assert body["instruction_text"] == "tighten this up"
    assert body["timings_ms"]["asr"] == 0
    # History still records what was asked for. Without this a typed command showed a
    # rewrite with no visible instruction beside it.
    assert variants_of(api, body["history_id"])[KIND_RAW] == "tighten this up"


def test_the_command_record_carries_the_selection_the_instruction_and_the_rewrite(api):
    api.start_stub()
    body = post_command(api).json()
    record = api.app_state.history.by_id(body["history_id"])

    assert record["kind"] == "command"
    assert record["delivered_text"] == REWRITTEN
    variants = variants_of(api, body["history_id"])
    assert variants[KIND_COMMAND_SELECTION] == SELECTION
    assert variants[KIND_RAW] == "make this more formal"
    assert variants[KIND_COMMAND_RESULT] == REWRITTEN
    # Which command ran is stored too, so a replay reads it rather than assuming.
    assert json.loads(variants[KIND_COMMAND_SPEC])["slug"] == "adhoc"
    assert set(variants) == {
        KIND_COMMAND_SELECTION, KIND_RAW, KIND_COMMAND_RESULT, KIND_COMMAND_SPEC
    }


def test_a_rewrite_identical_to_the_selection_is_flagged_rather_than_hidden(api):
    api.start_stub(command_answer=SELECTION)
    body = post_command(api).json()
    assert body["unchanged"] is True
    assert body["rewritten_text"] == SELECTION


def test_the_instruction_reaches_the_model_with_his_spellings_applied(api):
    api.app_state.db.conn.execute(
        "INSERT INTO vocabulary(wrong, correct, profile_id, enabled, created_at) "
        "VALUES ('optimal medicine', 'OptimuMedicine', 'general', 1, 0)"
    )
    stub = api.start_stub(instruction="make this sound like an optimal medicine memo")
    body = post_command(api).json()
    assert "OptimuMedicine" in body["instruction_text"]
    assert "OptimuMedicine" in stub.seen_command_payload["instruction"]


def test_the_command_job_carries_the_spec_and_the_selection(api):
    stub = api.start_stub()
    post_command(api)
    payload = stub.seen_command_payload
    assert payload["selection"] == SELECTION
    assert payload["slug"] == "adhoc"
    assert payload["guard_key"] == "rewrite"
    assert payload["max_new_tokens"] == 1200


# -- the selection is never at risk -----------------------------------------

def test_the_selection_is_in_history_even_when_the_rewrite_never_happens(api):
    """The risk-register promise, proven the only way that means anything: break the model
    and go looking for his text afterwards."""
    api.start_stub(command_fails=True)
    response = post_command(api)
    assert response.status_code == 500

    row = api.app_state.db.conn.execute(
        "SELECT id, state FROM dictations WHERE kind = 'command'"
    ).fetchone()
    assert row["state"] == "failed"
    assert variants_of(api, row["id"])[KIND_COMMAND_SELECTION] == SELECTION


def test_a_refused_rewrite_answers_command_rejected_and_delivers_nothing(api):
    api.start_stub(rejected="too_short", command_answer="Reschedule it.")
    response = post_command(api)
    assert response.status_code == 409
    body = response.json()
    assert body["error"]["code"] == "command_rejected"
    assert body["error"]["retryable"] is True
    assert body["error"]["message"] == "refused for the test"

    row = api.app_state.db.conn.execute(
        "SELECT id, delivered_text, error_code FROM dictations WHERE kind = 'command'"
    ).fetchone()
    assert row["delivered_text"] is None
    assert row["error_code"] == "command_rejected"
    # The refused text is kept so he can see what it tried — but it was never delivered.
    assert variants_of(api, row["id"])[KIND_COMMAND_REJECTED] == "Reschedule it."


def test_a_replayed_refusal_is_refused_again_rather_than_answered(api):
    api.start_stub(rejected="too_long")
    request_id = str(uuid.uuid4())
    assert post_command(api, request_id=request_id).status_code == 409
    again = post_command(api, request_id=request_id)
    assert again.status_code == 409
    assert again.json()["error"]["code"] == "command_rejected"


# -- validation -------------------------------------------------------------

def test_no_selection_is_its_own_error_not_a_generic_one(api):
    response = post_command(api, selection_text="   ")
    assert response.status_code == 400
    assert response.json()["error"]["code"] == "no_selection"


def test_a_selection_beyond_the_cap_says_the_number_and_the_limit(api):
    api.app_state.settings.set("command_max_selection_chars", 100)
    response = post_command(api, selection_text="x" * 101)
    assert response.status_code == 400
    body = response.json()["error"]
    assert body["code"] == "invalid_request"
    assert "101" in body["message"] and "100" in body["message"]


def test_both_instruction_forms_at_once_is_refused(api):
    response = post_command(api, instruction_text="do the thing")
    assert response.status_code == 400
    assert "exactly one" in response.json()["error"]["message"]


def test_neither_instruction_form_is_refused(api):
    response = post_command(api, audio=None)
    assert response.status_code == 400
    assert "exactly one" in response.json()["error"]["message"]


def test_an_empty_transcription_does_not_run_a_command(api):
    """He held the key and said nothing. Nothing is rewritten and he is told why."""
    stub = api.start_stub(instruction="   ")
    response = post_command(api)
    assert response.status_code == 400
    assert "didn't catch an instruction" in response.json()["error"]["message"]
    assert stub.seen_command_payload is None


def test_a_bad_request_id_is_rejected_before_anything_is_written(api):
    response = api.post(
        "/api/command",
        files={"instruction_audio": ("i.wav", WAV, "audio/wav")},
        data={"request_id": "not-a-uuid", "source": "mac", "selection_text": SELECTION},
    )
    assert response.status_code == 400
    assert api.app_state.db.conn.execute("SELECT COUNT(*) c FROM dictations").fetchone()["c"] == 0


def test_an_unknown_source_is_refused(api):
    response = post_command(api, source="telepathy")
    assert response.status_code == 400
    assert response.json()["error"]["code"] == "invalid_request"


# -- idempotency ------------------------------------------------------------

def test_the_same_request_id_and_audio_returns_the_first_answer_without_rerunning(api):
    stub = api.start_stub()
    request_id = str(uuid.uuid4())
    first = post_command(api, request_id=request_id).json()

    stub.command_answer = "a completely different rewrite that must never be returned"
    second = post_command(api, request_id=request_id)
    assert second.status_code == 200
    assert second.json()["rewritten_text"] == first["rewritten_text"]
    assert second.json()["history_id"] == first["history_id"]


def test_the_same_request_id_with_different_audio_is_a_conflict(api):
    api.start_stub()
    request_id = str(uuid.uuid4())
    post_command(api, request_id=request_id)
    clash = post_command(api, request_id=request_id, audio=WAV + b"\x01\x02")
    assert clash.status_code == 409
    assert clash.json()["error"]["code"] == "request_conflict"


def test_a_command_id_cannot_collide_with_a_dictation_id(api):
    """Two different routes writing the same table need one namespace, not two."""
    api.start_stub()
    request_id = str(uuid.uuid4())
    dictated = api.post(
        "/api/dictate", files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": request_id, "source": "mac", "polish": "off"},
    )
    assert dictated.status_code == 200
    clash = post_command(api, request_id=request_id)
    assert clash.status_code == 409
    assert clash.json()["error"]["code"] == "request_conflict"


# -- history and privacy ----------------------------------------------------

def test_history_off_leaves_no_trace_of_a_command(api):
    api.start_stub()
    api.app_state.settings.set("history_enabled", False)
    body = post_command(api).json()

    assert body["rewritten_text"] == REWRITTEN  # he still gets his rewrite
    assert body["history_id"] is None
    counts = api.app_state.db.conn
    assert counts.execute("SELECT COUNT(*) c FROM dictations").fetchone()["c"] == 0
    assert counts.execute("SELECT COUNT(*) c FROM variants").fetchone()["c"] == 0
    assert counts.execute("SELECT COUNT(*) c FROM jobs").fetchone()["c"] == 0


def test_paste_last_never_offers_a_command_result(api):
    """`/api/history/last` means "the last thing you DICTATED". A rewrite is already
    sitting in the document it replaced."""
    api.start_stub()
    api.post("/api/dictate", files={"audio": ("a.wav", WAV, "audio/wav")},
             data={"request_id": str(uuid.uuid4()), "source": "mac", "polish": "off"})
    post_command(api)

    last = api.get("/api/history/last").json()
    assert last["text"] != REWRITTEN


def test_deleting_a_command_takes_the_selection_and_the_job_row_with_it(api):
    api.start_stub()
    body = post_command(api).json()
    assert api.delete(f"/api/history/{body['history_id']}").status_code == 200

    conn = api.app_state.db.conn
    assert conn.execute("SELECT COUNT(*) c FROM variants").fetchone()["c"] == 0
    rows = conn.execute("SELECT input_ref FROM jobs").fetchall()
    assert not any(SELECTION in row["input_ref"] for row in rows)


def test_the_state_route_reports_the_rewrite_not_the_instruction(api):
    api.start_stub()
    body = post_command(api).json()
    state = api.get(f"/api/dictations/{body['request_id']}").json()
    assert state["text"] == REWRITTEN
    assert state["raw_text"] == "make this more formal"


# -- auth -------------------------------------------------------------------

def test_command_is_token_gated_off_machine(api):
    api.start_stub()
    response = api.post(
        "/api/command",
        files={"instruction_audio": ("i.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "selection_text": SELECTION},
        headers={"X-Forwarded-For": "100.64.0.9"},
    )
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "unauthorized"


# -- history-off must hold on the failure paths too -------------------------

def test_history_off_leaves_no_trace_when_the_rewrite_is_REFUSED(api):
    """The success path always cleaned up; the refusal path kept everything — his
    selection, the instruction, the refused rewrite, and the job row that carries the
    selection inline (found by review, 2026-08-06)."""
    api.start_stub(rejected="too_short", command_answer="Reschedule it.")
    api.app_state.settings.set("history_enabled", False)
    assert post_command(api).status_code == 409

    conn = api.app_state.db.conn
    assert conn.execute("SELECT COUNT(*) c FROM dictations").fetchone()["c"] == 0
    assert conn.execute("SELECT COUNT(*) c FROM variants").fetchone()["c"] == 0
    assert conn.execute("SELECT COUNT(*) c FROM jobs").fetchone()["c"] == 0


def test_history_off_leaves_no_trace_when_the_command_stage_FAILS(api):
    api.start_stub(command_fails=True)
    api.app_state.settings.set("history_enabled", False)
    assert post_command(api).status_code == 500

    conn = api.app_state.db.conn
    assert conn.execute("SELECT COUNT(*) c FROM dictations").fetchone()["c"] == 0
    assert conn.execute("SELECT COUNT(*) c FROM variants").fetchone()["c"] == 0


def test_history_off_leaves_no_trace_when_the_instruction_was_inaudible(api):
    api.start_stub(instruction="   ")
    api.app_state.settings.set("history_enabled", False)
    assert post_command(api).status_code == 400
    assert api.app_state.db.conn.execute(
        "SELECT COUNT(*) c FROM dictations"
    ).fetchone()["c"] == 0


def test_with_history_on_a_refusal_still_keeps_the_record(api):
    """The other half of the same rule: history-ON must not lose the evidence."""
    api.start_stub(rejected="too_short", command_answer="Reschedule it.")
    assert post_command(api).status_code == 409
    row = api.app_state.db.conn.execute(
        "SELECT id FROM dictations WHERE kind = 'command'"
    ).fetchone()
    assert variants_of(api, row["id"])[KIND_COMMAND_SELECTION] == SELECTION


# -- identity of a replayed command -----------------------------------------

def test_the_same_id_with_a_DIFFERENT_selection_is_a_conflict(api):
    """The selection is half the request. Hashing only the instruction meant the same id
    about a different piece of text handed back the first rewrite."""
    api.start_stub()
    request_id = str(uuid.uuid4())
    assert post_command(api, request_id=request_id).status_code == 200
    clash = post_command(
        api, request_id=request_id, selection_text="something else entirely, and longer"
    )
    assert clash.status_code == 409
    assert clash.json()["error"]["code"] == "request_conflict"


def test_a_replayed_unchanged_command_still_reports_unchanged(api):
    """It used to hard-code `false`, so a replay told the Mac to paste text over itself —
    the one thing the fresh path deliberately refuses to do."""
    api.start_stub(command_answer=SELECTION)
    request_id = str(uuid.uuid4())
    assert post_command(api, request_id=request_id).json()["unchanged"] is True
    assert post_command(api, request_id=request_id).json()["unchanged"] is True


def test_which_command_ran_is_stored_and_read_back_rather_than_assumed(api):
    """The B3 seam: a replayed SAVED command must not call itself "Spoken instruction"."""
    api.start_stub()
    request_id = str(uuid.uuid4())
    body = post_command(api, request_id=request_id).json()
    assert json.loads(
        variants_of(api, body["history_id"])[KIND_COMMAND_SPEC]
    ) == {"slug": "adhoc", "name": "Spoken instruction"}

    # Rewrite the stored identity as a saved command would, and the replay must follow it.
    api.app_state.db.conn.execute(
        "UPDATE variants SET text = ? WHERE dictation_id = ? AND kind = ?",
        (json.dumps({"slug": "prompt-engineer", "name": "Prompt Engineer"}),
         body["history_id"], KIND_COMMAND_SPEC),
    )
    replay = post_command(api, request_id=request_id).json()
    assert replay["command"] == {"slug": "prompt-engineer", "name": "Prompt Engineer"}


# -- re-polish is for dictations -------------------------------------------

def test_repolish_refuses_a_command_rather_than_sending_the_instruction_to_claude(api):
    api.start_stub()
    body = post_command(api).json()
    response = api.post("/api/repolish", json={"history_id": body["history_id"],
                                               "engine": "claude"})
    assert response.status_code == 400
    assert "Command Mode" in response.json()["error"]["message"]
