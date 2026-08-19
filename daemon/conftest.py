"""Test bootstrap.

Tests import `app.*`, so the daemon directory has to be on sys.path regardless of where
pytest is invoked from. Every test gets its own temp data dir — nothing in the suite may
touch ~/.personal-flow, which holds Anthony's real dictation history.
"""

from __future__ import annotations

import os
import atexit
import shutil
import sys
import tempfile
from pathlib import Path

import pytest

# This must happen before any test can import app.config: CONFIG is constructed at import
# time, and Rule 1 requires every pytest process to have an isolated state root and port.
PYTEST_DATA_DIR = Path(tempfile.mkdtemp(prefix="personal-flow-pytest-"))
atexit.register(shutil.rmtree, PYTEST_DATA_DIR, ignore_errors=True)
os.environ["PF_DATA_DIR"] = str(PYTEST_DATA_DIR)
os.environ["PF_PORT"] = "8827"
os.environ.pop("PF_DEV", None)

DAEMON_DIR = Path(__file__).resolve().parent
REPO_ROOT = DAEMON_DIR.parent
if str(DAEMON_DIR) not in sys.path:
    sys.path.insert(0, str(DAEMON_DIR))

FIXTURE_AUDIO = DAEMON_DIR / "tests" / "fixtures" / "audio"
CONTRACT_FIXTURES = REPO_ROOT / "contracts" / "fixtures"


@pytest.fixture(scope="session", autouse=True)
def assert_test_plane_isolated():
    from app import config as app_config
    import app

    config = app_config.CONFIG
    live_root = Path.home() / ".personal-flow"

    def under(path: Path, root: Path) -> bool:
        path = path.resolve()
        root = root.resolve()
        return path == root or root in path.parents

    assert not under(Path(config.data_dir), live_root), \
        "plan Rule 1: pytest CONFIG.data_dir points into live data"
    assert not under(Path(config.recordings_dir), live_root), \
        "plan Rule 1: pytest CONFIG.recordings_dir points into live data"
    assert config.port not in (8825, 8444, 8823), \
        "plan Rule 1: pytest CONFIG.port is a live port"
    app_path = Path(app.__file__).resolve()
    app_root = (Path(__file__).resolve().parent / "app").resolve()
    assert app_path == app_root or app_root in app_path.parents, \
        "plan Rule 1: pytest imported app outside the worktree daemon/app"
    yield
    shutil.rmtree(PYTEST_DATA_DIR, ignore_errors=True)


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
