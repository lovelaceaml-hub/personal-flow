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

## The unsteady finger

`scripts/typing-simulation.py` types made-up messages with a simulated finger and counts the words that are still wrong afterwards. The same taps can go to any revision of this keyboard and to another keyboard, so their numbers compare.

```sh
python3 scripts/typing-simulation.py run --speed normal
python3 scripts/typing-simulation.py run --revision main --simulator SIMULATOR
python3 scripts/typing-simulation.py taps taps.json
python3 scripts/typing-simulation.py score results.jsonl
```

`taps` writes each trial as `{"id", "taps": [[key, x, y], ...]}`. The key is the one aimed at, `space` or a character, and x and y are the distance from its middle in key widths and row heights. `results.jsonl` has one `{"id", "text"}` per line, with the finished text. The end of an id comes from the taps, so `score` refuses results of other taps, for example after the word list that chooses the slips has changed.

`--simulator` asks the iPhone's spelling checker. Without it the Mac's checker answers, which knows other words, so never compare one with the other.

**Where the finger comes from.** A tap lands around the middle of its key. The spread is 0.23, 0.27 or 0.30 key widths across and 0.15, 0.17 or 0.19 row heights down, for careful, normal and fast typing. It follows [Fowler and others, 2015](https://research.google.com/pubs/archive/43272.pdf), [Yin and others, 2013](https://research.google.com/pubs/archive/41930.pdf) and [Bi and Zhai, 2013](https://research.google.com/pubs/archive/41644.pdf). The phone sessions with a full-size keyboard in [Vertanen and Kristensson's typing data](https://zenodo.org/records/24225302) have 0.25 to 0.32 across and 0.15 to 0.18 down. Six made-up people differ in steadiness and lean.

**What is assumed.** The chances of a skipped, extra or swapped letter and of a missed space (0.5%, 1.5% and 3%) are guesses. Use `--missed-spaces` to see how much the result depends on it.

**What is counted.** A word counts as mistyped when the key nearest to each tap would give something else, so every keyboard gets the same list. A word that lacks only its apostrophe is counted apart. It is made right when the finished text has the intended word. Good words broken are words whose keys were right and that the keyboard changed. The keep lists hold names, slang, codes and words of other languages that must stay. Capitals and punctuation are not typed in messages. A word on the keep lists that needs Shift is counted by itself, and not for another keyboard.

**Where the messages come from.** Claude wrote the messages and the keep lists for this benchmark on December 24, 2026. They are made up. They are taken from no dataset and from no one's messages, so no outside licence applies to them.

**Held-out messages.** `bench/typing-messages-heldout.txt` and `bench/typing-keep-heldout.tsv` are only counted, never read: for the table below, which was counted again when the counting itself was corrected, and once when an engine is finished. Do not print their failures or tune with them. The script refuses to list their failures.

### Before the decoder

The first 80 sentences of each set, normal speed, December 25, 2026. This keyboard is commit `79af84ba` at Balanced with the iPhone's checker. It starts without saved words, and learns within each made-up person where their taps land, as it does on a phone. Apple's keyboard typed the same taps in the iPhone 17 simulator, iOS 27, without having learned anything. A small test app sent the taps. It is not in this repository. This keyboard's column comes from

```sh
python3 scripts/typing-simulation.py run --revision 79af84ba --simulator SIMULATOR --set heldout --speed normal --limit 80
```

| Held-out messages | This keyboard | Apple's |
|---|---|---|
| Mistyped words made right | 82 of 205 (40.0%) | 179 of 205 (87.3%) |
| Under five letters | 22 of 72 | 63 of 72 |
| Missed spaces | 2 of 14 | 12 of 14 |
| One plain slip in a message | 45 of 80 | 74 of 80 |
| Missing apostrophes put back | 14 of 17 | 17 of 17 |
| Good words broken | 2 of 522 | 0 of 522 |
| Names, slang, codes and other languages changed | 0 of 69 | 18 of 69 |

On the tuning messages it is 110 of 247 (44.5%) against 234 of 247 (94.7%).

A simulated finger is not a person. These numbers show which engine repairs more, not how a phone feels.

## Continuous checks

Every verification runs the fixed cases and generated spelling and phrase samples. An incorrect automatic edit in the generated cases fails verification. The generated cases expect small letters, so a capital passes only where the dictionary writes the word with it, as in "American". A missing result also fails when a fixture explicitly requires a suggestion or correction. Unknown test groups or fewer evaluated cases are treated as coverage failures when comparing revisions.

The simulator check, in a release run and in the pull request check for iPhone and shared changes, runs the spelling probes through the simulator's English `UITextChecker` and the mounted app’s ranking logic. The simulator report shows under `spellingReference` how many of the nine probes the keyboard offers and how many it corrects.

For real keyboard comparisons, go to **Settings → Typing and swipe practice** on one phone. Select the matching keyboard label, then use the globe to select the keyboard. Keep language, test, host field, posture and preferences fixed. Alternate which keyboard goes first over several sessions. Score before manual fixes, then log the number of fixes separately. Repeat the same exercise independently on each phone. Record the run length, match rate, errors including extras, corrections and elapsed time. Repeat after each upgrade. Only publish aggregate scores from synthetic prompts.
