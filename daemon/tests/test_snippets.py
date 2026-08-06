"""Voice-snippet expansion invariants (Phase 2).

A snippet is a spoken trigger phrase that expands to saved text. It is deterministic for
the same reason vocabulary is: a lookup table always fires, a 1.5B model sometimes does.

The invariants mirror the vocabulary pass — word boundary, whitespace tolerance, one
left-to-right pass — with one deliberate difference: the expansion is inserted VERBATIM.
Anthony typed that text into settings because he wants exactly those characters, so
nothing here reshapes its case the way `apply_vocabulary` reshapes a corrected word.
"""

from __future__ import annotations

from app.vocab import Snippet, apply_snippets

SIGNATURE = "Anthony Lovelace\nLas Vegas Work Mission"
SNIPPETS = [
    Snippet("insert my signature", SIGNATURE),
    Snippet("insert my email", "alovelace144@gmail.com"),
    Snippet("standard greeting", "Peace be with you."),
]


# -- matching ---------------------------------------------------------------

def test_a_trigger_phrase_becomes_its_expansion():
    assert apply_snippets("Thanks. insert my signature", SNIPPETS) == f"Thanks. {SIGNATURE}"


def test_matching_ignores_case_because_the_transcriber_chooses_it():
    assert apply_snippets("Insert My Signature", SNIPPETS) == SIGNATURE


def test_the_expansion_is_inserted_verbatim_whatever_case_the_trigger_had():
    # Unlike the vocabulary pass, a sentence-initial trigger does NOT capitalise the
    # expansion — the saved text is exact text.
    assert apply_snippets("INSERT MY EMAIL", SNIPPETS) == "alovelace144@gmail.com"


def test_a_trigger_never_fires_inside_a_longer_word():
    snippets = [Snippet("addr", "123 Example Street")]
    assert apply_snippets("readdress the addr thing", snippets) == "readdress the 123 Example Street thing"


def test_a_multi_word_trigger_matches_across_any_whitespace():
    assert apply_snippets("insert  my\nsignature", SNIPPETS) == SIGNATURE


def test_a_longer_trigger_wins_over_a_shorter_one_it_contains():
    snippets = [Snippet("my email", "SHORT"), Snippet("insert my email", "LONG")]
    assert apply_snippets("insert my email", snippets) == "LONG"


def test_every_occurrence_expands():
    snippets = [Snippet("dash dash", "--")]
    assert apply_snippets("a dash dash b dash dash c", snippets) == "a -- b -- c"


# -- safety -----------------------------------------------------------------

def test_one_pass_means_an_expansion_is_never_re_expanded():
    """A snippet whose expansion contains another trigger must not cascade.

    Chaining would let two innocuous entries build text Anthony never saved, and would
    make the pass non-terminating in the worst case.
    """
    snippets = [Snippet("alpha", "beta"), Snippet("beta", "gamma")]
    assert apply_snippets("alpha", snippets) == "beta"


def test_the_pass_is_idempotent_for_ordinary_entries():
    once = apply_snippets("insert my signature and insert my email", SNIPPETS)
    assert apply_snippets(once, SNIPPETS) == once


def test_disabled_and_blank_entries_are_ignored_by_the_caller_not_by_matching():
    assert apply_snippets("insert my signature", []) == "insert my signature"
    assert apply_snippets("insert my signature", [Snippet("   ", "x")]) == "insert my signature"


def test_empty_text_survives():
    assert apply_snippets("", SNIPPETS) == ""


def test_regex_characters_in_a_trigger_are_literal():
    snippets = [Snippet("c++ note", "See the C++ notes.")]
    assert apply_snippets("c++ note", snippets) == "See the C++ notes."


def test_a_dollar_or_backslash_in_the_expansion_survives_intact():
    """Expansions go through re.sub, where \\1 and \\g<> are replacement syntax."""
    snippets = [Snippet("price line", r"Total: $5 \ per unit")]
    assert apply_snippets("price line", snippets) == r"Total: $5 \ per unit"
