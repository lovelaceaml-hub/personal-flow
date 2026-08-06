"""Settings validation and history retention, driven by a fake clock.

Nothing here sleeps. Every retention decision takes `now`, so "31 days later" is a number,
not a wait — which is what makes it safe to assert on Anthony's real 30-day default.
"""

from __future__ import annotations

import pytest

from app.errors import PFError
from app.history import KIND_LOCAL, KIND_RAW, History

DAY = 86400.0
NOW = 1_800_000_000.0


@pytest.fixture
def history(db):
    return History(db)


def make(history: History, *, request_id: str, created_at: float, audio: str | None = None) -> int:
    dictation_id = history.create(
        request_id=request_id, source="mac", profile_id="general",
        audio_sha256="deadbeef", audio_path=audio, audio_seconds=2.0, now=created_at,
    )
    history.add_variant(dictation_id, KIND_RAW, "raw text", model="parakeet-v3", now=created_at)
    return dictation_id


# -- settings validation ----------------------------------------------------

def test_defaults_are_seeded_on_first_open(settings):
    assert settings.get("polish_deadline_ms") == 2500
    assert settings.get("history_retention") == "30d"
    assert settings.get("polish_enabled") is True
    assert settings.get("hotkey") == "right_command"


def test_types_survive_the_round_trip(settings):
    assert settings.set("polish_enabled", False) is False
    assert settings.get("polish_enabled") is False
    assert settings.set("polish_deadline_ms", 1200) == 1200
    assert settings.get("polish_deadline_ms") == 1200


def test_unknown_key_is_rejected(settings):
    with pytest.raises(PFError):
        settings.set("make_it_faster", True)


def test_schema_version_is_not_editable(settings):
    with pytest.raises(PFError):
        settings.set("schema_version", 99)


def test_a_settings_edit_can_never_unpin_a_revision(settings):
    """The whole reason model KEYS are settings and model PINS are code."""
    with pytest.raises(PFError):
        settings.set("asr_primary", "mlx-community/whatever@main")
    assert settings.get("asr_primary") == "parakeet-v3"


@pytest.mark.parametrize("value", [-1, 50, 999_999])
def test_absurd_deadlines_are_rejected(settings, value):
    with pytest.raises(PFError):
        settings.set("polish_deadline_ms", value)


def test_zero_deadline_is_allowed_because_it_means_wait_forever(settings):
    assert settings.set("polish_deadline_ms", 0) == 0


def test_retention_tier_must_be_one_of_the_four(settings):
    for tier in ("7d", "30d", "3m", "forever"):
        assert settings.set("history_retention", tier) == tier
    with pytest.raises(PFError):
        settings.set("history_retention", "1d")


# -- retention --------------------------------------------------------------

def test_thirty_day_default_deletes_older_rows_and_keeps_newer(db, history):
    old = make(history, request_id="old", created_at=NOW - 31 * DAY)
    fresh = make(history, request_id="fresh", created_at=NOW - 29 * DAY)

    result = history.prune(retention="30d", failed_audio_ttl_hours=24, now=NOW)

    assert result["dictations_deleted"] == 1
    assert history.by_id(old) is None
    assert history.by_id(fresh) is not None


def test_variants_go_with_their_dictation(db, history):
    old = make(history, request_id="old", created_at=NOW - 40 * DAY)
    history.add_variant(old, KIND_LOCAL, "polished", model="qwen-short", now=NOW - 40 * DAY)
    history.prune(retention="30d", failed_audio_ttl_hours=24, now=NOW)
    assert db.conn.execute("SELECT COUNT(*) AS n FROM variants").fetchone()["n"] == 0


@pytest.mark.parametrize(
    "tier,age_days,should_survive",
    [("7d", 8, False), ("7d", 6, True), ("30d", 31, False), ("3m", 89, True),
     ("3m", 91, False), ("forever", 3650, True)],
)
def test_every_tier_behaves(history, tier, age_days, should_survive):
    row = make(history, request_id=f"{tier}-{age_days}", created_at=NOW - age_days * DAY)
    history.prune(retention=tier, failed_audio_ttl_hours=24, now=NOW)
    assert (history.by_id(row) is not None) is should_survive


def test_failed_audio_is_dropped_after_its_ttl(tmp_path, history):
    audio = tmp_path / "kept.wav"
    audio.write_bytes(b"RIFF")
    row = make(history, request_id="failed", created_at=NOW - 25 * 3600, audio=str(audio))

    history.prune(retention="forever", failed_audio_ttl_hours=24, now=NOW)

    assert not audio.exists(), "audio past its TTL must be deleted from disk, not just unlinked in the DB"
    assert history.by_id(row)["audio_path"] is None
    assert history.by_id(row) is not None, "the transcript survives; only the audio goes"


def test_fresh_failed_audio_is_kept_for_the_retry(tmp_path, history):
    audio = tmp_path / "recent.wav"
    audio.write_bytes(b"RIFF")
    make(history, request_id="recent", created_at=NOW - 3600, audio=str(audio))
    history.prune(retention="forever", failed_audio_ttl_hours=24, now=NOW)
    assert audio.exists()


def test_successful_transcription_discards_the_audio_immediately(tmp_path, history):
    audio = tmp_path / "done.wav"
    audio.write_bytes(b"RIFF")
    row = make(history, request_id="done", created_at=NOW, audio=str(audio))
    history.discard_audio(row)
    assert not audio.exists()
    assert history.by_id(row)["audio_path"] is None


def test_pruning_is_idempotent(history):
    make(history, request_id="old", created_at=NOW - 40 * DAY)
    first = history.prune(retention="30d", failed_audio_ttl_hours=24, now=NOW)
    second = history.prune(retention="30d", failed_audio_ttl_hours=24, now=NOW)
    assert first["dictations_deleted"] == 1 and second["dictations_deleted"] == 0


# -- the "never auto-replace what was pasted" rule --------------------------

def test_delivered_text_is_written_once_and_never_rewritten(history):
    row = make(history, request_id="r", created_at=NOW)
    history.mark_delivered(row, "the pasted text", polished=False, now=NOW)
    history.mark_delivered(row, "a better polish arrived late", polished=True, now=NOW + 5)
    record = history.by_id(row)
    assert record["delivered_text"] == "the pasted text"
    assert record["delivered_polished"] == 0


def test_a_late_polish_is_added_as_a_variant_alongside_the_raw(history):
    row = make(history, request_id="r", created_at=NOW)
    history.mark_delivered(row, "raw text", polished=False, now=NOW)
    history.add_variant(row, KIND_LOCAL, "Raw text.", model="qwen-short", now=NOW + 3)
    kinds = {v["kind"] for v in history.variants(row)}
    assert kinds == {KIND_RAW, KIND_LOCAL}


def test_set_state_rejects_an_unknown_column(history):
    row = make(history, request_id="r", created_at=NOW)
    with pytest.raises(ValueError):
        history.set_state(row, "done", sneaky_column="x")
