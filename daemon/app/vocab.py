"""Deterministic text passes that run whether or not polish happens.

Two passes, in this order:

1. **Vocabulary** — Anthony's wrong->correct pairs. Phase 0A measured exactly why this
   exists: parakeet heard "Anse Hong's" for "Ahnsahnghong's" and "optimal medicine" for
   "OptimuMedicine" (bench/RESULTS-0A.md real-voice table). A language model asked to fix
   those would sometimes fix them and sometimes not; a lookup table always does.
2. **Newline commands** — spoken "new line" / "new paragraph" become real breaks.

Both are deterministic and both run on the raw-fallback path, because the contract says
the fallback text is "raw ASR output + the deterministic vocab pass + the deterministic
newline-command conversion". If polish misses its deadline, Anthony still gets his terms
spelled right and his line breaks honoured.

Invariants pinned by tests/test_vocab.py: word-boundary only, case-aware, idempotent.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

# Matches the command phrase plus its own trailing sentence punctuation and the whitespace
# around it. Sentence-ENDING punctuation before the phrase is kept — canon is
# contracts/fixtures/dictate_response_fallback.json, where
# "First point. New line. Second point." becomes "First point.\nSecond point."
#
# A COMMA immediately before the phrase is dropped, though: parakeet writes the pause
# before a spoken command as a comma ("First point, new line."), and keeping it leaves a
# comma dangling at the end of a line. Observed on the real newline-commands fixture,
# 2026-08-05. Only a comma — a full stop is the speaker's sentence, not an artefact.
_NEWLINE_COMMANDS = re.compile(
    r"[,]?[ \t]*\b(?P<cmd>new\s+(?:line|paragraph))\b[ \t]*[.,;:!?]?[ \t]*",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class VocabPair:
    wrong: str
    correct: str


@dataclass(frozen=True)
class Snippet:
    trigger_phrase: str
    expansion: str


def apply_newline_commands(text: str) -> str:
    """Turn spoken "new line"/"new paragraph" into real breaks.

    Idempotent by construction: the output contains no command phrases, so a second run
    is a no-op.
    """
    if not text:
        return text

    def replace(match: re.Match[str]) -> str:
        return "\n\n" if "paragraph" in match.group("cmd").lower() else "\n"

    out = _NEWLINE_COMMANDS.sub(replace, text)
    # A command at the very start or end leaves a dangling break; nobody wants that.
    out = re.sub(r"[ \t]+\n", "\n", out)
    out = re.sub(r"\n[ \t]+", "\n", out)
    return out.strip("\n \t")


def apply_vocabulary(text: str, pairs: list[VocabPair]) -> str:
    """Replace each wrong term with its correct spelling.

    - **Word boundary**: "cat" never rewrites "category". Boundaries are non-word
      characters, so "Ahnsahnghong's" still matches a pair whose wrong side is
      "anse hong" — the apostrophe is a boundary and the possessive survives.
    - **Case aware**: a correct term carrying deliberate casing (OptimuMedicine, iPhone)
      always wins verbatim, because that casing is the entire point of the entry.
      Otherwise the match's own shape is mirrored, so a sentence-initial "Teh" becomes
      "The" rather than "the".
    - **Single left-to-right pass** over one combined pattern, longest wrong side first.
      One pass is what makes this idempotent and stops one substitution from feeding
      another.
    """
    if not text or not pairs:
        return text

    usable = [p for p in pairs if p.wrong.strip()]
    if not usable:
        return text
    usable.sort(key=lambda p: len(p.wrong), reverse=True)

    lookup: dict[str, str] = {}
    alternatives: list[str] = []
    for pair in usable:
        key = _normalize(pair.wrong)
        if key in lookup:
            continue  # first (longest) entry wins; duplicates are ignored, not merged
        lookup[key] = pair.correct
        # Spoken text may put any run of whitespace between the words of a multi-word term.
        alternatives.append(r"\s+".join(re.escape(word) for word in pair.wrong.split()))

    pattern = re.compile(r"(?<!\w)(?:" + "|".join(alternatives) + r")(?!\w)", re.IGNORECASE)

    def replace(match: re.Match[str]) -> str:
        correct = lookup.get(_normalize(match.group(0)))
        if correct is None:
            return match.group(0)
        return _match_case(match.group(0), correct)

    return pattern.sub(replace, text)


def apply_snippets(text: str, snippets: list[Snippet]) -> str:
    """Expand spoken trigger phrases into their saved text.

    Same matching machinery as `apply_vocabulary` — word boundaries, whitespace-tolerant
    multi-word triggers, longest trigger first, ONE left-to-right pass — with two
    deliberate differences:

    - **The expansion is verbatim.** Vocabulary mirrors the case of what it replaced,
      because it is correcting a word. A snippet is exact text Anthony saved, so its case,
      punctuation and line breaks are inserted as typed.
    - **One pass is a safety property, not just an optimisation.** It means an expansion
      can never contain a trigger that expands again: no cascade, no chance of building
      text he never saved, and no way to construct a non-terminating pair.

    Where this runs matters and is documented in consumer.py: snippets expand LAST, after
    polish, so the local model never gets the chance to reword saved text.
    """
    if not text or not snippets:
        return text

    usable = [s for s in snippets if s.trigger_phrase.strip()]
    if not usable:
        return text
    usable.sort(key=lambda s: len(s.trigger_phrase), reverse=True)

    lookup: dict[str, str] = {}
    alternatives: list[str] = []
    for snippet in usable:
        key = _normalize(snippet.trigger_phrase)
        if key in lookup:
            continue  # first (longest) entry wins
        lookup[key] = snippet.expansion
        alternatives.append(r"\s+".join(re.escape(word) for word in snippet.trigger_phrase.split()))

    pattern = re.compile(r"(?<!\w)(?:" + "|".join(alternatives) + r")(?!\w)", re.IGNORECASE)

    def replace(match: re.Match[str]) -> str:
        # Returning the expansion from the function (rather than as a replacement string)
        # is what keeps $ and \1 in Anthony's saved text literal.
        return lookup.get(_normalize(match.group(0)), match.group(0))

    return pattern.sub(replace, text)


def deterministic_pass(text: str, pairs: list[VocabPair]) -> str:
    """The full non-AI cleanup: vocabulary first, then newline commands.

    Vocabulary runs first on purpose — a vocabulary entry could legitimately contain the
    words "new line", and once the newline pass has run there is no phrase left to match.
    """
    return apply_newline_commands(apply_vocabulary(text, pairs))


def vocabulary_hint(pairs: list[VocabPair], limit: int = 40) -> str:
    """A short list of correct spellings to inject into the polish prompt.

    Belt and braces: the deterministic pass already fixed these, and telling the model the
    correct spellings stops it from "helpfully" un-fixing an unfamiliar proper noun.
    """
    terms: list[str] = []
    for pair in pairs:
        if pair.correct not in terms:
            terms.append(pair.correct)
        if len(terms) >= limit:
            break
    return ", ".join(terms)


def _normalize(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip().lower()


def _match_case(matched: str, correct: str) -> str:
    # Deliberate internal casing (OptimuMedicine, iPhone, McDonald) is the reason the
    # entry exists — never reshape it.
    if any(ch.isupper() for ch in correct[1:]):
        return correct
    letters = [ch for ch in matched if ch.isalpha()]
    if letters and all(ch.isupper() for ch in letters) and len(letters) > 1:
        return correct.upper()
    if matched[:1].isupper():
        return correct[:1].upper() + correct[1:]
    return correct
