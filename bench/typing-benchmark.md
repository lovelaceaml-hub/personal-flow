# Typing accuracy benchmark

Run from the repository root on macOS with Swift installed.

```sh
python3 scripts/benchmark-typing.py
python3 scripts/benchmark-typing.py main --json
python3 scripts/benchmark-typing.py --check
python3 scripts/benchmark-typing.py --baseline main
```

The runner compiles the actual local Swift engines in a temporary directory.
A revision uses that revision's source and resources with the current fixed
fixtures. It also reports generated typo samples and timing distributions.
The generated samples depend on the revision's vocabulary, so use the fixed
fixture groups for comparisons across revisions. Sentence fixtures are skipped
on revisions without the sentence engine.

Each TSV row contains a group, engine, input, intended output, permitted action
and preceding text. The `tap` engine knows only the bundled words. `checker`
adds a stand-in for the system checker that accepts rare words, offers them as
guesses and knows some names only with a capital. `punctuation` types the last
key of the preceding text and expects the whole result. Keep held-out rows separate from examples used to tune
rules. They are a fixed regression set after first use, not a blind evaluation.
All text is synthetic. Do not add personal text.

Counts are mutually exclusive. Auto is a correct automatic change, suggestion
is a correct offered alternative, none is no acceptable change, and wrong
includes incorrect automatic changes and automatic changes on keep or
offerOnly controls. Valid changed and unsafe auto are subsets of wrong.
The permitted actions are auto, suggest, keep, and offerOnly. Auto requires
a correct automatic change. Suggest accepts a correct automatic change or
offer. Keep prohibits automatic changes. OfferOnly requires a correct
suggestion without automatic change. Skipped cases are excluded from totals.

The check fails on any unmet required action. The baseline comparison also
fails when a comparable group's correct automatic count or total correct
offers and automatic changes decreases, or its wrong, valid-changed, or
failed count increases. Review suggestions and none separately when
changing rules. Record the revision, command, group counts, skipped cases,
and timing environment with results. Timing is local engine latency and does
not measure device typing speed or Apple's checker. Use the iPhone practice
screen for actual paired keyboard runs.

## Continuous checks

Every verification runs the fixed cases and generated spelling and phrase samples. An incorrect automatic edit in the generated cases fails verification. A missing result also fails when a fixture explicitly requires a suggestion or correction. Unknown test groups or fewer evaluated cases are treated as coverage failures when comparing revisions.

The simulator check, in a release run and in the pull request check for iPhone and shared changes, runs the spelling probes through the simulator's English `UITextChecker` and the mounted app’s ranking logic. The simulator report labels those aggregate counts under `spellingReference`. The system spelling API provides a reference list of guesses. It cannot stand in for the full Apple keyboard.

For real keyboard comparisons, go to **Settings → Typing and swipe practice** on one phone. Select the matching keyboard label, then use the globe to select the keyboard. Keep language, test, host field, posture and preferences fixed. Alternate which keyboard goes first over several sessions. Score before manual fixes, then log the number of fixes separately. Repeat the same exercise independently on each phone. Record the run length, match rate, errors including extras, corrections and elapsed time. Repeat after each upgrade. Only publish aggregate scores from synthetic prompts.
