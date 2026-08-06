# Deferred ideas (record here, never implement early)

- Streaming ASR on Mac (start transcribing mid-speech) — optional Phase 6.
- Per-app polish tone (casual Messages / formal email) — optional Phase 6.
- Command Mode on iPhone — optional Phase 6.
- Richer spoken command grammar ("scratch that", spoken punctuation beyond new line/paragraph) — optional Phase 6.
- **Split the idle-unload tiers.** Measured live 2026-08-05: after an idle unload, the next
  dictation costs 2739 ms ASR + 10924 ms polish (worker spawn + model load) = 13.7 s if you
  wait for polish; with the default 2500 ms deadline the valve pastes raw text instead, so
  the first dictation after five idle minutes is unpolished. Parakeet is only ~1.3 GB
  resident, so keeping ASR loaded much longer than the polish worker would make that first
  dictation fast again at little memory cost. Not changed in Phase 1 because it alters the
  idle-unload semantics that a pinned test covers — do it deliberately, with measurements.
- Consolidate the Mac dictate contract types into `shared/PersonalFlowContracts` so the
  snake_case coding convention is expressed once instead of twice (Phase 1 kept them in
  `mac-app/` because that package is App-Group/extension focused).
- Settings keys for the paste-last binding and the hold/tap thresholds — Phase 1 bakes them
  into `HotkeyBindings`/`DictationTiming` constants; `hotkey` is the only binding in settings.
- A dedicated error code for a hard client timeout (Phase 1 reuses `busy_timeout`).
- Automatic noisy-environment nudge toward the whisper ASR fallback (parakeet-v3 measured 33% word-overlap on a real noisy clip vs whisper-turbo's 100%; the manual toggle already covers this, an automatic nudge is a nice-to-have) — see `bench/RESULTS-0A.md` real-voice section.
