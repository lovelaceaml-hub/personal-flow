# Personal Flow: the measurement and learning system

Companion to `measurement-review.md`. `PFC/` means `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/`.

## 1. The idea in five sentences

1. Split **what you said** from **how it went**. Text stays in `history_items` under today's 30-day rule. Measurements go to a new store that holds numbers and identifiers only, cannot hold a sentence by construction, and is kept.
2. The measurement store is an **append-only event log**. Events from the keyboard, the iPhone app and the Mac merge by simple union, so nothing can conflict. Everything else (per-dictation facts, trends) is derived from it and can be rebuilt.
3. An **Analyst** (pure, on-device statistics) turns facts into findings with a sample size and an interval. A **Strategist** ranks findings into a plan of at most three items a week.
4. A plan item acts through one door: the **Tunables** registry, which owns every evidence-adjustable number. Safe numbers are tried in a **Trial** with a stated expected effect and an automatic keep or roll back. Anything that changes cost, privacy or what you see is proposed and waits for one tap.
5. **Research notes** (dated facts about providers, with an expiry) live in the repo, ship in the app, and feed the Strategist. A matching developer loop records releases and benchmarks so regressions are visible across builds.

Nothing here touches the dictation path except one non-blocking enqueue and one registry lookup.

## 2. Schema

All tables go in the existing `personal-flow.db`. The existing eight tables are not altered.

### 2.1 Migration bookkeeping

```sql
CREATE TABLE IF NOT EXISTS schema_migrations (
  version    INTEGER PRIMARY KEY,
  name       TEXT NOT NULL,
  applied_at REAL NOT NULL,
  build      TEXT NOT NULL
);
```

### 2.2 The event log (source of truth)

```sql
CREATE TABLE IF NOT EXISTS flow_events (
  seq     INTEGER PRIMARY KEY AUTOINCREMENT,  -- local arrival order
  id      TEXT NOT NULL UNIQUE,               -- ULID minted by the writing device
  ts      REAL NOT NULL,                      -- wall clock, seconds
  device  TEXT NOT NULL,                      -- ledger device id (section 2.6)
  build   TEXT NOT NULL,                      -- "mac-2.4.17", "ios-3.3.32"
  kind    TEXT NOT NULL,                      -- closed list, section 3
  subject TEXT,                               -- history id, trial id, or NULL
  attrs   TEXT NOT NULL DEFAULT '{}',         -- JSON: numbers, booleans, tokens
  origin  TEXT NOT NULL DEFAULT 'live'        -- live | backfill | import
);
CREATE INDEX IF NOT EXISTS idx_events_subject   ON flow_events(subject) WHERE subject IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_events_kind_ts   ON flow_events(kind, ts);
CREATE INDEX IF NOT EXISTS idx_events_device_ts ON flow_events(device, ts);
```

Rules:
- Insert only. The single permitted update is redaction (section 8.3).
- `attrs` is produced only by `FlowEvent.encode()`. No caller builds JSON.
- Durations are measured with a monotonic clock and stored as integers in milliseconds. `ts` is for ordering and calendar grouping only.

### 2.3 Derived tables (rebuildable from events)

```sql
CREATE TABLE IF NOT EXISTS dictation_facts (
  id TEXT PRIMARY KEY,                -- = history_items.id
  device TEXT NOT NULL, build TEXT NOT NULL, source TEXT NOT NULL,
  created_at REAL NOT NULL, day INTEGER NOT NULL,        -- local yyyymmdd
  app_bundle_id TEXT, app_category TEXT, destination TEXT,
  tone_id TEXT, strength TEXT,
  -- capture
  audio_ms INTEGER, speech_ms INTEGER, coverage REAL, max_gap_ms INTEGER, mic_open_ms INTEGER,
  -- recognition
  asr_provider TEXT, asr_model TEXT, asr_path TEXT,      -- live | live_fullpass | file
  asr_ms INTEGER, asr_attempts INTEGER, asr_confidence REAL,
  live_words INTEGER, full_words INTEGER, fullpass_ms INTEGER,
  -- cleanup
  polish_provider TEXT, polish_model TEXT, polish_ms INTEGER, polish_limit_ms INTEGER,
  polish_outcome TEXT,               -- applied | skipped | guarded | failed | off
  polish_reason TEXT, polish_attempts INTEGER,
  raw_words INTEGER, final_words INTEGER, change_ratio REAL,
  vocab_hits INTEGER, snippet_hits INTEGER,
  -- result
  total_ms INTEGER,                  -- stop speaking to text ready
  end_state TEXT, error_code TEXT, retries INTEGER NOT NULL DEFAULT 0,
  delivery TEXT,                     -- pasted | inserted | clipboard | manual | blocked | unknown
  -- outcome
  observed INTEGER NOT NULL DEFAULT 0,
  undo INTEGER NOT NULL DEFAULT 0, used_raw INTEGER NOT NULL DEFAULT 0,
  edit_size INTEGER,                 -- 0 none, 1 one or two characters, 2 one word, 3 several words, 4 rewritten
  redictated INTEGER NOT NULL DEFAULT 0,
  grade TEXT,                        -- clean | touched | corrected | rejected | failed | NULL when not observed
  -- attribution
  trial_id TEXT, arm TEXT, config_fp TEXT,
  folded_seq INTEGER NOT NULL,       -- highest event seq folded into this row
  sealed INTEGER NOT NULL DEFAULT 0  -- 1 once its events were compacted
);
CREATE INDEX IF NOT EXISTS idx_facts_day      ON dictation_facts(day);
CREATE INDEX IF NOT EXISTS idx_facts_provider ON dictation_facts(asr_provider, day);
CREATE INDEX IF NOT EXISTS idx_facts_app      ON dictation_facts(app_bundle_id, day);
CREATE INDEX IF NOT EXISTS idx_facts_trial    ON dictation_facts(trial_id, arm) WHERE trial_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS typing_days (
  day INTEGER NOT NULL, device TEXT NOT NULL, layout TEXT NOT NULL,   -- full | split
  sessions INTEGER, words INTEGER, swipes INTEGER, swipe_alternates INTEGER,
  autocorrects INTEGER, autocorrect_undone INTEGER, autocorrect_retyped INTEGER,
  suggestions_taken INTEGER, backspaces INTEGER,
  PRIMARY KEY (day, device, layout)
) WITHOUT ROWID;
```

### 2.4 The loop's own state (device-local, never synced)

```sql
CREATE TABLE IF NOT EXISTS tunables (       -- only values that differ from the compiled default
  key TEXT PRIMARY KEY, value TEXT NOT NULL, prev_value TEXT,
  set_by TEXT NOT NULL,                     -- user | trial:<id> | plan:<id>
  set_at REAL NOT NULL
);

CREATE TABLE IF NOT EXISTS trials (
  id TEXT PRIMARY KEY,
  tunable TEXT NOT NULL, control TEXT NOT NULL, variant TEXT NOT NULL,
  scope TEXT NOT NULL,                      -- JSON: source, app_category
  design TEXT NOT NULL,                     -- per_dictation | paired_replay | before_after
  metric TEXT NOT NULL, direction INTEGER NOT NULL, min_effect REAL NOT NULL,
  guardrails TEXT NOT NULL,                 -- JSON list of {metric, max_worse}
  min_n INTEGER NOT NULL, max_days INTEGER NOT NULL,
  hypothesis TEXT NOT NULL,                 -- generated sentence, no user text
  origin TEXT NOT NULL,                     -- finding:<id> | note:<id> | manual
  status TEXT NOT NULL,                     -- proposed | running | kept | rolled_back | inconclusive | aborted
  created_at REAL NOT NULL, started_at REAL, decided_at REAL, probation_until REAL,
  result TEXT                               -- JSON: n per arm, estimates, interval, probability
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_trials_one_running
  ON trials(tunable) WHERE status = 'running';

CREATE TABLE IF NOT EXISTS findings (
  id TEXT PRIMARY KEY, key TEXT NOT NULL,   -- stable identity, e.g. "drift:p90_total:iphone_keyboard"
  kind TEXT NOT NULL,                       -- regression | opportunity | anomaly | data_gap | deadline
  metric TEXT NOT NULL, slice TEXT NOT NULL,
  estimate REAL, lo REAL, hi REAL, n INTEGER,
  baseline REAL, baseline_n INTEGER, probability REAL,
  first_seen REAL NOT NULL, last_seen REAL NOT NULL,
  status TEXT NOT NULL                      -- open | planned | resolved | dismissed | expired
);
CREATE INDEX IF NOT EXISTS idx_findings_key ON findings(key, status);

CREATE TABLE IF NOT EXISTS plan_items (
  id TEXT PRIMARY KEY, week INTEGER NOT NULL, rank INTEGER NOT NULL,
  finding_id TEXT NOT NULL,
  action TEXT NOT NULL,                     -- start_trial | propose_setting | run_benchmark | review_note | report_to_developer
  payload TEXT NOT NULL, class TEXT NOT NULL,          -- A | B | dev
  score REAL NOT NULL,
  status TEXT NOT NULL,                     -- offered | accepted | declined | done | lapsed
  decided_at REAL,
  measured_effect REAL, measured_n INTEGER  -- filled four weeks later by the Analyst
);

CREATE TABLE IF NOT EXISTS research_notes (
  id TEXT PRIMARY KEY, topic TEXT NOT NULL, -- e.g. "asr.openai.realtime.retirement"
  claim TEXT NOT NULL, value REAL, unit TEXT,
  source_url TEXT NOT NULL, source_date TEXT NOT NULL,
  checked_at TEXT NOT NULL, expires_at TEXT NOT NULL,
  affects TEXT NOT NULL,                    -- JSON list of tunable keys or metrics
  origin TEXT NOT NULL,                     -- bundle | user
  supersedes TEXT
);
```

### 2.5 Retention

| Data | Kept | Why |
| --- | --- | --- |
| `history_items`, recordings | Unchanged: 30 days, 14 days | Private text keeps today's rule |
| `flow_events` | 13 months, then compacted: the fact row is marked `sealed` and its events are deleted | Bounded size; a full year stays rebuildable for seasonal comparison |
| `dictation_facts`, `typing_days` | Until the user erases measurements | Estimated 0.4 KB per dictation, about 3 MB a year at 20 a day (estimate, not measured) |
| `trials`, `plan_items`, `findings` | Kept; `findings` open for 6 weeks without recurrence become `expired` | This is the decision record |
| `research_notes` | Replaced by each build's bundle; user notes kept | |

Compaction runs in the apps only, never in the keyboard extension, at most once a day, in batches of 500 rows.

### 2.6 Sync rules

Phase 1 and 2 are local only. From phase 3:

- **Only events sync.** Facts are re-derived on each device. Tunables, trials, plans and findings stay on the device that made them, because the right timeout for a Mac on Wi-Fi is not the right one for a phone.
- **One writer per file.** Each device writes its own files into a second secret gist (the ledger gist), encrypted with the existing AES-256-GCM vault key: `ledger-<device>-<yyyymm>.json` for the current month, `ledger-<device>-<yyyy>.json` once a year closes. A device never writes another device's file, so there is nothing to merge. Import is `INSERT OR IGNORE` by event `id`.
- **Why a second gist.** Fetching the vault gist returns the content of every file in it. Keeping ledger files there would add their bytes to every vault sync. The ledger gist is fetched at most once a day and only for files whose version changed.
- **Why older builds are safe.** They read and PATCH only `personal-flow-vault.json` (`PFC/EncryptedGistSync.swift:280`, `:311`). GitHub leaves files that a PATCH does not name unchanged (verified in the REST documentation for "Update a gist"). `SyncSnapshot` and its `schemaVersion` are not changed, which avoids the dropped-field problem in `measurement-review.md` item 10.
- **Pointer.** The ledger gist id is stored encrypted in one extra file of the vault gist, `personal-flow-ledger.json`, written once. Older builds ignore it.
- **Limits.** The API returns at most 1 MB per file inline and lists at most 300 files. A month is estimated at 0.5 MB before encryption, and yearly folding keeps the count near 2 files per device per year plus the current months. A file over 1 MB uses the same `raw_url` path the vault already uses (`EncryptedGistSync.swift:282-288`).
- **Device id.** A random id in `kv_settings` (`ledger_device_id`), stored with a hash of `identifierForVendor` (iPhone) or the hardware UUID (Mac). If the hash does not match at launch, as after the Duo database transfer in `scripts/duo`, a new id is minted so two phones never write the same file.
- **Family phone.** Its build gets the local store and never the sync, matching `docs/design/word-library.md`.

### 2.7 Migration plan (cannot lose anything)

Every step is additive. No existing table, column or row is changed or dropped.

| Version | Name | Does | Runs in |
| --- | --- | --- | --- |
| 1 | `baseline` | Records the schema that exists today. No SQL beyond the bookkeeping row | Anywhere |
| 2 | `ledger_tables` | Creates the tables and indexes above, all `IF NOT EXISTS` | Anywhere, including the keyboard. Empty `CREATE` statements cost a few pages |
| 3 | `history_backfill` | For each surviving `history_items` row, inserts one event `dictation.finished` with `origin='backfill'` and id `bf-<history id>`, filling only what the row holds (source, state, models, durations, word count, skip reason, guard flag, bundle id). Then folds them | Mac app and iPhone app only, as a background task after launch, 200 rows per transaction |

Safeguards:
- Each version runs inside `BEGIN IMMEDIATE`, re-checks `schema_migrations` after taking the lock (the app and the keyboard can open the file at the same moment), and is idempotent.
- Before version 3 the app writes a copy with `VACUUM INTO` to `backups/pre-ledger-<date>.db` in the same protected folder and keeps it 30 days. This is the one step that needs free disk space equal to the database size. If it fails, version 3 is postponed, not skipped.
- An older build that opens a newer file sees unknown tables and ignores them. Its retention sweep only touches `history_items`.
- Backfilled rows have `observed = 0`, so they give a baseline for speed and failures and never count toward outcome rates.
- A failed migration leaves the app fully working: every ledger call is a no-op when the tables are missing.

## 3. The event catalogue

`FlowEvent` is a closed Swift enum. Its payload fields are `Int`, `Double`, `Bool`, small enums, and `LedgerToken`. A `LedgerToken` only accepts 1 to 96 characters from `[A-Za-z0-9._:/+-]`, so bundle ids, model names and error codes fit and a phrase with a space cannot be stored. There is no `String` field.

Each event exists because it feeds a named decision. An event with no decision was cut (section 12 of `roadmap.md`).

| Kind | Writer | Fields | Decision it feeds |
| --- | --- | --- | --- |
| `build.seen` | App launch, first time per build and OS | build, os | Regressions per release; trial validity after an update |
| `capture.finished` | Mac `AudioRecorder`, iPhone `DictationRecorder`, keyboard `WebMicRecorder` | audio_ms, speech_ms, coverage, max_gap_ms, mic_open_ms, mutes, suspensions, interrupted, complete | Capture regressions per build. Replaces `webmic-stats.json` |
| `dictation.finished` | `DictationCoordinator` only | source, bundle, category, destination, tone, strength, total_ms, end_state, error_code, raw_words, final_words, change_ratio, vocab_hits, snippet_hits, config_fp, trial, arm, plus `asr[]` (provider, model, path, ms, ok, error, confidence, words) and `polish[]` (provider, model, ms, limit_ms, outcome, reason, in_words, out_words) | Provider order, full-pass value, polish limit, minimum words, guard rates per model, cost per word |
| `delivery.result` | Mac `Paster` caller in `AppController`; keyboard insert path (`KeyboardRootView.swift:2269-2293`) | mode, reason | Makes "delivered" true. Per-app clipboard fallbacks |
| `outcome.signal` | Keyboard chip handlers, Mac Backtrack, the paste watcher | signal: undo, use_raw, backtrack, edit, window_closed; edit_size; after_ms | The outcome grade |
| `outcome.taught` | Library add from toast, History or keyboard | route | Whether "Learn" offers are worth showing |
| `retry.attempt` | `retryFailedItem` | auto, attempt, ok, error | Retry policy; replaces the in-memory `retryLog` |
| `sync.finished` | `triggerBackgroundSync` | ok, ms, bytes, pushed, error | Sync health and interval |
| `typing.tally` | Keyboard, once when it hides | the `typing_days` counters, layout | Autocorrect thresholds; whether split needs its own calibration (`docs/BACKLOG.md:15`) |
| `tunable.changed` | `Tunables` only | key, from, to, by | Change markers on every chart; before and after comparisons |
| `trial.state` | `TrialEngine` only | trial, status, n, estimate | Audit trail |
| `subject.redacted` | History delete | (none) | Privacy, section 8.3 |

`change_ratio` is the word-level edit distance between raw and final text divided by raw words, computed in memory. The words are not stored.

`config_fp` is a short hash of the resolved tunables and model names, so any two dictations can be compared like for like.

## 4. The learning loop, end to end

```
 capture -> pipeline -> delivery -> what you did next
    |          |           |              |
    +----------+-----------+--------------+--> events (append only)
                                                  |  reducer (apps only)
                                                  v
                                             dictation_facts
                                                  |  Analyst (daily, idle)
                                                  v
                                              findings  <--- research notes
                                                  |  Strategist (weekly)
                                                  v
                                            plan (3 items max)
                         +------------------------+-----------------------+
                         v                        v                       v
                  class A: trial          class B: proposal        dev: export report
                         |                (one tap to accept)             |
                         v                        v                       v
                    Tunables <--------------------+             repo: decisions, benchmarks
                         |
                         v
                next dictation reads the value; its events carry trial and arm
                         |
                         v
          keep, roll back or inconclusive -> tunable.changed -> 28 days probation
```

### 4.1 Reducer (`FactsReducer`)

Folds events with `seq > folded_seq` into `dictation_facts`, grouped by `subject`. It is pure: `fold(fact, event) -> fact`. Runs in the Mac app and iPhone app after a pipeline finishes (off the delivery path, utility priority) and at launch. Never in the keyboard.

Outcome grade, set when the observation window closes:

| Grade | Rule |
| --- | --- |
| `failed` | `end_state` is not delivered or saved to notes |
| `rejected` | undo, use raw, backtrack, or a new dictation in the same app within 30 s of an undo |
| `corrected` | `edit_size` 2 or more (a word or more changed) |
| `touched` | `edit_size` 1 (one or two characters) |
| `clean` | observed and none of the above |
| NULL | not observed |

`observed` is 1 only when the device could actually see what happened next:
- **Mac**: the pasted field was readable through Accessibility at 7 s and again at 30 s. The existing `EditLearnWatcher` already does the 7 s read. It becomes `PasteOutcomeWatcher`, the single owner of both the "Learn" offer and the measurement, and compares only the pasted span using the existing prefix and suffix logic (`EditLearnWatcher.swift:58-73`). The field text is compared in memory and discarded. Only the size bucket is recorded.
- **Keyboard**: the keyboard stayed open 10 s after the insert, or the next key was pressed. Signals are the keyboard's own actions: the Undo and Use Raw chips, and backspaces while the cursor is still at the end of the inserted text (`pending.dictation?.isCurrent`, `KeyboardRootView.swift:2326`). No host text is read for this, in line with `AGENTS.md`.
- **Clipboard-only and blocked deliveries** are never observed.

All outcome rates use observed dictations as the denominator, and the share observed is itself shown. A rate with 30 percent coverage is labelled as such.

### 4.2 Analyst (`FlowAnalyst`)

Pure function: `(facts, typing_days, tunables, trials, notes, now) -> [Finding]`. Deterministic, no network, no model. Runs at most daily when the app is idle and nothing is recording.

Detectors, each with a minimum sample (section 5):

| Detector | Looks at | Produces |
| --- | --- | --- |
| Drift | last 7 active days against the 28 before: clean rate, rejected rate, failure rate, p50 and p90 `total_ms` | regression or improvement |
| Release | 14 days or 50 dictations either side of a `build.seen` | regression tied to a build |
| Slice | rates per provider, model, app category, source, tone, shrunk toward the overall rate | opportunity ("cleanup is rejected 3 times as often in terminals") |
| Waste | full pass: share where `full_words > live_words`, and its added wait; polish: share guarded or timed out per model; retries that never succeed | opportunity with a cost attached |
| Library | entries with zero hits in 90 days; entries present in `inserted_terms` guard events | proposal to review, never automatic removal |
| Coverage | share of dictations observed, per device | data gap ("iPhone outcomes are seen for 22 percent") |
| Deadline | research notes within 60 days of an end date or past expiry | deadline |
| Trial | running trials | keep, roll back, abort |
| Plan audit | plan items accepted four weeks ago | measured effect, written back to `plan_items` |

### 4.3 Strategist (`FlowStrategist`)

Pure function: `findings -> plan`. Runs weekly (first launch on or after Monday).

1. Map each open finding to the cheapest action that could move it, using a fixed table (finding kind and metric to action). Example: "full pass rarely wins" maps to a class A trial on `asr.fullpass.min_audio_ms`.
2. Score: `affected dictations per week x expected change x probability the finding is real / effort`, with effort 1 for class A, 2 for class B, 4 for a benchmark, 8 for a developer change.
3. Drop anything whose trial could not reach its minimum sample inside `max_days` at the current dictation rate. It is listed under "not enough data yet" with the date it becomes testable.
4. Keep the top three. One line each: what, why (number, interval, n), what happens if you accept.
5. Deadlines outrank everything inside 30 days.

The Strategist never changes a setting. It only writes `plan_items` and, for class A, creates a `proposed` trial.

### 4.4 Tunables (`Tunables`)

One enum, one owner for every evidence-adjustable number. Each entry declares type, default, hard bounds, class, the metric it is expected to move, and whether it changes data flow.

| Key | Default (today's constant) | Bounds | Class |
| --- | --- | --- | --- |
| `polish.limit.base_s`, `polish.limit.per_300_chars_s`, `polish.limit.max_s` | 6, 1, 20 | 3 to 10, 0.5 to 2, 10 to 30 | A |
| `polish.min_words` | 4 | 2 to 8 | A |
| `asr.fullpass.min_audio_ms` | 1500 | 1500 to 20000 | A |
| `asr.fullpass.limit_s` | 12 | 6 to 20 | A |
| `hint.polish_terms`, `hint.recognition_terms` | 50, 30 | 10 to 80 | A |
| `retry.max_auto`, `retry.base_wait_s` | 3, 60 | 1 to 5, 30 to 300 | A |
| `learn.offer.window_s` | 7 | 5 to 15 | A |
| `asr.file.order` | groq, openai, deepgram | permutations of configured providers | B |
| `asr.live.provider` | deepgram if configured | configured providers | B |
| `polish.order`, model per provider | as in `CloudCredentials.swift:29-33` | configured providers | B |
| `polish.strength.<category>` | profile value | the existing strengths | B |
| `tone.suggest.<bundle>` | none | existing tones | B |

Not tunable, by rule (class C): the meaning guard ratios, protected literals, snippet tokens, inserted-term guard, `ReferenceContextPolicy` limits, delivery checks, retention, anything in the keyboard decoders. The Analyst may report on them. Only a person changes them, in code.

`Tunables.resolve(key, context)` returns the value and, if a running trial covers this context, the trial id and arm. It reads an in-memory snapshot refreshed when `tunable.changed` is written, so the dictation path does no SQL for it. `DictationCoordinator`, `OpenAITranscriber` and `AnthropicPolisher` read their numbers and their provider order from it, which also puts provider choice under one owner.

A tunable whose `changesDataFlow` is true (any provider or model choice) can never be class A.

### 4.5 Trials (`TrialEngine`)

Three designs, chosen by what is being tested:

| Design | For | How |
| --- | --- | --- |
| `per_dictation` | Class A numbers the user cannot perceive directly | Arm = hash(trial id, dictation id) mod 2. Control and variant interleave, so time of day, network and mood cancel out |
| `paired_replay` | Provider and model comparisons | An explicit, user-started benchmark (section 8.2): the same saved recordings go to each candidate; compared pair by pair |
| `before_after` | Class B settings the user accepted | No randomising, because flipping visible behaviour would itself change the outcome. Reported as observational, with wider requirements |

Lifecycle: `proposed` (pre-registered: metric, direction, minimum effect, guardrails, minimum n, maximum days, all immutable once running) then `running` then one of:
- **kept**: evidence rule met (section 5). The variant becomes the tunable value, `set_by = trial:<id>`, and a 28-day probation starts.
- **rolled_back**: a guardrail tripped, or the variant is credibly worse.
- **inconclusive**: `max_days` reached. Control stays. The finding is not re-proposed for 8 weeks.
- **aborted**: a build update changed the code under test, the user changed the tunable by hand, or the provider set changed.

One running trial per device until the system has earned more (section 6).

## 5. Statistical rules

One user, about 300 history rows in 30 days, so roughly 10 a day, split across Mac and iPhone. The rules are written for that scale.

### 5.1 What a claim needs before it may be shown or acted on

| Claim | Method | Minimum before it is shown | Minimum before it may act |
| --- | --- | --- | --- |
| Any number in Insights | count, median, p90 | always, with n beside it; p90 needs n of 20 | n/a |
| A rate (clean, rejected, failed) | Jeffreys interval, Beta(k + 0.5, n - k + 0.5) | n of 20, shown with its interval | n/a |
| Drift in a rate | posterior probability that the last 7 active days differ from the prior 28 | 20 in the recent window and 60 in the baseline | probability at least 0.975 and a gap of at least 5 points raises a finding |
| Drift in speed | Welch test on log(ms), reported as a ratio of typical times | 20 and 60 | ratio at least 1.25 and p below 0.01 |
| A slice differs (per app, provider, model) | shrunk rate `(k + 20 p0) / (n + 20)` | 30 in the slice | 30 in the slice, interval excludes the overall rate, and only the top 3 slices are ever reported |
| Class A trial, speed metric | Welch on log(ms) | n/a | 50 per arm, ratio beyond the declared minimum effect, p below 0.05, no guardrail worse |
| Class A trial, rate metric | P(variant better) from two Beta posteriors | n/a | 60 per arm observed, probability at least 0.95, and the posterior mean gap at least the declared minimum |
| Provider benchmark, paired | exact sign test on per-clip differences | n/a | 20 clips; a winner needs 15 of 20 (p of 0.04) |
| Before and after (class B) | same tests, labelled observational | 30 after the change | Never automatic. A change that looks worse at 30 raises a "consider undoing" item |
| Release regression | rate or speed, 14 days or 50 dictations each side | 20 each side | Reports to the developer export only |

### 5.2 What this scale can and cannot detect

With an interval this honest, small effects are out of reach, and the system says so instead of guessing:

| Baseline rate | Smallest gap detectable at 80 percent power | Per arm | Calendar time at 10 observed a day |
| --- | --- | --- | --- |
| 80 percent clean | 10 points | about 200 | about 6 weeks |
| 75 percent | 15 points | about 100 | about 3 weeks |
| 70 percent | 20 points | about 60 | about 2 weeks |

Speed is cheaper: a 25 percent change in typical wait needs about 50 per arm, a 15 percent change about 130.

Consequences built into the engine:
- A rate trial is only created for a declared effect of 15 points or more. Smaller hopes are rejected at proposal time with the reason.
- Speed trials are the bread and butter. Rates act as guardrails far more often than as goals.
- Provider questions use the paired benchmark, which needs 20 clips instead of hundreds of live dictations.
- Maximum trial length is 6 weeks. Past that, conditions have changed too much to trust the comparison.

### 5.3 Guardrails and honesty rules

- Decisions are evaluated once a day at most, only after the minimum n, which limits the cost of repeated looks. The remaining risk is covered by probation: a kept change that drifts worse inside 28 days is rolled back automatically.
- Immediate stop: variant failure rate credibly more than 5 points worse (probability 0.9, n of 15), or three variant failures with an error code absent from the last 50 control dictations.
- Pre-registration is enforced in code: the metric, effect, n and days of a running trial cannot be updated.
- Coverage bias: rates use observed dictations only, and a trial whose arms differ in coverage by more than 10 points is inconclusive.
- A build update, a provider key change or a manual change to the tunable aborts the trial.
- Every finding stores n, interval and baseline, so the plan can always show its evidence.
- The special functions needed (regularised incomplete beta, which also gives the t distribution) are about 80 lines of Swift, tested against published values. No dependency.

## 6. How it grows over time

The system unlocks abilities as evidence accumulates, and it measures itself.

| Stage | Unlocks at | Abilities |
| --- | --- | --- |
| 0 Observe | install | Events, facts, truthful Insights, data-gap findings, deadlines |
| 1 Notice | 100 live dictations and 14 days | Drift and release findings, the weekly plan, class B proposals |
| 2 Try | 300 live dictations, 28 days, and observed coverage of 40 percent on that device | One class A trial at a time; provider benchmark |
| 3 Compound | 3 trials decided, and at least one kept change that survived probation | Two trials at once when they touch different stages (recognition and cleanup); slice-specific tunables per app category |

Self-audit, shown in the plan footer: of accepted plan items, how many moved their metric after four weeks (`plan_items.measured_effect`); of kept trials, how many survived probation. If fewer than half of the last six hold up, the Strategist halves its scores for that action type and says so. This is the part that makes later plans better than earlier ones for a measurable reason.

## 7. Failure and rollback behaviour

| Failure | Behaviour |
| --- | --- |
| Ledger tables missing, migration failed, disk full | `LedgerWriter` drops events and counts the drops in memory. Dictation is unaffected. The next successful flush writes one `build.seen` with `dropped = n` |
| Event write fails once | Retried at the next flush, at most 3 times, then dropped |
| Keyboard under memory pressure | Queue is capped at 64 events (about 15 KB) and flushed on hide and after delivery. Overflow drops the oldest typing tallies first, never a `delivery.result` |
| Reducer bug | Facts are derived. `rebuildFacts()` deletes unsealed rows and refolds from events. A test proves rebuild equals incremental |
| Bad tunable value | Values are clamped to bounds on read. A value that fails to parse reads as the default |
| Any error inside `Tunables.resolve` | Returns the compiled default and no trial. The pipeline cannot fail because of the registry |
| Trial harms results | Guardrail stops it the same day and restores control. `tunable.changed` records both moves |
| Kept change goes bad later | Probation rollback inside 28 days. After that the drift detector raises an ordinary finding |
| User wants out | Settings: Reset tuning restores every default in one transaction and aborts the running trial. Erase measurements drops events and derived tables |
| Analyst or Strategist crash | They run in a detached utility task with their own error boundary. The Hub shows "Plan unavailable" and yesterday's plan |
| Clock change or time zone | Durations use a monotonic clock. `day` is computed from `ts` in the device's zone at write time and never recomputed |
| Cloned database (Duo transfer) | New device id minted on hash mismatch, section 2.6 |
| Ledger sync fails | Events stay local and export again next time. Files are write-once per month by one device, so a half upload can only be an incomplete current month, replaced whole next time |

Nothing in this list can block, delay or alter a dictation.

## 8. Privacy controls

### 8.1 By construction
- No free text can enter the store: closed enum, `LedgerToken`, no `String` fields, and a test that feeds real sentences through every encoder.
- Field text read for the Mac outcome check is compared in memory and released. This is the same read the app performs today.
- The keyboard records its own actions and counts. No traces, no host text, and nothing is added to calibration data, as `AGENTS.md` requires.
- Private Typing switches `typing.tally` off.
- Meetings are not instrumented.

### 8.2 Nothing leaves the device by itself
- The Analyst and Strategist are local arithmetic. No model call.
- The only feature that sends anything is the provider benchmark, and it is started by hand. Its sheet shows, before sending: how many recordings (20), their total length, which providers receive them (only ones already configured and already in the fallback chain), and an estimated cost from the price notes with their date. Recordings are picked from the last 14 days, excluding anything deleted.
- A trial can never add a recipient or send more than control sends, because any tunable that changes data flow is class B.
- Ledger sync is off until switched on, uses the existing vault key, and carries events only.

### 8.3 Controls in Settings, under "Measurements"
- **What is recorded**: the latest 50 events exactly as stored.
- **Export report**: a JSON file of facts without bundle ids unless a box is ticked, plus findings, trials and builds. This is the file handed to the developer loop.
- **Erase measurements** and **Reset tuning**.
- **Sync measurements between my devices** (phase 3).
- Deleting a history item writes `subject.redacted` and clears `app_bundle_id` and `app_category` on its events and fact. Speed and outcome numbers remain, with nothing tying them to an app.

## 9. Where each part lives

One owner per behaviour.

| Part | Package and file | Notes |
| --- | --- | --- |
| Migration runner | `PFC/FlowDatabase.swift` (extract `Migrations.swift`) | Replaces nothing; wraps today's block as version 1 |
| `FlowEvent`, `LedgerToken` | `PFC/Ledger/FlowEvent.swift` | Shared by all three targets |
| `LedgerWriter` (actor, queue, flush) | `PFC/Ledger/LedgerWriter.swift` | The only code that inserts events |
| Store queries | `PFC/Ledger/LedgerStore.swift` (extension of `FlowDatabase`) | |
| `FactsReducer`, compaction | `PFC/Ledger/FactsReducer.swift` | Apps only |
| `FlowStatistics` | `PFC/Analysis/FlowStatistics.swift` | Pure maths |
| `FlowAnalyst`, `FlowStrategist` | `PFC/Analysis/` | Pure, apps only |
| `Tunables`, `TrialEngine` | `PFC/Tunables/` | Only reader of tuning values; only writer of `tunable.changed` |
| Research notes loader | `PFC/Research/ResearchNotes.swift` and a bundled `research-notes.json` | |
| Pipeline events | `PFC/DictationCoordinator.swift`, `OpenAITranscriber.swift`, `AnthropicPolisher.swift` | Coordinator stays the owner of capture processing and emits the single `dictation.finished` |
| Insights and plan UI | `PFC/FlowInsightsView.swift` (shared), inside the existing Insights section on both platforms | No new Hub section |
| Mac delivery and outcomes | `mac-app/.../AppController.swift`, `Paster.swift`; `EditLearnWatcher.swift` becomes `PasteOutcomeWatcher.swift` | Old watcher removed in the same change |
| Mac scheduling | `AppController` after launch and on wake | Daily Analyst, weekly Strategist |
| iPhone app | `ios/AppCore/.../SessionHost.swift` | Reducer and Analyst on foreground, at most daily |
| Keyboard | `ios/KeyboardCore/.../KeyboardDictation.swift`, `KeyboardRootView.swift`, `WebMicRecorder.swift`, new `TypingTally.swift` | Emit only. No reducer, no Analyst, no SQL beyond the flush |
| Ledger sync | `PFC/Ledger/LedgerSync.swift`, called from `triggerBackgroundSync` at most daily | `EncryptedGistSync` unchanged except shared request helpers |
| Developer loop | `docs/research/notes.json`, `docs/DECISIONS.md`, `bench/history.jsonl`, `scripts/research-check.py`, `scripts/record-release.py`, `scripts/field-report.py` | Section 10 |

Performance budget: the delivery path gains one array append per event and one dictionary lookup per tunable. Flushing is one transaction of at most a dozen small rows after the text has been delivered.

## 10. The developer-side loop

The same pattern, with the repo as the database.

| Need | Mechanism |
| --- | --- |
| Research with source, date and expiry | `docs/research/notes.json`, one object per fact (the schema of `research_notes`). First entries: the OpenAI Realtime retirement on February 26, 2027 now in `docs/HANDOFF.md:27`, each provider's price per audio minute and per million tokens, model availability. `scripts/research-check.py` runs inside `scripts/verify.sh`: it fails on a note past expiry and warns inside 60 days of a deadline. The monthly review that `AGENTS.md` already asks for now has something to update, and the app bundles the same file |
| Decision log | `docs/DECISIONS.md`, append-only: date, decision, evidence (finding, trial, benchmark line or pull request), and the condition that would reopen it |
| Benchmark history | `scripts/record-release.py` appends one line per release to `bench/history.jsonl`: version, commit, typing benchmark group counts, timing, bundle sizes, test counts. `scripts/benchmark-typing.py --trend` compares against the last five lines, not just one baseline |
| Field evidence per build | The in-app export, read by `scripts/field-report.py`, prints failure rate, typical wait and capture coverage per build, with the same statistical rules. This is what turns "it feels slower since 3.3" into a number |
| Pipeline benchmark | `bench/pipeline-fixtures.tsv`, synthetic raw transcripts with expected deterministic output and expected guard verdicts, scored like the typing benchmark. No provider calls |

## 11. Tests that would prove it works

In `shared/PersonalFlowContracts/Tests`:

1. **Migration safety**: build a database with today's schema and rows in every table, run the runner, and assert every existing row is byte-identical; run it twice; run it from two connections at once; run version 3 interrupted halfway and resume.
2. **Old build tolerance**: open a migrated file with only the old statements and run `runRetentionSweep`; nothing in the new tables changes.
3. **No text can be stored**: property test feeding sentences, emails, phone numbers and keys into every `FlowEvent` initialiser and `LedgerToken`; all rejected. Grep-style test that no `FlowEvent` case declares a `String`.
4. **Reducer equals rebuild**: random event streams, folded incrementally in shuffled arrival order and rebuilt from scratch, give identical facts.
5. **Grade rules**: table test for every row of section 4.1, including "not observed is not clean".
6. **Retention independence**: after `runRetentionSweep` deletes a history row, its fact and events remain; after soft delete, bundle id is gone from both.
7. **Statistics**: incomplete beta against reference values; Jeffreys interval at k of 0 and k of n; sign test table; Welch on known samples.
8. **Calibration of the rules** (simulation): with no true difference, a class A rate trial is "kept" in under 5 percent of 2,000 simulated runs including daily looks; with a true 20 point gap at n of 60, kept in at least 80 percent.
9. **Trial safety**: guardrail trips restore control in the same evaluation; pre-registered fields are immutable; a build change aborts; `resolve` returns the default when the table is missing or the value is out of bounds.
10. **Assignment**: hash split is within 45 to 55 percent over 1,000 ids and stable for a given id.
11. **Strategist**: at most three items; deadlines first; a trial that cannot reach its n in `max_days` is not proposed; halved scores after a poor self-audit.
12. **Sync**: two devices and three months of events converge by union; an older client's PATCH leaves ledger files intact (transport double); cloned database mints a new device id.
13. **Pipeline emits once**: for each path in `processRecording` (success, every guard, timeout, cancel, interrupt, storage failure) exactly one `dictation.finished` with the right attempt lists, using the existing transport doubles.
14. **Never blocks**: with a database double that sleeps 5 s on insert, `processRecording` returns in its normal time.

In `ios/KeyboardCore/Tests`: queue cap and drop order; tally flush on hide; Private Typing writes no tally; Undo and Use Raw emit signals. In `mac-app/Tests`: `PasteOutcomeWatcher` size buckets from synthetic field values; unreadable field means not observed. In `scripts/tests`: an expired note fails `research-check.py`; `record-release.py` appends exactly one valid line.
