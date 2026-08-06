"""Test bootstrap.

Tests import `app.*`, so the daemon directory has to be on sys.path regardless of where
pytest is invoked from. Every test gets its own temp data dir — nothing in the suite may
touch ~/.personal-flow, which holds Anthony's real dictation history.
"""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

DAEMON_DIR = Path(__file__).resolve().parent
REPO_ROOT = DAEMON_DIR.parent
if str(DAEMON_DIR) not in sys.path:
    sys.path.insert(0, str(DAEMON_DIR))

FIXTURE_AUDIO = DAEMON_DIR / "tests" / "fixtures" / "audio"
CONTRACT_FIXTURES = REPO_ROOT / "contracts" / "fixtures"


@pytest.fixture
def db(tmp_path):
    from app.db import Database

    database = Database(tmp_path / "test.db")
    yield database
    database.close()


@pytest.fixture
def queue(db):
    from app.queue import JobQueue

    return JobQueue(db)


@pytest.fixture
def settings(db):
    from app.settings import Settings

    return Settings(db)
