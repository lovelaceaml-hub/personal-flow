#!/usr/bin/env python3
"""Compile the CC0 English subset at https://tatoeba.org/en/downloads.

Input is the public eng_sentences_CC0.tsv.bz2 export from
https://downloads.tatoeba.org/exports/per_language/eng/ (2026-12-12).
Only counts for repeated two- and three-word sequences are kept.
Never pass user data to this generator.
"""
import bz2
import collections
import hashlib
import pathlib
import re
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
if hashlib.sha256(data).hexdigest() != "5f618742ccf2485934b2f56573d6b4f61bc7a6ccc6e87e0c12ddb6a47f554cfa":
    sys.exit("Unrecognized export. Verify the CC0 license before updating the source digest.")
counts = collections.Counter()
for row in bz2.decompress(data).decode("utf-8").splitlines():
    fields = row.split("\t")
    if len(fields) < 3 or fields[1] != "eng":
        continue
    for clause in re.split(r"[^a-z' ]+", fields[2].lower().replace("’", "'")):
        words = clause.split()
        for size in (2, 3):
            for index in range(len(words) - size + 1):
                span = words[index:index + size]
                if all(re.fullmatch("[a-z]+(?:'[a-z]+)?", word) and len(word) <= 20 for word in span):
                    counts[" ".join(span)] += 1

out = pathlib.Path(__file__).resolve().parents[1] / "ios/KeyboardCore/Sources/KeyboardCore/Resources/english-context.tsv"
with out.open("w", encoding="utf-8") as stream:
    stream.write("# English phrase counts, Tatoeba CC0 sentences 2026-12-12. See scripts/keyboard-context.py\n")
    for phrase, count in sorted(counts.items()):
        if count >= 4:
            stream.write(f"{phrase}\t{count}\n")
