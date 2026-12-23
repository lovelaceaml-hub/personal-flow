# Personal Flow: roadmap for the measurement and learning system

Each phase ships something useful by itself and can be the last one built. Sizes: S is about a day of focused work, M is two to four days, L is a week or more. Paths are relative to the repo root; `PFC/` means `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/`. Every phase ends with `bash scripts/verify.sh` (run in the cloud, per the shared instructions) and removes what it replaces in the same change.

## Phase 1. The ledger, and Insights that tell the truth (M)

**You get:** measurements that survive the 30-day text purge, a real success figure, and speed shown as typical and slow-tail by provider. No behaviour changes.

| Step | Size | Files |
| --- | --- | --- |
| Numbered migrations; versions 1 and 2 | S | `PFC/FlowDatabase.swift`, new `PFC/Migrations.swift` |
| `FlowEvent`, `LedgerToken`, `LedgerWriter`, store queries | M | new `PFC/Ledger/FlowEvent.swift`, `LedgerWriter.swift`, `LedgerStore.swift` |
| Pipeline emits `dictation.finished` with the attempt lists that are discarded today (provider, failed attempts, confidence, live and full word counts, polish limit, fallback, total wait) | M | `PFC/DictationCoordinator.swift`, `OpenAITranscriber.swift`, `AnthropicPolisher.swift` |
| `delivery.result` and `outcome.signal` for Undo, Use Raw, Backtrack | S | `ios/KeyboardCore/.../KeyboardRootView.swift`, `KeyboardDictation.swift`, `mac-app/.../AppController.swift`, `Paster.swift` |
| `capture.finished` and `build.seen`; `webmic-stats.json` retired, its reader note in `docs/HANDOFF.md` rewritten | S | `ios/KeyboardCore/.../WebMicRecorder.swift`, `mac-app/.../AudioRecorder.swift`, `ios/AppCore/.../DictationRecorder.swift`, `docs/HANDOFF.md` |
| `FactsReducer`, grades, version 3 backfill with the pre-migration copy | M | new `PFC/Ledger/FactsReducer.swift`, `mac-app/.../AppController.swift`, `ios/AppCore/.../SessionHost.swift` |
| Insights reads facts: delivered versus clipboard versus failed, failure reasons ranked, typical and slow-tail wait per provider, all with n | M | `PFC/FlowInsights.swift`, `FlowInsightsView.swift`, `FlowDatabase.swift` (`insights`, `computeStats`) |
| Settings, Measurements: what is recorded, export, erase | S | `mac-app/.../Hub/HubViews.swift`, `ios/AppCore/.../SettingsIOSTab.swift` |
| Tests 1 to 6, 13, 14 from `measurement-design.md` section 11 | M | `shared/PersonalFlowContracts/Tests`, `ios/KeyboardCore/Tests`, `mac-app/Tests` |

Done when: after one week of use, Insights can answer "how often did the text actually land", "which provider answered and how fast at the slow end", and "how often was the second OpenAI pass better", each with its count.

## Phase 2. Outcome observation and the Analyst (M)

**You get:** a clean, touched, corrected, rejected grade per dictation where it can be seen, and a daily list of findings with evidence.

| Step | Size | Files |
| --- | --- | --- |
| `PasteOutcomeWatcher` replaces `EditLearnWatcher`: same 7 s read plus one at 30 s, size bucket only, still owns the "Learn" offer | M | `mac-app/.../EditLearnWatcher.swift` (removed), new `PasteOutcomeWatcher.swift`, `AppController.swift` |
| Keyboard observation window: chips and backspaces at the end of the inserted text | S | `ios/KeyboardCore/.../KeyboardRootView.swift`, `PendingEdits.swift` |
| `typing.tally` counters, off in Private Typing | S | new `ios/KeyboardCore/.../TypingTally.swift`, `KeyboardLearning.swift`, `KeyboardRootView.swift` |
| `retry.attempt`, `sync.finished`, vocabulary and snippet hit counts | S | `PFC/DictationCoordinator.swift`, `TextPipeline.swift` |
| `FlowStatistics` and `FlowAnalyst` with the drift, release, slice, waste, library and coverage detectors | L | new `PFC/Analysis/FlowStatistics.swift`, `FlowAnalyst.swift` |
| Findings list in Insights, each with number, interval, n | S | `PFC/FlowInsightsView.swift` |
| Tests 7, 8 and the grade and watcher tests | M | test targets |

Done when: findings appear only above their minimum sample and each one names its evidence.

## Phase 3. Research notes and the developer loop (S to M)

**You get:** the February 26, 2027 provider deadline and every price as dated, expiring facts that fail the build when stale, a per-release benchmark history, and field numbers per build. This phase does not depend on phase 2 and can run in parallel.

| Step | Size | Files |
| --- | --- | --- |
| `docs/research/notes.json` seeded from `docs/HANDOFF.md` provider section, with sources checked fresh | S | new `docs/research/notes.json`, `docs/HANDOFF.md` |
| `scripts/research-check.py` in `verify.sh`; bundle the notes | S | new script, `scripts/verify.sh`, `shared/PersonalFlowContracts/Package.swift`, new `PFC/Research/ResearchNotes.swift` |
| Deadline detector and cost per 1,000 words in Insights | S | `PFC/Analysis/FlowAnalyst.swift`, `FlowInsightsView.swift` |
| `scripts/record-release.py`, `bench/history.jsonl`, `--trend` | S | new script, `scripts/benchmark-typing.py`, `docs/CHECKLISTS.md` |
| `docs/DECISIONS.md`; `scripts/field-report.py` for the export | S | new files |
| `bench/pipeline-fixtures.tsv` scored benchmark for the deterministic text pipeline | M | new fixtures, `scripts/` runner, `bench/typing-benchmark.md` |

## Phase 4. Tunables, the weekly plan, and proposals (M)

**You get:** one registry for the tuning numbers now spread over six files, a ranked plan of at most three items each week, and one-tap proposals. Still nothing changes without you.

| Step | Size | Files |
| --- | --- | --- |
| `Tunables` registry with today's constants as defaults; coordinator, transcriber and polisher read from it | M | new `PFC/Tunables/Tunables.swift`, `PFC/DictationCoordinator.swift`, `OpenAITranscriber.swift`, `AnthropicPolisher.swift`, `TextPipeline.swift`, `CloudCredentials.swift` |
| `FlowStrategist`, `plan_items`, plan audit after four weeks | M | new `PFC/Analysis/FlowStrategist.swift` |
| Plan card in Insights; accept, decline; Reset tuning | M | `PFC/FlowInsightsView.swift`, Settings files |
| Provider benchmark (explicit, shown, paired) | M | new `PFC/Analysis/ProviderBenchmark.swift`, Insights |
| Tests 9, 11 | S | tests |

Done when: a refactor-only test proves default tunables reproduce today's behaviour exactly, and the plan shows evidence for every line.

## Phase 5. Trials with automatic keep or roll back (M)

**You get:** safe numbers that tune themselves, one at a time, with a visible record.

| Step | Size | Files |
| --- | --- | --- |
| `TrialEngine`: assignment, daily evaluation, guardrails, probation | M | new `PFC/Tunables/TrialEngine.swift` |
| Trial card: hypothesis, progress, result, undo | S | `PFC/FlowInsightsView.swift` |
| Stage gates and self-audit | S | `PFC/Analysis/FlowStrategist.swift` |
| Tests 8 to 10 as release gates | M | tests |

Gate: this phase is not switched on until a device has 300 live dictations, 28 days and 40 percent observed coverage.

## Phase 6. Measurements across devices (M)

**You get:** the Mac's plan sees iPhone outcomes and the reverse.

| Step | Size | Files |
| --- | --- | --- |
| `LedgerSync`: second gist, per-device monthly files, pointer file, daily import | M | new `PFC/Ledger/LedgerSync.swift`, `PFC/DictationCoordinator.swift` |
| Device id with clone detection | S | `PFC/Ledger/LedgerStore.swift`, `scripts/duo/README.md` |
| Event compaction at 13 months | S | `PFC/Ledger/FactsReducer.swift` |
| Test 12 | S | tests |

## Order and dependencies

```
Phase 1 ──> Phase 2 ──> Phase 4 ──> Phase 5
   │                       ^
   └──> Phase 3 ───────────┘        Phase 6 any time after 1
```

Recommended calendar: phases 1 and 3 first, then let data accumulate for two to four weeks while phase 2 is built. Phase 5 is deliberately gated on data, not on code.

## Rejected, and why

| Idea | Why it is out |
| --- | --- |
| Keeping dictated text longer, or copies of it, for analysis | Would change no decision that counts and sizes cannot make, and it breaks the 30-day promise |
| Daily rollup tables | Facts are about 0.4 KB each. A year is a few megabytes and scans in milliseconds. A second derived layer would be a second thing to get wrong |
| A language model that writes the weekly summary | It would send numbers out to restate what the plan already says. It changes no decision |
| A language model judging whether cleanup was "good" | Sends private text to a provider automatically, costs money per dictation, and its opinion is weaker than the user's own Undo |
| Recording the corrected words, or word error rate against the user's edits | Stores host text. The size bucket gives the decision signal without it |
| Per-keystroke or per-swipe events | Memory and privacy cost in the extension, and `AGENTS.md` forbids persisting traces. Daily counters answer the only questions that lead to a change |
| Tuning the keyboard decoders' thresholds by trial | They already adapt locally and are bounded. A trial there cannot see its own outcome without host text |
| Automatic tuning of the meaning guards, literal protection or context limits | A wrong step loses or leaks words. A person changes these, in code, with tests |
| Automatic provider or model switching | Changes who receives audio and what it costs. Always a proposal |
| Bandit algorithms, or several trials at once from the start | At 10 dictations a day they would chase noise. One pre-registered comparison at a time is the most this volume supports |
| Significance tests on small slices (per app per tone per provider) | Dozens of comparisons on a few hundred rows guarantee false alarms. Slices are shrunk, need 30 rows, and only three are reported |
| Rate trials for effects under 15 points | Would need more than six weeks per arm. Refused at proposal time |
| Putting events inside `SyncSnapshot` | Older builds would drop the new field on their next push, and every sync would re-upload the whole log |
| Syncing tunables and trial results as settings | The right value differs per device. Events travel; decisions stay local |
| Instrumenting meetings | A separate store by design, with no adjustable decision attached yet |
| Any hosted analytics or crash service | A new service, and data leaving the device. The export file covers the need |
| Time-of-day, weekday or location context | No decision would use them at this sample size |
| A ninth Hub section for the plan | It belongs inside Insights. Visual layout is the design reviewer's call |

## Open decisions for Anthony

1. **Measurements on by default?** Recommended: yes, local only, with the erase control. The request was for a complete record.
2. **Class A trials without a tap?** Recommended: yes once phase 5's gate is met, since each is bounded, logged and self-reversing. The alternative is "ask every time", which makes them proposals.
3. **Keep app identity in measurements?** Recommended: yes locally (per-app findings need it), stripped from the export unless ticked.
