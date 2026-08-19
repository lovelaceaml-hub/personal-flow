"""Explicit Rule 1 tests for the Python test plane."""

from __future__ import annotations

import os
from pathlib import Path

import app
from app.config import CONFIG


LIVE_ROOT = Path.home() / ".personal-flow"
DAEMON_DIR = Path(__file__).resolve().parents[1]


def _under(path: Path, root: Path) -> bool:
    path = path.resolve()
    root = root.resolve()
    return path == root or root in path.parents


def test_config_data_dir_is_not_live():
    assert not _under(Path(CONFIG.data_dir), LIVE_ROOT)


def test_config_recordings_dir_is_not_live():
    assert not _under(Path(CONFIG.recordings_dir), LIVE_ROOT)


def test_config_port_is_reserved_test_port_not_live():
    assert CONFIG.port == 8827
    assert CONFIG.port not in (8825, 8444, 8823)


def test_app_import_resolves_inside_worktree_daemon():
    app_path = Path(app.__file__).resolve()
    app_root = (DAEMON_DIR / "app").resolve()
    assert app_path == app_root or app_root in app_path.parents


def test_pf_data_dir_environment_is_set_and_not_live():
    assert os.environ.get("PF_DATA_DIR")
    assert not _under(Path(os.environ["PF_DATA_DIR"]), LIVE_ROOT)


def test_other_daemon_tests_do_not_name_live_data():
    this_file = Path(__file__).resolve()
    for test_file in Path(__file__).parent.glob("test_*.py"):
        if test_file.resolve() == this_file:
            continue
        text = test_file.read_text(encoding="utf-8")
        assert "~/.personal-flow" not in text, test_file
        assert "Path.home()" not in text, test_file
