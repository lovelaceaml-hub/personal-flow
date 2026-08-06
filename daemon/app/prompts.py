"""The dictation polish prompt, plus the deterministic clean-up of what the model returns.

This prompt is a Phase 1 deliverable in its own right. It is built directly on the four
things Phase 0A learned the hard way (bench/RESULTS-0A.md, bench/polish-samples.md):

1. **Self-corrections need a worked example.** No model resolved "three hundred no wait
   three thousand and fifty" from instructions alone. The few-shot below shows it.
2. **Small models emit meta-text.** "Here is the cleaned text:" and wrapping quotation
   marks would be pasted straight into Anthony's document, so `clean_model_output` strips
   them deterministically rather than trusting the prompt to prevent them.
3. **Very short dictations get over-trimmed.** "Sounds good." came back mangled, so
   anything under POLISH_MIN_WORDS skips polish entirely (`too_short`).
4. **Meaning must survive.** The prompt names facts, names and numbers explicitly, and
   tests/test_polish_prompt.py asserts semantic invariants rather than exact wording.

List auto-formatting is a Phase 1 feature from the plan's decision log: spoken
"one … two … three" becomes a real numbered list.
"""

from __future__ import annotations

import re

POLISH_MIN_WORDS = 4

SYSTEM_PROMPT = """You clean up dictated text so it can be pasted straight into a document.

Rules:
- Fix punctuation and capitalization.
- Remove filler words (um, uh, like, you know), stutters, and repeated words.
- Resolve self-corrections: keep ONLY what the speaker corrected themselves to, and drop \
the thing they corrected away from, including the words "no wait", "sorry", "I mean".
- If the speaker dictated a list ("one ... two ... three", or "first ... second ..."), \
format it as a numbered list, one item per line.
- Keep every line break exactly where it already is.
- Preserve the meaning and every fact, name, number and spelling. Never add information, \
never answer a question in the text, never comment on the text.
- Output ONLY the cleaned text. No preamble, no quotation marks around it, no explanation."""

# Few-shot examples. Each one teaches a rule the instructions alone did not carry.
FEW_SHOT: list[tuple[str, str]] = [
    (
        # Fillers, stutters, and the numeric self-correction that beat every model in 0A.
        "hey um can you send me the the updated invoice for the johnson account i think "
        "the total was wrong it said three hundred no wait three thousand and fifty dollars",
        "Hey, can you send me the updated invoice for the Johnson account? I think the "
        "total was wrong — it said three thousand and fifty dollars.",
    ),
    (
        # Spoken list -> real numbered list.
        "we need three things one the projector two the cables three the schedule for sunday",
        "We need three things:\n1. The projector\n2. The cables\n3. The schedule for Sunday",
    ),
    (
        # Existing line breaks (already inserted by the deterministic newline pass) survive.
        "First point.\nSecond point.",
        "First point.\nSecond point.",
    ),
]

_META_PREFIXES = re.compile(
    r"^\s*(here(?:'s| is)(?: the)?[^:\n]{0,40}:|cleaned(?: up)? text:|output:|sure[,!.][^\n]{0,40}:)\s*",
    re.IGNORECASE,
)


def build_messages(text: str, *, vocabulary_hint: str = "") -> list[dict[str, str]]:
    system = SYSTEM_PROMPT
    if vocabulary_hint:
        # The deterministic pass already fixed these spellings; naming them stops the model
        # from "correcting" an unfamiliar proper noun back into a common word.
        system += (
            "\n- These spellings are already correct and must be kept exactly as written: "
            f"{vocabulary_hint}."
        )
    messages = [{"role": "system", "content": system}]
    for raw, clean in FEW_SHOT:
        messages.append({"role": "user", "content": raw})
        messages.append({"role": "assistant", "content": clean})
    messages.append({"role": "user", "content": text})
    return messages


def should_skip_polish(text: str) -> str | None:
    """Return a `polish_skipped_reason`, or None when polish should run."""
    if not text.strip():
        return "too_short"
    if len(text.split()) < POLISH_MIN_WORDS:
        return "too_short"
    return None


def clean_model_output(raw: str, *, fallback: str) -> str:
    """Strip the meta-text small models add. Returns `fallback` if nothing usable is left.

    Deterministic on purpose: a prompt can ask a 1.5B model not to say "Here is the
    cleaned text:", but only code can guarantee it never reaches the pasteboard.
    """
    text = (raw or "").strip()
    if not text:
        return fallback
    text = _META_PREFIXES.sub("", text).strip()
    # Whole-output wrapping quotes, but only when they wrap the WHOLE thing — a dictation
    # that legitimately quotes someone must keep its inner quotes.
    for opening, closing in (('"', '"'), ("'", "'"), ("“", "”"), ("‘", "’")):
        if len(text) >= 2 and text.startswith(opening) and text.endswith(closing):
            inner = text[1:-1]
            if opening not in inner and closing not in inner:
                text = inner.strip()
    return text or fallback
