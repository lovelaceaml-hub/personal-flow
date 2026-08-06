"""Speech recognition — one warm model, owned by the single MLX consumer thread.

Phase 0A pinned two facts this file exists to honour (bench/RESULTS-0A.md):

1. `mx.clear_cache()` after EVERY job. MLX keeps freed Metal buffers in a process-local
   cache; without clearing it, a handful of 40-second clips grew it to 4.3 GB and latency
   went from ~950 ms to 19–27 s. That is a 20x regression that would blow every deadline.
2. Neither `parakeet_mlx.from_pretrained` nor mlx-whisper takes a revision argument, so
   the pinned snapshot path is resolved first and the model is loaded from that path.
   `HF_HUB_OFFLINE=1` at runtime means a model that was never fetched fails loudly
   instead of quietly downloading something new.
"""

from __future__ import annotations

import os
import time
from pathlib import Path

from .errors import PFError
from .models import MODELS

os.environ.setdefault("HF_HUB_OFFLINE", "1")


def snapshot_path(model_key: str) -> str:
    from huggingface_hub import snapshot_download

    if model_key not in MODELS:
        raise PFError("model_missing", message=f"Unknown model key: {model_key}")
    repo, revision = MODELS[model_key]
    try:
        return snapshot_download(repo, revision=revision, local_files_only=True)
    except Exception as exc:  # noqa: BLE001 — any resolution failure is the same user story
        raise PFError(
            "model_missing",
            message=f"{model_key} is not downloaded. Run scripts/fetch-models.sh.",
        ) from exc


def resolved_revisions() -> dict[str, dict[str, str | bool]]:
    """What /api/health publishes: registry pin vs what actually resolved on disk."""
    from huggingface_hub import snapshot_download

    out: dict[str, dict[str, str | bool]] = {}
    for key, (repo, revision) in MODELS.items():
        try:
            path = snapshot_download(repo, revision=revision, local_files_only=True)
            present = True
        except Exception:  # noqa: BLE001
            path, present = "", False
        out[key] = {"repo": repo, "revision": revision, "present": present, "path": path}
    return out


class ASREngine:
    """Holds at most one loaded ASR model. Only the consumer thread may touch it."""

    def __init__(self) -> None:
        self.loaded_key: str | None = None
        self._model = None

    # -- lifecycle ---------------------------------------------------------

    def ensure(self, model_key: str) -> None:
        if self.loaded_key == model_key and self._model is not None:
            return
        if self.loaded_key is not None:
            self.unload()
        path = snapshot_path(model_key)
        started = time.perf_counter()
        if model_key.startswith("parakeet"):
            from parakeet_mlx import from_pretrained

            self._model = from_pretrained(path)
        elif model_key.startswith("whisper"):
            # mlx-whisper loads and caches inside transcribe(); we only keep the path.
            self._model = path
        else:
            raise PFError("model_missing", message=f"{model_key} is not an ASR model.")
        self.loaded_key = model_key
        self.load_ms = round((time.perf_counter() - started) * 1000)

    def unload(self) -> None:
        self._model = None
        self.loaded_key = None
        self.clear_cache()

    @staticmethod
    def clear_cache() -> None:
        try:
            import mlx.core as mx

            mx.clear_cache()
        except Exception:  # noqa: BLE001 — cache clearing must never fail a job
            pass

    @staticmethod
    def active_memory_mb() -> float | None:
        """MLX active memory. Phase 0A: process RSS is blind to Metal unified memory, so
        RSS is the wrong number to report or gate on."""
        try:
            import mlx.core as mx

            return round(mx.get_active_memory() / (1024 * 1024), 1)
        except Exception:  # noqa: BLE001
            return None

    # -- work --------------------------------------------------------------

    def transcribe(self, wav_path: Path, model_key: str, *, request_id: str | None = None) -> str:
        self.ensure(model_key)
        try:
            if model_key.startswith("parakeet"):
                return self._model.transcribe(str(wav_path)).text.strip()
            import mlx_whisper

            result = mlx_whisper.transcribe(str(wav_path), path_or_hf_repo=self._model)
            return str(result["text"]).strip()
        except PFError:
            raise
        except MemoryError as exc:
            raise PFError("out_of_memory", request_id=request_id) from exc
        except Exception as exc:  # noqa: BLE001
            raise PFError("asr_failure", request_id=request_id) from exc
        finally:
            # Outside the latency path for the NEXT job, which is the point.
            self.clear_cache()
