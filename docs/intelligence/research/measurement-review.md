# Personal Flow: what is recorded today, and where it falls short

Scope: data, storage, learning and analysis. Read from source only, in the `duo-split-keyboard` worktree. No build, test, database, recording or keychain was opened. Paths are relative to the repo root. `PFC/` means `shared/PersonalFlowContracts/Sources/PersonalFlowContracts/`.

## The short version

Personal Flow stores what you said very carefully and stores almost nothing about how well it worked. The only numbers kept per dictation are three durations, a word count, two model names and one skip reason, and all of them are deleted with the text after 30 days. Every signal that would say "that dictation went badly" (Undo, Use Raw, Backtrack, an edit straight after paste, a fallback provider, a paste that became clipboard-only) is either computed and dropped, or written to the system log where nothing reads it. About 25 behaviour-shaping numbers are fixed constants in code. There is no place where a finding can become a change.

## 1. Data map

### 1.1 SQLite ledger: `personal-flow.db` (Mac `~/.personal-flow`, iPhone App Group `flow-data`)

Schema is created in one block at `PFC/FlowDatabase.swift:126-229`. There is no schema version: migrations are `CREATE TABLE IF NOT EXISTS` plus `PRAGMA table_info` column probes (`:232-259`) and one `kv_settings` flag (`:267`, `:337`).

| Table | Columns | Writer | Reader | Retention | Sync |
| --- | --- | --- | --- | --- | --- |
| `history_items` (`:133-159`) | id, source, state, raw/polished/delivered text, selection_original, audio_rel_path, app_bundle_id, app_name, tone_id, asr_model, polish_model, polish_skipped_reason, semantic_guard_triggered, error_code/message, duration_ms, asr_ms, polish_ms, word_count, pinned, created/updated/deleted_at | `DictationCoordinator.processRecording` (`PFC/DictationCoordinator.swift:222-423`), `processCommand` (`:436-535`), `saveForRetry` (`:167`), orphan adoption (`FlowDatabase.swift:1279`) | History views, Retry, `insights()` (`:1060`), `computeStats()` (`:1154`), Mac paste-last restore (`mac-app/.../AppController.swift:209`) | 30 days unpinned, audio 14 days (`:1167-1217`, constants `:1220`). Soft delete blanks the text at once (`:575-594`) | Newest 200 rows, both ways, last-write-wins (`PFC/EncryptedGistSync.swift:216-234`, `:331`) |
| `vocabulary_items` (`:164`) | wrong, correct, phonetic_hint, starred, updated/deleted_at | Library UI, keyboard add (`ios/KeyboardCore/.../KeyboardDictation.swift:159`), Mac "Learn" toast (`AppController.swift:1318`) | ASR boost, polish hint, deterministic replace | Forever, tombstones | Full |
| `snippet_items` (`:174`) | trigger, expansion, starred, sensitive, quick_text, templates_enabled, trigger_key | Library UI, CSV import | Pipeline shield and expansion, keyboard quick text | Forever | Full |
| `tone_profiles`, `app_tone_mappings`, `transform_specs` (`:183-211`) | names, instructions, bundle to tone | Settings UI, built-in seed (`:340`) | `resolveTone` (`:926`), polisher | Forever | Full |
| `quick_notes` (`:212`) | title, body, pinned | Pipeline with `saveToNotes`, note editor | Notes views | Forever | Full |
| `kv_settings` (`:222`) | key, value | `setSettings` (`:382`) | 7 keys in use: `sound_cues_enabled`, `context_awareness_enabled`, `ios_active_tone_id`, `hotkey_bindings`, `last_sync_at`, `iphone_profile_expires_at`, `v2_legacy_migrated`, plus the writing profile | Forever | Only the profile expiry date |

### 1.2 Outside the database

| Store | What | Writer | Reader | Retention | Sync |
| --- | --- | --- | --- | --- | --- |
| `recordings/` | Audio per dictation | Coordinator `persistAudioToDatabaseFolder` (`DictationCoordinator.swift:640`) | Retry, full-recording pass | 14 days, orphans 7 days | Never (`EncryptedGistSync.swift:41`) |
| `Library/Caches/webmic-stats.json` | Last 20 keyboard captures: wall, audio and speech seconds, coverage, largest gap, mutes, suspensions | `ios/KeyboardCore/.../WebMicRecorder.swift:523-557` | A person, by hand (`docs/HANDOFF.md:23`). No code reads it | Ring of 20, in Caches so iOS may delete it | Never |
| Keyboard `UserDefaults` | Tap calibration, swipe calibration, swipe corrections (64), learned words, rejected corrections (128 digests), emoji recents | `KeyboardLearning.swift:26-60`, `SwipeLearning.swift`, `SwipeCalibration.swift`, `TapCalibration.swift`, `CorrectionPreferences.swift` | The keyboard decoders | Bounded, resettable, local by rule | Only by explicit transfer (`PFC/KeyboardPreferenceTransfer.swift`) |
| Meeting archive | Segments, insights, per meeting | `PFC/MeetingArchive.swift:59` | Meetings views, MCP helper through `MeetingShareStore` (`mac-app/Sources/PersonalFlowMCP/main.swift:9`) | Manual | Never, by design |
| Keychain | Provider keys, gist token, AES key, model names | Settings, QR pairing | `vault.loadConfig()` | Until changed | QR only |
| macOS unified log | About 45 event names with a short request id and sometimes a number | `mac-app/Sources/PersonalFlowCore/FlowLog.swift:12-49` | Console.app, by hand | Days, decided by macOS | Never |
| Family worker | Monthly spend units, seconds, dictation and polish counts | `family/worker/worker.mjs:119-236` | Family panel in the Hub (`.../Hub/FamilyCloudPanel.swift:97-200`) | Resets monthly | Separate account |
| Repo | Typing fixtures (133 rows), benchmark instructions | Hand edits | `scripts/benchmark-typing.py` | Git | Git |

### 1.3 Computed, then thrown away

| Fact | Where it exists | What happens to it |
| --- | --- | --- |
| ASR confidence | `TranscriptionResult.confidence` (`PFC/OpenAITranscriber.swift:23-24`, set `:102`) | Comment says "Logged, not yet a gate". It is not logged. No reader anywhere |
| Which provider answered, and how many failed first | Loop in `transcribeWithConfig` (`OpenAITranscriber.swift:45-70`) | Only the winning model name survives. Failed attempts, their error codes and their time are lost |
| Live text versus full-recording pass | `preferFullPass` (`DictationCoordinator.swift:145-155`) | Both word counts are compared, the loser is discarded, and the only trace is a `+fullpass` suffix. Nobody can say how often the second paid pass changed anything |
| Polish fell over to the backup provider | `usedFallbackProvider` (`DictationCoordinator.swift:375`, returned `:420`) | Returned to the caller and dropped. History keeps a "(failover)" text suffix inside the model name (`PFC/AnthropicPolisher.swift:504`) |
| Model silently swapped after "model not found" | `modelFallbackMap` (`AnthropicPolisher.swift:24`, `:169`) | In memory until the process exits |
| Polish timeout that applied | `polishLimit` (`DictationCoordinator.swift:60`, `:320`) | Not stored. A timeout shows as `polish_timeout` with no record of the limit |
| End-to-end wait on the Mac | `FlowLog.measurement("dictation.answer_ms")` (`AppController.swift:681`), microphone open time (`:564`), route gap (`AudioRecorder.swift:123`) | System log only |
| Whether the paste happened | `paste.delivered` versus `paste.copy_only`, blocked reasons (`mac-app/.../Paster.swift:39-151`) | System log only. `history_items.state = delivered` is set before any paste (`DictationCoordinator.swift:394`), as `docs/HANDOFF.md:20` admits |
| Backtrack used, or refused and why | `Paster.swift:205-253` | System log only |
| Keyboard Undo and Use Raw | `KeyboardRootView.swift:664-667`, `replaceLastInserted` (`:2323`) | Nothing is recorded at all |
| Text edited straight after paste | `EditLearnWatcher` reads the field again after 7 s (`mac-app/.../EditLearnWatcher.swift:33-52`) | Kept only when exactly one word changed, to offer "Learn". Every other edit, and "no edit", is dropped |
| Retry counts and waits | `retryLog` (`DictationCoordinator.swift:46`, `:563-579`) | In memory. Resets at launch, so "at most three tries" is per launch |
| Sync result, size and time | `syncStatus` (`DictationCoordinator.swift:47`) | Last error string in memory, `last_sync_at` in settings. No history |
| Vocabulary and snippet hits per dictation | Inside `TextPipeline.formattedPass` and `applyVocabulary` | Never counted. A library word that has never matched looks the same as one used daily |
| Keyboard typing outcomes | Correction accepted, undone, retyped (`CorrectionPreferences.swift:54-133`), swipe alternative chosen (`SwipeLearning.swift:59`) | Used to adapt, never counted, so nobody can say whether autocorrect is getting better |
| Benchmark results, bundle sizes, test time | Printed by `scripts/benchmark-typing.py` and `scripts/verify.sh:157-227` | Terminal and CI log only. No history file |

### 1.4 Recorded, never read (or read only by a person)

- `webmic-stats.json`: no code reads it.
- `FlowRequestState.insertionUncertain` (`PFC/FlowModels.swift:37`) is counted by `insights()` (`FlowDatabase.swift:1089`) and shown on iPhone (`ios/AppCore/.../PhoneHistoryPresentation.swift:7-12`), but no code path writes it. The "uncertain" figure is always zero.
- `history_items.selection_original` is read only as a yes or no flag for Insights.
- `error_message` and `polish_skipped_reason` are shown per row. Insights reduces them to two totals (`FlowDatabase.swift:1113-1114`), so the reasons are never ranked.
- `asr_model`, `polish_model`, `tone_id`, `app_bundle_id`: stored per row, never grouped. Insights uses `app_name` only for a top-apps list.
- The whole unified log.

### 1.5 Decisions fixed in code that evidence could make

| Decision | Constant | Location |
| --- | --- | --- |
| Saved-audio provider order: Groq, OpenAI, Deepgram | fixed sequence | `OpenAITranscriber.swift:47-60` |
| Live provider: Deepgram if a key exists, else OpenAI | fixed branch, model `nova-3` | `DictationCoordinator.swift:92-110` |
| Second full-recording pass after an OpenAI stream | always, if audio is 1.5 s or longer, 12 s limit, "more words wins" | `DictationCoordinator.swift:125-148` |
| Polish time limit | `min(20, 6 + characters / 300)` seconds, 30 for structure prompts | `DictationCoordinator.swift:60`, `:320` |
| Skip polish for short text | `polishMinWords = 4` | `PFC/TextPipeline.swift:67` |
| Meaning guard ratios | below 0.4 (0.25 with a self-correction) or above 3.0 of the raw word count | `TextPipeline.swift:8`, `:659-662` |
| Dictionary hint sizes | 50 for polish, 30 for recognition | `TextPipeline.swift:365`, `:412` |
| Automatic retry | 3 tries, waits of 60 s times 5 per step, fixed list of error codes | `DictationCoordinator.swift:564-576` |
| Compress before upload | above 6 MB | `DictationCoordinator.swift:677` |
| Polish chain: Groq Qwen, Claude Haiku, OpenAI | fixed order and models | `AnthropicPolisher.swift:214-309`, defaults `PFC/CloudCredentials.swift:29-33` |
| App to tone mapping | built-in table, then manual | `FlowModels.swift:289` |
| "Learn this word" watch | 4 to 320 characters, one 7 s look | `EditLearnWatcher.swift:20`, `:33` |
| History 30 days, audio 14 days | constants | `FlowDatabase.swift:1220`, `AppController.swift:103`, `ios/AppCore/.../SessionHost.swift:86` |
| Typing rate for "minutes saved" | 55 words per minute | `FlowDatabase.swift:1162` |
| Keyboard thresholds | swipe score gap 0.24, 3 observations, 0.2 offset, 8 percent tap shift | `SwipeLearning.swift:19`, `SwipeCalibration.swift:38-40`, `TapCalibration.swift:87` |
| Model retirement | prose in `docs/HANDOFF.md:27` and `docs/BACKLOG.md:10` (OpenAI Realtime, February 26, 2027) | nothing checks the date |

## 2. Weaknesses, ranked by how much they block getting better

1. **No outcome signal exists.** The app cannot tell a perfect dictation from one you undid and typed yourself. Undo, Use Raw (`KeyboardRootView.swift:664-667`), Backtrack (`Paster.swift:205`) and post-paste edits (`EditLearnWatcher.swift:36-52`) all pass through code that records nothing. Without this, no later analysis can rank anything by benefit.

2. **Measurements die with the text.** The only metrics live on `history_items`, which the sweep deletes at 30 days (`FlowDatabase.swift:1200-1208`), and soft delete wipes on the spot. `computeStats()` says "total" but means "the last 30 days" (`:1154-1164`). No trend longer than a month can exist, and a streak cannot exceed the retention window. This is the opposite of "a true database of everything recorded".

3. **"Delivered" does not mean delivered.** State becomes `delivered` when the pipeline finishes (`DictationCoordinator.swift:394`), before the paste. Blocked and clipboard-only pastes are logged, not stored (`Paster.swift:39-151`). The designed state `insertion_uncertain` is never written. Insights therefore over-reports success, by an unknown amount.

4. **Provider behaviour is invisible.** Three ASR providers and three polish providers are chained, yet per attempt nothing is kept: no error, no time, no count of fallbacks (`OpenAITranscriber.swift:62-70`, `AnthropicPolisher.swift:214-309`). The provider is only inferable from a model string that also carries the suffixes `+fullpass` and ` (failover)`. The order of the chain can never be checked against evidence, and the forced move before February 26, 2027 has no baseline to compare with.

5. **The full-recording pass is paid for and never judged.** Every OpenAI live dictation over 1.5 s is transcribed a second time (`DictationCoordinator.swift:119-143`). Whether it wins, by how many words, and what it adds to the wait is discarded at `:148`.

6. **Timing is partial and split across two places.** `asr_ms` and `polish_ms` are provider time only. The wait the user feels is measured on the Mac and sent to the system log (`AppController.swift:681`); the keyboard measures nothing end to end. Insights shows one average (`PFC/FlowInsights.swift:38-41`). An average hides the slow tail that the user actually notices.

7. **Insights counts volume, not quality.** Words, streak, minutes saved at an assumed 55 words per minute. Nothing in `FlowInsights` can change a setting, and guard triggers and skipped polish appear as bare totals with no reason, app or model attached (`FlowDatabase.swift:1113-1114`).

8. **About 25 tuning constants and no registry.** They are spread over six files (section 1.5). None records why it has its value, none can be varied safely, and one behaviour (provider and model choice) is decided in three places: `CloudCredentials.swift:29-33`, `OpenAITranscriber.swift:47-60` and `AnthropicPolisher.swift:214`. That strains the "one owner per behaviour" rule in `AGENTS.md`.

9. **No schema version.** Additive probes have worked so far. An append-only store with derived tables needs ordered, idempotent, numbered migrations, and the keyboard extension runs `migrateSchema()` itself on open (`FlowDatabase.swift:73`), so a heavy migration would run inside the extension's memory limit.

10. **Sync cannot carry more.** The vault is one JSON file rewritten whole on every change, with history capped at 200 rows (`EncryptedGistSync.swift:231`, `:331`). A new array added to `SyncSnapshot` would be silently dropped the first time an older build merges and pushes (`:216-234`), because `schemaVersion` only blocks reading newer vaults (`:155-158`), and nothing has ever bumped it. The PATCH has no version check, so two devices can overwrite each other until the next merge.

11. **Keyboard capture health is a 20-entry file in Caches.** `webmic-stats.json` is the only evidence for the most fragile part of the product (`WebMicRecorder.swift:523-557`). It is not tied to a dictation id or a build, the system may delete it, and it cannot answer "did build 32 drop more audio than build 31".

12. **Research has no home.** Provider deadlines, prices and model notes are prose (`docs/HANDOFF.md:25-30`). `AGENTS.md` asks for a monthly review, but nothing records when it last happened, what was found, or when a fact goes stale. Legacy model names are migrated by string comparison in a decoder (`CloudCredentials.swift:62-70`).

13. **No developer-side history.** `scripts/benchmark-typing.py --baseline` compares two revisions and forgets. Bundle sizes are printed by `verify.sh` and lost. There is no benchmark at all for the dictation text pipeline, and no decision log beyond the design table in `docs/DESIGN.md`.

14. **Library entries have no usage evidence.** Vocabulary and snippets grow forever with no hit count, so dead or harmful entries (those that trip the `inserted_terms` guard at `DictationCoordinator.swift:350`) cannot be found.

15. **Retry bookkeeping is per launch** (`DictationCoordinator.swift:46`). A failing item is retried three more times after every relaunch, and the success rate of automatic retry is unknown.

## 3. What is already right and must be kept

- Audio is on disk before anything is sent, and failures stay retryable (`DictationCoordinator.swift:167-181`, `FlowDatabase.swift:557`).
- Guards that protect meaning, snippets and literals (`DictationCoordinator.swift:326-374`) are deliberate, tested and should never be tuned by a machine.
- Keyboard learning stores bounded aggregates, never traces or host text (`SwipeCalibration.swift:4-5`, `TapCalibration.swift:4-5`). The design in `measurement-design.md` adds counters beside it and does not touch it.
- `FlowLog` accepts only compile-time event names and numbers (`FlowLog.swift:15-33`). That discipline is the model for the new store.
- Deleted history is blanked immediately and audio paths never sync.
- Meetings are a separate store that never joins dictation sync. The design leaves that boundary alone.
