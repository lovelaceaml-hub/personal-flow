"""Polish supervisor + prompt behaviour. No model is loaded anywhere in this file.

The supervisor's whole job is dealing with a worker that misbehaves, so that is what
these tests do: hang it, crash it, feed it garbage, kill -9 it, and switch its model.
PLAN.md calls this out explicitly — "deadline valve vs a stub worker (incl. kill -9
recovery)".
"""

from __future__ import annotations

import os
import signal
import sys
import time
from pathlib import Path

import pytest

from app.errors import PFError
from app.polish import PolishSupervisor
from app.prompts import (
    FEW_SHOT,
    POLISH_MIN_WORDS,
    SYSTEM_PROMPT,
    build_messages,
    clean_model_output,
    should_skip_polish,
)

FAKE = str(Path(__file__).resolve().parent / "fake_worker.py")


def supervisor(mode: str, *, hard_timeout: float = 5.0) -> PolishSupervisor:
    return PolishSupervisor(hard_timeout=hard_timeout, worker_argv=[sys.executable, FAKE, mode])


@pytest.fixture
def sup(request):
    made: list[PolishSupervisor] = []

    def build(mode: str, **kwargs) -> PolishSupervisor:
        instance = supervisor(mode, **kwargs)
        made.append(instance)
        return instance

    yield build
    for instance in made:
        instance.kill()


def polish(instance: PolishSupervisor, text="hello there friend", model_key="qwen-short"):
    return instance.polish(job_id="job-1", text=text, model_key=model_key, max_new_tokens=64)


# -- happy path -------------------------------------------------------------

def test_round_trip_returns_the_workers_text(sup):
    instance = sup("echo")
    assert polish(instance).text == "HELLO THERE FRIEND"
    assert instance.alive() and instance.loaded_key == "qwen-short"


def test_the_worker_process_is_reused_across_requests(sup):
    instance = sup("echo")
    polish(instance)
    first_pid = instance._proc.pid  # noqa: SLF001 — testing process lifecycle is the point
    polish(instance)
    assert instance._proc.pid == first_pid  # noqa: SLF001


# -- misbehaviour: every one of these must end with a dead worker -----------

def test_a_hung_worker_hits_the_hard_timeout_and_is_killed(sup):
    instance = sup("hang", hard_timeout=0.5)
    started = time.monotonic()
    with pytest.raises(PFError) as caught:
        polish(instance)
    assert caught.value.code == "polish_timeout"
    assert time.monotonic() - started < 3
    assert not instance.alive(), "a timed-out worker must be killed — kill == unload"


def test_malformed_output_is_treated_as_a_dead_worker(sup):
    instance = sup("garbage")
    with pytest.raises(PFError) as caught:
        polish(instance)
    assert caught.value.code == "worker_crashed"
    assert not instance.alive()


def test_a_worker_that_exits_mid_request_is_reported_not_hung(sup):
    instance = sup("crash")
    with pytest.raises(PFError) as caught:
        polish(instance)
    assert caught.value.code == "worker_crashed"


def test_an_error_response_becomes_polish_failed_and_kills_the_worker(sup):
    instance = sup("error")
    with pytest.raises(PFError) as caught:
        polish(instance)
    assert caught.value.code == "polish_failed"
    assert not instance.alive()


def test_the_supervisor_recovers_by_starting_a_fresh_worker(sup):
    """After any failure the next request must simply work again."""
    instance = sup("echo")
    polish(instance)
    instance.kill()
    assert not instance.alive()
    assert polish(instance).text == "HELLO THERE FRIEND"
    assert instance.alive()


# -- kill -9 recovery (the named scenario) ---------------------------------

def test_kill_dash_9_of_the_worker_group_is_survived(sup):
    instance = sup("echo")
    polish(instance)
    pid = instance._proc.pid  # noqa: SLF001

    os.killpg(os.getpgid(pid), signal.SIGKILL)
    deadline = time.monotonic() + 5
    while instance.alive() and time.monotonic() < deadline:
        time.sleep(0.02)
    assert not instance.alive()

    # The next request notices the corpse and starts a fresh worker rather than hanging.
    assert polish(instance).text == "HELLO THERE FRIEND"


def test_the_worker_runs_in_its_own_process_group_so_killpg_reaches_it(sup):
    instance = sup("echo")
    polish(instance)
    pid = instance._proc.pid  # noqa: SLF001
    assert os.getpgid(pid) == pid, "the worker must lead its own group (start_new_session)"
    assert os.getpgid(pid) != os.getpgid(os.getpid())


def test_kill_is_idempotent_and_safe_on_a_never_started_supervisor(sup):
    instance = sup("echo")
    instance.kill()
    instance.kill()
    assert not instance.alive()


# -- model switching --------------------------------------------------------

def test_switching_models_kills_the_worker_because_kill_is_the_only_unload(sup):
    instance = sup("echo")
    polish(instance, model_key="qwen-short")
    first_pid = instance._proc.pid  # noqa: SLF001
    polish(instance, model_key="qwen-long")
    assert instance._proc.pid != first_pid  # noqa: SLF001
    assert instance.loaded_key == "qwen-long"


def test_an_unpinned_model_key_is_rejected_before_anything_is_spawned(sup):
    instance = sup("echo")
    with pytest.raises(PFError) as caught:
        polish(instance, model_key="gpt-9")
    assert caught.value.code == "model_missing"
    assert not instance.alive()


def test_the_child_environment_is_deliberately_small(sup):
    instance = sup("echo")
    env = instance._env()  # noqa: SLF001
    assert env["HF_HUB_OFFLINE"] == "1"
    assert "PATH" in env and "PYTHONPATH" in env
    # A stray shell variable must not be able to change how the model loads.
    assert len(env) <= 12


# -- prompt behaviour (deterministic parts only) ---------------------------

def test_short_dictations_skip_polish():
    assert should_skip_polish("Sounds good.") == "too_short"
    assert should_skip_polish("   ") == "too_short"
    assert should_skip_polish("Sounds good, see you at seven.") is None
    assert POLISH_MIN_WORDS == 4


def test_meta_prefixes_never_reach_the_pasteboard():
    for junk in (
        "Here is the cleaned text: Sounds good.",
        "Here's the cleaned up version: Sounds good.",
        "Cleaned text: Sounds good.",
        "Output: Sounds good.",
    ):
        assert clean_model_output(junk, fallback="x") == "Sounds good."


def test_wrapping_quotes_are_stripped_but_inner_quotes_survive():
    assert clean_model_output('"Sounds good."', fallback="x") == "Sounds good."
    assert clean_model_output('“Sounds good.”', fallback="x") == "Sounds good."
    quoted = 'He said "hello" to me.'
    assert clean_model_output(quoted, fallback="x") == quoted


def test_an_empty_model_answer_falls_back_to_the_input():
    assert clean_model_output("", fallback="the raw text") == "the raw text"
    assert clean_model_output("   ", fallback="the raw text") == "the raw text"
    assert clean_model_output("Here is the cleaned text:", fallback="the raw text") == "the raw text"


def test_the_prompt_carries_the_lessons_phase_0a_paid_for():
    assert "self-correction" in SYSTEM_PROMPT.lower()
    assert "numbered list" in SYSTEM_PROMPT.lower()
    assert "line break" in SYSTEM_PROMPT.lower()
    assert "output only the cleaned text" in SYSTEM_PROMPT.lower()
    # The numeric self-correction that beat every model in 0A must be a worked example.
    raw, clean = FEW_SHOT[0]
    assert "no wait" in raw and "no wait" not in clean
    assert "three hundred" in raw and "three hundred" not in clean
    assert "three thousand and fifty" in clean


def test_vocabulary_terms_are_injected_into_the_system_message():
    messages = build_messages("some text", vocabulary_hint="Ahnsahnghong, OptimuMedicine")
    assert messages[0]["role"] == "system"
    assert "Ahnsahnghong" in messages[0]["content"]
    assert messages[-1] == {"role": "user", "content": "some text"}
    # Few-shot pairs sit between the system message and the real request.
    assert len(messages) == 1 + 2 * len(FEW_SHOT) + 1
