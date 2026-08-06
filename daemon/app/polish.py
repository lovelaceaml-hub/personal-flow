"""Supervisor for the polish worker process.

Contract (docs/CONTRACTS.md, "Polish worker protocol"): JSONL over stdin/stdout, own
process group, clean env, no shell. Malformed output, timeout, crash, or a model switch
kill the process group; the next request starts a fresh worker. **kill == unload.**

The supervisor is deliberately dumb about deadlines. The *API* owns the 2500 ms
raw_ready-anchored deadline and simply stops waiting; the polish job itself keeps running
and lands in history as a variant. What the supervisor enforces is the much longer HARD
timeout that says the worker is wedged rather than slow.
"""

from __future__ import annotations

import json
import os
import queue
import signal
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path

from .config import CONFIG
from .errors import PFError
from .models import MODELS

DAEMON_DIR = Path(__file__).resolve().parent.parent
HARD_TIMEOUT_S = 120.0  # wedged, not slow: the 4B model's worst measured long-text run was ~8 s


@dataclass
class PolishResult:
    text: str
    load_ms: int
    generation_ms: int
    model_key: str
    finish_reason: str | None = None

    @property
    def truncated(self) -> bool:
        """The rewrite hit the token cap, so it stops mid-sentence and must not be pasted."""
        return self.finish_reason == "length"


class PolishSupervisor:
    def __init__(
        self,
        *,
        hard_timeout: float = HARD_TIMEOUT_S,
        worker_argv: list[str] | None = None,
    ) -> None:
        self.hard_timeout = hard_timeout
        # Injectable so tests can drive a fake worker that hangs, crashes, or emits
        # garbage on demand. Production always uses the real module.
        self.worker_argv = worker_argv or [sys.executable, "-m", "app.polish_worker"]
        self._proc: subprocess.Popen | None = None
        self._loaded_key: str | None = None
        self._lines: "queue.Queue[str | None]" = queue.Queue()
        self._reader: threading.Thread | None = None

    # -- process lifecycle -------------------------------------------------

    @property
    def loaded_key(self) -> str | None:
        return self._loaded_key

    def alive(self) -> bool:
        return self._proc is not None and self._proc.poll() is None

    def _env(self) -> dict[str, str]:
        """A deliberately small environment. Anything the worker needs is listed here, so
        a stray shell variable can never change how the model loads."""
        env = {
            "PATH": f"{Path(sys.executable).parent}:/usr/bin:/bin",
            "HOME": os.environ.get("HOME", str(Path.home())),
            "HF_HUB_OFFLINE": "1",
            "PYTHONPATH": str(DAEMON_DIR),
            "PYTHONUNBUFFERED": "1",
            "TOKENIZERS_PARALLELISM": "false",
        }
        for passthrough in ("HF_HOME", "HUGGINGFACE_HUB_CACHE", "XDG_CACHE_HOME", "TMPDIR"):
            if passthrough in os.environ:
                env[passthrough] = os.environ[passthrough]
        return env

    def start(self) -> None:
        self.kill()
        self._lines = queue.Queue()
        self._proc = subprocess.Popen(
            self.worker_argv,
            cwd=str(DAEMON_DIR),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL if not CONFIG.dev else None,
            env=self._env(),
            text=True,
            bufsize=1,
            start_new_session=True,  # own process group, so killpg reaches every child
        )
        proc, lines = self._proc, self._lines
        # The queue is captured at spawn, NOT read from self at write time. A dying
        # worker's pump thread finishes unwinding after kill() returns, and if it wrote to
        # `self._lines` it would drop its "worker closed" sentinel into the NEXT worker's
        # queue — killing a healthy, freshly loaded worker. Found by review, 2026-08-05.
        self._reader = threading.Thread(target=self._pump, args=(proc, lines), daemon=True)
        self._reader.start()

    @staticmethod
    def _pump(proc: subprocess.Popen, lines: "queue.Queue[str | None]") -> None:
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                lines.put(line)
        finally:
            lines.put(None)  # sentinel: this worker's stdout closed

    def kill(self) -> None:
        """kill == unload. SIGKILL the whole group; nothing else reliably frees MLX."""
        proc, self._proc = self._proc, None
        self._loaded_key = None
        if proc is None:
            return
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            try:
                proc.kill()
            except ProcessLookupError:
                pass
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass

    # -- work --------------------------------------------------------------

    def polish(
        self,
        *,
        job_id: str,
        text: str,
        model_key: str,
        max_new_tokens: int,
        vocabulary_hint: str = "",
        profile_id: str = "general",
        request_id: str | None = None,
    ) -> PolishResult:
        return self._run(
            job_id=job_id,
            model_key=model_key,
            request_id=request_id,
            payload={
                "text": text,
                "profile_id": profile_id,
                "max_new_tokens": max_new_tokens,
                "vocabulary_hint": vocabulary_hint,
            },
        )

    def command(
        self,
        *,
        job_id: str,
        instruction: str,
        selection: str,
        model_key: str,
        max_new_tokens: int,
        vocabulary_hint: str = "",
        profile_id: str = "general",
        request_id: str | None = None,
    ) -> PolishResult:
        """Command Mode (Phase 4): rewrite `selection` by applying `instruction`.

        Same worker, same process lifecycle, same kill-is-unload rule — only the prompt
        differs, chosen by `task` on the wire. Sharing the process is deliberate: two
        resident language models on a 16 GB M1 Pro is exactly the memory contention Phase
        0A's single-consumer rule exists to prevent.
        """
        return self._run(
            job_id=job_id,
            model_key=model_key,
            request_id=request_id,
            payload={
                "task": "command",
                "instruction": instruction,
                "text": selection,
                "profile_id": profile_id,
                "max_new_tokens": max_new_tokens,
                "vocabulary_hint": vocabulary_hint,
            },
        )

    def _run(
        self, *, job_id: str, model_key: str, request_id: str | None, payload: dict
    ) -> PolishResult:
        if model_key not in MODELS:
            raise PFError("model_missing", request_id=request_id,
                          message=f"Unknown polish model: {model_key}")
        # A model switch means the resident weights are wrong; killing is the only
        # reliable unload, so we do it before asking for anything else.
        if self._loaded_key is not None and self._loaded_key != model_key:
            self.kill()
        if not self.alive():
            self.start()

        repo, revision = MODELS[model_key]
        request = {
            "protocol_version": 1,
            "job_id": job_id,
            "model": {"id": repo, "revision": revision},
            **payload,
        }

        assert self._proc is not None and self._proc.stdin is not None
        try:
            self._proc.stdin.write(json.dumps(request) + "\n")
            self._proc.stdin.flush()
        except (BrokenPipeError, ValueError) as exc:
            self.kill()
            raise PFError("worker_crashed", request_id=request_id) from exc

        response = self._await_response(job_id, request_id=request_id)
        if not response.get("ok"):
            error = str(response.get("error") or "polish_failed")
            self.kill()
            code = "out_of_memory" if error.startswith("out_of_memory") else "polish_failed"
            raise PFError(code, request_id=request_id)

        self._loaded_key = model_key
        metrics = response.get("metrics") or {}
        return PolishResult(
            text=str(response.get("text") or ""),
            load_ms=int(metrics.get("load_ms", 0)),
            generation_ms=int(metrics.get("generation_ms", 0)),
            model_key=model_key,
            finish_reason=response.get("finish_reason"),
        )

    def _await_response(self, job_id: str, *, request_id: str | None) -> dict:
        deadline = time.monotonic() + self.hard_timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                self.kill()
                raise PFError("polish_timeout", request_id=request_id)
            try:
                line = self._lines.get(timeout=remaining)
            except queue.Empty:
                self.kill()
                raise PFError("polish_timeout", request_id=request_id)
            if line is None:
                self.kill()
                raise PFError("worker_crashed", request_id=request_id)
            try:
                response = json.loads(line)
            except json.JSONDecodeError:
                # Malformed output is a dead worker as far as we are concerned.
                self.kill()
                raise PFError("worker_crashed", request_id=request_id)
            if response.get("job_id") != job_id:
                continue  # a straggler from a previous request; ignore it
            return response
