"""Runtime configuration — machine concerns only.

Hard rule from docs/CONTRACTS.md: env vars (PF_DATA_DIR, PF_PORT, PF_DEV) are machine
concerns and NEVER overlap the settings table. Anything Anthony can change from the UI
lives in settings; anything that describes *this process on this machine* lives here.

Port hygiene (PLAN.md guardrail): 8825 is the live daemon and only launchd may bind it.
Development runs through scripts/dev-daemon.sh, which sets PF_DEV=1 -> port 8826 and a
separate data dir, so a dev run can never scribble on the live history database.
"""

from __future__ import annotations

import os
import shutil
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]

LIVE_PORT = 8825
DEV_PORT = 8826


def _env_flag(name: str) -> bool:
    return os.environ.get(name, "").strip().lower() in {"1", "true", "yes", "on"}


@dataclass(frozen=True)
class Config:
    data_dir: Path
    port: int
    dev: bool

    @property
    def db_path(self) -> Path:
        return self.data_dir / "personal-flow.db"

    @property
    def recordings_dir(self) -> Path:
        return self.data_dir / "recordings"

    @property
    def logs_dir(self) -> Path:
        return self.data_dir / "logs"

    def ensure_dirs(self) -> None:
        for path in (self.data_dir, self.recordings_dir, self.logs_dir):
            path.mkdir(parents=True, exist_ok=True)


def load_config() -> Config:
    dev = _env_flag("PF_DEV")
    explicit = os.environ.get("PF_DATA_DIR", "").strip()
    if explicit:
        data_dir = Path(explicit).expanduser()
    else:
        data_dir = Path.home() / (".personal-flow-dev" if dev else ".personal-flow")

    port_env = os.environ.get("PF_PORT", "").strip()
    port = int(port_env) if port_env else (DEV_PORT if dev else LIVE_PORT)

    return Config(data_dir=data_dir, port=port, dev=dev)


def resolve_ffmpeg() -> str | None:
    """The absolute ffmpeg path the ASR stack will actually use.

    Phase 0A finding (bench/RESULTS-0A.md): parakeet-mlx and mlx-whisper both shell out
    via shutil.which("ffmpeg"). imageio-ffmpeg ships its binary under a versioned name,
    so a symlink shim at daemon/.venv/bin/ffmpeg is what makes which() succeed. We report
    the *resolved* path from /api/health so a broken shim is visible instead of silent.
    """
    found = shutil.which("ffmpeg")
    if found:
        return str(Path(found).resolve())
    # Fall back to the venv shim next to this interpreter even if PATH is stripped.
    import sys

    candidate = Path(sys.executable).resolve().parent / "ffmpeg"
    return str(candidate.resolve()) if candidate.exists() else None


CONFIG = load_config()
