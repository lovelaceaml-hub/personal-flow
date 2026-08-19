# Contracts v1 — frozen 2026-07-29

The cross-language canon. Python (pydantic), the Mac app, and the iOS targets all validate against the golden examples in `contracts/fixtures/`. After Phase 1: **additive changes only** (new optional fields; never rename/remove/change meaning). Any change edits this file AND the fixtures in the same commit, or `test_contracts.py` fails.

**Status:** v1 remains frozen and additive; Step 2 introduces a versioned migration. Profile-expiry errors are likewise unimplemented.

## POST /api/dictate (multipart/form-data)

| field | type | required | notes |
|---|---|---|---|
| `audio` | file | yes | Mac: 16 kHz mono PCM16 WAV. Phone/web: AAC `.m4a` or webm. Server decodes via bundled ffmpeg. |
| `request_id` | UUID string | yes | client-generated; echoed everywhere |
| `source` | string | yes | `mac` \| `iphone_app` \| `iphone_keyboard` \| `shortcut` (reserved — no v1 producer; the Phase 2 Shortcut launches app/page instead of POSTing) \| `web` |
| `polish` | string | no | `auto` (default; tier by length) \| `off` |
| `polish_deadline_ms` | int | no | overrides settings default; `0` = wait forever (phone/web default) |

**Auth:** requests carrying `X-Forwarded-For` (tailscale serve always sets it) require header `X-Device-Token` matching a stored token hash, else 401 `unauthorized`. Local loopback requests without XFF are exempt. Tokens NEVER appear in URLs or logs.

**Deadline math:** the polish deadline is measured from `raw_ready` (ASR completion). ASR always runs to completion. If polish would exceed the deadline (or fails), respond with the fallback text (`polished: false`, `polish_skipped_reason` set) — clients paste that; polish finishes async as a history variant. Pasted text is never auto-replaced. **Fallback text = raw ASR output (Parakeet natively emits punctuation and capitalization) + the deterministic vocab pass + the deterministic newline-command conversion + snippet expansion** (spoken "new line"/"new paragraph" → `\n`/`\n\n`, consuming adjacent sentence punctuation — see `dictate_response_fallback.json`; snippet expansion added Phase 2, see Snippets below). No non-deterministic formatting happens without polish. Note: `polish_timeout`/`polish_failed` error codes can therefore never come from `/api/dictate` — they exist for `/api/repolish` and async-pickup surfaces only.

**200 response:** see `contracts/fixtures/dictate_response_ok.json`. Fields: `request_id, text, raw_text, polished, polish_skipped_reason (null|deadline|disabled|too_short|worker_error), asr_model, polish_model (null when polish skipped), timings_ms{queue_wait,asr,vocab,polish,total}, history_id`.

**Idempotency:** duplicate `request_id` + same audio hash → current state of the original. Same `request_id` + different hash → 409 `request_conflict`.

## Companion routes

- `GET /api/dictations/{request_id}` — current state (used for async polish pickup).
- `POST /api/dictations/{request_id}/cancel`
- `POST /api/repolish` — `{history_id, engine:"claude"}` → new history VARIANT; never overwrites raw/local/delivered text. The only cloud path, always explicit.
- `POST /api/command` — **built Phase 4**, see its own section below.
- `POST /api/vocabulary/quick-learn` — `{history_id, wrong, correct}` → vocabulary pair. **Built Phase 2.** The pair is written into *that dictation's* `profile_id`, not the default, so a correction learned from church dictation stays in the church profile. Rejects a blank half, `wrong == correct` (case-insensitively), and an unknown `history_id` (404).
- Snippets CRUD — `{trigger_phrase, expansion, enabled}`; deterministic post-process expansion. **Built Phase 2** as `GET/POST /api/snippets`, `DELETE /api/snippets/{id}`, with an additive `profile_id` (default `general`), matching vocabulary. POST upserts on `(profile_id, trigger_phrase)`. **Expansion runs LAST, after polish, on both the raw-fallback and polished paths** — the local model never sees a saved expansion, so an address or signature is inserted exactly as typed. The cost, recorded deliberately: a polish that paraphrases the trigger phrase away loses the expansion (a visible non-event he can repeat), which is preferable to a silently reworded signature.
- **Pairing (Phase 2, additive).** `POST /api/pairing/claim` — `{code, device_name}` → `{token, device_id, device_name}`. **The only unauthenticated API route**, because a phone that has not paired has nothing to authenticate with; it is reachable only from the tailnet, the code is single-use and expires in 10 minutes, and wrong guesses are throttled at 10/minute (the attempt is reserved before the code is compared, so the limit holds under concurrent claims). Everything else in this family is **loopback-only** (a request carrying `X-Forwarded-For` gets 401): `GET /api/pairing` → `{code, devices, serve}`, `POST /api/pairing/code` (issues, replacing any outstanding one), `DELETE /api/pairing/code`, `DELETE /api/devices/{id}`. Device listings never contain a token or a token hash.
- **Ungated non-API paths**, exhaustively: `GET /phone` (the recording page), the `/static` mount, and `GET /` — a browser navigating to a page cannot send a header, so none of these can be token-gated without locking the phone out of its own app. They carry no data of Anthony's; every panel behind them is gated. Off-machine, `GET /` **302s to `/phone`** rather than serving the Mac shell. `daemon/tests/test_phone_api.py` pins this exact set: anything new answering 200 without a token is either a hole or a contract change.
- **Snippet triggers may not contain "new line" or "new paragraph".** The deterministic newline pass runs before expansion, so such a trigger could be saved but could never fire; `POST /api/snippets` rejects it with `invalid_request`. Expansions are capped at 2000 characters.
- `GET /api/health` — resolved model revisions (must match the code registry), absolute ffmpeg path (must exist), queue depth, uptime.
- History / settings / vocabulary CRUD; `GET /api/phone-status` (documented, **not implemented** — audit 2026-08-16; Step 1A/12 decide).

## Error taxonomy

Body always: `{"error": {"code", "message", "request_id", "retryable", "user_action"}}` — see `contracts/fixtures/dictate_response_error.json`.

| family | codes |
|---|---|
| input/audio | `invalid_request`, `request_conflict`, `unsupported_audio`, `audio_corrupt`, `audio_too_long` |
| permission | `microphone_denied`, `accessibility_denied`, `keyboard_full_access_off`, `app_group_unavailable` |
| service | `daemon_unreachable`, `model_missing`, `ffmpeg_missing`, `asr_failure`, `polish_failed`, `polish_timeout`, `worker_crashed`, `out_of_memory`, `busy_timeout`, `invalid_response` |
| lifecycle | `cancelled`, `stale_request`, `queue_expired`, `session_dead`, `network_unreachable`, `secure_input_active`, `pasteboard_changed`, `command_rejected` (Phase 4), `no_selection` (Phase 4) |
| auth/signing | `unauthorized`, `pairing_expired`, `profile_expiring`, `profile_expired`, `install_failed` |

**ASR stage result (internal, additive in Phase 2).** The ASR job's result payload gained `polish_input` alongside `fallback_text`. `polish_input` is the vocabulary + newline-command text — what the polish model is given. `fallback_text` is that plus snippet expansions — what the client pastes when polish is skipped. A result without `polish_input` (a job row written before Phase 2) falls back to `fallback_text`.

`invalid_response` is **client-generated only** (added Phase 1, additive): it names the "200 with an unparseable body" case that the rule below requires clients to handle. The daemon never sends it. A hard client timeout is reported as `busy_timeout`.

Rule: any non-200, malformed body, or client timeout → client shows an error state and NEVER pastes/inserts. Recorded audio stays on disk (saved before POST), so no dictation is ever lost. Logs carry request IDs and error codes — never transcript text, tokens, or clipboard contents.

## App Group protocol (`group.com.anthony.personalflow`)

Single-writer files, atomic temp-write + rename. Darwin notifications are wake-up HINTS only; the files are the truth — a missed notification must not lose an action.

```
App Group container/
├── host-state.json                     app writes: session id, generation,
│                                       foreground_ready|background_ready|recording|interrupted|expired,
│                                       heartbeat, can_capture
├── keyboard-state.json                 keyboard writes (Phase 3B): has_full_access,
│                                       app_group_usable, can_read_credentials, seen_at, memory
├── commands/<seq>-<uuid>.json          keyboard writes, append-only: start|stop|cancel
├── results/<request_id>.json           app writes: state, text, is_polished, error
├── acks/<request_id>.json              keyboard writes: inserted|copied|dismissed
└── keyboard-spool/<request_id>.{wav,json}   keyboard writes (Phase 3B), app drains
```

Common envelope (see `contracts/fixtures/appgroup_envelope.json`): `{version, kind, envelope_id, request_id, revision, created_at, expires_at, owner{keyboard_instance_id, generation}, payload}`. Payload keys by kind — `command`: `{sequence: int, action: "start"|"stop"|"cancel"}`; `host_state`: `{host_session_id, generation, state, heartbeat_at, can_capture}`; `result`: `{state, text, is_polished, source, error_code}`; `ack`: `{outcome: "inserted"|"copied"|"dismissed", at}`; `keyboard_state` (Phase 3B, additive): `{has_full_access, app_group_usable, can_read_credentials, seen_at, memory_used_mb, memory_available_mb}` — `request_id` is null, as it describes a keyboard rather than a request.

Darwin names: `com.anthony.personalflow.rec.start` / `.rec.stop` / `.rec.cancel` (keyboard → app), `com.anthony.personalflow.env.updated` (app → keyboard, posted after every write).

Keyboard ack-timeout: after posting `rec.start`, wait 1.5 s for a result file showing `recording` with its request_id; no ack → honest dead-session UI ("Open Personal Flow to start a session"). Auto-insert only when request ID + keyboard instance ID + generation + expiry all match the live keyboard instance; otherwise show an explicit "Insert" button.

**Result states (Phase 3, additive — the field existed in v1, its values are pinned here).** `results/<request_id>.json` is rewritten in place as one dictation progresses: `recording` → `uploading` → one terminal state (`done`, `failed`, `cancelled`, `expired`, `session_dead`). `recording` and `uploading` are **progress, not answers**: the keyboard shows them and keeps waiting; only a terminal state is consumed and the file deleted. Anything the keyboard does not recognise is treated as progress, never as text to insert.

**How long the keyboard waits (Phase 3).** The 1.5 s ack-timeout applies only until the *first* progress state arrives — it answers "is anything listening?". After that there is no fixed deadline, because there is no honest one: ASR plus polish takes as long as it takes, and the Mac's first dictation after an idle unload was measured at ~15 s. The keyboard instead requires `host-state.json`'s heartbeat to stay fresh (<15 s); a stale heartbeat means the app died and the keyboard says so. An absolute cap of 420 s exists so a wedged app cannot leave a spinner up forever. A recording is never lost by any of these paths — the app spooled it to disk before the first byte was sent.

## Phase 3B — the keyboard is a direct `/api/dictate` client (additive)

Phase 3 said, in this file and in PLAN.md: *the keyboard never owns a network path; dictation goes app → daemon and never keyboard → daemon.* That is no longer true, and the change is deliberate. An extension that cannot upload cannot dictate without the app being opened first, which was the entire complaint. So:

- **The keyboard POSTs `/api/dictate` itself**, with `source: iphone_keyboard` (already a valid source in v1) and `polish_deadline_ms: 0`. No daemon route changed; `daemon/` was not touched in this phase.
- **The token lives in a shared Keychain access group**, `$(AppIdentifierPrefix)com.anthony.personalflow.shared`, declared identically in `ios/Config/App.entitlements` and `Keyboard.entitlements`. It is still a Keychain item, still sent as `X-Device-Token`, still never in a URL, never logged, and never written into the App Group container as a file. The free team's profile grants `U68DJQ225F.*`, which covers it (decoded 2026-08-06).
- **The daemon endpoint moved to the App Group `UserDefaults` suite**, because an app extension has its own `standard` defaults and would otherwise not know the Mac's address. Both are migrated once, by the app, from the Phase 3 app-private storage.
- **Retries are still the app's.** A recording the keyboard could not deliver stays in `keyboard-spool/` in the shared container, in exactly the `DictationSpool` format the app already uses — **whatever the error was, including a non-retryable one**. A revoked token or an over-length recording is refused, not destroyed; the app's attempt counter and its "the Mac keeps refusing these" line handle it, and the 14-day sweep is the only thing that ever deletes. `SessionHost` sweeps and drains both spools, oldest first across the two. The keyboard makes one attempt and never retries.
- **Two processes share `keyboard-spool/`**, so it has two invariants. A recording in progress is a `.wav` with no `.json` peer, and `DictationSpool.sweep` therefore leaves a lone wav alone for 15 minutes rather than treating it as an orphan. An upload in flight sets `in_flight_since` on the record (additive, optional); the other side skips a claimed entry until the claim ages past 420 s, which is longer than any client timeout and short enough to survive a process being killed mid-upload.
- **The keyboard's recording cap is 234 s, not the daemon's 240.** The cap is polled, so aiming at exactly the limit produced files the Mac then refused with `audio_too_long` — a self-inflicted failure at the end of four minutes of speech.
- **The keyboard refuses to record at all when it has no token**, rather than letting him speak and discovering it afterwards.
- **No ML in the keyboard, ever.** Unchanged and non-negotiable. The on-device `SpeechTranscriber` fallback stays in the app, which means a keyboard dictation taken while the Mac is unreachable arrives later, in history, rather than instantly in the field.
- **`keyboard-state.json`** (envelope kind `keyboard_state`, additive): `{has_full_access, app_group_usable, can_read_credentials, seen_at, memory_used_mb, memory_available_mb}`. The app cannot read `hasFullAccess` about its own extension, and only the extension can prove the shared Keychain group survived signing; this is how the "Finish setup" card knows which of those is wrong.
- **The command/result/ack protocol is unchanged and still implemented on both sides**, but the shipping keyboard no longer writes commands. It remains for the app's own dictation path and for a future Command Mode on iPhone.

**`is_polished` on the result is load-bearing (Phase 3).** When the Mac is unreachable the container app transcribes on-device with `SpeechTranscriber` and delivers `state: "done"` with `is_polished: false`. That text has had **no** vocabulary pass, **no** snippet expansion and **no** cleanup, and the recording stays spooled so the Mac redoes it properly later. The keyboard and the app both label it rather than passing it off as a finished dictation.

## POST /api/command — Command Mode (Phase 4, additive)

Select text anywhere on the Mac, hold Right ⌥, say what to do with it, and the selection is replaced by the rewrite. `multipart/form-data`, same auth and same idempotency rules as `/api/dictate`.

| field | type | required | notes |
|---|---|---|---|
| `request_id` | UUID string | yes | client-generated; echoed everywhere |
| `selection_text` | string | yes | what he had highlighted, **verbatim** — no trimming, because the rewrite replaces it character for character. Capped by `command_max_selection_chars` (8000). |
| `instruction_audio` | file | one of | 16 kHz mono PCM16 WAV — what he said to do |
| `instruction_text` | string | one of | a typed instruction. **Exactly one** of the two, never both and never neither. |
| `source` | string | no | defaults to `mac`; same closed list as `/api/dictate` |

**200 response:** `{request_id, rewritten_text, instruction_text, unchanged, model, command{slug,name}, timings_ms{queue_wait,asr,vocab,command,total}, history_id}`. `history_id` is null when history is off. `unchanged: true` means the model returned the selection as it was — a legitimate answer to an instruction it could not apply — **and the Mac deliberately does not paste in that case**, because replacing text with itself costs an undo step and teaches nothing.

**`command{slug,name}` is the B3 seam and it is on the wire from day one.** `docs/WISPR-GAP-ANALYSIS.md` item B3 adds saved, named commands (Wispr's "Transforms") on top of this route. Phase 4 always sends `adhoc` / "Spoken instruction"; a client that renders these two fields needs no change when a saved command starts filling them in. Adding `command_slug` to the *request* later is likewise additive.

**Ordering is the safety contract** (PLAN.md risk register, *"Command Mode destroys a selection"*):

    validate → store the selection in history → transcribe the instruction → rewrite → guard → deliver

The original selection is written as a `command_selection` variant **before the model is asked for anything**. Everything after that can fail, be refused, or be cancelled without his text becoming unrecoverable.

**The instruction gets the vocabulary pass and nothing else.** Not the newline-command pass and not snippet expansion: both exist to shape text that gets *pasted*, and an instruction is never pasted.

**Guards, and why they belong to the command rather than the route.** A rewrite is refused — nothing is pasted, `409 command_rejected`, the selection untouched — when it is empty, when it hit the token cap (`finish_reason == "length"`), when it merely echoes the instruction back, or when its word count falls outside the command's own ratio band (the ad-hoc band is 0.4×–3×, and ratios are not applied below 8 words of input). The band is a property of the `CommandSpec`, not a constant, because B3's fixed **Prompt Engineer** command legitimately returns several times its input; `expanding` already exists beside `rewrite` in `daemon/app/command.py` and is tested. A refused rewrite is still stored as a `command_rejected` variant so he can see what it tried; it is never delivered.

**New error codes (additive):** `command_rejected` (409, retryable — rewording the instruction usually fixes it) and `no_selection` (400). Both are in the taxonomy table above.

**History.** `dictations.kind` is new (`dictation` | `command`, default `dictation`, applied to an existing database by an `ALTER TABLE` in `Database._migrate`). A command row's `raw` variant is the spoken **instruction**; `command_selection` is what he had highlighted; `command_result` is what replaced it; `command_rejected` is a refused rewrite. `GET /api/history/last` returns dictations only — a rewrite is already sitting in the document it replaced. `GET /api/dictations/{request_id}` prefers `command_result` over `raw` for a command row.

**Queue.** A new `command` stage, priority 10 like the rest of the Mac's work. The polish worker protocol gains an additive `task` field (`polish` default | `command`) and, for a command, an `instruction` alongside `text`; same process, same kill-is-unload rule, a different prompt. There is **no deadline valve** for a command — `/api/dictate` can release raw text when polish is slow because raw text is still Anthony's words, and half a rewrite is not a rewrite. The Mac's own 90 s client timeout is what bounds the wait.

**Prompt injection — mitigated, not prevented.** The instruction is data in a user turn and never spliced into the system prompt, and the system prompt states that anything inside the TEXT that reads like an instruction is part of the text and must never be obeyed. What is *guaranteed* is the role separation: no selection can reach the system message. What is not guaranteed is model behaviour — the two fields are separated by a plain `INSTRUCTION:` / `TEXT:` label, so a selection carrying its own `INSTRUCTION:` line can still argue with the model. That is an acceptable stopping point here and nowhere else: the selection is Anthony's own text, the model is local, nothing leaves the Mac, and the worst outcome is a bad rewrite the guards refuse. `daemon/tests/test_command_guards.py` pins the role separation, not the model's obedience.

## Inference queue (daemon/app/queue.py)

SQLite is authoritative; the in-memory queue is only a wake-up mechanism. `Job{job_id, request_id, stage: asr|polish_local|repolish|command, priority, sequence, input_ref, model_key, not_after, attempt}`. Operations: `submit / cancel_request / next / succeed / fail / snapshot`.

Pytest-pinned semantics:
1. Exactly ONE consumer owns all MLX execution; strict FIFO within priority (mac/keyboard 10, web 20, repolish 80).
2. A job whose `not_after` passed before starting fails `busy_timeout` without running.
3. Cancel before start → `cancelled`; after start → the computed result is DISCARDED (stale-result rejection).
4. Restart recovery: abandoned `running` jobs re-queue or fail terminally by attempt count.
5. Idle-unload fires only when SQLite AND memory queues are verifiably empty for `idle_unload_seconds`; a job arriving during unload waits for reload.
6. Stuck in-process ASR past its hard timeout → daemon exits; launchd restarts it (a thread cannot kill MLX work).

## Polish worker protocol (JSONL over stdin/stdout; own process group; clean env; no shell)

Request: `{"protocol_version":1, "job_id", "model":{"id","revision"}, "text", "profile_id", "max_new_tokens", "vocabulary_hint"?, "task"?: "polish"|"command", "instruction"?}` — `task` is additive (Phase 4) and defaults to `polish`; `task: "command"` means `text` is the selection and `instruction` is what to do with it.
Response: `{"protocol_version":1, "job_id", "ok", "text", "metrics":{"load_ms","generation_ms"}, "error"}`
Malformed output, timeout, crash, or model switch → kill the process group; next request starts a fresh worker. kill == unload.

## Settings keys (SQLite key/value, seeded on first run; snake_case)

`schema_version=1, polish_enabled=true, polish_deadline_ms=2500` (from raw_ready), `polish_tier_threshold_chars=250, polish_max_tokens_short=400, polish_max_tokens_long=1200, asr_primary="parakeet-v3", asr_fallback="whisper-turbo", polish_short="qwen-short", polish_long="qwen-long", idle_unload_seconds=300, history_enabled=true, history_retention="30d" (7d|30d|3m|forever), max_audio_seconds=240, failed_audio_ttl_hours=24, hotkey="right_command", profile_default="general"`, and — added Phase 4 — `command_max_selection_chars=8000` (valid 100–40000) and `command_max_tokens=1200` (valid 64–8192).

Model KEYS are settings; model PINS are code — `daemon/app/models.py` maps key → `(hf_repo, revision_sha)`. A settings edit can never unpin a revision. Env vars (`PF_DATA_DIR`, `PF_PORT`, `PF_DEV`) are machine concerns only and never overlap settings.
