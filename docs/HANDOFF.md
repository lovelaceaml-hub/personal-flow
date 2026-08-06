# HANDOFF — state as of Phase 2 build complete (2026-08-06)

**Phases 0A, 0B and 1 are closed and tagged. Phase 2 is built and verified end to end over
the real tailnet.** Dictation works on the Mac (hold Right Command) and from the iPhone
browser. The one thing outstanding is Anthony's own ~6-minute phone setup
(`docs/CHECKLISTS.md` → "Phase 2"), which is what closes the phase formally. Phase 3 starts
in a fresh chat.

**Anthony is using this daily.** Anything that breaks the Mac dictation path breaks his
actual workflow — run `scripts/smoke.sh` before touching code, and `mac-app/` is read-only.

## State of the machine
- Repo at `~/Projects/personal-flow`, `main`, pushed. Tags: `phase-0A-good`,
  `phase-0B-good`, `phase-1-good`. Tag `phase-2-good` once Anthony has run the Phase 2
  checklist.
- **Start at Login is ON.** The daemon LaunchAgent also has `RunAtLoad`, so both halves come
  back by themselves after a reboot.
- **Daemon installed and running**: LaunchAgent `com.anthony.personal-flow`, port 8825,
  data in `~/.personal-flow/`. Reinstall with `scripts/install-daemon.sh` (idempotent).
- **Menu-bar app installed**: `/Applications/Personal Flow.app`, bundle id
  `com.anthony.personal-flow-menubar`, signed `Apple Development: alovelace144@gmail.com
  (KV5DSY76JL)`, team `U68DJQ225F`. Microphone + Accessibility granted.
- **NEW: the daemon is shared with the tailnet.** `tailscale serve --https=8444` →
  `http://127.0.0.1:8825`, set up by `scripts/serve-phone.sh`, persistent across reboots
  (`--bg` lives in tailscaled's state, not in this repo). Phone URL:
  `https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone`. Undo with
  `scripts/serve-phone.sh --off`.
- **The Phase 0A spike app was moved to `~/.Trash`** — it carried the SAME bundle id as the
  real app, which confuses TCC. Rebuildable from `spikes/macspike` via
  `scripts/build-macspike.sh` if ever needed.
- Python venv `daemon/.venv` (3.13.12), pinned models, ffmpeg shim — unchanged from 0A.
- iOS project and phone: unchanged from 0B. **Profiles expire 2026-08-12** — the open 0B
  item (re-verify the 7-day reset) is now due.
- Ports: 8825 = live daemon (launchd only), 8826 = dev + e2e, **8444 = tailscale serve**.
  Other projects on this tailnet: 443 → personal-plaud (8823), 8443 → the-room (8091),
  10000 → 3012. **Never touch 8823.** `serve-phone.sh` refuses to steal an occupied slot.
- **No phones are paired right now.** Everything created during verification — the test
  device, a test snippet, a test vocabulary entry and four test dictations — was removed
  from the live database afterwards.

## Verified working (Phase 2)

All of the below ran against the **real** `tailscale serve` proxy, not a simulated
`X-Forwarded-For` header:

| Check | Result |
|---|---|
| `/phone` over the tailnet, no token | 200 (it has to load — that is where he types the code) |
| `/api/history` over the tailnet, no token | 401 `unauthorized` |
| Wrong pairing code | 401, and the real code survives the typo |
| Correct code → token | 43-char token; only its SHA-256 is stored |
| Same code a second time | 401 `pairing_expired` (single use) |
| `/api/history` with the token | 200 |
| Phone tries to mint a code / unpair a device | 401 (loopback-only) |
| Real m4a dictation, `source=web`, `polish_deadline_ms=0` | polished text back, **1917 ms warm** (asr 1238, polish 674) |
| Revoke the device, retry | 401 immediately |

The first request after a daemon restart took 14926 ms (cold model load). **Compare cold
against the restart budget, never against the warm gate.**

**Snippet expansion, live:** a snippet `budget numbers → "Q3 BUDGET PACK v4 (do not reword)"`
turned a real dictation into *"So I was thinking we could meet on Wednesday to go over the
Q3 BUDGET PACK v4 (do not reword)."* — the polished output carries the saved text
**verbatim**, casing and parenthetical intact, because the model never saw it.

**Quick-learn, live:** a correction saved from the phone changed the very next dictation.

**Tests:** 205 fast (model-free) + 16 slow (real inference) + 69 Swift in `mac-app` + 22
Swift in the contracts/keyboard packages. All green. 48 of the fast tests are new:
`test_snippets.py` (13), `test_pairing.py` (15), `test_phone_api.py` (20).

**`scripts/e2e-launchagent.sh` — GREEN**, now including the whole pairing path, a phone
dictation over the proxy, revocation biting immediately, and a check that **no device token
or pairing code ever reaches the log**.

**`scripts/smoke.sh`** gained the phone-door check: the page must answer over the tailnet
*and* the API must still refuse a request with no token. Both halves fail loudly.

## How the Phase 2 pieces actually work

**Pairing (`daemon/app/pairing.py`).** Six-digit code, ten-minute life, single use, at most
one outstanding (issuing a new one deletes the old), row deleted on claim or expiry. Ten
failed claims in a minute closes the door for the rest of that minute — including for the
correct code, because the limit belongs to the endpoint, not to knowing the answer. The
token is returned exactly once; only `sha256(token)` is stored. `POST /api/pairing/claim` is
the only unauthenticated route in the product and CONTRACTS.md says so out loud. Everything
else in the family is loopback-only, so a stolen phone token cannot mint another token or
unpair his other devices.

**The code is stored in the clear, deliberately.** Six digits would fall to a hash in
milliseconds, and storing it plainly lets the settings page redisplay it after a refresh.
What protects pairing is the short life, the single use, tailnet-only reachability, and the
throttle.

**Snippets expand LAST, after polish, on both paths.** `_run_asr` now produces two texts:
`polish_input` (vocabulary + newline commands — what the model sees) and `fallback_text`
(that plus expansions — what gets pasted if polish is skipped). `_run_polish` re-applies
expansions to the model's output. A test asserts the polish stage's input never contains an
expansion. The trade, recorded in `docs/DEFERRED.md`: a polish that paraphrases the trigger
phrase away loses the expansion. That is a visible non-event he can repeat; a silently
reworded signature would not be.

**`daemon/app/tailnet.py` asks tailscale, it does not guess.** `tailscale serve status
--json`, cached 20 s, never raising. A settings page that cannot reach the binary says so
instead of printing a URL that does not work.

## Three defects found by using it, all fixed
1. **`.hidden` had no CSS rule** outside `.panel`/`.toast`, so the pairing panel showed an
   empty code box and a Cancel button with nothing to cancel. Anything the JS hides now
   actually hides.
2. **The ten-second history refresh wiped out a quick-learn form mid-typing** — the whole
   card was replaced under him. The refresh now waits while a form is open.
3. **`/static` was cacheable**, so a fix would reach the Mac immediately and the phone —
   pinned to the Home Screen, living in Safari's cache — never. Assets now revalidate
   (`Cache-Control: no-cache` plus the ETag StaticFiles already sends).

## One defect the smoke gate caught before Phase 2 started
The consumer wrote a history variant **before** calling `queue.succeed()`, then deleted it
again if the job turned out to have been cancelled. `succeed()` notifies waiters before that
compensating delete runs, so a client could read a variant that was about to vanish — it
surfaced as an intermittent test failure, not a theory. `succeed()` now takes a `publish`
callback that runs inside its own transaction and only when the result is accepted, so
acceptance and publication commit together. Writing the variant *after* `succeed()` would
just restore the Phase 1 defect it was guarding against; one transaction has neither window.
`History.add_variant`/`set_state` take an optional `conn` to make that possible.

## Thirteen more found by an independent reviewer — all fixed

A fresh agent with a different rubric (authority / data loss / concurrency / privacy /
does it actually work for him) read the whole change. Full list in the commit message of
`9a69b1b`; the ones worth carrying forward:

1. **A phone dictation was destroyed by any upload failure.** The audio lived only in
   memory and was dropped in the `catch`, while `docs/CONTRACTS.md` and the User Manual
   both promise "no dictation is ever lost". The recording is now kept and offered back
   with **Try sending it again**, reusing the same `request_id` so `/api/dictate`'s
   idempotency returns the original rather than duplicating it.
2. **No client timeout on the phone.** `polish_deadline_ms=0` plus a wedged daemon meant
   "Transcribing" forever with a dead button. Now `AbortSignal.timeout`, and the recording
   survives it.
3. **A 401 mid-upload wrote its explanation into an element the pairing screen had just
   hidden.** `showError` falls back to the toast whenever the dictation screen is hidden.
4. **Double-tapping the record button during Safari's permission sheet orphaned a live
   `MediaStream`** — the orange recording dot stayed on for the life of the page.
5. **The pairing throttle was a check-then-act race**: 32 concurrent claims all passed the
   check before any recorded a failure, so 32 guesses were evaluated in a window meant to
   allow 10. An attempt is now *reserved* before the code is compared and released on
   success. A 32-thread test pins it.
6. **`Database.write()` is now reentrant.** A `publish` callback that forgot `conn=` used
   to roll the OUTER transaction back with an opaque error and a mystery retry. Nesting on
   the same thread now joins the open transaction; only the outermost block commits.
7. **A snippet trigger containing "new line"/"new paragraph" could be saved and could never
   fire** — the newline pass eats the phrase before any lookup. Refused now, with the
   reason. Expansions are capped at 2000 characters.
8. **`GET /` and `/static` were undeclared unauthenticated surfaces.** Off-machine, `/` now
   302s to `/phone` instead of serving a shell full of 401s. `test_phone_api.py` pins the
   exhaustive ungated set — anything new answering 200 without a token is a hole or a
   contract change.
9. Clicking the word "on" beside a snippet flipped the checkbox and saved nothing.

**Two overstated claims, both corrected.** "The AI cleanup never sees them" is true of the
local model and false of **Re-polish with Claude**, which sits in the same history row —
snippets are expanded into the `local_polished` variant and `/api/repolish` sends that
variant to the CLI. And `CONTRACTS.md`'s bold fallback-text formula became false the moment
snippets joined that path, in the same commit that documented them joining it.

**The reviewer independently confirmed as sound** (do not re-examine): every route's guard,
enumerated; `is_remote` fails closed (a loopback client that sets `X-Forwarded-For` itself
gets 401 everywhere, and no header variant dodges it); `apply_snippets` against replacement
syntax, regex metacharacters, self-reference, cascades and backtracking; the `publish`
callback's transaction semantics; no token, code or transcript on any logging path; no XSS
anywhere in either page; and that `smoke.sh`'s door check would go RED if tailscale ever
stopped setting the header it depends on.

## Gotchas for the next session

All Phase 0A/0B/1 gotchas still apply (the microphone entitlement, the TCC diagnostic
recipe, `launchctl bootout` being asynchronous, `python -` and stdin, the prompt cache being
load-bearing, MLX memory rules, model keys vs pins). New ones:

- **The slow test tier needs the venv on PATH.** `cd daemon && .venv/bin/python -m pytest -m slow`
  fails with `ffmpeg_missing` on its own. Run it the way `scripts/verify.sh` does:
  `HF_HUB_OFFLINE=1 PATH="$ROOT/daemon/.venv/bin:$PATH" .venv/bin/python -m pytest -q -m slow`.
- **`tailscale serve status --json` shape.** `Web` is keyed `"host:port"` with
  `Handlers["/"]["Proxy"]`. This build reports no `Self`/`CertDomains` key, so the hostname
  comes from the matching `Web` key. Client 1.100.0 against daemon 1.102.2 warns about a
  version mismatch on stderr and works fine.
- **An auto-checkpoint can commit work in progress under its own message.** A commit called
  "Work in progress: …" appeared mid-session and had to be squashed. Check `git log` before
  writing a commit message, and `git show --stat HEAD` after.
- **A second Claude session was live in this repo at the start of this one** (finishing the
  Phase 1 walkthrough). If files change under you, check `git log` before assuming a bug.
- **The in-app browser could not load the tailnet URL** (it timed out); `curl` from the same
  Mac worked fine. Verify the phone path with `curl`, or on the phone itself.
- MediaRecorder on iOS Safari produces `audio/mp4`; the page picks the mime type by feature
  test and names the upload `.m4a` or `.webm` accordingly, which is what tells the daemon
  how to decode it.
- The phone's token lives in `localStorage`, not the iOS Keychain — a web page has no
  Keychain access. Recorded in `docs/DEFERRED.md`; the Phase 3 native app will use it.

## Contracts

`docs/CONTRACTS.md` v1, with Phase 1's two additive changes and Phase 2's three, all
additive and all documented in the file:
1. `/api/vocabulary/quick-learn` and the snippets CRUD — both were already named in v1;
   Phase 2 pins their exact behaviour (profile inheritance, upsert key, expand-after-polish).
2. The pairing family (`/api/pairing`, `/api/pairing/code`, `/api/pairing/claim`,
   `/api/devices/{id}`) and `GET /phone`, spelling out which routes are loopback-only and
   which one is deliberately unauthenticated.
3. The ASR result payload gained `polish_input` alongside `fallback_text`.

No frozen field changed meaning. The golden fixtures in `contracts/fixtures/` are untouched
and all three runtimes still validate against them.

## Deviations from plan
- The plan says the phone token lives in the iOS Keychain. The **web** page cannot; it uses
  `localStorage`. The native app in Phase 3 will use the Keychain as specified.
- The "Flow Dictate" Shortcut is documented as three steps Anthony performs in the Shortcuts
  app rather than shipped as a file: a `.shortcut` cannot be generated reliably without
  signing it through Apple's tooling, and the shortcut is deliberately trivial (Open URL, no
  token). The checklist is the honest delivery.
- `scripts/make-icon.py` and `daemon/web/icon-180.png` are new and unplanned: an
  Add-to-Home-Screen page with no icon gets a screenshot of itself. The icon is generated by
  a committed script so it is reproducible rather than an unexplained binary.
- No QR code for the pairing URL — `docs/DEFERRED.md` explains why.

## Next phase entry
- Current: **Phase 3 (iPhone keyboard + container app)** in a fresh chat, using the
  checkpoint ladder — no code for rung N+1 until rung N is verified on the physical phone.
- **DO-NOT-TOUCH in Phase 3:** `mac-app/` is read-only. `daemon/` is read-only except where
  the keyboard genuinely needs a new route — and that is a contract amendment, in the same
  commit as the fixtures. `contracts/` and `docs/CONTRACTS.md` are additive-only.
  `ios/PersonalFlow.xcodeproj/project.pbxproj` is frozen — logic goes in the local packages.
- **Due now, from 0B:** re-verify the 7-day profile reset on or after **2026-08-12** with
  `scripts/phone-gates.sh --reinstall`, and exercise the iPhone keyboard in Messages/Mail/a
  third-party app.
- **Hotkey pairing to respect in Phase 4:** paste-last is **double-tap Right Option**, and
  Command Mode is planned as **hold Right Option**. They coexist by construction
  (`DoubleTapDetector` refuses to treat a hold as the first tap) — do not re-bind blind.
- **Anthony's hands-on for Phase 2:** the ~6-minute phone setup in `docs/CHECKLISTS.md`.
  Nothing else is blocking.
