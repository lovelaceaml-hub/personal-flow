import contextlib
import importlib.util
import io
import unittest
from pathlib import Path
from unittest import mock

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

    def test_a_result_of_other_taps_is_not_counted(self):
        names = lambda which, limit: {t["id"] for t in simulation.trials(which, ["normal"], limit)}
        self.assertFalse(names("tune", 12) & names("heldout", 12))
        usual = names("tune", 60)
        with mock.patch.dict(simulation.SPEEDS["normal"], nospace=0.5):
            self.assertTrue(usual - names("tune", 60))

    def test_a_missing_result_is_shown(self):
        items = list(simulation.trials("tune", ["normal"], 12))
        shown = io.StringIO()
        with contextlib.redirect_stdout(shown):
            simulation.show(simulation.count(items, {})[0])
        self.assertEqual(shown.getvalue().count("messages without a result"), 2)

    def test_plain_slips(self):
        items = [t for t in simulation.trials("tune", ["normal"], 12) if t["kind"] == "slip"]
        right = {t["id"]: dict(text=" ".join(t["words"]) + " ") for t in items}
        untouched = {t["id"]: dict(text="".join(simulation.nearest(*tap) for tap in t["taps"])) for t in items}
        fixed = lambda results: simulation.count(items, results)[0]["plain slips"]["slips fixed all"]
        self.assertEqual(fixed(right), len(items))
        self.assertEqual(fixed(untouched), 0)

    def message(self, words, near, **result):
        """Counts one message. `near` has the key nearest to each tap, `result` is what a keyboard reports."""
        owners, n = [], 0
        for key in near:
            owners.append(-1 if key == " " else n)
            n += key == " "
        taps = [("space" if key == " " else key, 0, 0) for key in near]
        trial = dict(id="a", kind="message", speed="normal", words=words, taps=taps, owners=owners)
        return simulation.count([trial], {"a": result})[0]["normal"]

    def test_what_was_mistyped_comes_from_the_taps_alone(self):
        words, typed = ["We're", "at", "home"], "were at hone "
        # A keyboard that reports its own keys, one that reports other keys and one that reports none.
        for own in ({}, dict(typed=typed, bars=["", "", ""]), dict(typed="were at home ", bars=["", "", ""])):
            c = self.message(words, typed, text="We’re at home ", **own)
            self.assertEqual((c["mistyped"], c["fixed"], c["good"], c["good broken"]), (1, 1, 1, 0))
            self.assertEqual((c["apostrophe left out"], c["apostrophe put back"], c["wrong before"], c["wrong after"]), (1, 1, 2, 0))

    def test_what_the_keyboard_spoils_is_counted(self):
        c = self.message(["we", "at", "home"], "we at hone ", text="We are ate hone ")
        self.assertEqual((c["mistyped"], c["fixed"], c["good"], c["good broken"], c["words too many"]), (1, 0, 2, 1, 1))

    def test_words_are_matched_in_order_as_far_as_possible(self):
        self.assertEqual(simulation.right_words(["i", "am", "at", "home"], "At am at home"), {1, 2, 3})
        self.assertEqual(simulation.right_words(["we're", "home"], "We’re hone"), {0})
        self.assertEqual(simulation.right_words(["cafe", "at", "home"], "Café, at\nhome5"), {0, 1})

    def kept(self, text, shift=False, **own):
        trial = dict(id="a", kind="name", speed="normal", before="see you ", token="cafe", shift=shift, taps=[])
        return simulation.count([trial], {"a": dict(text=text, **own)})[0]["normal"]

    def test_a_kept_word_may_get_its_accent_but_not_another_word_before_it(self):
        changed = lambda text: self.kept(text)["kept words changed"]
        self.assertEqual([changed(t) for t in ("Sea you café ", "See you cafe. ", "See you cage ")], [0, 0, 1])

    def test_a_word_that_needs_shift_is_not_compared(self):
        other, this = self.kept("see you cage ", shift=True), self.kept("see you cage ", shift=True, typed="cafe ")
        self.assertEqual((other["kept words"], other["shifted words"]), (0, 0))
        self.assertEqual((this["kept words"], this["shifted words"], this["shifted words changed"]), (0, 1, 1))


if __name__ == "__main__":
    unittest.main()
