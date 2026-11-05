"""The single consumer thread. Exactly one of these exists, and it owns all MLX work.

Why one: MLX on this machine is not safely concurrent, and two transcriptions racing for
Metal memory is how you turn a 950 ms job into a 27 s job (Phase 0A). Every stage — ASR,
local polish, Claude re-polish — is a queue job, and this thread runs them one at a time
in priority order.

Two hard behaviours worth calling out:

- **Stuck ASR exits the process.** Parakeet runs in-process, so if a transcription wedges
  inside a Metal kernel there is no way to cancel it from Python. A watchdog thread
  notices and `os._exit`s; launchd restarts the daemon within seconds and `queue.recover()`
  re-queues the abandoned job. Deliberately blunt, and honest about it.
- **Idle unload needs both queues verifiably empty.** `queue.idle_seconds()` returns 0.0
  whenever anything is queued or running, so a job arriving mid-idle simply prevents the
  unload; a job arriving mid-*unload* waits for the reload because it cannot be claimed
  until this thread comes back round the loop.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import threading
import time
from pathlib import Path

from .asr import ASREngine
from .audio import decode_to_wav16k, wav_duration_seconds
from .command import CommandSpec, evaluate_rewrite, is_unchanged
from .config import CONFIG
from .db import Database
from .errors import PFError
from .history import (
    KIND_CLAUDE,
    KIND_COMMAND_REJECTED,
    KIND_COMMAND_RESULT,
    KIND_LOCAL,
    KIND_RAW,
    History,
)
from .polish import PolishSupervisor
from .prompts import clean_command_output, clean_model_output, should_skip_polish
from .queue import JobQueue
from .settings import Settings
from .vocab import (
    Snippet,
    VocabPair,
    apply_snippets,
    apply_vocabulary,
    deterministic_pass,
    vocabulary_hint,
)

# A transcription that has not returned in this long is wedged, not slow: the longest
# measured real transcription on this machine was ~6 s (whisper, 40 s clip).
ASR_HARD_TIMEOUT_S = 180.0
EXIT_STUCK_ASR = 87

log = __import__("logging").getLogger("personal-flow.consumer")


def load_vocabulary(db: Database, profile_id: str) -> list[VocabPair]:
    rows = db.conn.execute(
        "SELECT wrong, correct FROM vocabulary WHERE enabled = 1 AND profile_id IN ('general', ?)",
        (profile_id,),
    ).fetchall()
    return [VocabPair(row["wrong"], row["correct"]) for row in rows]


def load_snippets(db: Database, profile_id: str) -> list[Snippet]:
    rows = db.conn.execute(
        "SELECT trigger_phrase, expansion FROM snippets "
        "WHERE enabled = 1 AND profile_id IN ('general', ?)",
        (profile_id,),
    ).fetchall()
    return [Snippet(row["trigger_phrase"], row["expansion"]) for row in rows]


class Consumer(threading.Thread):
    def __init__(self, db: Database, queue: JobQueue) -> None:
        super().__init__(name="mlx-consumer", daemon=True)
        self.db = db
        self.queue = queue
        self.settings = Settings(db)
        self.history = History(db)
        self.asr = ASREngine()
        self.polisher = PolishSupervisor()
        self._stop = threading.Event()
        # Watchdog state, written here and read by the watchdog thread.
        self._asr_started_at: float | None = None
        self._asr_job_id: str | None = None
        self._last_prune = 0.0
        self._last_job_purge = 0.0

    # -- lifecycle ---------------------------------------------------------

    def stop(self) -> None:
        self._stop.set()
        self.queue.poke()
        self.polisher.kill()

    def run(self) -> None:
        threading.Thread(target=self._watchdog, name="asr-watchdog", daemon=True).start()
        recovered = self.queue.recover()
        if recovered["requeued"] or recovered["failed"]:
            log.warning("restart recovery: %s", recovered)

        while not self._stop.is_set():
            job = self.queue.next()
            if job is None:
                self._maybe_idle_unload()
                self._maybe_prune()
                self.queue.wait_for_work(timeout=1.0)
                continue
            try:
                self._run_job(job)
            except PFError as exc:
                retry = exc.code in {"worker_crashed", "busy_timeout"}
                self.queue.fail(job.job_id, exc.code, retry=retry)
                self._record_job_failure(job, exc.code)
            except Exception:  # noqa: BLE001 — a consumer crash must not take the daemon down
                log.exception("job %s (%s) failed unexpectedly", job.job_id, job.stage)
                self.queue.fail(job.job_id, "worker_crashed", retry=True)
                self._record_job_failure(job, "worker_crashed")

    def _watchdog(self) -> None:
        while not self._stop.is_set():
            time.sleep(5.0)
            started = self._asr_started_at
            if started is None:
                continue
            if time.monotonic() - started > ASR_HARD_TIMEOUT_S:
                log.error(
                    "ASR job %s wedged past %.0fs — exiting so launchd can restart us",
                    self._asr_job_id, ASR_HARD_TIMEOUT_S,
                )
                os._exit(EXIT_STUCK_ASR)

    # -- stages ------------------------------------------------------------

    def _run_job(self, job) -> None:
        if job.stage == "asr":
            self._run_asr(job)
        elif job.stage == "polish_local":
            self._run_polish(job)
        elif job.stage == "repolish":
            self._run_repolish(job)
        elif job.stage == "command":
            self._run_command(job)
        else:  # unreachable: submit() validates the stage
            self.queue.fail(job.job_id, "invalid_request")

    def _run_asr(self, job) -> None:
        record = self.history.by_request(job.request_id)
        if record is None:
            self.queue.fail(job.job_id, "invalid_request")
            return
        profile_id = record["profile_id"]
        source = Path(job.input_ref)

        self.history.set_state(record["id"], "transcribing")
        primary = job.model_key or str(self.settings.get("asr_primary"))
        started = time.perf_counter()
        self._asr_started_at = time.monotonic()
        self._asr_job_id = job.job_id
        try:
            wav = decode_to_wav16k(
                source,
                CONFIG.recordings_dir / f"{job.request_id}-16k.wav",
                request_id=job.request_id,
            )
            duration = wav_duration_seconds(wav)
            max_seconds = int(self.settings.get("max_audio_seconds"))
            if duration is not None and duration > max_seconds:
                raise PFError("audio_too_long", request_id=job.request_id)
            raw_text = self.asr.transcribe(wav, primary, request_id=job.request_id)
        finally:
            self._asr_started_at = None
            self._asr_job_id = None
            if (converted := CONFIG.recordings_dir / f"{job.request_id}-16k.wav").exists() \
                    and converted != source:
                converted.unlink(missing_ok=True)
        asr_ms = round((time.perf_counter() - started) * 1000)

        vocab_started = time.perf_counter()
        pairs = load_vocabulary(self.db, profile_id)
        # Two texts come out of this stage, and the difference is the whole snippet design:
        #   polish_input  — vocabulary + newline commands. What the local model sees.
        #   fallback_text — the above PLUS snippet expansions. What gets pasted if polish
        #                   is skipped or misses its deadline.
        # Snippets are deliberately kept away from the model. A snippet expansion is exact
        # text Anthony saved — an address block, a signature — and a 1.5B model asked to
        # tidy a paragraph will happily reword it. The cost of expanding afterwards is that
        # a polish which paraphrases the trigger phrase loses the expansion; that is a
        # visible non-event he can repeat, where a silently reworded signature is not.
        polish_input = deterministic_pass(raw_text, pairs)
        fallback_text = apply_snippets(polish_input, load_snippets(self.db, profile_id))
        vocab_ms = round((time.perf_counter() - vocab_started) * 1000)

        # The variant and the job's "done" commit together: `publish` runs inside
        # succeed()'s transaction and only if the job was not cancelled while running. A
        # client polling on "done" therefore always finds a complete record, and a
        # cancelled job never publishes anything at all — not even briefly.
        def publish(conn) -> None:
            self.history.add_variant(record["id"], KIND_RAW, raw_text, model=primary, conn=conn)
            self.history.set_state(
                record["id"], "raw_ready", asr_model=primary, audio_seconds=duration, conn=conn
            )

        accepted = self.queue.succeed(
            job.job_id,
            {
                "raw_text": raw_text,
                "fallback_text": fallback_text,
                "polish_input": polish_input,
                "asr_model": primary,
                "asr_ms": asr_ms,
                "vocab_ms": vocab_ms,
                "audio_seconds": duration,
            },
            publish=publish,
        )
        if not accepted:
            self.history.set_state(record["id"], "cancelled", error_code="cancelled")
            return

        # The recording did its job; the contract says it goes now.
        self.history.discard_audio(record["id"])

    def _run_polish(self, job) -> None:
        payload = json.loads(job.input_ref)
        dictation_id = int(payload["dictation_id"])
        text = payload["text"]
        profile_id = payload.get("profile_id", "general")

        pairs = load_vocabulary(self.db, profile_id)
        model_key = job.model_key or self._tier_for(text)
        max_tokens = int(
            self.settings.get(
                "polish_max_tokens_long"
                if model_key == str(self.settings.get("polish_long"))
                else "polish_max_tokens_short"
            )
        )
        started = time.perf_counter()
        polished = self._polish_preserving_breaks(
            job=job,
            text=text,
            model_key=model_key,
            max_tokens=max_tokens,
            hint=vocabulary_hint(pairs),
            profile_id=profile_id,
        )
        # Belt and braces: re-run the vocabulary pass over the model's output so a model
        # that "corrected" a proper noun back to a common word cannot win. Idempotent.
        polished = apply_vocabulary(polished, pairs)
        # Snippets expand here, on the model's output, for the reason spelled out in
        # _run_asr: saved text must never pass through the model.
        polished = apply_snippets(polished, load_snippets(self.db, profile_id))

        # Same publish-inside-succeed atomicity as the ASR stage, for the same reasons.
        # `polish_model` describes the DELIVERED text. When the valve already released the
        # raw text, this polish is a variant that arrived late, so the dictation's
        # polish_model stays null — the contract says it is null whenever polish was
        # skipped, and the variant row carries the model regardless.
        record = self.history.by_id(dictation_id)
        delivered_polished = bool(record and record["delivered_polished"])
        names_model = delivered_polished or (record and record["delivered_text"] is None)

        def publish(conn) -> None:
            self.history.add_variant(
                dictation_id, KIND_LOCAL, polished, model=model_key, conn=conn
            )
            if names_model:
                self.history.set_state(dictation_id, "done", polish_model=model_key, conn=conn)
            else:
                self.history.set_state(dictation_id, "done", conn=conn)

        self.queue.succeed(
            job.job_id,
            {
                "text": polished,
                "polish_model": model_key,
                "polish_ms": round((time.perf_counter() - started) * 1000),
            },
            publish=publish,
        )

    def _run_command(self, job) -> None:
        """Command Mode (Phase 4): rewrite the selection by applying the spoken instruction.

        The order here is the whole safety story, and it is the answer to the plan's risk
        register row *"Command Mode destroys a selection"*:

        1. `api.py` has already written the original selection to history — before this
           job existed, let alone ran. Nothing below can lose it.
        2. The model's answer is cleaned, then re-vocabulary-passed (his spellings win over
           the model's, exactly as in polish).
        3. `evaluate_rewrite` decides whether it may be pasted **at all**. A refusal still
           publishes the text as a `command_rejected` variant, so he can look at what it
           tried, and returns `rejected` so the API answers `command_rejected` and the Mac
           pastes nothing.

        Snippets deliberately do NOT run here. A snippet expands a *spoken* trigger into
        saved text; a command's output is a rewrite of text that already exists in his
        document, and expanding inside it would edit words he never dictated.
        """
        payload = json.loads(job.input_ref)
        dictation_id = int(payload["dictation_id"])
        selection = payload["selection"]
        profile_id = payload.get("profile_id", "general")
        spec = CommandSpec.from_payload(payload)

        pairs = load_vocabulary(self.db, profile_id)
        model_key = job.model_key or str(self.settings.get("polish_long"))
        started = time.perf_counter()
        result = self.polisher.command(
            job_id=job.job_id,
            instruction=spec.instruction,
            selection=selection,
            model_key=model_key,
            max_new_tokens=spec.max_new_tokens,
            vocabulary_hint=vocabulary_hint(pairs),
            profile_id=profile_id,
            request_id=job.request_id,
        )
        # `clean_command_output`, NOT the dictation cleaner: the latter strips a leading
        # "here is …:" anywhere and strips quotes wrapping the whole answer, both of which
        # a legitimate rewrite can contain (see its docstring).
        #
        # `fallback=""` on purpose: for polish, falling back to the input is the right
        # answer. For a command it is not — returning the selection unchanged as if it were
        # a rewrite would paste over his text with itself and call it done. An empty result
        # must reach the guard and be refused.
        rewritten = apply_vocabulary(clean_command_output(result.text, fallback=""), pairs)
        verdict = evaluate_rewrite(
            selection=selection,
            instruction=spec.instruction,
            output=rewritten,
            truncated=result.truncated,
            guard=spec.guard,
        )
        command_ms = round((time.perf_counter() - started) * 1000)

        if not verdict.ok:
            log.warning(
                "command %s rejected: %s (%s)", spec.slug, verdict.reason, verdict.detail or "-"
            )

            def publish_rejected(conn) -> None:
                # Kept, never pasted. A refused rewrite he can read is how he learns to word
                # the instruction differently; a refused rewrite he cannot see is a shrug.
                if rewritten.strip():
                    self.history.add_variant(
                        dictation_id, KIND_COMMAND_REJECTED, rewritten,
                        model=model_key, conn=conn,
                    )
                self.history.set_state(
                    dictation_id, "failed", error_code="command_rejected", conn=conn
                )

            self.queue.succeed(
                job.job_id,
                {
                    "rejected": verdict.reason,
                    "message": verdict.message,
                    "text": None,
                    "model": model_key,
                    "command_ms": command_ms,
                },
                publish=publish_rejected,
            )
            return

        def publish(conn) -> None:
            self.history.add_variant(
                dictation_id, KIND_COMMAND_RESULT, rewritten, model=model_key, conn=conn
            )
            self.history.set_state(dictation_id, "done", polish_model=model_key, conn=conn)

        accepted = self.queue.succeed(
            job.job_id,
            {
                "rejected": None,
                "text": rewritten,
                "unchanged": is_unchanged(selection, rewritten),
                "model": model_key,
                "command_ms": command_ms,
            },
            publish=publish,
        )
        if not accepted:
            # Cancelled while the model was running. `_run_asr` has always checked this;
            # a command that ignored it left a record reading "rewriting" forever.
            self.history.set_state(dictation_id, "cancelled", error_code="cancelled")

    def _run_repolish(self, job) -> None:
        """The ONLY path that leaves this Mac, and only because Anthony pressed a button.

        Runs the `claude` CLI with an empty working directory and a stripped environment
        so no project instructions, skills, or MCP servers can rewrite the request — a
        lesson carried over from personal-plaud, where a templated run came back as chat.
        """
        payload = json.loads(job.input_ref)
        dictation_id = int(payload["dictation_id"])
        text = payload["text"]

        from .prompts import SYSTEM_PROMPT

        claude = Path.home() / ".local" / "bin" / "claude"
        if not claude.exists():
            raise PFError("polish_failed", request_id=job.request_id,
                          message="The claude command isn't installed on this Mac.")
        try:
            # The transcript goes on STDIN, never in argv. Command-line arguments are
            # readable by any process on this Mac via `ps`, so passing it as an argument
            # would publish Anthony's dictation to every other user-level process for the
            # lifetime of the call. Same reason tokens never go in URLs.
            proc = subprocess.run(
                [str(claude), "-p", "--model", "claude-sonnet-5",
                 "--settings", '{"disableClaudeAiConnectors":true}'],
                input=f"{SYSTEM_PROMPT}\n\n---\n\n{text}",
                cwd="/tmp",
                capture_output=True,
                text=True,
                timeout=120,
                env={
                    "PATH": "/usr/bin:/bin:/usr/local/bin",
                    "HOME": os.environ.get("HOME", str(Path.home())),
                    # USER is load-bearing: without it the claude CLI cannot find its
                    # stored credentials and answers "Not logged in · Please run /login"
                    # even though the same command works in a normal shell. Bisected
                    # 2026-08-05; HOME alone is not enough.
                    "USER": os.environ.get("USER", ""),
                    "CLAUDE_DISABLE_PROJECT_CONFIG": "1",
                },
            )
        except subprocess.TimeoutExpired as exc:
            raise PFError("polish_timeout", request_id=job.request_id) from exc
        if proc.returncode != 0 or not proc.stdout.strip():
            raise PFError("polish_failed", request_id=job.request_id)

        polished = clean_model_output(proc.stdout, fallback=text)

        def publish(conn) -> None:
            self.history.add_variant(
                dictation_id, KIND_CLAUDE, polished, model="claude-sonnet-5", conn=conn
            )

        self.queue.succeed(
            job.job_id, {"text": polished, "polish_model": "claude"}, publish=publish
        )

    def _polish_preserving_breaks(
        self, *, job, text: str, model_key: str, max_tokens: int, hint: str, profile_id: str
    ) -> str:
        """Polish the text without letting the model undo Anthony's line breaks.

        A break in this text is never incidental — it is there because he said "new line"
        or "new paragraph" and the deterministic pass honoured it. Asking a 1.5B model to
        preserve breaks does not work reliably: measured 2026-08-05, qwen2.5-1.5b flattened
        "First point.\\nSecond point.\\n\\nFinal thoughts." into one line even with an
        explicit instruction and a worked example.

        So when (and only when) the text contains breaks, each block is polished on its own
        and the original separators are put back verbatim. The structure then cannot be
        lost, because the model never sees it. Multi-block dictations cost one generation
        per block; the deadline valve covers that — and the fallback it releases already
        has the correct breaks.
        """
        if "\n" not in text:
            result = self.polisher.polish(
                job_id=job.job_id, text=text, model_key=model_key, max_new_tokens=max_tokens,
                vocabulary_hint=hint, profile_id=profile_id, request_id=job.request_id,
            )
            return self._usable(result, text)

        pieces = re.split(r"(\n+)", text)
        out: list[str] = []
        for index, piece in enumerate(pieces):
            if piece.startswith("\n") or should_skip_polish(piece) is not None:
                out.append(piece)  # separators and too-short blocks pass through untouched
                continue
            result = self.polisher.polish(
                job_id=f"{job.job_id}#{index}", text=piece, model_key=model_key,
                max_new_tokens=max_tokens, vocabulary_hint=hint, profile_id=profile_id,
                request_id=job.request_id,
            )
            out.append(self._usable(result, piece))
        return "".join(out)

    # Below this share of the input's word count, a "rewrite" has dropped material rather
    # than tightened it. Polish legitimately removes fillers and resolves self-corrections,
    # which on the measured fixtures costs at most ~40% of the words.
    MIN_KEPT_WORD_RATIO = 0.5

    @staticmethod
    def _usable(result, source: str) -> str:
        """Return the polished text, or the original when the rewrite cannot be trusted.

        Two ways a rewrite is unusable, both silent without this check (found by review,
        2026-08-05):
        - it hit the token cap and stops mid-sentence;
        - it is drastically shorter than the input, meaning the model summarised or gave up.

        Either way the original is pasted instead. Losing the polish is a small annoyance;
        pasting half of what Anthony said, with no signal, is a real loss.
        """
        cleaned = clean_model_output(result.text, fallback=source)
        if result.truncated:
            log.warning("polish hit the token cap; using the unpolished text instead")
            return source
        source_words = len(source.split())
        if source_words >= 8 and len(cleaned.split()) < source_words * Consumer.MIN_KEPT_WORD_RATIO:
            log.warning("polish returned %d words for %d — using the unpolished text instead",
                        len(cleaned.split()), source_words)
            return source
        return cleaned

    # -- helpers -----------------------------------------------------------

    def _tier_for(self, text: str) -> str:
        threshold = int(self.settings.get("polish_tier_threshold_chars"))
        key = "polish_long" if len(text) > threshold else "polish_short"
        return str(self.settings.get(key))

    def _record_job_failure(self, job, code: str) -> None:
        try:
            if job.stage == "asr":
                record = self.history.by_request(job.request_id)
                if record and self.queue.result(job.job_id)[0] == "failed":
                    self.history.set_state(record["id"], "failed", error_code=code)
            elif job.stage in {"polish_local", "repolish"}:
                payload = json.loads(job.input_ref)
                dictation_id = int(payload["dictation_id"])
                if self.queue.result(job.job_id)[0] == "failed":
                    # The raw text was already delivered; a failed polish is a note in
                    # history, not a failed dictation.
                    self.history.set_state(dictation_id, "done", error_code=code)
            elif job.stage == "command":
                payload = json.loads(job.input_ref)
                dictation_id = int(payload["dictation_id"])
                if self.queue.result(job.job_id)[0] == "failed":
                    # A command has no fallback text — unlike polish, there is nothing
                    # already delivered — so a failed command IS a failed record.
                    self.history.set_state(dictation_id, "failed", error_code=code)
        except Exception:  # noqa: BLE001
            log.exception("could not record failure for job %s", job.job_id)

    def _maybe_idle_unload(self) -> None:
        idle_for = int(self.settings.get("idle_unload_seconds"))
        if idle_for <= 0:
            return
        if self.queue.idle_seconds() < idle_for:
            return
        if self.asr.loaded_key is not None:
            log.info("idle %ss — unloading ASR model", idle_for)
            self.asr.unload()
        if self.polisher.alive():
            log.info("idle %ss — killing polish worker (kill == unload)", idle_for)
            self.polisher.kill()

    def _maybe_prune(self) -> None:
        now = time.time()
        # Terminal job rows duplicate the dictation text, so they are purged on a short
        # cycle rather than waiting for the hourly retention pass.
        if now - self._last_job_purge >= 60:
            self._last_job_purge = now
            purged = self.queue.purge_terminal()
            if purged:
                log.debug("purged %d finished job rows", purged)

        if now - self._last_prune < 3600:
            return
        self._last_prune = now
        removed = self.history.prune(
            retention=str(self.settings.get("history_retention")),
            failed_audio_ttl_hours=int(self.settings.get("failed_audio_ttl_hours")),
            now=now,
        )
        if removed["dictations_deleted"] or removed["audio_removed"]:
            log.info("retention pass: %s", removed)

    # -- health ------------------------------------------------------------

    def status(self) -> dict:
        return {
            "asr_loaded": self.asr.loaded_key,
            "polish_loaded": self.polisher.loaded_key,
            "polish_worker_alive": self.polisher.alive(),
            "mlx_active_mb": ASREngine.active_memory_mb(),
            "idle_seconds": round(self.queue.idle_seconds(), 1),
        }
