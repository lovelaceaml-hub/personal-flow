"""Vocabulary + newline-command invariants.

The three invariants named in PLAN.md's test architecture — boundary, case, idempotence —
plus the exact behaviour frozen in contracts/fixtures/dictate_response_fallback.json.
"""

from __future__ import annotations

import json

import pytest
from conftest import CONTRACT_FIXTURES

from app.vocab import (
    VocabPair,
    apply_newline_commands,
    apply_vocabulary,
    deterministic_pass,
    vocabulary_hint,
)

REAL_PAIRS = [
    VocabPair("anse hong", "Ahnsahnghong"),
    VocabPair("optimal medicine", "OptimuMedicine"),
    VocabPair("zion", "Zion"),
    VocabPair("teh", "the"),
]


# -- word boundary ----------------------------------------------------------

def test_replacement_never_fires_inside_a_longer_word():
    pairs = [VocabPair("cat", "dog")]
    assert apply_vocabulary("category catalog cat", pairs) == "category catalog dog"


def test_multi_word_term_matches_across_any_whitespace():
    assert apply_vocabulary("anse  hong spoke", REAL_PAIRS) == "Ahnsahnghong spoke"
    assert apply_vocabulary("anse\nhong spoke", REAL_PAIRS) == "Ahnsahnghong spoke"


def test_possessive_survives_because_an_apostrophe_is_a_boundary():
    # The exact Phase 0A real-voice miss: "Anse Hong's teachings".
    assert apply_vocabulary("Anse Hong's teachings", REAL_PAIRS) == "Ahnsahnghong's teachings"


def test_punctuation_adjacent_terms_still_match():
    assert apply_vocabulary("(anse hong), yes", REAL_PAIRS) == "(Ahnsahnghong), yes"


def test_longest_wrong_side_wins_on_overlap():
    pairs = [VocabPair("new", "NEW"), VocabPair("new york", "New York")]
    assert apply_vocabulary("new york is new", pairs) == "New York is NEW"


# -- case awareness ---------------------------------------------------------

def test_deliberate_internal_casing_is_used_verbatim():
    assert apply_vocabulary("optimal medicine billing", REAL_PAIRS) == "OptimuMedicine billing"
    assert apply_vocabulary("Optimal Medicine billing", REAL_PAIRS) == "OptimuMedicine billing"
    assert apply_vocabulary("OPTIMAL MEDICINE billing", REAL_PAIRS) == "OptimuMedicine billing"


def test_plain_correction_mirrors_the_shape_of_the_match():
    assert apply_vocabulary("Teh cat sat", REAL_PAIRS) == "The cat sat"
    assert apply_vocabulary("teh cat sat", REAL_PAIRS) == "the cat sat"
    assert apply_vocabulary("TEH CAT", REAL_PAIRS) == "THE CAT"


def test_single_letter_uppercase_match_is_not_treated_as_shouting():
    pairs = [VocabPair("i", "aye")]
    assert apply_vocabulary("I went", pairs) == "Aye went"


# -- idempotence ------------------------------------------------------------

@pytest.mark.parametrize(
    "text",
    [
        "At zion this Sabbath we discussed anse hong's teachings.",
        "I emailed the optimal medicine billing team.",
        "First point. New line. Second point.",
        "",
        "nothing to correct here",
    ],
)
def test_full_pass_is_idempotent(text):
    once = deterministic_pass(text, REAL_PAIRS)
    assert deterministic_pass(once, REAL_PAIRS) == once


def test_correct_side_containing_the_wrong_side_does_not_run_away():
    pairs = [VocabPair("dr", "Dr. dr")]  # pathological on purpose
    once = apply_vocabulary("dr smith", pairs)
    assert once == "Dr. dr smith"
    # A second call re-matches by design (the output legitimately contains the term), but
    # a SINGLE call must never loop internally — that is what one left-to-right pass buys.
    assert once.count("Dr.") == 1


# -- newline commands (canon: dictate_response_fallback.json) ---------------

def test_matches_the_frozen_fallback_fixture_exactly():
    fixture = json.loads((CONTRACT_FIXTURES / "dictate_response_fallback.json").read_text())
    assert apply_newline_commands(fixture["raw_text"]) == fixture["text"]


def test_new_paragraph_makes_a_blank_line():
    assert (
        apply_newline_commands("First point. New paragraph. Second point.")
        == "First point.\n\nSecond point."
    )


def test_the_real_voice_fixture_sentence_converts_as_expected():
    # daemon/tests/fixtures/audio/manifest.json -> newline-commands
    raw = "First point. New line. Second point. New paragraph. Final thoughts go here."
    assert apply_newline_commands(raw) == "First point.\nSecond point.\n\nFinal thoughts go here."


def test_command_is_case_insensitive_and_tolerates_extra_spaces():
    assert apply_newline_commands("a NEW   LINE b") == "a\nb"


def test_leading_and_trailing_commands_do_not_leave_dangling_breaks():
    assert apply_newline_commands("New line. Only sentence.") == "Only sentence."
    assert apply_newline_commands("Only sentence. New paragraph.") == "Only sentence."


def test_the_words_are_left_alone_when_they_are_not_a_command_phrase():
    assert apply_newline_commands("a new lineup of products") == "a new lineup of products"
    assert apply_newline_commands("the newline character") == "the newline character"


def test_empty_and_no_pair_inputs_are_safe():
    assert apply_vocabulary("", REAL_PAIRS) == ""
    assert apply_vocabulary("text", []) == "text"
    assert apply_newline_commands("") == ""


def test_vocabulary_hint_lists_correct_spellings_for_the_prompt():
    hint = vocabulary_hint(REAL_PAIRS)
    assert "Ahnsahnghong" in hint and "OptimuMedicine" in hint
    assert vocabulary_hint(REAL_PAIRS, limit=1) == "Ahnsahnghong"


def test_blank_wrong_side_is_ignored_rather_than_matching_everything():
    assert apply_vocabulary("hello world", [VocabPair("   ", "X")]) == "hello world"
