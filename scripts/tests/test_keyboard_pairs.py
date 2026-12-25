"""Checks how the word pairs are read and chosen, with a made-up model."""
import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("keyboard_pairs", Path(__file__).resolve().parents[1] / "keyboard-pairs.py")
pairs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pairs)

MODEL = """\\data\\
\\1-grams:
-1.0\t<s>\t-0.5
-1.0\ta\t-0.5
-2.0\tcup\t-0.5
-2.0\ttea\t-0.5
-2.0\tzorblat\t-0.5

\\2-grams:
-0.3\t<s> a\t0
-0.5\ta cup\t0
-2.5\tcup tea\t0
-0.1\tcup zorblat\t0

\\3-grams:
-0.1\ta cup tea
""".splitlines(keepends=True)


class KeyboardPairs(unittest.TestCase):
    def test_only_words_of_the_keyboard_and_the_pairs_that_tell_the_most(self):
        alone, left, found = pairs.read(MODEL, {"a", "cup", "tea"})
        self.assertEqual([p[:2] for p in found], [("<s>", "a"), ("a", "cup"), ("cup", "tea")])
        # "cup tea" is as likely as the words alone make it, so it is the one to leave out.
        rows = dict(pairs.rows(alone, left, found, kept=2))
        self.assertEqual({name for name in rows if " " in name}, {"<s> a", "a cup"})
        self.assertLess(rows["a"], 0)

    def test_the_words_written_by_hand_are_included(self):
        self.assertIn("screenshots", pairs.keyboard_words())


if __name__ == "__main__":
    unittest.main()
