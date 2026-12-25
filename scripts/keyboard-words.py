#!/usr/bin/env python3
"""Rebuild english-words.tsv: less common English words that the iPhone's spelling checker accepts.

The words and their order come from wordfreq 3.1.1 (pip install wordfreq==3.1.1, CC BY-SA 4.0). A booted iPhone
simulator says which of them it accepts, alone or with a capital. Never pass user data to this script.

    python3 scripts/keyboard-words.py SIMULATOR
"""
import math
import subprocess as sp
import sys
import tempfile
from pathlib import Path

RESOURCES = Path(__file__).resolve().parents[1] / "ios/KeyboardCore/Sources/KeyboardCore/Resources"
CHECKER = """
import Foundation
import UIKit
let checker = UITextChecker()
func known(_ word: String) -> Bool {
  checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: word.utf16.count), startingAt: 0,
                                wrap: false, language: "en_US").location == NSNotFound
}
for word in try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\\n").map(String.init) {
  print(word, known(word) ? 1 : 0, known(word.prefix(1).uppercased() + word.dropFirst()) ? 1 : 0, separator: "\\t")
}
"""
# The Zipf frequency at these ranks. Between them it is worked out, so the file does not copy wordfreq's own values.
RANKS = [(14000, 3.54), (20000, 3.28), (30000, 2.96), (50000, 2.54), (100000, 1.94)]
LAST_RANK = 60000


def ranked_words():
    from wordfreq import top_n_list
    words = [word for word in top_n_list("en", 120000) if word.isascii() and word.replace("'", "").isalpha()]
    return words[:100000]


def checked(words, simulator):
    """Each word, whether the iPhone accepts it, and whether it does with a capital."""
    with tempfile.TemporaryDirectory(prefix="keyboard-words-") as name:
        folder = Path(name).resolve()
        (folder / "main.swift").write_text(CHECKER)
        (folder / "words.txt").write_text("\n".join(words))
        sdk = sp.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        sp.run(["swiftc", "-O", "-target", "arm64-apple-ios26.0-simulator", "-sdk", sdk, folder / "main.swift",
                "-o", folder / "check"], check=True)
        rows = sp.check_output(["xcrun", "simctl", "spawn", simulator, folder / "check", folder / "words.txt"], text=True)
    return [(word, alone == "1", capital == "1") for word, alone, capital in (row.split("\t") for row in rows.splitlines())]


def zipf(rank):
    for (low, high_value), (high, low_value) in zip(RANKS, RANKS[1:]):
        if low <= rank <= high:
            return high_value + (low_value - high_value) * math.log(rank / low) / math.log(high / low)


def entries(rows, listed):
    """The names in the swipe list with their capital, then the words that list does not have."""
    result = []
    for rank, (word, alone, capital) in enumerate(rows[:LAST_RANK]):
        if word in listed:
            if capital and not alone:
                result.append((word[:1].upper() + word[1:], listed[word]))
        elif rank >= RANKS[0][0] and alone and len(word) >= 2:
            result.append((word, f"{zipf(rank):.2f}"))
    return result


def swipe_list():
    rows = (line.split("\t") for line in (RESOURCES / "english-swipe-lexicon.tsv").read_text().splitlines() if line[:1] != "#")
    return {row[0].lower(): row[1] for row in rows if len(row) == 2}


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    found = entries(checked(ranked_words(), sys.argv[1]), swipe_list())
    (RESOURCES / "english-words.tsv").write_text("".join(f"{word}\t{value}\n" for word, value in found))
    print(len(found), "words written")
