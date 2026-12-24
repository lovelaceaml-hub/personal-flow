# Measuring and learning: the plan

The design behind W-4 (the ledger) and W-8 (the analyst). **Nothing here is built.** Written December 23, 2026 from reading the source, before Mac 2.5 and iPhone 3.5. Look at the code again before starting. `PFC/` is `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/`.

Decided already: measurements never hold dictated text (C-1), and learning suggests instead of acting alone on cost, privacy or layout (C-2).

## What is missing today

The app stores what was said with care, and almost nothing about how well it went.

- **No outcome.** Undo, Use Raw, Backtrack and edits straight after a paste are not recorded. `EditLearnWatcher` looks at the pasted text once after 7 seconds and keeps only a change of exactly one word.
- **"Delivered" is set before the paste.** A blocked or clipboard-only paste is written to the system log, not stored. The state for an uncertain insertion exists, and no code sets it.
- **Numbers are deleted with the text** after 30 days, so no trend can be longer than a month.
- **Providers are invisible.** Only the one that answered is kept. Failed attempts, their errors and their time are lost, and so is whether the second OpenAI pass changed anything.
- **The wait a person feels** is measured on the Mac only, and only in the system log. Insights cannot show the slow tail.
- **Keyboard recording health** is the last 20 recordings in `webmic-stats.json`, in a folder iOS may empty.
- **Words and snippets have no hit count,** so a dead entry looks like a daily one.
- **About 25 numbers that shape behavior are fixed in code,** without a record of why.

## The idea

1. Keep **what was said** under today's 30-day rule. Put **how it went** in a separate store of numbers and identifiers that cannot hold a sentence.
2. That store is an append-only log of events. Everything else is worked out from it and can be rebuilt.
3. An **analyst** on the device turns facts into findings with a count and an interval. A **strategist** ranks them into at most three suggestions a week. Both are plain arithmetic, with no language model and no network.
4. Every number that evidence may change has one owner, the **tunables** list, with hard limits.
5. Nothing here may block, delay or alter a dictation. The delivery path gains one append per event and one lookup per tunable. When the store fails, events are dropped and counted.

## The ledger (W-4)

### Tables

New tables in `personal-flow.db`. No existing table, column or row changes.

```sql
CREATE TABLE IF NOT EXISTS schema_migrations (
  version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at REAL NOT NULL, build TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS flow_events (
  seq     INTEGER PRIMARY KEY AUTOINCREMENT,  -- local arrival order
  id      TEXT NOT NULL UNIQUE,               -- made by the writing device
  ts      REAL NOT NULL,                      -- wall clock, for order and calendar only
  device  TEXT NOT NULL,                      -- random ledger device id
  build   TEXT NOT NULL,                      -- "mac-2.14.29"
  kind    TEXT NOT NULL,                      -- closed list below
  subject TEXT,                               -- history id, or NULL
  attrs   TEXT NOT NULL DEFAULT '{}',         -- JSON: numbers, booleans, tokens
  origin  TEXT NOT NULL DEFAULT 'live'        -- live | backfill | import
);

CREATE TABLE IF NOT EXISTS dictation_facts (  -- one row per dictation, rebuildable
  id TEXT PRIMARY KEY, device TEXT NOT NULL, build TEXT NOT NULL, source TEXT NOT NULL,
  created_at REAL NOT NULL, day INTEGER NOT NULL,          -- local yyyymmdd, set when written, never worked out again
  app_bundle_id TEXT, app_category TEXT, destination TEXT, tone_id TEXT, strength TEXT,
  audio_ms INTEGER, speech_ms INTEGER, coverage REAL, max_gap_ms INTEGER, mic_open_ms INTEGER,
  asr_provider TEXT, asr_model TEXT, asr_path TEXT,        -- live | live_fullpass | file
  asr_ms INTEGER, asr_attempts INTEGER,
  live_words INTEGER, full_words INTEGER, fullpass_ms INTEGER,
  polish_provider TEXT, polish_model TEXT, polish_ms INTEGER, polish_limit_ms INTEGER,
  polish_outcome TEXT, polish_reason TEXT, polish_attempts INTEGER,  -- applied | skipped | guarded | failed | off
  raw_words INTEGER, final_words INTEGER, change_ratio REAL, vocab_hits INTEGER, snippet_hits INTEGER,
  total_ms INTEGER, end_state TEXT, error_code TEXT, retries INTEGER NOT NULL DEFAULT 0,
  delivery TEXT,                                           -- pasted | inserted | clipboard | manual | blocked | unknown
  observed INTEGER NOT NULL DEFAULT 0, undo INTEGER NOT NULL DEFAULT 0, used_raw INTEGER NOT NULL DEFAULT 0,
  edit_size INTEGER,                                       -- 0 none, 1 one or two characters, 2 a word, 3 several, 4 rewritten
  redictated INTEGER NOT NULL DEFAULT 0, grade TEXT,
  config_fp TEXT, folded_seq INTEGER NOT NULL, sealed INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS typing_days (
  day INTEGER NOT NULL, device TEXT NOT NULL, layout TEXT NOT NULL,   -- full | split
  sessions INTEGER, words INTEGER, swipes INTEGER, swipe_alternates INTEGER,
  autocorrects INTEGER, autocorrect_undone INTEGER, autocorrect_retyped INTEGER,
  suggestions_taken INTEGER, backspaces INTEGER,
  PRIMARY KEY (day, device, layout)
) WITHOUT ROWID;
```

Index events by subject, by kind and time, and by device and time. Index facts by day, by provider and day, and by app and day.

- Insert only. The one permitted update clears the app of a deleted dictation.
- Durations use a monotonic clock, in whole milliseconds.
- `change_ratio` is the number of changed words divided by the spoken words, worked out in memory. The words are not stored.
- `raw_words` and `final_words` also give the cost per word. No service reports how sure it was any more, so there is no column for it.
- `config_fp` is a short hash of the tunables and model names, so like is compared with like.

### Events

`FlowEvent` is a closed Swift enum. Its fields are numbers, booleans, small enums and `LedgerToken`, which takes 1 to 96 characters from `[A-Za-z0-9._:/+-]`. A name with a space does not fit, and there is no `String` field. An event that feeds no decision is left out.

| Event | Written by | Holds | Decision it feeds |
| --- | --- | --- | --- |
| `build.seen` | Each app, once per build | build, system version | Did a release make something worse |
| `capture.finished` | The three recorders | the capture columns, mutes, suspensions, interrupted | The same for recording. Replaces `webmic-stats.json` |
| `dictation.finished` | `DictationCoordinator` only | the recognition, cleanup and result columns, with every attempt: provider, model, time, error | Provider order, value of the second pass, time limits, cost per word |
| `delivery.result` | The Mac paste and the keyboard insert | how, and why not | Makes "delivered" true |
| `outcome.signal` | Undo, Use Raw, Backtrack and the paste watcher | which signal, edit size, after how long | The grade |
| `outcome.taught` | Adding a word | from where | Whether the offer to learn a word is worth showing |
| `retry.attempt` | Retry | automatic or not, which try, result | Retry rules. Replaces the count that resets at launch |
| `sync.finished` | Sync | result, time, bytes | Sync health and interval |
| `typing.tally` | The keyboard, when it hides | the `typing_days` counters | Correction thresholds, and whether Split needs its own calibration |
| `subject.redacted` | Deleting a dictation | nothing | Privacy |

The keyboard only writes events, after the text is delivered and when it hides. Folding, clearing out and analysis run in the two apps.

### Grades

| Grade | When |
| --- | --- |
| `failed` | It was neither delivered nor saved as a note |
| `rejected` | Undo, Use Raw, Backtrack, or a new dictation in the same app within 30 seconds of an undo |
| `corrected` | A word or more changed |
| `touched` | One or two characters changed |
| `clean` | Observed, and none of the above |
| none | Not observed |

**Observed** means the device could see what happened next. On the Mac the pasted field could be read at 7 and 30 seconds: compared in memory, only the size of the change kept, and under the same limits as today's watcher: **Use the text around the cursor** is on, no password field, no private app. On the keyboard it stayed open 10 seconds or the next key was pressed, and only the keyboard's own actions count. Clipboard and blocked deliveries are never observed. Every rate uses observed dictations only and shows what share that is.

### Moving the data

| Version | Does | Runs in |
| --- | --- | --- |
| 1 | Records today's schema | Anywhere |
| 2 | Creates the tables above | Anywhere, also the keyboard |
| 3 | Adds one `backfill` event for each dictation still in history, and folds them | The two apps, in the background, 200 rows at a time |

- Each version runs in `BEGIN IMMEDIATE`, checks again after taking the lock, and can run twice without harm. The app and the keyboard may open the file at the same moment.
- Before version 3 the app makes a checked copy of the database in the same protected folder and deletes it after 30 days at the latest, because it holds dictated text. If the copy fails, version 3 waits.
- Backfilled rows are never observed, so they serve only as a baseline for speed and failures.
- Older builds see unknown tables and ignore them.
- A failed write is tried again at the next flush, three times at most. Facts that look wrong are deleted and built again from the events.

### Keeping and syncing

| Data | Kept |
| --- | --- |
| Dictations and recordings | As today: 30 and 14 days |
| Events | 13 months, then only the fact row stays |
| Facts and typing days | Until measurements are erased. About 3 MB a year at 20 dictations a day (estimated) |

Local at first. Syncing is **off until it is switched on**. Then only events travel, never changed numbers, trials, findings or suggestions, encrypted with the existing key, in a **second** private gist, because every sync fetches the whole first one. Each device writes only its own monthly file, so there is nothing to merge. An import skips ids it already has, and the gist is fetched at most once a day. GitHub returns at most 1 MB of a file directly, so a larger one needs its `raw_url`. Do not put events in `SyncSnapshot`: an older build would drop the new field. A copied database gets a new device id: a hash of the hardware id is kept beside the device id, and a mismatch at launch shows the copy. The family phone never syncs.

### Privacy

- No free text can enter, and a test feeds real-looking sentences, emails and keys into every field.
- Private typing switches `typing.tally` off. Meetings are not measured.
- Settings shows what is recorded, exports it, and erases it. The export leaves out app names unless a box is ticked.
- Deleting a dictation clears `app_bundle_id` and `app_category` from its events and its fact.

### Tests that prove it

1. A database with rows in every table is unchanged after the move, also when run twice, from two connections at once, and when stopped halfway.
2. An older build's cleanup changes nothing in the new tables.
3. No field accepts a sentence.
4. Facts built step by step equal facts rebuilt from the start, in any order of arrival.
5. Every grade, including "not observed is not clean".
6. Facts stay after the 30-day cleanup. After a delete, the app is gone from both.
7. Each path through `processRecording` writes exactly one `dictation.finished`.
8. A database that takes 5 seconds to insert does not slow a dictation.
9. The keyboard's queue keeps at most 64 events and drops typing tallies first, never a delivery.

**Done when** Insights can say, after a week, how often text landed, which provider answered and how slow it can be, and how often the second pass was better, each with its count.

## Claims at this scale

One person, about 10 dictations a day. Small effects cannot be seen, and the app says so.

| Claim | Method | Smallest count |
| --- | --- | --- |
| A number in Insights | Count, median, slowest tenth | Always with its count. The slowest tenth needs 20 |
| A rate | Jeffreys interval | 20 |
| A release changed something | 14 days or 50 dictations before and after | 20 each |
| A rate changed | Last 7 active days against the 28 before: probability 0.975 and 5 points | 20 and 60 |
| Speed changed | Welch test on log(ms): 1.25 times and p below 0.01 | 20 and 60 |
| One app, provider or model differs | Rate pulled toward the average, `(k + 20 p0) / (n + 20)`. Only when the interval leaves out the average, and only the top 3 | 30 |
| A provider is better | The same saved recordings to each, sign test. See the rules below | 20 clips, a winner needs 15 |
| After a change | The same tests, called observed and not proven | 30 after it |

How many dictations each side needs: 10 points from 80 percent clean about 200 (about 6 weeks), 15 points from 75 percent about 100, 20 points from 70 percent about 60. A 25 percent change in the usual wait needs about 50, and 15 percent about 130.

**Comparing providers is the only part that sends anything.** It is started by hand only. Before sending it shows how many recordings, their length, which services get them and the estimated cost. It uses only services already set up, and only recordings of the last 14 days, never deleted ones.

## Analyst and strategist (W-8)

It adds its own tables, only on the device: changed numbers with their previous value and who set them, trials, findings, and suggestions with what they changed four weeks later. It also adds two events, `tunable.changed` and `trial.state`, and the trial and its side to each fact.

**The analyst** looks once a day, when nothing is recording, for: a change in rates or speed, a change after a release, an app, provider or model that differs, work that is wasted (a second pass that never wins, a retry that never works), words that match nothing in 90 days (a suggestion to look, never a removal), too little observed, a provider deadline within 60 days, and whether earlier suggestions helped.

**The strategist** picks at most three a week by dictations affected, expected change, certainty and effort. Deadlines within 30 days come first. What cannot reach its count in time is listed as not enough data yet. It never changes a setting.

**Grow in steps:** suggestions after 100 live dictations and 14 days. Trials only after 300 live dictations, 28 days and 40 percent observed, all on that device. Backfilled rows do not count. If fewer than half of the last six suggestions helped, that kind counts half.

### What may be tuned

| Number | Today | Limits |
| --- | --- | --- |
| Cleanup time limit while a paste waits (35 s otherwise) | 6 s plus 1 s per 300 characters, at most 20 s | 3 to 10, 0.5 to 2, 10 to 30 |
| Shortest text that is cleaned in light Automatic, Text message and Technical (1 or 2 words in other styles) | 4 words | 2 to 8 |
| Second OpenAI pass | From 1.5 s of audio, for at most 12 s | 1.5 to 20 s, 6 to 20 s |
| Words given as hints | 50 for cleanup, 30 for recognition | 10 to 80 |
| Automatic retry | 3 tries, first wait 60 s | 1 to 5, 30 to 300 s |
| Second look at a pasted text, for Learn | After 7 s | 5 to 15 s |

Only as a suggestion: provider order, provider, model, cleanup strength and the style for an app. A value outside its limits is read as the nearest limit, one that cannot be read as today's number. **Reset tuning** restores every number and ends a running trial. **Never tuned by the app:** the meaning checks, protected text, snippets, context limits, delivery checks, how long things are kept, and the keyboard's decoders.

### Trials

One at a time. The number, the direction, the smallest useful effect, the count and the last day are fixed before it starts and cannot be edited. Half the dictations get the new value, chosen by a hash of the dictation id, so the app and the keyboard need no shared counter. It ends by itself after 6 weeks. A kept value is watched for 28 days and goes back if things get worse. A new build, a new key or a change by hand ends the trial. A trial can never send anything to another service.

It is judged at most once a day, and only when the count is reached:

- **Speed:** 50 on each side, p below 0.05, and at least the effect fixed before the start.
- **A rate:** 60 observed on each side, probability 0.95, and at least the effect fixed before the start. A trial for less than 15 points is refused.
- **Nothing else may get worse** by more than the limits fixed before the start.
- **Stop at once** when failures are more than 5 points worse (probability 0.9, 15 dictations), or after three failures with an error that the last 50 dictations on the old value did not have.
- **No answer** when the observed shares of the two sides differ by more than 10 points. The same trial is not proposed again for 8 weeks.

### Tests that prove it

1. The statistics match published reference values.
2. With no true difference, fewer than 5 percent of 2,000 simulated trials keep the new value, daily looks included. With a true difference of 20 points and 60 on each side, at least 80 percent do.
3. A trial that makes something worse goes back in the same check. Its fixed values cannot be edited, and a new build ends it.
4. The split stays between 45 and 55 percent over 1,000 ids and is the same each time for one id.
5. Never more than three suggestions, deadlines first.
6. Without any changed number, or with one outside its limits, the app behaves exactly as today.

### What the screen may do

An interface that rearranges itself is hard to use (R-3).

1. Places never move. Tabs, the sidebar, the main button and row actions do not change because of learning.
2. Only labelled areas change: Needs attention, Recent and Suggestions. At most three suggestions.
3. Suggestions are worked out at most once a day, never while the screen is open.
4. Each says why, in counts ("3 corrections since December 9"), and never quotes dictated text.
5. It asks and does not act. Accept has Undo. Not now hides it for 14 days. "Do not suggest this" ends it for good.
6. One settings page lists every rule with a switch, what it learned and a reset.
7. Start with one rule and watch how often it is accepted. Add the next only while more than half are.

First candidates: teach a word after the same correction three times in 14 days, a style for an app after choosing it by hand in five of six dictations, a snippet for a phrase said five times in 30 days, lighter cleanup when the raw words are chosen in a third of 30 dictations.

## Order

| Step | Size |
| --- | --- |
| 1. Ledger, true delivery, Insights from facts | 2 to 4 days |
| 2. Outcome after the paste, typing counts, analyst | About a week |
| 3. Dated facts about providers and prices in the repository, a history of benchmarks per release, a scored benchmark for the text pipeline. Needs none of the others | 2 to 4 days |
| 4. Tunables and suggestions | 2 to 4 days |
| 5. Trials, once there is enough data | 2 to 4 days |
| 6. Measurements across devices | 2 to 4 days |

## Rejected

| Idea | Why not |
| --- | --- |
| Keeping dictated text longer, or corrected words | Counts answer the same questions. It breaks the 30-day promise |
| A language model that judges cleanup or writes a summary | Sends private text out, costs money for each dictation, and says less than an Undo |
| Events for each key or swipe | Memory and privacy in the keyboard. Daily counts are enough |
| Trials of the keyboard's thresholds, the meaning checks or the context limits | They cannot see their own result, or a wrong step loses or leaks words |
| Switching provider by itself | Changes who hears the audio and what it costs |
| Several trials at once, or tests on small groups | At 10 dictations a day they find noise |
| An outside analytics or crash service | Data would leave the device |
| Time of day, weekday, place | No decision would use them |

## To ask Anthony when it starts

1. Measurements on from the start? Recommended: yes, on the device only, with the erase button.
2. May safe numbers be tried without a tap? Recommended: yes, once there is enough data. Each trial is limited, listed and undone by itself.
3. Keep the app's name in measurements? Recommended: yes on the device, left out of the export unless ticked.
