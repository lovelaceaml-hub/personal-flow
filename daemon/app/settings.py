"""Typed settings access over the key/value table.

Contract rule: model KEYS are settings, model PINS are code (app/models.py). Nothing here
can change a revision SHA — the worst a bad settings edit can do is name a key that does
not exist, which we reject at write time.

Retention tiers and the fake-clock rule: every retention calculation takes `now` as a
parameter so tests can drive it with a fake clock instead of sleeping.
"""

from __future__ import annotations

from typing import Any

from .db import DEFAULT_SETTINGS, Database
from .errors import PFError
from .models import MODELS

BOOL_KEYS = {"polish_enabled", "history_enabled"}
INT_KEYS = {
    "schema_version",
    "polish_deadline_ms",
    "polish_tier_threshold_chars",
    "polish_max_tokens_short",
    "polish_max_tokens_long",
    "idle_unload_seconds",
    "max_audio_seconds",
    "failed_audio_ttl_hours",
    "command_max_selection_chars",
    "command_max_tokens",
}
MODEL_KEYS = {"asr_primary", "asr_fallback", "polish_short", "polish_long"}
RETENTION_TIERS = {"7d": 7, "30d": 30, "3m": 90, "forever": None}

# Seconds of history kept per tier. `forever` means never prune.
RETENTION_SECONDS: dict[str, int | None] = {
    tier: (days * 86400 if days is not None else None) for tier, days in RETENTION_TIERS.items()
}


class Settings:
    def __init__(self, db: Database) -> None:
        self.db = db

    def all(self) -> dict[str, Any]:
        rows = self.db.conn.execute("SELECT key, value FROM settings").fetchall()
        return {row["key"]: _coerce(row["key"], row["value"]) for row in rows}

    def get(self, key: str) -> Any:
        row = self.db.conn.execute("SELECT value FROM settings WHERE key = ?", (key,)).fetchone()
        if row is None:
            if key in DEFAULT_SETTINGS:
                return DEFAULT_SETTINGS[key]
            raise PFError("invalid_request", message=f"Unknown setting: {key}")
        return _coerce(key, row["value"])

    def set(self, key: str, value: Any) -> Any:
        if key not in DEFAULT_SETTINGS:
            raise PFError("invalid_request", message=f"Unknown setting: {key}")
        if key == "schema_version":
            raise PFError("invalid_request", message="schema_version is not editable.")
        validated = _validate(key, value)
        with self.db.write() as conn:
            conn.execute(
                "INSERT INTO settings(key, value) VALUES (?, ?) "
                "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                (key, _encode(validated)),
            )
        return validated

    def update(self, values: dict[str, Any]) -> dict[str, Any]:
        return {key: self.set(key, value) for key, value in values.items()}


def _coerce(key: str, raw: str) -> Any:
    if key in BOOL_KEYS:
        return str(raw).strip().lower() in {"1", "true", "yes", "on"}
    if key in INT_KEYS:
        try:
            return int(raw)
        except ValueError:
            return int(DEFAULT_SETTINGS[key])  # type: ignore[arg-type]
    return raw


def _encode(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


def _validate(key: str, value: Any) -> Any:
    if key in BOOL_KEYS:
        if isinstance(value, bool):
            return value
        return str(value).strip().lower() in {"1", "true", "yes", "on"}

    if key in INT_KEYS:
        try:
            number = int(value)
        except (TypeError, ValueError):
            raise PFError("invalid_request", message=f"{key} must be a whole number.")
        if number < 0:
            raise PFError("invalid_request", message=f"{key} cannot be negative.")
        # Guardrails that keep a settings edit from making the daemon unusable.
        if key == "polish_deadline_ms" and number != 0 and not (200 <= number <= 60000):
            raise PFError("invalid_request",
                          message="polish_deadline_ms must be 0 (wait forever) or 200–60000.")
        if key == "max_audio_seconds" and not (5 <= number <= 3600):
            raise PFError("invalid_request", message="max_audio_seconds must be 5–3600.")
        # Command Mode: a selection of 0 characters makes the feature unusable and one of
        # 200,000 makes the Mac wait minutes for a rewrite it will then refuse.
        if key == "command_max_selection_chars" and not (100 <= number <= 40000):
            raise PFError("invalid_request",
                          message="command_max_selection_chars must be 100–40000.")
        if key == "command_max_tokens" and not (64 <= number <= 8192):
            raise PFError("invalid_request", message="command_max_tokens must be 64–8192.")
        return number

    if key in MODEL_KEYS:
        if value not in MODELS:
            raise PFError("invalid_request",
                          message=f"Unknown model key: {value}. Known: {', '.join(sorted(MODELS))}")
        return value

    if key == "history_retention":
        if value not in RETENTION_TIERS:
            raise PFError("invalid_request",
                          message="history_retention must be one of 7d, 30d, 3m, forever.")
        return value

    if key == "hotkey":
        allowed = {"right_command", "right_option", "fn"}
        if value not in allowed:
            raise PFError("invalid_request", message=f"hotkey must be one of {', '.join(sorted(allowed))}.")
        return value

    return str(value)
