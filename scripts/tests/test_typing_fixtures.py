"""Validate fixed synthetic benchmark inputs without compiling Swift."""
from pathlib import Path
import unittest

FIXTURES = Path(__file__).resolve().parents[2] / "bench/typing-fixtures.tsv"


class FixtureTests(unittest.TestCase):
    def test_schema_and_unique_inputs(self):
        seen = set()
        for line in FIXTURES.read_text().splitlines():
            if not line or line.startswith("#"):
                continue
            fields = line.split("\t")
            self.assertEqual(len(fields), 6, line)
            group, mode, typed, expected, action, before = fields
            self.assertTrue(all(fields), line)
            self.assertIn(mode, ("tap", "checker", "punctuation", "sentence", "sentenceOffer"))
            self.assertIn(action, ("auto", "suggest", "keep", "offerOnly"))
            self.assertTrue(before.endswith(typed), line)
            if action == "keep":
                self.assertEqual(typed, expected)
            else:
                self.assertNotEqual(typed, expected)
            key = (mode, typed, before)
            self.assertNotIn(key, seen)
            seen.add(key)
        self.assertGreater(len(seen), 10)


if __name__ == "__main__":
    unittest.main()
