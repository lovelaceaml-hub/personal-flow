# How typing correction works

One search decides what a tapped word was meant to be. The suggestion bar, Space, punctuation and Return all use its answer. Everything runs on the phone, and nothing typed is stored or logged.

## The search
- **Input:** where each tap landed, and the word before.
- **Slips it knows:** a wrong key, a missed letter, an extra letter, two letters swapped, a missed space and a Space that landed on a letter. They can occur together, in words of any length.
- **Words it can reach:** about 45,000, held as a tree of letters (`WordTree`).
- **How it weighs a reading:** the chance that the finger aimed at those keys (`TouchModel`), how common the word is, how often it follows the word before, and a cost for each slip (`TypingDecoder`).
- **What was typed is a reading too.** A correction must beat it by a margin.

## When it replaces a word
Apple's spelling checker decides whether the typed spelling is a word. One rule compares it with the best correction. Known words and possible names need stronger evidence to change. When an unrecognized spelling is very unlikely, a repair that needs no extra letters can win by a smaller margin. With Auto-Correction off, the keyboard can still offer suggestions.

The best reading must also be clearly ahead of the next one. When two are close, as "simmer" and "summer" for "ssimmer", nothing changes and the bar offers both. If every letter is right and only a space is missing, only another way to space the same letters competes. If the letters as typed make two common words, as "toher" makes "to her", any other word is only offered.

A missing apostrophe has its own margin. "Dont" is no word and changes easily. "Were", "ill", "its" and "wont" are words, so they change only when the word before makes it certain, as in "I won't", or when the next word does (`SentenceCorrection`). Otherwise the bar offers "we're".

These are never replaced: saved names and learned words, short forms of chat, codes, addresses, words with capitals inside (two long words, as "KeyboardsWork", are offered with their space), and fields that switch correction off. A saved name is not put in without asking either. After a word left as typed, the bar offers its likely repairs.

A word in the middle of a text gets the same answer as one at its end. Space, punctuation, Return and a closing quote or bracket start the search. A word may begin after a space, an opening quote or bracket, a dash, three dots behind a word or an emoji. After a comma, hyphen, slash, colon, single period, digit, `#`, `@` or `*` it stays as typed, because codes and addresses look like that. Apple corrects after some of these.

`TapCorrection` holds these rules. `SentenceCorrection` holds the few that need the words around, such as "their" and "there".

## Slide to Type

Lifting a finger inserts the best match. The decoder normally compares up to eight paths in detail. On a weak match with clear first and last keys, it also tries wider turns on up to 96 words with those endpoints. It changes the first choice only for a much closer fit, and leaves a personal or predicted winner alone. It uses surrounding words to break close ties before narrowing the list to three choices, even when Predictive text is off. With Auto-Correction on, the next swipe can resolve a close call on the previous word. A manual choice stays put. If the app is slow to confirm the cursor, the keyboard offers the word for a tap to avoid inserting in the wrong place.

## What Apple keeps for itself
A keyboard from the App Store gets the spelling checker, and contact names and text shortcuts through `UILexicon`. It does not get Apple's correction, language model or learned words. It cannot underline a word or draw next to the cursor, so the pending correction and the original word are in the bar.

## What it replaced
The search replaced four separate ones: neighbor keys and two-letter slips in `TypingLexicon`, joined words in `JoinedWords`, second guesses from touch points and the learned key edges of **Personalize taps** in `TapCalibration`, and the ranking of the checker's guesses.

## Word lists
| File | Source | Licence |
|---|---|---|
| `english-swipe-lexicon.tsv` | wordfreq 3.1.1 | CC BY-SA 4.0 |
| `english-words.tsv` | wordfreq 3.1.1, only words the iPhone's checker accepts, built by `scripts/keyboard-words.py` | CC BY-SA 4.0 |
| `english-pairs.tsv` | [Vertanen's word models](https://zenodo.org/records/24260892), the 50,000 pairs that tell the most, built by `scripts/keyboard-pairs.py` | CC BY 4.0 |
| `english-context.tsv` | For swiping and the bar, not for this search. Tatoeba sentences under CC0, export of December 12, 2026, built by `scripts/keyboard-context.py` | CC0 |

The credits are in [the notice](../ios/KeyboardCore/Sources/KeyboardCore/Resources/wordfreq-NOTICE.md).

## Measuring it
[The typing benchmark](../bench/typing-benchmark.md) says how, and holds the numbers.
