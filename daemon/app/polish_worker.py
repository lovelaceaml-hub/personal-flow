"""Polish worker — a separate PROCESS that owns the language model.

Run as: `python -m app.polish_worker` with a clean environment, its own process group,
and no shell. It speaks JSONL over stdin/stdout, one JSON document per line:

    request  {"protocol_version":1, "job_id", "model":{"id","revision"}, "text",
              "profile_id", "max_new_tokens", "vocabulary_hint"?}
    response {"protocol_version":1, "job_id", "ok", "text",
              "metrics":{"load_ms","generation_ms"}, "error"}

Why a child process rather than a thread: **kill == unload**. A language model loaded
into MLX cannot be reliably freed from inside the process, and a thread cannot be
cancelled once it is inside a Metal kernel. Killing the process group is the only
guaranteed way to reclaim the memory and stop the work, so the supervisor does exactly
that on a timeout, a crash, malformed output, or a model switch.

stdout carries ONLY protocol lines. Anything diagnostic goes to stderr, and never
contains transcript text.
"""

from __future__ import annotations

import json
import os
import sys
import time

PROTOCOL_VERSION = 1

os.environ.setdefault("HF_HUB_OFFLINE", "1")


def _log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


class Worker:
    def __init__(self) -> None:
        self.model = None
        self.tokenizer = None
        self.loaded_id: str | None = None
        self.load_ms = 0

    def ensure(self, model_id: str, revision: str) -> None:
        if self.loaded_id == model_id and self.model is not None:
            self.load_ms = 0
            return
        from huggingface_hub import snapshot_download
        from mlx_lm import load

        started = time.perf_counter()
        path = snapshot_download(model_id, revision=revision, local_files_only=True)
        self.model, self.tokenizer = load(path)
        self.loaded_id = model_id
        self.load_ms = round((time.perf_counter() - started) * 1000)

    def generate(self, messages: list[dict[str, str]], max_new_tokens: int) -> str:
        from mlx_lm.generate import stream_generate

        prompt = self.tokenizer.apply_chat_template(
            messages, add_generation_prompt=True, tokenize=False
        )
        pieces: list[str] = []
        for response in stream_generate(self.model, self.tokenizer, prompt, max_tokens=max_new_tokens):
            pieces.append(response.text)
        return "".join(pieces).strip()

    @staticmethod
    def clear_cache() -> None:
        try:
            import mlx.core as mx

            mx.clear_cache()
        except Exception:  # noqa: BLE001
            pass


def handle(worker: Worker, request: dict) -> dict:
    from .prompts import build_messages

    job_id = request.get("job_id")
    model = request.get("model") or {}
    try:
        worker.ensure(model["id"], model["revision"])
        started = time.perf_counter()
        text = worker.generate(
            build_messages(request["text"], vocabulary_hint=request.get("vocabulary_hint", "")),
            int(request.get("max_new_tokens", 400)),
        )
        generation_ms = round((time.perf_counter() - started) * 1000)
        return {
            "protocol_version": PROTOCOL_VERSION,
            "job_id": job_id,
            "ok": True,
            "text": text,
            "metrics": {"load_ms": worker.load_ms, "generation_ms": generation_ms},
            "error": None,
        }
    except MemoryError:
        return _error(job_id, "out_of_memory")
    except KeyError as exc:
        return _error(job_id, f"invalid_request:{exc.args[0]}")
    except Exception as exc:  # noqa: BLE001
        # Type name only — an exception message could quote the transcript.
        return _error(job_id, f"polish_failed:{type(exc).__name__}")
    finally:
        worker.clear_cache()


def _error(job_id: str | None, error: str) -> dict:
    return {
        "protocol_version": PROTOCOL_VERSION,
        "job_id": job_id,
        "ok": False,
        "text": None,
        "metrics": {"load_ms": 0, "generation_ms": 0},
        "error": error,
    }


def main() -> int:
    worker = Worker()
    _log("polish worker ready")
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except json.JSONDecodeError:
            sys.stdout.write(json.dumps(_error(None, "malformed_request")) + "\n")
            sys.stdout.flush()
            continue
        response = handle(worker, request)
        sys.stdout.write(json.dumps(response) + "\n")
        sys.stdout.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
