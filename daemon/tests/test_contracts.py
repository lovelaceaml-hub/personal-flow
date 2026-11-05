"""The Python half of the cross-language contract check.

PLAN.md: "`test_contracts.py` validating pydantic AND Swift `ContractDecodingTests`
against the same `contracts/fixtures/*.json`". The Swift half lives in
shared/PersonalFlowContracts and mac-app; this half proves the daemon's own view of the
same files. If a fixture changes, both halves must be updated in the same commit — that
is the whole point of having one canon.
"""

from __future__ import annotations

import json

import pytest
from conftest import CONTRACT_FIXTURES
from pydantic import BaseModel, ConfigDict, ValidationError

from app.errors import CATALOG


class TimingsMs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    queue_wait: int
    asr: int
    vocab: int
    polish: int
    total: int


class DictateResponse(BaseModel):
    model_config = ConfigDict(extra="forbid")
    request_id: str
    text: str
    raw_text: str
    polished: bool
    polish_skipped_reason: str | None
    asr_model: str
    polish_model: str | None
    timings_ms: TimingsMs
    history_id: int


class ErrorDetail(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str
    message: str
    request_id: str | None
    retryable: bool
    user_action: str


class ErrorResponse(BaseModel):
    model_config = ConfigDict(extra="forbid")
    error: ErrorDetail


VALID_SKIP_REASONS = {None, "deadline", "disabled", "too_short", "worker_error"}


def load(name: str) -> dict:
    return json.loads((CONTRACT_FIXTURES / name).read_text())


@pytest.mark.parametrize("name", ["dictate_response_ok.json", "dictate_response_fallback.json"])
def test_dictate_fixtures_validate(name):
    response = DictateResponse.model_validate(load(name))
    assert response.polish_skipped_reason in VALID_SKIP_REASONS
    # The two must agree: a skipped polish has no polish model, and vice versa.
    assert (response.polish_model is None) == (not response.polished)


def test_error_fixture_validates_and_its_code_is_in_the_catalog():
    error = ErrorResponse.model_validate(load("dictate_response_error.json")).error
    assert error.code in CATALOG
    status, message, retryable, action = CATALOG[error.code]
    assert error.retryable == retryable
    assert error.message == message
    assert error.user_action == action


def test_an_extra_field_in_a_response_is_a_contract_break():
    payload = load("dictate_response_ok.json") | {"confidence": 0.9}
    with pytest.raises(ValidationError):
        DictateResponse.model_validate(payload)


def test_a_missing_field_is_a_contract_break():
    payload = load("dictate_response_ok.json")
    payload.pop("raw_text")
    with pytest.raises(ValidationError):
        DictateResponse.model_validate(payload)


def test_the_appgroup_envelope_fixture_still_has_the_shape_swift_expects():
    """Not the daemon's protocol, but it is in the same frozen canon, and Phase 2/3 read
    it from Python too. A silent rename here would break the keyboard."""
    envelope = load("appgroup_envelope.json")
    assert set(envelope) >= {
        "version", "kind", "envelope_id", "revision", "created_at", "expires_at", "owner", "payload"
    }
    assert set(envelope["owner"]) == {"keyboard_instance_id", "generation"}
    assert envelope["kind"] in {"command", "host_state", "result", "ack"}


def test_settings_defaults_match_the_contract_list():
    from app.db import DEFAULT_SETTINGS

    # docs/CONTRACTS.md "Settings keys" — the exact set, so an accidental addition or
    # removal is caught here rather than by a confused client.
    expected = {
        "schema_version", "polish_enabled", "polish_deadline_ms", "polish_tier_threshold_chars",
        "polish_max_tokens_short", "polish_max_tokens_long", "asr_primary", "asr_fallback",
        "polish_short", "polish_long", "idle_unload_seconds", "history_enabled",
        "history_retention", "max_audio_seconds", "failed_audio_ttl_hours", "hotkey",
        "profile_default",
        # Phase 4, Command Mode (additive).
        "command_max_selection_chars", "command_max_tokens",
    }
    assert set(DEFAULT_SETTINGS) == expected
    assert DEFAULT_SETTINGS["polish_deadline_ms"] == 2500
    assert DEFAULT_SETTINGS["history_retention"] == "30d"


def test_model_keys_named_in_settings_are_all_pinned_in_code():
    from app.db import DEFAULT_SETTINGS
    from app.models import MODELS

    for key in ("asr_primary", "asr_fallback", "polish_short", "polish_long"):
        assert DEFAULT_SETTINGS[key] in MODELS, f"{key} names an unpinned model"
    # Pins are 40-character git SHAs, never a branch name like "main".
    for name, (repo, revision) in MODELS.items():
        assert len(revision) == 40 and revision.isalnum(), f"{name} is not pinned to a revision"


def test_queue_priorities_match_the_contract():
    from app.queue import PRIORITY_BY_SOURCE, PRIORITY_REPOLISH

    assert PRIORITY_BY_SOURCE["mac"] == 10
    assert PRIORITY_BY_SOURCE["iphone_keyboard"] == 10
    assert PRIORITY_BY_SOURCE["web"] == 20
    assert PRIORITY_REPOLISH == 80
