import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("typing_simulation", ROOT / "scripts/typing-simulation.py")
simulation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(simulation)


class TypingSimulationTests(unittest.TestCase):
    def test_every_keyboard_gets_the_same_taps(self):
        first, second = (list(simulation.trials("tune", ["normal"], 12)) for _ in range(2))
        self.assertEqual(first, second)
        self.assertEqual({t["speed"] for t in first}, {"plain slips", "normal"})

    def test_a_tap_never_leaves_the_letters_and_space(self):
        for trial in simulation.trials("tune", ["fast"], 60):
            for key, x, y in trial["taps"]:
                self.assertRegex(simulation.nearest(key, x, y), "^[a-z ]$")

    def test_perfect_text_has_nothing_left_wrong(self):
        items = [t for t in simulation.trials("tune", ["normal"], 12) if t["kind"] == "slip"]
        typed = lambda t: "".join(simulation.nearest(*tap) for tap in t["taps"])
        right = {t["id"]: dict(typed=typed(t), text=" ".join(t["words"]) + " ") for t in items}
        untouched = {t["id"]: dict(typed=typed(t), text=typed(t)) for t in items}
        fixed = lambda results: simulation.count(items, results)[0]["plain slips"]["slips fixed all"]
        self.assertEqual(fixed(right), len(items))
        self.assertEqual(fixed(untouched), 0)

    def test_words_are_matched_in_order_as_far_as_possible(self):
        self.assertEqual(simulation.right_words(["i", "am", "at", "home"], "At am at home"), {1, 2, 3})
        self.assertEqual(simulation.right_words(["we're", "home"], "We’re hone"), {0})

    def test_a_kept_word_may_get_its_accent_but_not_another_word_before_it(self):
        trial = dict(id="a", kind="name", speed="normal", before="see you ", token="cafe", shift=False, taps=[])
        changed = lambda text: simulation.count([trial], {"a": dict(text=text)})[0]["normal"]["kept words changed"]
        self.assertEqual([changed(t) for t in ("Sea you café ", "See you cafe", "See you cage ")], [0, 0, 1])


if __name__ == "__main__":
    unittest.main()
