"""Command Mode — a selection plus an instruction, rewritten by the local long-tier model.

**Read `docs/WISPR-GAP-ANALYSIS.md` item B3 before changing this file.** B3 ("saved
commands", Wispr's Transforms) is the phase that comes after this one, and it is the reason
this module exists at all instead of the rewrite prompt being three lines inside
`api.py`. The gap analysis is explicit that a route built for *one anonymous instruction* is
a different route from one built for *named, saved, shortcut-bound instructions*, and that
the second costs almost nothing if it is decided now.

So the thing that runs is never a bare string. It is a `CommandSpec`:

    slug + name + instruction + GuardPolicy + token cap

Phase 4 produces exactly one spec — `adhoc`, built from whatever Anthony just said. B3 adds
a `commands` table whose rows produce the same shape, and nothing downstream of
`build_spec` has to change.

**The one decision that would genuinely have been a rewrite** is the guard. A guard tuned
for "rewrite this selection" says the answer must be roughly the length of the input. B3's
fixed command is **Prompt Engineer** — rough spoken idea in, structured prompt out — which
legitimately returns five times what it was given. Had Phase 4 hard-coded a ratio the way
`Consumer.MIN_KEPT_WORD_RATIO` does for polish, B3 would have had to tear it out. Guards are
therefore a property of the spec, `EXPANDING` already exists beside `REWRITE`, and both are
tested.

What the guards are FOR (PLAN.md risk register, last row): *"Command Mode destroys a
selection (bad rewrite pastes over his text)"*. A rewrite that is truncated, empty, or wildly
the wrong size is refused and the Mac pastes nothing at all — his selection stays exactly as
it was. The original selection is also written to history before the model is even asked, so
"refused" and "accepted but wrong" are both recoverable.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, replace

# A selection is sent to the model verbatim, so its size is the whole prompt's size. The
# cap is a setting (`command_max_selection_chars`) rather than a constant because the right
# number is a latency judgement, not a correctness one; this is the seed value.
DEFAULT_MAX_SELECTION_CHARS = 8000


@dataclass(frozen=True)
class GuardPolicy:
    """How much the output is allowed to differ in size from the input.

    `None` on either ratio disables that end. That is not a loophole — it is what an
    expanding command (B3's Prompt Engineer) needs, and expressing it as "no upper bound"
    is more honest than a ratio of 50.
    """

    min_word_ratio: float | None = 0.4
    max_word_ratio: float | None = 3.0
    # Below this many words in the selection, ratios say nothing useful: rewriting a
    # four-word phrase to eight words is ordinary, not a runaway.
    ratio_floor_words: int = 8

    def bounds_for(self, source_words: int) -> tuple[int | None, int | None]:
        """Absolute word bounds for a selection of `source_words`, or None where unbounded."""
        if source_words < self.ratio_floor_words:
            return (None, None)
        low = None if self.min_word_ratio is None else int(source_words * self.min_word_ratio)
        high = None if self.max_word_ratio is None else int(source_words * self.max_word_ratio) + 1
        return (low, high)


#: A rewrite of the selection — the only kind Phase 4 produces.
REWRITE = GuardPolicy()
#: A command that legitimately produces much more text than it was given. Nothing in Phase 4
#: builds one; B3's Prompt Engineer does, and `test_command_guards.py` exercises it so this
#: is a live seam rather than scenery.
EXPANDING = GuardPolicy(min_word_ratio=None, max_word_ratio=None)

GUARDS: dict[str, GuardPolicy] = {"rewrite": REWRITE, "expanding": EXPANDING}


@dataclass(frozen=True)
class CommandSpec:
    """One runnable command. Phase 4 builds these; B3 loads them from a table."""

    slug: str
    name: str
    instruction: str
    guard_key: str = "rewrite"
    max_new_tokens: int = 1200

    @property
    def guard(self) -> GuardPolicy:
        return GUARDS[self.guard_key]

    def to_payload(self) -> dict:
        """The job's `input_ref` form. Flat and JSON-only, because it goes into SQLite."""
        return {
            "slug": self.slug,
            "name": self.name,
            "instruction": self.instruction,
            "guard_key": self.guard_key,
            "max_new_tokens": self.max_new_tokens,
        }

    def identity(self) -> dict:
        """What ran, as the client sees it and as a replay reads it back out of history.

        Stored as its own history variant rather than recomputed, because Phase 4 is the
        only version that can safely *assume* the answer.
        """
        return {"slug": self.slug, "name": self.name}

    @classmethod
    def from_payload(cls, payload: dict) -> "CommandSpec":
        return cls(
            slug=str(payload["slug"]),
            name=str(payload["name"]),
            instruction=str(payload["instruction"]),
            guard_key=str(payload.get("guard_key", "rewrite")),
            max_new_tokens=int(payload.get("max_new_tokens", 1200)),
        )


ADHOC_SLUG = "adhoc"


def build_adhoc(instruction: str, *, max_new_tokens: int) -> CommandSpec:
    """The Phase 4 spec: whatever he just said, guarded as a rewrite."""
    return CommandSpec(
        slug=ADHOC_SLUG,
        name="Spoken instruction",
        instruction=instruction.strip(),
        guard_key="rewrite",
        max_new_tokens=max_new_tokens,
    )


def with_token_cap(spec: CommandSpec, max_new_tokens: int) -> CommandSpec:
    return replace(spec, max_new_tokens=max_new_tokens)


# -- verdicts ---------------------------------------------------------------

#: reason -> the sentence Anthony sees. Every one of these ends with his text being left
#: alone, so each says so.
REJECTION_MESSAGES: dict[str, str] = {
    "empty": "The rewrite came back empty, so your text was left alone.",
    "truncated": "The rewrite was cut off before it finished, so your text was left alone.",
    "too_short": "The rewrite dropped most of your text, so your text was left alone.",
    "too_long": "The rewrite was far longer than your text, so your text was left alone.",
    "echoed_instruction": "It repeated the instruction instead of rewriting, so your text "
                          "was left alone.",
}


@dataclass(frozen=True)
class GuardVerdict:
    ok: bool
    reason: str | None = None
    #: Numbers for the log. Never contains the text itself.
    detail: str | None = None

    @property
    def message(self) -> str | None:
        if self.reason is None:
            return None
        return REJECTION_MESSAGES.get(self.reason, REJECTION_MESSAGES["empty"])


def evaluate_rewrite(
    *, selection: str, instruction: str, output: str, truncated: bool, guard: GuardPolicy
) -> GuardVerdict:
    """Decide whether a rewrite may be pasted over Anthony's selection.

    Ordered so the log names the *first* thing wrong rather than a consequence of it: a
    truncated answer is usually also short, and "truncated" is the useful word.
    """
    cleaned = output.strip()
    if not cleaned:
        return GuardVerdict(False, "empty")
    if truncated:
        return GuardVerdict(False, "truncated", detail="finish_reason=length")
    if _normalize(cleaned) == _normalize(instruction):
        return GuardVerdict(False, "echoed_instruction")

    source_words = len(selection.split())
    result_words = len(cleaned.split())
    low, high = guard.bounds_for(source_words)
    if low is not None and result_words < low:
        return GuardVerdict(False, "too_short", detail=f"{result_words} words for {source_words}")
    if high is not None and result_words > high:
        return GuardVerdict(False, "too_long", detail=f"{result_words} words for {source_words}")
    return GuardVerdict(True)


def is_unchanged(selection: str, output: str) -> bool:
    """The model returned the selection as it was.

    Not a failure — the command prompt tells it to do exactly this when the instruction
    cannot be applied. It IS worth telling Anthony, so he does not stare at an unchanged
    paragraph wondering whether anything happened.
    """
    return _normalize(selection) == _normalize(output)


def _normalize(text: str) -> str:
    return re.sub(r"\s+", " ", (text or "").strip()).casefold()
