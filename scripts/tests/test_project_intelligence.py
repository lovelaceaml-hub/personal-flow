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


class RegisterTests(unittest.TestCase):
    def test_the_real_register_is_valid(self):
        self.assertEqual(tool.problems(tool.load()), [])

    def test_closing_needs_a_result(self):
        self.assertEqual(tool.problems([{**RISK, "status": "gone"}]), ["R-9: closed without a result"])
        self.assertEqual(tool.problems([{**RISK, "status": "gone", "result": "Moved"}]), [])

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


if __name__ == "__main__":
    unittest.main()
