# Wispr Flow analysis → what Personal Flow should take from it

> **Historical gap items.** This analysis is superseded by the relaunch plan. Phase 3B was
> built-but-unproven; these items are evidence, not the active backlog.

Filed 2026-08-06 from *"Wispr Flow App: Product, UX, Architecture, Security, and Market
Analysis"* — an external research report on the product Personal Flow was built to replace.

**This file schedules nothing.** `PLAN.md` is still the canonical plan. This is the reading
of the report against the code as it actually stands after Phase 3, sorted so that a build
session can pick one item up and start. Anthony picks what gets a phase.

**The filter applied to every row.** One user. His Mac and his iPhone. Local-first — speech
never leaves his hardware except the explicit "Re-polish with Claude" button. No
subscription. Roughly half of the report is enterprise procurement (SSO, SCIM, MDM, audit
logs, SOC 2, data residency) and it is all struck out by that filter — see §5, which says so
once so nobody spends an afternoon rediscovering it.

---

## 1. The verdict, before the detail

The useful surprise in the report is how much of it is a list of Wispr's *problems*, and how
many of those problems Personal Flow already does not have. Four of the report's own
**Critical** product-improvement recommendations for Wispr describe things this project
either solved by construction or can never suffer from.

### Where Personal Flow is already ahead — protect these, don't trade them away

| | Wispr, per the report | Personal Flow |
|---|---|---|
| **Processing** | Cloud-only. No offline mode on any platform, no on-prem, no E2E encryption ("the backend must decrypt the audio to transcribe it"), no customer-managed keys, US-only. Every dictation needs the network. | Local. Parakeet + Qwen on his own M1 Pro. The only egress on the normal path is none. |
| **The iPhone keyboard** | Cannot type. The report lists *"Redesign the iPhone keyboard experience to provide at least a compact manual typing and punctuation surface"* as one of four **Critical** improvements, and it is a repeated App Store complaint. | Full QWERTY from day one — Decision 2, locked 2026-07-29, before this report existed. |
| **Delivery reliability** | The dominant Android complaint. A representative Play review: *"It's really great and really awful"* — accurate when it works, but it drops text on the clipboard instead of inserting it. | Audio hits disk before a byte is sent; the retry re-uses the same `request_id` and `/api/dictate` is idempotent; nothing is lost by a dropped network, a killed app, or a reboot. |
| **Programmability** | The report's top **High** improvement: *"Publish a supported API, webhook and audit-event platform."* Today Wispr has no general transcription API, no SDK, no CLI, no webhooks, and its export API is sunset. | A documented local HTTP API since Phase 1, plus frozen contracts and golden fixtures. |
| **Retention clarity** | **Critical**: *"Publish one authoritative data-retention matrix."* The report could not establish default retention for ordinary dictation, logs, or backups from public sources. | Every artefact's lifetime is a setting or a constant, in one SQLite file, on his own disk. He can *have* the matrix — see A5. |
| **Price** | $15/month, $144/year, no lifetime option. | Zero. |

### Parity — already built, no action

Push-to-talk hold; hands-free tap-tap toggle; cancel mid-dictation; paste-last; personal
dictionary with quick-learn; voice snippets; filler removal, self-correction resolution,
punctuation and list auto-formatting; history with variants and retention tiers; phone
dictation; a custom iPhone keyboard.

### Behind — this is the actual backlog (§3)

Context awareness · tone/style presets · a transforms library · backtrack at the cursor ·
usage statistics · scratchpad/notes · iOS system integration (widgets, Action Button,
Shortcuts) · input-device picker · long-form recording (240 s cap vs Wispr's 20 minutes) ·
configurable bindings · dictionary import · live feedback while recording.

---

## 2. Capability map

Report capability → what exists here today → verdict. Item IDs point into §3.

| Wispr capability | Personal Flow today | Verdict |
|---|---|---|
| System-wide dictation, hold-to-talk | `HotkeyManager` + `AudioRecorder` + `Paster` (Right Command) | Parity |
| Hands-free / lock-on mode | `DoubleTapDetector`, tap-tap Right Command | Parity |
| Smart Formatting (punctuation, caps, paragraphs, lists) | `daemon/app/prompts.py` `SYSTEM_PROMPT` + four few-shots | Parity |
| Natural-speech cleanup, self-corrections | Same, with the numeric and word self-correction examples 0A proved were needed | Parity |
| Backtrack / revision history | Variants are stored (`raw` / `local-polished` / `claude-repolished`) but only reachable in the web history — not at the cursor | **A3** |
| Command Mode (select text, speak an instruction) | Phase 4, planned, hold Right Option | Scheduled |
| Transforms — named, saved, shortcut-bound rewrites, writing samples | None | **B3** |
| Prompt Engineer transform | None | **B3** |
| Context Awareness (reads the active app's text) | None | **B1** |
| Screen OCR | None | **No** (§5) |
| Personal Dictionary | `/api/vocabulary`, deterministic wrong→correct pass, per-source profiles | Parity, and local-only where Wispr's always syncs |
| Dictionary CSV import | None — Phase 5 migrates ~12 words by hand | **A4** |
| Automatic dictionary suggestions | None; quick-learn is manual by decision | **C2** |
| Snippets | `/api/snippets`, deterministic post-polish trigger match | Parity |
| App-dependent writing styles / tone presets | None | **B2** |
| Shortcut customisation, 4 bindings per action, mouse buttons | `hotkey` is the only binding in settings; the rest are constants | **A6** |
| Copy / paste last transcript | Double-tap Right Option | Parity |
| Desktop history and statistics | History yes; statistics no | **B7** |
| Scratchpad / Notes | None | **B5** |
| iPhone widgets, Siri, Spotlight, Control Center | A "Flow Dictate" Shortcut from Phase 2 only | **B4** |
| Notetaker (meetings, speakers, summaries) | None | **No** — `personal-plaud` owns this (§5) |
| Notetaker MCP endpoint | None | **B6**, inverted — expose *our* data |
| IDE support (screen-reader mode in Cursor/VS Code) | None | Folded into **B1** |
| Terminal / Electron insertion | Phase 1's frozen 5-app walkthrough includes one Electron app | Parity, extend to a matrix in **B1** |
| 20-minute desktop session cap | `max_audio_seconds` = 240 | **A1** — we are five times tighter than the product we're replacing |
| Live waveform, mic switching, cancel on the Flow Bar | Menu-bar icon states only; no waveform, no device picker | **A2**, **C3** |
| Offline transcription | Not applicable — we are the offline product | Ahead |
| 100+ languages | English only, Decision 8 | **No** |
| SSO / SCIM / MDM / audit / admin portal | — | **No** |

---

## 3. The backlog

Each item: what, why the report supports it, where it lands in this repo, what it costs,
and what "done" looks like. Nothing here changes Phase 4's scope — Phase 4 ships as planned.

### A — small, high leverage, could ride alongside Phase 4

**A1. Long-form dictation.** `max_audio_seconds` defaults to 240. Wispr allows twenty
minutes on desktop and the report only flags its *Android* five-minute cap as a limitation —
we are tighter than the platform it calls out. Four minutes is enough for a message and not
enough for a section of a document, which the report names as a primary use case ("dictate
one section at a time → hands-free mode"). Raise the default, keep a ceiling that protects
the queue, and make the cap *deliver* rather than discard (the iPhone recorder already does
this — `DictationRecorder`'s cap sends what it captured; the Mac path should match).
Where: `daemon/app/db.py` `DEFAULT_SETTINGS`, `settings.py` validation, `AudioRecorder`.
Cost: small. Risk: ASR and polish latency scale with length — measure warm p50/p95 at the
new ceiling before changing the default, and keep the deadline valve honest.
Done when: a fifteen-minute fixture transcribes, the cap delivers instead of dropping, and
the latency numbers at the ceiling are in `bench/`.

**A2. A recording HUD.** Wispr's Flow Bar shows recording state, a live waveform, elapsed
time and cancel. The report identifies the *absence* of live confirmation as Wispr's
characteristic UX risk ("the user receives less live confirmation and must trust the
recording state until processing finishes") — and Personal Flow currently gives even less: a
menu-bar icon. A small always-on-top pill with a level meter, elapsed time, the cap
countdown and a cancel target closes that gap without needing streaming ASR.
Where: `mac-app/Sources/PersonalFlowMenuBar/` — and Phase 4 already needs an overlay pill for
Command Mode, so build one, use it twice.
Cost: small-medium. Risk: an overlay that steals focus breaks the paste path; it must be
non-activating.
Done when: the pill shows real input levels, never takes focus, and the 5-app walkthrough
passes with it up.

**A3. Backtrack at the cursor.** Both variants of every dictation are already in SQLite; the
only way to reach the raw one is the web page. Wispr's Backtrack lets the user step back
through AI formatting where they are. Extend double-tap Right Option: first double-tap pastes
the last polished text (today's behaviour, unchanged), a second within the window replaces it
with the raw variant. Never auto-replace — Decision 4 already forbids it, this is an explicit
gesture.
Where: `DictationStateMachine`, `ClipboardRestorePolicy`, `GET /api/history/last`.
Cost: small. Risk: the replace-what-I-just-pasted path is exactly where a stale
`changeCount` guard bites; it must reuse the existing restore policy, not a new one.
Done when: raw↔polished cycling works in the frozen 5-app list and the guard tests still pin
the clipboard behaviour.

**A4. Dictionary and snippet import/export.** Wispr supports CSV dictionary import; the
report notes its duplicate-handling is undocumented, which is a hint to specify ours. Phase 5
has to migrate ~12 Wispr dictionary words and 3 snippets by hand — that's the first user, and
bulk edit is the recurring one.
Where: `/api/vocabulary`, `/api/snippets`, a textarea in the web Dictionary and Snippets tabs.
Cost: small. Risk: none material; make conflict behaviour explicit (last-write-wins vs skip)
and test idempotence, since the vocab pass already promises it.
Done when: the Wispr migration in Phase 5 is a paste instead of twelve form submissions.

**A5. A Diagnostics tab, and the retention matrix.** The report's two most-repeated
procurement complaints are that Wispr publishes no retention matrix and no performance
numbers. Both are trivially answerable here and currently answered nowhere the user can see:
model revisions and pinned SHAs, the resolved ffmpeg path, warm/cold state, queue depth, last
error, last dictation's ASR/polish split — all already in `/api/health` and the queue — plus
a written table of exactly what is stored, where, and for how long.
Where: a `Diagnostics` tab in `daemon/web/`, and a retention section in `docs/USER-MANUAL.md`.
Cost: small. Risk: none. It is mostly rendering what `/api/health` already returns.
Done when: he can answer "what happened to that dictation, and what is still on disk"
without a terminal.

**A6. Bindings in settings.** Already in `DEFERRED.md`; the report gives it weight. Wispr
allows up to four bindings per action including mouse buttons, and the report's strongest
user-value evidence is the accessibility cluster — a cerebral-palsy user's review, plus
motor-impairment and RSI use cases, where mouse-button or alternative activation is the point
rather than a preference. `HotkeyBindings` bakes the codes in as constants and `hotkey` is the
only settings key.
Where: `daemon/app/db.py`, `HotkeyBindings`, `HotkeyManager`.
Cost: small-medium. Risk: rebinding blind breaks the Right Option pairing — paste-last is a
double-tap and Command Mode is a hold on the *same* key, and they coexist only because
`DoubleTapDetector` refuses to read a hold as a tap. Any binding UI must preserve that
invariant, and it should refuse OS-reserved combinations rather than silently not working.
Done when: he can rebind from the Settings tab, the hold/tap pair still coexists, and an
invalid binding is rejected with a reason.

### B — one phase each

**B1. Context Awareness (Mac).** The single largest accuracy lever in the report that we
don't have. Wispr reads the active application's accessibility text so capitalisation, names,
vocabulary and continuation reflect what is already on screen. Personal Flow already holds
the Accessibility permission and Phase 4 will already read the selection through AX, so the
capability is a short step from where the code will be. Feed the focused field's surrounding
text to the polish prompt as context and to the vocab pass as bias.
Fold in the report's IDE trick while you're there: Wispr's "vibe-coding support" is nothing
more than *turning on the editor's screen-reader accessibility mode* in Cursor, VS Code and
Windsurf so AX text becomes readable. That is a settings note and a documentation line, not
an integration.
Where: `PersonalFlowMenuBar` (AX read) → a new optional field on `/api/dictate` → `polish.py`
and `vocab.py`.
Cost: medium. Risk: this is the one item that genuinely widens what the app can see. Rules,
non-negotiable: never in a secure field (the existing secure-input detection already gates
the paste path — reuse it, don't re-derive it); an app deny-list in settings; a hard cap on
how much surrounding text is read; and it never reaches the network, because nothing here
does. That last point is why this is a much smaller decision for us than the report makes it
for Wispr — the report's objection is *cloud* capture surface.
**Do not** build Screen OCR. It is the highest-cost, lowest-trust piece of Wispr's context
stack, it is off by default even there, and AX text delivers most of the accuracy.
Done when: proper nouns visible on screen survive a dictation that previously mangled them,
measured against a fixture, with the deny-list and secure-field drills in the checklist.

**B2. Tone presets, and per-app defaults.** `DEFERRED.md` already carries "per-app polish tone"
as an optional Phase 6 idea. The report and Anthony's own reference screenshots sharpen it
into a design: Wispr has a **Style** surface with tone categories (Personal, Work, Email,
Other) and tones (Formal, Casual, Very Casual, Excited) — and, importantly, the tone is
changeable **from the keyboard itself**, not only from the app. The report is also honest that
this layer is "low effort but less deterministic" because it depends on the vendor's app
categorisation; ours should therefore be an explicit picker with an optional per-bundle-ID
default, not a guess.
Where: settings table + prompt variants in `prompts.py`; a menu-bar picker; a picker in the
keyboard's recording panel; bundle-ID→tone map for the Mac.
Cost: medium. Risk: prompt variants multiply the semantic-invariant test surface — every tone
must still pass "facts, names and numbers survive". Test each tone against the same fixtures.
Done when: four tones exist, each passes the invariant suite, and the Mac picks one
automatically from the frontmost app while remaining overridable.

**B3. Saved commands (Wispr's "Transforms"), on top of Phase 4.** Once Command Mode ships,
the marginal cost of a named, saved instruction library is small and the value is large: the
report describes Transforms as Wispr's most powerful customisation layer. Copy the shape,
not the sprawl — a handful of slots (Wispr caps at eight custom plus one fixed), each with a
name, a prompt, and optionally a shortcut. Ship the fixed one Wispr ships: **Prompt
Engineer** — rough spoken idea in, structured prompt out — which is directly useful given how
much of this project is driven from a prompt box.
Where: a `commands` table, the Settings tab, and Phase 4's `/api/command`.
Cost: medium, and near-zero if Phase 4 is designed with it in mind — so read this before
building Phase 4's route.
Risk: the report's own **Medium** recommendation is the guardrail — *"separate fixed Snippets
from probabilistic Transforms"*. Snippets are exact text and must stay deterministic;
commands are model output and must never be relied on for exact wording. Keep the Phase 4
risk-register rule intact: the original selection is written to history before the rewrite
lands, and paste-last restores it.
Done when: a named command is invocable, the original selection is always recoverable, and
the rewrite guards (length, semantic) hold on a drill set.

**B4. The iPhone app as a console, plus iOS system integration.** Phase 3B already turns the
app into Home/Dictionary/Snippets/Settings over the existing API — the report supports that
and adds what to do next. iPhone Flow's Lock Screen and Control Center widgets, Live Activity,
Action Button and Siri Shortcuts are called out as *"one of iPhone Flow's most differentiated
use cases"*, and they are the part of Wispr's mobile story the reviews are actually happy
with. Ours is currently one Shortcut from Phase 2.
Where: `ios/` (after 3B lands), plus `GET /api/history/last`, which already exists and which
`DEFERRED.md` already notes has no one-tap phone surface.
Cost: medium. Risk: widgets and Live Activities are a new lifecycle surface on a target whose
provisioning profile expires every 7 days; keep them additive so a widget failure cannot
touch dictation.
Done when: he can start a dictation from the Lock Screen and paste his last one without
opening the app.

**B5. Scratchpad / notes.** Wispr has a desktop Scratchpad and a genuinely rich iPhone Notes
surface (markdown, grouped by day, summaries, Spotlight). Personal Flow has nowhere for a
dictation to go when no text field is focused — today that is an error state. A scratchpad
turns the most common failure into the most common capture.
Where: a `notes` table, a tab in `daemon/web/`, a destination in the Mac app, a tab in the
iPhone app.
Cost: medium. Risk: scope. Markdown text, timestamps, day grouping, delete. Not sharing, not
images, not sync — the report's own note that Wispr's scratchpad *images* survive account
deletion is a good reason to never store images.
Done when: dictating with nothing focused lands in the scratchpad instead of erroring, on
both Mac and phone.

**B6. An MCP server over the daemon.** The sharpest strategic read in the report, inverted.
Wispr's *only* official integration is an MCP endpoint (`https://api.wisprflow.ai/connect/mcp`),
and it is scoped to meeting data, behind Cloud Sync, on the one platform where meetings work.
Meanwhile its top **High** improvement is that it has no general API at all. Personal Flow
has the API and no way for an assistant to reach it. A local MCP server over `/api/history`,
`/api/vocabulary` and `/api/snippets` makes every dictation, correction and snippet readable
from Claude Code and Claude Desktop — search my dictations, add this term to my dictionary,
save this as a snippet.
Where: `daemon/` — a new module beside `api.py`, sharing the same DB layer; stdio or local
HTTP transport, no new port on the tailnet without a deliberate decision.
Cost: medium. Risk: the token model. The MCP server must not become a second, weaker
authentication path to the same data — either it is loopback-and-local-only, or it carries
the same device token the phone routes carry.
Done when: history search and dictionary-add work from Claude Code against the live daemon,
and the auth story is written down in `docs/CONTRACTS.md`.

**B7. Statistics.** Words, words-per-minute, streaks, per-app usage — Wispr's Hub shows all
of it and the report notes these numbers drive its whole "4× faster than typing" claim, while
also being careful that the claim is unbenchmarked (its one independent data point is a single
user reporting 184 WPM against a 90 WPM typing baseline). Everything needed is already in
SQLite. Two payoffs: it is pleasant, and it is the only way to answer whether this project
actually beat typing for him.
Where: an aggregate query + a Home panel in `daemon/web/`.
Cost: small-medium. Risk: none.
Done when: the Home tab shows words dictated, average WPM, and the top applications, computed
from history rather than stored counters.

### C — later, or waiting on a trigger

- **C1. Streaming ASR** — already in `DEFERRED.md`. The report frames Wispr's batch-only
  design as a deliberate trade (it buys filler removal and self-correction resolution, which
  is exactly why we do it too), so this is a refinement, not a gap. A2 gets most of the
  perceived-latency win for a fraction of the work.
- **C2. Suggested dictionary terms.** Wispr proposes distinctive words automatically. Decision
  22 explicitly rejected Wispr-style silent watching of his typing — but proposing terms from
  *his own repeated quick-learn corrections* violates nothing. Needs a corrections history to
  mine, which A4 and B7 both push toward.
- **C3. Input-device picker and route-change survival.** Wispr's Flow Bar has microphone
  switching; `DEFERRED.md` records that AirPods connecting mid-dictation ends the dictation
  here. The honest fix (close file one, open file two at the new rate, send both) is still
  more machinery than the problem has earned. A device *picker* is cheap and separable.
- **C4. Noisy-environment nudge to the whisper fallback** — already deferred, measured
  (parakeet 33% word overlap vs whisper 100% on the real noisy clip). Unchanged by the report.
- **C5. Snippet-through-polish placeholder fix** — already deferred. The report's *"separate
  fixed Snippets from probabilistic Transforms"* raises the bar for it: a snippet whose
  trigger the model paraphrases away is a correctness failure, not a nicety. Trigger to
  promote it: the first time it actually bites.
- **C6. iPad.** Wispr has no native iPad app and the report calls the gap out. Ours is an app
  plus a keyboard extension and would likely build. Only worth it if he uses one, and it
  spends free-team device slots.

---

## 4. What the report validates — do not re-litigate these

An independent document arriving at the same conclusions is worth recording so a future
session doesn't reopen a settled decision:

- **Local-first is the differentiator.** The report's entire security section is a list of
  things Wispr cannot offer because it is cloud-only, and its own **High** recommendation to
  Wispr is *"offer a local or hybrid transcription mode"* — explicitly to defend against
  Superwhisper, Willow and Spokenly.
- **The full QWERTY keyboard was the right call**, made a week before this report named its
  absence one of Wispr's four Critical defects. Phase 3B mimics Wispr's keyboard UI; mimic the
  recording panel, not the missing letters.
- **Disk before POST.** Wispr's worst reviews are about lost and mis-delivered text.
- **Paste-last as the recovery path.** The report describes copy/paste-last as *"especially
  important"* when direct insertion fails — the same conclusion the Phase 1 design reached.
- **Secure fields are a hard boundary.** Wispr hides its Android bubble in password, numeric
  and banking contexts, and secure keyboard entry blocks its Mac shortcuts. Our
  secure-input → copy-only rule matches.
- **Raw is always kept and never auto-replaced** (Decision 4). The report's **Medium**
  recommendation — *"define a review policy for dates, names, financial figures, legal
  commitments"* because *"cleanup can produce fluent but semantically altered text"* — is the
  same risk our semantic-invariant tests exist for. Worth one paragraph in the User Manual.
- **English only** (Decision 8). Wispr supports 100+ languages and says plainly that English
  is the most mature; the report will not vouch for the rest.
- **Auto-insert only on a full identity match** (Phase 3's request ID + instance + generation
  + expiry). Wispr has no equivalent and its Android insertion failures are the result.

---

## 5. Explicitly not doing, and why

| From the report | Why not |
|---|---|
| SSO, SCIM, MDM, Admin Portal, audit logs, IT Admin seats, IP allowlists, app/URL deny lists | One user, one Mac, one phone. There is no second identity to provision. |
| SOC 2, ISO 27001, HIPAA BAA, GDPR DPA, FedRAMP, pen-test cadence | Nothing here is sold to anyone. The report's compliance section is procurement guidance for buying Wispr, not a spec. |
| Cloud sync, multi-device sync, regional residency, BYOK | The data never leaves the Mac. All three problems are downstream of a cloud we don't have. |
| Windows, Linux, Android, Windows-on-ARM | Not his hardware. |
| 100+ languages | Decision 8. |
| **Notetaker — meetings, speaker ID, summaries** | The single biggest feature in the report that we won't build. `personal-plaud` already owns meeting capture on this Mac (port 8823, and the port hygiene rule says never touch it). The report also flags meetings as *"a materially larger privacy footprint than short dictations"* and Wispr's Notetaker is the one feature that forces cloud sync on. Two systems recording the same meeting is worse than one. |
| Screen OCR | See B1. Off by default even at Wispr, and AX text delivers most of the accuracy for none of the surface. |
| Autocorrect and a predictive bar on the keyboard | Already decided (Decision 2, "autocorrect lighter than Apple's either way, accepted"). |
| Free-tier caps, trials, plan tiers, cohort experiments | No plans. The relevant number is the one being saved: $144/year. |

---

## 6. Numbers worth keeping

From the report, as reference points rather than targets:

- Wispr's marketing claim is **4× faster than typing**; the report is careful that this is a
  product claim with no controlled benchmark behind it. Its one independent data point is a
  single power user at **184 WPM against a 90 WPM typing baseline**.
- **20 minutes** desktop session cap; **5 minutes** on Android. Ours is **4 minutes** (A1).
- **~5 minutes** to set up for a new individual user. Ours is two checklists totalling ~18
  minutes, on a self-signed free-team profile — not comparable, but worth knowing.
- **$15/month, $144/year**, no lifetime licence. Competitors: Superwhisper $8.49/mo or
  $249.99 lifetime; Spokenly $99.99/year; Willow $15/mo.
- **4.8/5 from ~13,000 App Store ratings** — the bar for "does this feel finished".

Ours, measured: **1775 ms** warm server total on the iPhone path (ASR 1139 / polish 628),
**16212 ms** cold after an idle unload. The report's **High** recommendation to Wispr —
*"publish controlled benchmarks: WER, latency percentiles, insertion success by platform"* —
is a good standing idea for `bench/`: the numbers exist per phase today but not as a
repeatable, comparable release measurement.

---

## 7. Suggested deltas to the planning files

Nothing below is applied by this document; it is the shortlist for whoever schedules next.

1. **`PLAN.md` Phase 6** currently reads "streaming ASR, per-app polish tone, typing-quality
   upgrades, richer command grammar, Command Mode on iPhone". Three of the five are in §3 with
   more detail (C1, B2, C-items); B1, B6 and B7 are candidates that are not on the list at all
   and are arguably worth more than what is.
2. **`DEFERRED.md`** — three of its entries now have external evidence behind them:
   per-app polish tone (→ B2), settings keys for bindings (→ A6), and the snippet-paraphrase
   fix (→ C5, with a promotion trigger).
3. **Phase 4 should be read against B3 before it is built.** A `/api/command` route designed
   for one anonymous instruction is a different route from one designed for named, saved,
   shortcut-bound instructions. The second costs almost nothing extra if it is decided now and
   a rewrite if it is decided later.
4. **Phase 5's Wispr migration** (12 dictionary words, 3 snippets) is A4's first user.
