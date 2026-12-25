#!/usr/bin/env python3
"""Rebuild english-pairs.tsv: how likely a word is after the word before it, for the typing decoder.

The chances come from lm_dec19_tiny_4gram.arpa.gz of https://zenodo.org/records/24260892 (CC BY 4.0). Download it
into an empty folder of its own. Never pass user data to this script.

    python3 -I scripts/keyboard-pairs.py lm_dec19_tiny_4gram.arpa.gz
"""
import gzip
import hashlib
import math
import re
import sys
from pathlib import Path

CORE = Path(__file__).resolve().parents[1] / "ios/KeyboardCore/Sources/KeyboardCore"
MD5 = "2834878d405dff28fe3949b7b3947aca"
KEPT = 50_000
START = "<s>"
# How often a sentence starts, beside the words. Only used to choose the pairs.
STARTS = 0.08


def keyboard_words():
    words = {"i", "a"}
    for name in ("english-swipe-lexicon.tsv", "english-words.tsv"):
        rows = (CORE / "Resources" / name).read_text().splitlines()
        words.update(row.split("\t")[0].lower() for row in rows if row and row[0] != "#")
    everyday = re.search(r'everydayWords.*?"""(.*?)"""', (CORE / "TypingLexicon.swift").read_text(), re.S)
    return words | set(everyday.group(1).lower().split())


def read(lines, words):
    """The chance of each word, what each word leaves to words it has no pair with, and the pairs of our words."""
    alone, left, pairs, part = {}, {}, [], 0
    for line in lines:
        if line.startswith("\\"):
            part = int(line[1]) if line[1].isdigit() else 0
            if part == 3:
                break
            continue
        cells = line.rstrip("\n").split("\t")
        if part == 1 and len(cells) > 1:
            alone[cells[1]] = float(cells[0])
            left[cells[1]] = float(cells[2]) if len(cells) > 2 else 0.0
        elif part == 2 and len(cells) > 1:
            first, second = cells[1].split(" ")
            if (first in words or first == START) and second in words:
                pairs.append((first, second, float(cells[0])))
    return alone, left, pairs


def rows(alone, left, pairs, kept=KEPT):
    """The pairs that tell the most, and for each first word how much rarer that makes every other word."""
    def tells(pair):
        first, second, chance = pair
        often = STARTS if first == START else 10 ** alone[first]
        return often * 10 ** chance * abs(chance - left[first] - alone[second])
    chosen = sorted(sorted(pairs, key=tells, reverse=True)[:kept])
    covered = {}
    for first, second, chance in chosen:
        together, apart = covered.get(first, (0.0, 0.0))
        covered[first] = together + 10 ** chance, apart + 10 ** alone[second]
    for first, (together, apart) in sorted(covered.items()):
        yield first, math.log10(max(1e-3, 1 - together) / max(1e-3, 1 - apart))
    for first, second, chance in chosen:
        yield f"{first} {second}", chance


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    if hashlib.md5(Path(sys.argv[1]).read_bytes()).hexdigest() != MD5:
        sys.exit("This is not the file the list was made from.")
    with gzip.open(sys.argv[1], "rt", encoding="utf-8") as lines:
        found = list(rows(*read(lines, keyboard_words())))
    (CORE / "Resources/english-pairs.tsv").write_text("".join(f"{name}\t{value:.2f}\n" for name, value in found))
    print(len(found), "lines written")
