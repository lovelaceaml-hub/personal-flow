"""Polish worker — a separate PROCESS that owns the language model.

Run as: `python -m app.polish_worker` with a clean environment, its own process group,
and no shell. It speaks JSONL over stdin/stdout, one JSON document per line:

    request  {"protocol_version":1, "job_id", "model":{"id","revision"}, "text",
              "profile_id", "max_new_tokens", "vocabulary_hint"?,
              "task"?: "polish"|"command", "instruction"?}
    response {"protocol_version":1, "job_id", "ok", "text",
              "metrics":{"load_ms","generation_ms"}, "error"}

`task` is additive (Phase 4) and defaults to `polish`. `task: "command"` means Command
Mode: `text` is the selection Anthony highlighted and `instruction` is what he said to do
with it. Same process, same model, a different prompt.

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
        self.loaded_revision: str | None = None
        self.load_ms = 0
        # Prompt cache. Every request shares a long, identical prefix (the system message
        # plus four few-shot pairs, ~500 tokens), and re-processing it costs ~1.5-2 s of
        # the 2.5 s deadline. Keeping the cache across requests removes that cost.
        # `_cached_ids` is the exact token sequence the cache currently represents, so a
        # divergence is detected by comparison rather than assumed away.
        self._cache = None
        self._cached_ids: list[int] = []

    def ensure(self, model_id: str, revision: str) -> None:
        # The revision is part of the identity, not decoration. Comparing only the id would
        # silently keep serving old weights after a pin bump until the process restarted.
        if (self.loaded_id, self.loaded_revision) == (model_id, revision) and self.model is not None:
            self.load_ms = 0
            return
        from huggingface_hub import snapshot_download
        from mlx_lm import load

        started = time.perf_counter()
        path = snapshot_download(model_id, revision=revision, local_files_only=True)
        self.model, self.tokenizer = load(path)
        self.loaded_id = model_id
        self.loaded_revision = revision
        self.load_ms = round((time.perf_counter() - started) * 1000)
        self._reset_cache()

    def _reset_cache(self) -> None:
        from mlx_lm.models.cache import make_prompt_cache

        self._cache = make_prompt_cache(self.model) if self.model is not None else None
        self._cached_ids = []

    def generate(
        self, messages: list[dict[str, str]], max_new_tokens: int, *, use_cache: bool = True
    ) -> tuple[str, str | None]:
        """Returns (text, finish_reason). `finish_reason == "length"` means the rewrite was
        cut off at the token cap — the caller must NOT paste a half-finished sentence."""
        from mlx_lm.generate import stream_generate
        from mlx_lm.models.cache import can_trim_prompt_cache, trim_prompt_cache

        prompt = self.tokenizer.apply_chat_template(
            messages, add_generation_prompt=True, tokenize=False
        )
        ids = self.tokenizer.encode(prompt)

        feed: list[int] | str = prompt
        cache = None
        if use_cache and self._cache is not None:
            shared = _common_prefix_length(self._cached_ids, ids)
            # Always leave at least one token to actually process; a zero-length feed has
            # nothing to generate from.
            shared = min(shared, len(ids) - 1)
            drop = len(self._cached_ids) - shared
            if drop > 0 and not (can_trim_prompt_cache(self._cache) and trim_prompt_cache(self._cache, drop) == drop):
                self._reset_cache()
                shared = 0
            if self._cache is not None:
                cache = self._cache
                feed = ids[shared:]
                self._cached_ids = list(ids)

        pieces: list[str] = []
        generated = 0
        finish_reason: str | None = None
        kwargs = {"prompt_cache": cache} if cache is not None else {}
        for response in stream_generate(
            self.model, self.tokenizer, feed, max_tokens=max_new_tokens, **kwargs
        ):
            pieces.append(response.text)
            generated += 1
            finish_reason = getattr(response, "finish_reason", None) or finish_reason

        if cache is not None:
            # The cache now also holds the tokens we just generated. Trim them off so it
            # represents exactly `_cached_ids` again — otherwise the next request's prefix
            # comparison would be against a sequence that includes this answer.
            if not (can_trim_prompt_cache(cache) and trim_prompt_cache(cache, generated) == generated):
                self._reset_cache()
        return "".join(pieces).strip(), finish_reason

    @staticmethod
    def clear_cache() -> None:
        try:
            import mlx.core as mx

            mx.clear_cache()
        except Exception:  # noqa: BLE001
            pass


def _common_prefix_length(a: list[int], b: list[int]) -> int:
    limit = min(len(a), len(b))
    index = 0
    while index < limit and a[index] == b[index]:
        index += 1
    return index


def build_request_messages(request: dict) -> list[dict[str, str]]:
    """Pick the prompt for this request's task.

    `task` is additive (Phase 4) and defaults to `polish`, so a request written before
    Command Mode existed still means exactly what it did. `command` carries a second text —
    the instruction — and gets an entirely different system prompt; `KeyError` on a missing
    `instruction` is deliberate, because the supervisor turns it into `invalid_request`
    rather than quietly polishing a selection nobody asked to polish.
    """
    from .prompts import build_command_messages, build_messages

    hint = request.get("vocabulary_hint", "")
    task = request.get("task", "polish")
    if task == "command":
        return build_command_messages(
            request["instruction"], request["text"], vocabulary_hint=hint
        )
    return build_messages(request["text"], vocabulary_hint=hint)


def handle(worker: Worker, request: dict) -> dict:
    job_id = request.get("job_id")
    model = request.get("model") or {}
    try:
        worker.ensure(model["id"], model["revision"])
        started = time.perf_counter()
        text, finish_reason = worker.generate(
            build_request_messages(request),
            int(request.get("max_new_tokens", 400)),
        )
        generation_ms = round((time.perf_counter() - started) * 1000)
        return {
            "protocol_version": PROTOCOL_VERSION,
            "job_id": job_id,
            "ok": True,
            "text": text,
            "metrics": {"load_ms": worker.load_ms, "generation_ms": generation_ms},
            "finish_reason": finish_reason,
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
