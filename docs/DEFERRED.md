# Deferred ideas (record here, never implement early)

> Candidates sourced from outside this project — read against an external Wispr Flow product
> analysis — live in [WISPR-GAP-ANALYSIS.md](WISPR-GAP-ANALYSIS.md), not here. Three entries
> below now have evidence behind them from that reading: **per-app polish tone** (→ B2),
> **settings keys for the bindings** (→ A6), and **the snippet-paraphrase fix** (→ C5, which
> also records the trigger that should promote it).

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
- **A QR code for pairing** (Phase 2). Typing `https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone`
  on a phone is the clumsiest 30 seconds in the whole product, and it is a once-ever cost.
  A QR would fix it, but a hand-rolled encoder cannot be verified without scanning it with
  his actual phone, and a silently wrong QR is worse than typing. Revisit if he ever has to
  re-pair often.
- **The phone's token lives in `localStorage`, not the iOS Keychain** (Phase 2). The
  contract says Keychain, and the Phase 3 native app will use it; a web page has no access
  to the Keychain, so the browser's own storage is the only option there. It is per-origin,
  per-device, and cleared by "Unpair this phone".
- **A snippet whose trigger the polish paraphrases away does not expand** (Phase 2). Snippets
  deliberately expand after polish so the model never rewrites saved text; the trade is that
  the model can occasionally reword the trigger phrase out of existence. Not seen on the
  measured fixtures. If it ever bites, the fix is to expand into a placeholder before polish
  and swap it back afterwards — more machinery than the problem currently deserves.
- **The phone holds an unsent recording in memory, not on disk** (Phase 2). The Mac app
  writes audio to disk before it POSTs, so a dictation is never lost. A web page cannot do
  that; after a failed upload the recording is kept in memory and offered back with **Try
  sending it again**, but closing the tab loses it. A real fix means IndexedDB, or the
  Phase 3 native app.
- **Phone-side "paste last dictation"** — `GET /api/history/last` exists and the phone shows
  a Recent list, but there is no one-tap "give me the last one" on the Lock Screen.
- Automatic noisy-environment nudge toward the whisper ASR fallback (parakeet-v3 measured 33% word-overlap on a real noisy clip vs whisper-turbo's 100%; the manual toggle already covers this, an automatic nudge is a nice-to-have) — see `bench/RESULTS-0A.md` real-voice section.

## From Phase 3 (iPhone keyboard)

- **A session has to be armed by opening the app.** iOS will not let a suspended app start
  an audio session, and a keyboard extension can neither record nor launch its container.
  The app is opened once, the session then survives in the background. Anything that claims
  to remove that step is either a background-audio trick that Apple rejects or a lie about
  when the microphone was live. Revisit only if Apple changes the rule.
- **The session expires after 30 unused minutes.** A live microphone costs battery and
  keeps the orange indicator lit. The number is a constant, not a setting; make it one if
  he ever finds it wrong.
- **A route change mid-dictation ends the dictation** (AirPods connecting while he is
  speaking). The audio already on disk is at the old sample rate and splicing a new rate
  into the same file would produce a chipmunk mid-sentence. The honest fix is to close the
  first file and open a second, then send both — more machinery than the problem deserves
  until it actually bites.
- **The keyboard has no autocorrect and no predictive bar.** Decided in the plan
  ("autocorrect lighter than Apple's either way, accepted"). What it has instead is
  auto-capitalisation, the double-space full stop, and dictation.
- **No in-keyboard history or snippet picker.** The keyboard deliberately holds no data and
  no credential; anything it displayed would have to come through the App Group. If he
  wants paste-last on the phone, `GET /api/history/last` already exists.
- **The iPhone app has no history list.** The Mac's page and the phone web page both have
  one, and the app's job is the session. A "Recent" tab would be a third copy of the same
  view to keep correct.
- **`VerifyPhonePath` cannot cover the microphone, the App Group or the keyboard.** It
  drives the shipping client against the real daemon from the Mac, which is everything
  between "audio on disk" and "text back". The rest is the manual checklist, by necessity.
