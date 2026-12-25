import datetime
import importlib.util
import pathlib
import unittest

PATH = pathlib.Path(__file__).resolve().parents[1] / "project_intelligence.py"
spec = importlib.util.spec_from_file_location("project_intelligence", PATH)
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

RISK = {"id": "R-9", "type": "risk", "title": "Test", "status": "watching", "impact": "x", "evidence": "x",
        "response": "x", "review_by": "2027-01-15", "added": "2026-12-23"}

WORK = {"id": "W-99", "type": "initiative", "title": "Test", "status": "In progress", "why": "x", "serves": "W-99",
        "done_when": "x", "size": "S", "owner": "x", "next": "x", "review_by": "2027-01-15", "added": "2026-12-23"}
FINDING = {"id": "G-99", "type": "governance", "title": "Test", "status": "Identified", "severity": "Low", "priority": 3,
           "review_by": "2027-01-15", "reviewed": "2026-12-23", "added": "2026-12-23",
           **{field: "x" for field in tool.GOVERNANCE - {"severity", "priority", "review_by", "reviewed"}}}


class RegisterTests(unittest.TestCase):
    def test_the_real_register_is_valid(self):
        self.assertEqual(tool.problems(tool.load()), [])

    def test_closing_needs_a_result(self):
        self.assertEqual(tool.problems([{**RISK, "status": "gone"}]), ["R-9: closed without a result"])
        self.assertEqual(tool.problems([{**RISK, "status": "gone", "result": "Moved"}]), [])

    def test_an_assumption_that_can_no_longer_be_tested_is_gone(self):
        guess = {"id": "A-9", "type": "assumption", "title": "The second look helps", "status": "untested",
                 "confidence": "low", "evidence": "x", "if_wrong": "x", "test": "x", "review_by": "2027-01-15",
                 "added": "2026-12-23"}
        day = datetime.date(2027, 1, 15)
        self.assertEqual(tool.problems([guess]), [])
        self.assertIn("| A-9 | The second look helps | untested |", tool.render([guess]))
        self.assertEqual(tool.due([guess], day), [guess])
        gone = {**guess, "status": "gone"}
        self.assertEqual(tool.problems([gone]), [])
        # What it was about no longer exists, so it leaves the status page and is never due again.
        self.assertNotIn("A-9", tool.render([gone]))
        self.assertEqual(tool.due([gone], day), [])
        self.assertEqual(tool.problems([{**guess, "status": "retired"}]), ["A-9: a assumption cannot be retired"])

    def test_catches_duplicates_bad_links_and_missing_evidence(self):
        found = tool.problems([RISK, {**RISK, "evidence": "", "serves": "O-404"}])
        self.assertIn("R-9: used more than once", found)
        self.assertIn("R-9: missing evidence", found)
        self.assertIn("R-9: points to missing O-404", found)

    def test_due_on_the_day_and_not_after_it_closes(self):
        day = datetime.date(2027, 1, 15)
        self.assertEqual(tool.due([RISK], day - datetime.timedelta(days=1)), [])
        self.assertEqual(tool.due([RISK], day), [RISK])
        self.assertEqual(tool.due([{**RISK, "status": "gone", "result": "Moved"}], day), [])

    def test_only_the_nine_words_and_the_old_ones_say_what_to_use(self):
        self.assertEqual(len(tool.NINE), 9)
        self.assertEqual(tool.problems([{**WORK, "status": "active"}]),
                         ["W-99: a initiative cannot be active. Use In progress"])
        self.assertTrue(set(tool.OLD_WORDS.values()) <= tool.NINE)

    def test_open_work_names_an_owner_a_next_step_and_a_date(self):
        self.assertEqual(tool.problems([WORK]), [])
        bare = {k: v for k, v in WORK.items() if k not in tool.TRACKED}
        self.assertEqual(tool.problems([bare]), [f"W-99: missing {f}" for f in sorted(tool.TRACKED)])
        self.assertEqual(tool.problems([{**bare, "status": "Closed", "result": "x"}]), [])

    def test_made_is_not_the_same_as_verified(self):
        day = datetime.date(2027, 1, 15)
        made = {**FINDING, "status": "Implemented"}
        self.assertEqual(tool.problems([made]), [])
        self.assertEqual(tool.due([made], day), [made])
        unchecked = {**FINDING, "status": "Verified", "checked": "Not checked yet"}
        self.assertEqual(tool.problems([unchecked]), ["G-99: Verified without saying how the result was checked"])
        seen = {**FINDING, "status": "Verified", "checked": "Read the setting on December 24"}
        self.assertEqual(tool.problems([seen]), [])
        self.assertEqual(tool.due([seen], day), [])

    def test_a_finding_needs_every_field(self):
        self.assertEqual(tool.problems([FINDING]), [])
        for field in tool.GOVERNANCE:
            short = {k: v for k, v in FINDING.items() if k != field}
            self.assertIn(f"G-99: missing {field}", tool.problems([short]))
        self.assertIn("G-99: unknown severity Huge", tool.problems([{**FINDING, "severity": "Huge"}]))

    def test_odd_entries_are_named_and_never_crash(self):
        self.assertEqual(tool.problems([{**FINDING, "id": "G99"}]), ["G99: an id looks like G-12"])
        self.assertEqual(tool.problems([{**FINDING, "priority": "1"}]), ["G-99: priority is not a whole number"])
        self.assertEqual(tool.problems([{**WORK, "after": None, "fixes": None}]), [])
        zero = {"id": "M-9", "type": "metric", "title": "x", "status": "measured", "value": 0, "evidence": "x", "added": "2026-12-23"}
        self.assertEqual(tool.problems([zero]), [])
        self.assertIn("G-99: closed without a result", tool.problems([{**FINDING, "status": "Closed"}]))
        self.assertIn("- Outcome: Moved", tool.render_findings([{**FINDING, "status": "Closed", "result": "Moved"}]))

    def test_a_question_for_anthony_gives_the_choice_cost_and_advice(self):
        asking = {**FINDING, "status": "Awaiting authorization"}
        self.assertEqual(tool.problems([asking]), [f"G-99: missing {f}" for f in ("choice", "cost", "recommend")])
        asking |= {"choice": "Keep it?", "cost": "No money", "recommend": "Yes"}
        self.assertEqual(tool.problems([asking]), [])
        self.assertIn("| G-99 | Keep it? | No money | Yes |", tool.render([asking]))
        self.assertIn("Status: **Awaiting authorization**", tool.render_findings([asking]))


if __name__ == "__main__":
    unittest.main()
