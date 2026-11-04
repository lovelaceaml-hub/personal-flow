"""HTTP surface. FastAPI, one uvicorn worker, no import-time model loads.

The centrepiece is the **deadline valve** in `/api/dictate`:

    ASR always runs to completion. The polish deadline starts at `raw_ready` (ASR
    completion), not at request start, so a two-minute dictation still gets polished.
    If polish has not finished within `polish_deadline_ms`, we stop WAITING and return
    the vocab-corrected raw text — but the polish job keeps running and lands in history
    as a variant. Pasted text is never auto-replaced.

That last sentence is why the valve is a wait timeout and not a job timeout. Killing the
job at the deadline would be easier and would lose the polish Anthony was promised.
"""

from __future__ import annotations

import hashlib
import json
import logging
import time
import uuid
from pathlib import Path

from contextlib import asynccontextmanager

from fastapi import FastAPI, File, Form, Request, UploadFile
from fastapi.responses import FileResponse, JSONResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles

from .asr import resolved_revisions
from .command import ADHOC_SLUG, build_adhoc, is_unchanged
from .config import CONFIG, resolve_ffmpeg
from .consumer import Consumer, load_vocabulary
from .db import Database
from .errors import PFError
from .history import (
    KIND_CLAUDE,
    KIND_COMMAND_REJECTED,
    KIND_COMMAND_RESULT,
    KIND_COMMAND_SELECTION,
    KIND_COMMAND_SPEC,
    KIND_LOCAL,
    KIND_RAW,
    RECORD_COMMAND,
    History,
)
from .pairing import Pairing
from .prompts import should_skip_polish
from .queue import JobQueue, priority_for
from .settings import Settings
from .tailnet import serve_info
from .vocab import NEWLINE_COMMANDS, apply_vocabulary

log = logging.getLogger("personal-flow.api")

VALID_SOURCES = {"mac", "iphone_app", "iphone_keyboard", "shortcut", "web"}
# A snippet expansion is pasted verbatim into a dictation and copied into a history
# variant. A very long one on a common trigger multiplies across a whole dictation, so it
# is capped — generously, since a signature block or a standard paragraph is the point.
MAX_EXPANSION_CHARS = 2000
# How long the API will wait for transcription before telling the client it failed. The
# consumer's own watchdog exits the process well before this, so hitting it means the
# request sat behind a lot of queued work.
ASR_WAIT_S = 300.0
# Command Mode has no deadline valve, and deliberately so: `/api/dictate` can release the
# raw text when polish is slow because raw text is still Anthony's words. A command has no
# equivalent — half a rewrite is not a rewrite — so it waits, and the Mac's own hard
# timeout is what protects him from waiting forever.
COMMAND_WAIT_S = 300.0
WEB_DIR = Path(__file__).resolve().parent.parent / "web"


def create_app(*, data_dir: Path | None = None, start_consumer: bool = True) -> FastAPI:
    config = CONFIG if data_dir is None else CONFIG.__class__(
        data_dir=Path(data_dir), port=CONFIG.port, dev=CONFIG.dev
    )
    config.ensure_dirs()

    db = Database(config.db_path)
    queue = JobQueue(db)
    settings = Settings(db)
    history = History(db)
    consumer = Consumer(db, queue)
    pairing = Pairing(db)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        if start_consumer and not consumer.is_alive():
            consumer.start()
        yield
        consumer.stop()

    app = FastAPI(title="Personal Flow", docs_url=None, redoc_url=None, lifespan=lifespan)
    app.state.config = config
    app.state.db = db
    app.state.queue = queue
    app.state.settings = settings
    app.state.history = history
    app.state.consumer = consumer
    app.state.pairing = pairing
    app.state.started_at = time.time()

    @app.exception_handler(PFError)
    def _pf_error(_request: Request, exc: PFError) -> JSONResponse:
        return JSONResponse(status_code=exc.status_code, content=exc.body())

    @app.middleware("http")
    async def _revalidate_assets(request: Request, call_next):
        """Make the browser check for a new version of the UI on every load.

        The phone page gets pinned to the home screen and then lives in Safari's cache. A
        fix shipped here would otherwise reach the Mac immediately and the phone never —
        the worst kind of update, because both look like they worked. `no-cache` means
        "revalidate", not "do not store": with the ETag StaticFiles already sends, an
        unchanged file is a 304 and costs nothing.
        """
        response = await call_next(request)
        if request.url.path.startswith("/static") or request.url.path in {"/", "/phone"}:
            response.headers["Cache-Control"] = "no-cache"
        return response

    # -- auth --------------------------------------------------------------

    def is_remote(request: Request) -> bool:
        """True when the request came through `tailscale serve` rather than loopback.

        tailscale serve always sets X-Forwarded-For and the daemon binds 127.0.0.1 only,
        so the header's presence is the signal that this request came from off-machine.
        """
        return "x-forwarded-for" in request.headers

    def require_device(request: Request) -> None:
        """Loopback is exempt; anything arriving through tailscale serve is not.

        The token is a header, never a URL parameter, and only its hash is stored.
        """
        if not is_remote(request):
            return
        device = pairing.device_for_token(request.headers.get("x-device-token", ""))
        if device is None:
            raise PFError("unauthorized")
        pairing.touch(device["id"])

    def require_local(request: Request) -> None:
        """Refuse anything that did not originate on this Mac.

        Pairing and device management grant and revoke authority. A stolen phone token
        must not be able to mint a second token or unpair the rest of Anthony's devices,
        so these routes are loopback-only — you have to be sitting at the Mac.
        """
        if is_remote(request):
            raise PFError("unauthorized", message="Do this on the Mac, in Personal Flow's Settings.")

    # -- dictation ---------------------------------------------------------

    @app.post("/api/dictate")
    def dictate(
        request: Request,
        # Every field is optional at the framework level and validated by hand, because
        # FastAPI's own 422 body does not match our frozen error contract.
        audio: UploadFile | None = File(None),
        request_id: str | None = Form(None),
        source: str | None = Form(None),
        polish: str = Form("auto"),
        polish_deadline_ms: str | None = Form(None),
    ) -> JSONResponse:
        require_device(request)
        request_id = _validate_uuid(request_id)
        if source not in VALID_SOURCES:
            raise PFError("invalid_request", request_id=request_id,
                          message=f"source must be one of {', '.join(sorted(VALID_SOURCES))}.")
        if polish not in {"auto", "off"}:
            raise PFError("invalid_request", request_id=request_id,
                          message="polish must be 'auto' or 'off'.")
        if polish_deadline_ms is not None:
            try:
                polish_deadline_ms = int(polish_deadline_ms)  # type: ignore[assignment]
            except ValueError:
                raise PFError("invalid_request", request_id=request_id,
                              message="polish_deadline_ms must be a whole number.") from None
        if audio is None:
            raise PFError("invalid_request", request_id=request_id, message="audio is required.")

        payload = audio.file.read()
        if not payload:
            raise PFError("audio_corrupt", request_id=request_id)
        digest = hashlib.sha256(payload).hexdigest()

        existing = history.by_request(request_id)
        if existing is not None:
            # Idempotency: same audio -> the original's current state; different audio is
            # a client bug we must not silently accept.
            if existing["audio_sha256"] != digest:
                raise PFError("request_conflict", request_id=request_id)
            return JSONResponse(_state_response(history, request_id))

        profile_id = str(settings.get("profile_default"))
        suffix = Path(audio.filename or "audio.wav").suffix or ".wav"
        audio_path = config.recordings_dir / f"{request_id}{suffix}"
        audio_path.write_bytes(payload)

        dictation_id = history.create(
            request_id=request_id,
            source=source,
            profile_id=profile_id,
            audio_sha256=digest,
            audio_path=str(audio_path),
            audio_seconds=None,
        )

        started = time.perf_counter()
        asr_job = queue.submit(
            request_id=request_id,
            stage="asr",
            priority=priority_for(source, "asr"),
            input_ref=str(audio_path),
        )
        state, result, error = queue.wait_for_job(asr_job.job_id, ASR_WAIT_S)
        if state != "done" or result is None:
            raise PFError(error or "asr_failure", request_id=request_id)

        raw_ready = time.perf_counter()
        queue_wait_ms = _queue_wait_ms(queue, asr_job.job_id)
        timings = {
            "queue_wait": queue_wait_ms,
            "asr": int(result["asr_ms"]),
            "vocab": int(result["vocab_ms"]),
            "polish": 0,
            "total": 0,
        }
        fallback_text = result["fallback_text"]
        # What the polish model is given: vocabulary and newline commands applied, snippet
        # expansions NOT (consumer.py explains why). Older job rows predate the field.
        polish_input = result.get("polish_input", fallback_text)

        skip_reason = None
        if polish == "off":
            skip_reason = "disabled"
        elif not settings.get("polish_enabled"):
            skip_reason = "disabled"
        else:
            skip_reason = should_skip_polish(polish_input)

        # Decision log §7: the history-off toggle affects NEW dictations only. Nothing
        # already stored is touched; this dictation simply leaves no trace once it has
        # been delivered. Until this was wired up the switch did nothing at all while
        # reporting "Saved" (found by review, 2026-08-05).
        keep_history = bool(settings.get("history_enabled"))

        def forget() -> None:
            queue.cancel_request(request_id)
            queue.purge_request(request_id)
            history.delete(dictation_id)

        if skip_reason is not None:
            response = _finish(
                history, dictation_id, request_id, fallback_text, result,
                polished=False, reason=skip_reason, polish_model=None, timings=timings,
                started=started, store=keep_history,
            )
            if not keep_history:
                forget()
            return response

        polish_job = queue.submit(
            request_id=request_id,
            stage="polish_local",
            priority=priority_for(source, "polish_local"),
            input_ref=json.dumps(
                {"dictation_id": dictation_id, "text": polish_input, "profile_id": profile_id}
            ),
        )
        history.set_state(dictation_id, "polishing")

        deadline_ms = (
            int(settings.get("polish_deadline_ms"))
            if polish_deadline_ms is None
            else int(polish_deadline_ms)
        )
        # 0 means "wait for it" (the phone/web default) — there is no cursor blinking.
        wait_s = ASR_WAIT_S if deadline_ms == 0 else deadline_ms / 1000.0
        pstate, presult, perror = queue.wait_for_job(polish_job.job_id, wait_s)
        timings["polish"] = round((time.perf_counter() - raw_ready) * 1000)

        if pstate == "done" and presult is not None:
            response = _finish(
                history, dictation_id, request_id, presult["text"], result,
                polished=True, reason=None, polish_model=presult.get("polish_model"),
                timings=timings, started=started, store=keep_history,
            )
            if not keep_history:
                forget()
            return response

        # Deadline missed, or polish failed. Either way the client pastes the fallback and
        # the job (if still running) finishes into history on its own.
        reason = "deadline" if pstate in {"queued", "running"} else "worker_error"
        if pstate == "failed" and perror in {"polish_timeout", "polish_failed", "worker_crashed"}:
            reason = "worker_error"
        response = _finish(
            history, dictation_id, request_id, fallback_text, result,
            polished=False, reason=reason, polish_model=None, timings=timings, started=started,
            store=keep_history,
        )
        if not keep_history:
            # The polish is still running and now has nowhere to land — cancel it rather
            # than let it try to write a variant to a deleted dictation.
            forget()
        return response

    # -- command mode (Phase 4) --------------------------------------------

    @app.post("/api/command")
    def command(
        request: Request,
        # Same hand-validation-not-pydantic reason as `/api/dictate`: FastAPI's own 422
        # body is not the frozen error shape.
        instruction_audio: UploadFile | None = File(None),
        request_id: str | None = Form(None),
        source: str | None = Form("mac"),
        selection_text: str | None = Form(None),
        instruction_text: str | None = Form(None),
    ) -> JSONResponse:
        """Rewrite the text Anthony had selected, by applying what he just said about it.

        **Read `docs/WISPR-GAP-ANALYSIS.md` item B3 before changing the shape of this
        route.** It is built around a `CommandSpec`, not a bare instruction string, so that
        B3's saved commands are a new *producer* of specs rather than a rewrite of this
        code. `command.slug`/`command.name` are on the wire today (carrying `adhoc`) for
        the same reason: a client that renders them needs no change when a saved command
        starts filling them in.

        The ordering below is the safety contract:

            validate → **store the selection in history** → transcribe → rewrite → guard

        The selection is on disk before the model is asked for anything. Everything after
        that point can fail, be refused, or be cancelled without his text being at risk.
        """
        require_device(request)
        request_id = _validate_uuid(request_id)
        if source not in VALID_SOURCES:
            raise PFError("invalid_request", request_id=request_id,
                          message=f"source must be one of {', '.join(sorted(VALID_SOURCES))}.")

        selection = selection_text or ""
        if not selection.strip():
            raise PFError("no_selection", request_id=request_id)
        max_chars = int(settings.get("command_max_selection_chars"))
        if len(selection) > max_chars:
            raise PFError(
                "invalid_request", request_id=request_id,
                message=f"That selection is {len(selection)} characters; the limit is "
                        f"{max_chars}. Select less, or raise it in Settings.",
            )

        typed = (instruction_text or "").strip()
        if bool(instruction_audio) == bool(typed):
            raise PFError(
                "invalid_request", request_id=request_id,
                message="Send exactly one of instruction_audio or instruction_text.",
            )

        payload = instruction_audio.file.read() if instruction_audio is not None else b""
        if instruction_audio is not None and not payload:
            raise PFError("audio_corrupt", request_id=request_id)
        # `dictations.audio_sha256` is NOT NULL and is what makes a replay identifiable.
        # A typed instruction has no audio, so it hashes its own text — the same job:
        # "is this the same request, or a different one wearing the same id?".
        #
        # The SELECTION is part of that identity. Hashing only the instruction meant the
        # same id with the same words about a *different* piece of text handed back the
        # first rewrite instead of `request_conflict` (found by review, 2026-08-06).
        digest = hashlib.sha256(
            (payload or typed.encode("utf-8")) + b"\x00" + selection.encode("utf-8")
        ).hexdigest()

        existing = history.by_request(request_id)
        if existing is not None:
            if existing["kind"] != RECORD_COMMAND or existing["audio_sha256"] != digest:
                raise PFError("request_conflict", request_id=request_id)
            return JSONResponse(_command_state_response(history, request_id))

        profile_id = str(settings.get("profile_default"))
        audio_path = None
        if instruction_audio is not None:
            suffix = Path(instruction_audio.filename or "audio.wav").suffix or ".wav"
            audio_path = config.recordings_dir / f"{request_id}{suffix}"
            audio_path.write_bytes(payload)

        started = time.perf_counter()
        dictation_id = history.create(
            request_id=request_id,
            source=source,
            profile_id=profile_id,
            audio_sha256=digest,
            audio_path=str(audio_path) if audio_path else None,
            audio_seconds=None,
            kind=RECORD_COMMAND,
        )
        # THE promise from PLAN.md's risk register, kept before anything else can happen:
        # the original selection is in history before a single token is generated.
        history.add_variant(dictation_id, KIND_COMMAND_SELECTION, selection)

        timings = {"queue_wait": 0, "asr": 0, "vocab": 0, "command": 0, "total": 0}

        # History-off must leave no trace of a NEW record, and that has to hold on the
        # paths that FAIL as well as the one that succeeds. A refused rewrite used to keep
        # the whole record — his selection, the instruction, the refused text, and the job
        # row that carries the selection inline — because the raise happened before this
        # was even read (found by review, 2026-08-06).
        keep_history = bool(settings.get("history_enabled"))

        def forget() -> None:
            queue.cancel_request(request_id)
            queue.purge_request(request_id)
            history.delete(dictation_id)

        def give_up(code: str, *, message: str | None = None, state: str = "failed"):
            if keep_history:
                history.set_state(dictation_id, state, error_code=code)
            else:
                forget()
            raise PFError(code, request_id=request_id, message=message)

        if instruction_audio is not None:
            asr_job = queue.submit(
                request_id=request_id,
                stage="asr",
                priority=priority_for(source, "asr"),
                input_ref=str(audio_path),
            )
            state, result, error = queue.wait_for_job(asr_job.job_id, ASR_WAIT_S)
            if state != "done" or result is None:
                give_up(error or "asr_failure")
            timings["queue_wait"] = _queue_wait_ms(queue, asr_job.job_id)
            timings["asr"] = int(result["asr_ms"])
            timings["vocab"] = int(result["vocab_ms"])
            # Vocabulary ONLY. Not `polish_input` (which has also had spoken "new line"
            # turned into real breaks) and not `fallback_text` (which has also had snippets
            # expanded). Both of those passes exist to shape text that gets pasted; an
            # instruction is never pasted, and a snippet expanding inside "make this more
            # formal" would be nonsense.
            instruction = apply_vocabulary(
                result["raw_text"], load_vocabulary(db, profile_id)
            ).strip()
        else:
            instruction = typed
            # A command row's `raw` variant is "what he asked for", and history reads it
            # that way. Nothing wrote one on the typed path, so a typed command showed a
            # rewrite with no visible instruction — true, and useless for working out why
            # the rewrite came out the way it did.
            history.add_variant(dictation_id, KIND_RAW, instruction)

        if not instruction:
            give_up(
                "invalid_request",
                message="I didn't catch an instruction — nothing was changed.",
            )

        spec = build_adhoc(instruction, max_new_tokens=int(settings.get("command_max_tokens")))
        # Which command ran, stored where a replay can find it. Phase 4 only ever writes
        # `adhoc`, but `_command_state_response` used to hard-code that — so a replayed
        # saved command (B3) would have reported itself as a spoken one, which is exactly
        # the kind of "additive, honestly" claim this seam exists to keep.
        history.add_variant(dictation_id, KIND_COMMAND_SPEC, json.dumps(spec.identity()))
        command_job = queue.submit(
            request_id=request_id,
            stage="command",
            priority=priority_for(source, "command"),
            input_ref=json.dumps(
                {
                    "dictation_id": dictation_id,
                    "selection": selection,
                    "profile_id": profile_id,
                    **spec.to_payload(),
                }
            ),
        )
        history.set_state(dictation_id, "rewriting")
        cstate, cresult, cerror = queue.wait_for_job(command_job.job_id, COMMAND_WAIT_S)
        if cstate != "done" or cresult is None:
            give_up(cerror or "polish_failed")
        if cresult.get("rejected"):
            # The guards refused it. Nothing is pasted and his text is exactly as he left
            # it; the record (including the refused rewrite) stays unless history is off.
            give_up("command_rejected", message=cresult.get("message"))

        rewritten = cresult["text"]
        timings["command"] = int(cresult.get("command_ms", 0))
        timings["total"] = round((time.perf_counter() - started) * 1000)
        if keep_history:
            history.mark_delivered(dictation_id, rewritten, polished=True)
            history.set_timings(dictation_id, timings)
        else:
            forget()

        return JSONResponse(
            {
                "request_id": request_id,
                "rewritten_text": rewritten,
                "instruction_text": instruction,
                "unchanged": bool(cresult.get("unchanged")),
                "model": cresult.get("model"),
                "command": {"slug": spec.slug, "name": spec.name},
                "timings_ms": timings,
                "history_id": dictation_id if keep_history else None,
            }
        )

    @app.get("/api/dictations/{request_id}")
    def get_dictation(request: Request, request_id: str) -> JSONResponse:
        require_device(request)
        return JSONResponse(_state_response(history, _validate_uuid(request_id)))

    @app.post("/api/dictations/{request_id}/cancel")
    def cancel_dictation(request: Request, request_id: str) -> dict:
        require_device(request)
        request_id = _validate_uuid(request_id)
        record = history.by_request(request_id)
        if record is None:
            raise PFError("not_found", request_id=request_id)
        cancelled = queue.cancel_request(request_id)
        # Only a dictation still in flight becomes "cancelled". Rewriting the state of one
        # that already delivered text would make history lie about what was pasted.
        if record["delivered_text"] is None:
            history.set_state(record["id"], "cancelled", error_code="cancelled")
        return {"request_id": request_id, "cancelled_jobs": cancelled}

    @app.post("/api/repolish")
    def repolish(request: Request, body: dict) -> dict:
        """The only cloud path in the product, and only on an explicit press."""
        require_device(request)
        history_id = int(body.get("history_id", 0))
        engine = str(body.get("engine", "claude"))
        if engine != "claude":
            raise PFError("invalid_request", message="engine must be 'claude'.")
        record = history.by_id(history_id)
        if record is None:
            raise PFError("not_found")
        if record["kind"] == RECORD_COMMAND:
            # A command row's `raw` variant is the spoken INSTRUCTION, so re-polishing one
            # would send "make this more formal" to Claude and file the answer against the
            # rewrite. The web UI already hides the button; this is the route saying no.
            raise PFError(
                "invalid_request",
                message="Re-polish works on dictations. This is a Command Mode rewrite.",
            )
        source_variant = history.variant(history_id, KIND_LOCAL) or history.variant(history_id, KIND_RAW)
        if source_variant is None:
            raise PFError("not_found", message="That dictation has no text to re-polish.")

        job = queue.submit(
            request_id=record["request_id"],
            stage="repolish",
            priority=priority_for(record["source"], "repolish"),
            input_ref=json.dumps({"dictation_id": history_id, "text": source_variant["text"]}),
        )
        state, result, error = queue.wait_for_job(job.job_id, 180.0)
        if state != "done" or result is None:
            raise PFError(error or "polish_failed", request_id=record["request_id"])
        return {"history_id": history_id, "kind": KIND_CLAUDE, "text": result["text"]}

    # -- history / settings / vocabulary -----------------------------------

    @app.get("/api/history")
    def get_history(request: Request, limit: int = 50, offset: int = 0) -> dict:
        require_device(request)
        return {"items": history.recent(limit=limit, offset=offset)}

    @app.get("/api/history/last")
    def get_last(request: Request) -> dict:
        """The last delivered dictation.

        NOT currently used by the Mac app: its paste-last hotkey replays an in-memory copy,
        which is faster but empty after a relaunch. This route exists so a future version
        (and the Phase 2 phone page) can offer paste-last that survives a restart. Recorded
        honestly in docs/DEFERRED.md rather than claimed as wired up.
        """
        require_device(request)
        record = history.latest_delivered()
        if record is None:
            raise PFError("not_found", message="Nothing has been dictated yet.")
        return {
            "history_id": record["id"],
            "request_id": record["request_id"],
            "text": record["delivered_text"],
            "polished": bool(record["delivered_polished"]),
        }

    @app.delete("/api/history/{history_id}")
    def delete_history(request: Request, history_id: int) -> dict:
        require_device(request)
        if not history.delete(history_id):
            raise PFError("not_found")
        return {"deleted": history_id}

    @app.get("/api/settings")
    def get_settings(request: Request) -> dict:
        require_device(request)
        return settings.all()

    @app.put("/api/settings")
    def put_settings(request: Request, body: dict) -> dict:
        require_device(request)
        settings.update(body)
        return settings.all()

    @app.get("/api/vocabulary")
    def get_vocabulary(request: Request) -> dict:
        require_device(request)
        rows = db.conn.execute("SELECT * FROM vocabulary ORDER BY id DESC").fetchall()
        return {"items": [dict(row) for row in rows]}

    @app.post("/api/vocabulary")
    def add_vocabulary(request: Request, body: dict) -> dict:
        require_device(request)
        wrong = str(body.get("wrong", "")).strip()
        correct = str(body.get("correct", "")).strip()
        profile_id = str(body.get("profile_id", "general")).strip() or "general"
        if not wrong or not correct:
            raise PFError("invalid_request", message="Both the misheard text and the correction are required.")
        with db.write() as conn:
            conn.execute(
                "INSERT INTO vocabulary(wrong, correct, profile_id, enabled, created_at) "
                "VALUES (?, ?, ?, 1, ?) "
                "ON CONFLICT(profile_id, wrong) DO UPDATE SET correct = excluded.correct, enabled = 1",
                (wrong, correct, profile_id, time.time()),
            )
        return {"wrong": wrong, "correct": correct, "profile_id": profile_id}

    @app.delete("/api/vocabulary/{entry_id}")
    def delete_vocabulary(request: Request, entry_id: int) -> dict:
        require_device(request)
        with db.write() as conn:
            deleted = conn.execute("DELETE FROM vocabulary WHERE id = ?", (entry_id,)).rowcount
        if not deleted:
            raise PFError("not_found")
        return {"deleted": entry_id}

    @app.post("/api/vocabulary/quick-learn")
    def quick_learn(request: Request, body: dict) -> dict:
        """"It misheard this — fix it", from a history row.

        The only thing this adds over the plain vocabulary route is that it takes the
        dictation's own profile, so a correction learned from church dictation lands in
        the church profile rather than leaking across the work boundary. Decision log
        §22: this is one explicit tap, never silent watching of what Anthony types.
        """
        require_device(request)
        wrong = str(body.get("wrong", "")).strip()
        correct = str(body.get("correct", "")).strip()
        if not wrong or not correct:
            raise PFError("invalid_request",
                          message="Both the misheard words and the correction are required.")
        if wrong.lower() == correct.lower():
            raise PFError("invalid_request",
                          message="Those are the same — type what it should have said.")
        record = history.by_id(int(body.get("history_id", 0)))
        if record is None:
            raise PFError("not_found", message="That dictation is no longer in history.")
        profile_id = record["profile_id"] or "general"
        with db.write() as conn:
            conn.execute(
                "INSERT INTO vocabulary(wrong, correct, profile_id, enabled, created_at) "
                "VALUES (?, ?, ?, 1, ?) "
                "ON CONFLICT(profile_id, wrong) DO UPDATE SET correct = excluded.correct, enabled = 1",
                (wrong, correct, profile_id, time.time()),
            )
        return {"wrong": wrong, "correct": correct, "profile_id": profile_id}

    # -- snippets ----------------------------------------------------------

    @app.get("/api/snippets")
    def get_snippets(request: Request) -> dict:
        require_device(request)
        rows = db.conn.execute("SELECT * FROM snippets ORDER BY id DESC").fetchall()
        return {"items": [dict(row) for row in rows]}

    @app.post("/api/snippets")
    def add_snippet(request: Request, body: dict) -> dict:
        require_device(request)
        trigger = str(body.get("trigger_phrase", "")).strip()
        expansion = str(body.get("expansion", ""))
        profile_id = str(body.get("profile_id", "general")).strip() or "general"
        enabled = body.get("enabled", True)
        if not trigger or not expansion.strip():
            raise PFError("invalid_request",
                          message="A snippet needs both a phrase to say and the text it becomes.")
        # A trigger containing "new line"/"new paragraph" can be saved but can never fire:
        # the deterministic newline pass runs first and eats the phrase out of the text
        # before any snippet is looked up. Saying "Saved" to a snippet that is structurally
        # incapable of working is worse than refusing it.
        if NEWLINE_COMMANDS.search(trigger):
            raise PFError(
                "invalid_request",
                message="Don't use \"new line\" or \"new paragraph\" in a trigger — those "
                        "become real line breaks before the snippet is looked up.",
            )
        if len(expansion) > MAX_EXPANSION_CHARS:
            raise PFError("invalid_request",
                          message=f"That expansion is longer than {MAX_EXPANSION_CHARS} characters.")
        with db.write() as conn:
            conn.execute(
                "INSERT INTO snippets(trigger_phrase, expansion, profile_id, enabled, created_at) "
                "VALUES (?, ?, ?, ?, ?) "
                "ON CONFLICT(profile_id, trigger_phrase) DO UPDATE SET "
                "expansion = excluded.expansion, enabled = excluded.enabled",
                (trigger, expansion, profile_id, 1 if enabled else 0, time.time()),
            )
        return {"trigger_phrase": trigger, "expansion": expansion, "profile_id": profile_id,
                "enabled": bool(enabled)}

    @app.delete("/api/snippets/{entry_id}")
    def delete_snippet(request: Request, entry_id: int) -> dict:
        require_device(request)
        with db.write() as conn:
            deleted = conn.execute("DELETE FROM snippets WHERE id = ?", (entry_id,)).rowcount
        if not deleted:
            raise PFError("not_found")
        return {"deleted": entry_id}

    # -- pairing (loopback only) -------------------------------------------

    def pairing_state(now: float | None = None) -> dict:
        code = pairing.active(now=now)
        return {
            "code": code,
            "devices": pairing.devices(),
            "serve": serve_info(),
        }

    @app.get("/api/pairing")
    def get_pairing(request: Request) -> dict:
        require_local(request)
        return pairing_state()

    @app.post("/api/pairing/code")
    def new_pairing_code(request: Request) -> dict:
        require_local(request)
        pairing.issue()
        return pairing_state()

    @app.delete("/api/pairing/code")
    def cancel_pairing_code(request: Request) -> dict:
        require_local(request)
        pairing.cancel()
        return pairing_state()

    @app.post("/api/pairing/claim")
    def claim_pairing_code(body: dict) -> dict:
        """The ONE route with no token — a phone has nothing to authenticate with yet.

        It is still only reachable from Anthony's own tailnet (the daemon binds loopback
        and `tailscale serve` is tailnet-only), the code lives ten minutes, it is single
        use, and pairing.py throttles wrong guesses. The token is returned here and never
        again.
        """
        claimed = pairing.claim(
            str(body.get("code", "")).strip(), str(body.get("device_name", ""))
        )
        log.info("device paired: id=%s", claimed["device_id"])  # never the token
        return claimed

    @app.delete("/api/devices/{device_id}")
    def revoke_device(request: Request, device_id: int) -> dict:
        require_local(request)
        if not pairing.revoke(device_id):
            raise PFError("not_found")
        return {"revoked": device_id}

    # -- health ------------------------------------------------------------

    @app.get("/api/health")
    def health(request: Request) -> dict:
        # Gated like every other route. It is harmless on loopback, but Phase 2 puts a
        # tailscale serve in front of this daemon and health publishes the data directory,
        # every setting, model paths and queue depth (found by review, 2026-08-05).
        require_device(request)
        ffmpeg = resolve_ffmpeg()
        revisions = resolved_revisions()
        return {
            "ok": all(entry["present"] for entry in revisions.values()) and bool(ffmpeg),
            "uptime_s": round(time.time() - app.state.started_at, 1),
            "port": config.port,
            "dev": config.dev,
            "data_dir": str(config.data_dir),
            "ffmpeg": {"path": ffmpeg, "exists": bool(ffmpeg and Path(ffmpeg).exists())},
            "models": revisions,
            "queue": queue.snapshot(),
            "consumer": consumer.status(),
            "settings": settings.all(),
        }

    # -- web UI ------------------------------------------------------------

    if WEB_DIR.exists():
        app.mount("/static", StaticFiles(directory=str(WEB_DIR)), name="static")

        @app.get("/")
        def index(request: Request):
            """The Mac settings shell — and a signpost for a phone that lands here.

            A browser navigating to a page cannot send the device-token header, so this
            route cannot be token-gated without locking the phone out of its own app. It
            carries no data (every panel behind it is gated and returns 401), but a phone
            that opened the bare address used to get a wall of "Request failed (401)" with
            no hint that /phone existed. Off-machine requests go where they meant to go.
            """
            if is_remote(request):
                return RedirectResponse("/phone", status_code=302)
            return FileResponse(WEB_DIR / "index.html")

        @app.get("/phone")
        def phone() -> FileResponse:
            """The iPhone recording page.

            Served without a token on purpose: a phone that has not paired yet has nothing
            to authenticate with, and it needs this page in order to type the code. The
            page itself contains no history and no settings — every byte of Anthony's data
            behind it comes from a token-gated API call.
            """
            return FileResponse(WEB_DIR / "phone.html")

    return app


# -- helpers ----------------------------------------------------------------


def _validate_uuid(value: str | None) -> str:
    try:
        return str(uuid.UUID(str(value)))
    except (ValueError, AttributeError, TypeError):
        raise PFError("invalid_request", message="request_id must be a UUID.") from None


def _queue_wait_ms(queue: JobQueue, job_id: str) -> int:
    row = queue.db.conn.execute(
        "SELECT created_at, started_at FROM jobs WHERE job_id = ?", (job_id,)
    ).fetchone()
    if row is None or row["started_at"] is None:
        return 0
    return max(0, round((row["started_at"] - row["created_at"]) * 1000))


def _finish(
    history: History,
    dictation_id: int,
    request_id: str,
    text: str,
    asr_result: dict,
    *,
    polished: bool,
    reason: str | None,
    polish_model: str | None,
    timings: dict[str, int],
    started: float,
    store: bool = True,
) -> JSONResponse:
    timings["total"] = round((time.perf_counter() - started) * 1000)
    if store:
        history.mark_delivered(dictation_id, text, polished=polished)
        history.set_timings(dictation_id, timings)
        if not polished:
            history.set_state(dictation_id, "raw_ready" if reason == "deadline" else "done",
                              polish_skipped_reason=reason)
        else:
            history.set_state(dictation_id, "done", polish_model=polish_model,
                              polish_skipped_reason=None)
    return JSONResponse(
        {
            "request_id": request_id,
            "text": text,
            "raw_text": asr_result["raw_text"],
            "polished": polished,
            "polish_skipped_reason": reason,
            "asr_model": asr_result["asr_model"],
            "polish_model": polish_model,
            "timings_ms": timings,
            "history_id": dictation_id,
        }
    )


def _command_state_response(history: History, request_id: str) -> dict:
    """The answer to a replayed `POST /api/command` with the same id and the same input.

    Shaped exactly like a fresh success so an idempotent retry needs no special case on the
    Mac — except that a command whose guards refused it re-raises the refusal rather than
    handing back a rewrite the first attempt already declined to paste.
    """
    record = history.by_request(request_id)
    if record is None:
        raise PFError("not_found", request_id=request_id)
    variants = history.variants(record["id"])

    def latest(kind: str) -> str | None:
        matches = [v["text"] for v in variants if v["kind"] == kind]
        return matches[-1] if matches else None

    if record["error_code"] == "command_rejected":
        raise PFError("command_rejected", request_id=request_id)
    text = record["delivered_text"] or latest(KIND_COMMAND_RESULT)
    if text is None:
        # Still running, or it failed for a reason with no text to show. Either way there
        # is nothing to paste, and saying so beats echoing the instruction back.
        raise PFError(record["error_code"] or "busy_timeout", request_id=request_id)
    selection = latest(KIND_COMMAND_SELECTION) or ""
    spec_json = latest(KIND_COMMAND_SPEC)
    # Read back, never assumed. Both of these were hard-coded — which made a replayed
    # unchanged command tell the Mac to paste (the fresh path deliberately does not), and
    # would have made a replayed SAVED command (B3) call itself "Spoken instruction".
    identity = json.loads(spec_json) if spec_json else {"slug": ADHOC_SLUG, "name": "Command"}
    return {
        "request_id": request_id,
        "rewritten_text": text,
        "instruction_text": latest(KIND_RAW) or "",
        "unchanged": is_unchanged(selection, text) if selection else False,
        "model": record["polish_model"],
        "command": identity,
        "timings_ms": json.loads(record["timings_json"]) if record["timings_json"] else None,
        "history_id": record["id"],
    }


def _state_response(history: History, request_id: str) -> dict:
    record = history.by_request(request_id)
    if record is None:
        raise PFError("not_found", request_id=request_id)
    variants = history.variants(record["id"])
    best = None
    # For a command record the `raw` variant is the spoken INSTRUCTION, not the answer, so
    # preferring it would report "make this more formal" as the dictation's text.
    preference = (
        (KIND_COMMAND_RESULT, KIND_COMMAND_REJECTED, KIND_RAW)
        if record["kind"] == RECORD_COMMAND
        else (KIND_CLAUDE, KIND_LOCAL, KIND_RAW)
    )
    for kind in preference:
        match = [v for v in variants if v["kind"] == kind]
        if match:
            best = match[-1]
            break
    return {
        "request_id": request_id,
        "text": record["delivered_text"] or (best["text"] if best else None),
        "raw_text": next((v["text"] for v in variants if v["kind"] == KIND_RAW), None),
        "polished": bool(record["delivered_polished"]),
        "polish_skipped_reason": record["polish_skipped_reason"],
        "asr_model": record["asr_model"],
        "polish_model": record["polish_model"],
        "timings_ms": json.loads(record["timings_json"]) if record["timings_json"] else None,
        "history_id": record["id"],
        "state": record["state"],
        "variants": [{"kind": v["kind"], "text": v["text"], "model": v["model"]} for v in variants],
    }
