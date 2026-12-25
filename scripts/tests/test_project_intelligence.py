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

    def test_the_status_page_holds_what_is_open_and_the_record_the_rest(self):
        made = {**WORK, "id": "W-98", "title": "Made thing", "status": "Implemented", "result": "It is in"}
        seen = {**WORK, "id": "W-97", "title": "Seen thing", "status": "Verified", "result": "Seen working",
                "checked": "Read on the device on December 24"}
        defect = {"id": "D-90", "type": "defect", "title": "Open fault", "status": "Identified", "confidence": "confirmed",
                  "evidence": "x", "owner": "x", "next": "x", "review_by": "2027-01-15", "added": "2026-12-23"}
        fixed = {**defect, "id": "D-91", "title": "Fixed fault", "status": "Implemented", "result": "Fixed in the code"}
        closed = {**defect, "id": "D-92", "title": "Closed fault", "status": "Closed", "result": "Gone with the feature"}
        tried = {"id": "E-9", "type": "experiment", "title": "Tried thing", "status": "kept", "expected": "x",
                 "measure": "x", "review_by": "2027-01-15", "result": "It helped", "added": "2026-12-23"}
        lesson = {"id": "L-9", "type": "lesson", "title": "Learned thing", "status": "kept", "why": "x",
                  "apply": "Do it this way", "added": "2026-12-23"}
        idea = {"id": "P-9", "type": "opportunity", "title": "Idea thing", "status": "proposed", "evidence": "It would help",
                "size": "S", "added": "2026-12-23"}
        taken = {**idea, "id": "P-8", "title": "Taken idea", "status": "accepted"}
        items = [WORK, made, seen, defect, fixed, closed, tried, lesson, idea, taken, RISK]
        self.assertEqual(tool.problems(items), [])
        status, record = tool.render(items), tool.render_record(items)
        self.assertIn("| W-99 | Test | In progress |", status)
        self.assertIn("| R-9 | Test | watching |", status)
        self.assertIn("| D-90 | Open fault | Identified |", status)
        moved = ("Made thing", "Seen thing", "Fixed fault", "Closed fault", "Tried thing", "Learned thing", "Idea thing",
                 "Taken idea")
        for words in moved:
            self.assertNotIn(words, status)
            self.assertIn(words, record)
        # The status page says how much the record holds, right below what waits for the owner.
        for line in ("- Made, not yet verified: 2, each still waiting for someone to see the real result", "- Lessons: 1",
                     "- Opportunities: 2", "- Verified or closed: 3"):
            self.assertIn(line, status)
        self.assertLess(status.index("## On the record page"), status.index("## Work"))
        for line in ("## Made, not yet verified", "The change is in. Nobody has yet seen the real result it was for.",
                     "- **W-98** Made thing. It is in. Next: x.", "- **D-91** Fixed fault. Fixed in the code. Next: x.",
                     "## Lessons", "- **L-9** Learned thing. Do it this way.",
                     "## Opportunities", "- **P-9** Idea thing. It would help.", "- **P-8** Taken idea. It would help.",
                     "## Verified or closed", "- **W-97** Seen thing (Verified). Seen working.",
                     "- **D-92** Closed fault (Closed). Gone with the feature.", "- **E-9** Tried thing (kept). It helped."):
            self.assertIn(line, record)
        for words in ("W-99", "D-90", "R-9"):
            self.assertNotIn(words, record)
        self.assertNotIn("On the record page", tool.render([WORK]))

    def test_check_and_render_cover_the_record_page(self):
        import contextlib, io, tempfile, unittest.mock
        read = tool.load
        with tempfile.TemporaryDirectory() as folder:
            folder = pathlib.Path(folder)
            (folder / "register.jsonl").write_text((tool.FOLDER / "register.jsonl").read_text(encoding="utf-8"), encoding="utf-8")
            def run(action):
                with unittest.mock.patch.object(tool, "FOLDER", folder), unittest.mock.patch.object(tool, "ROOT", folder), \
                        unittest.mock.patch.object(tool, "load", lambda: read(folder / "register.jsonl")), \
                        unittest.mock.patch("sys.argv", ["project_intelligence.py", action]), \
                        contextlib.redirect_stdout(io.StringIO()) as said:
                    return tool.main(), said.getvalue()
            self.assertEqual(run("check")[0], 1)
            self.assertEqual(run("render")[0], 0)
            for name in ("README.md", "RECORD.md", "FINDINGS.md"):
                self.assertTrue((folder / name).exists(), name)
            self.assertEqual(run("check")[0], 0)
            (folder / "RECORD.md").write_text("old\n", encoding="utf-8")
            code, said = run("check")
            self.assertEqual(code, 1)
            self.assertIn("RECORD.md is out of date", said)

    def test_a_question_for_anthony_gives_the_choice_cost_and_advice(self):
        asking = {**FINDING, "status": "Awaiting authorization"}
        self.assertEqual(tool.problems([asking]), [f"G-99: missing {f}" for f in ("choice", "cost", "recommend")])
        asking |= {"choice": "Keep it?", "cost": "No money", "recommend": "Yes"}
        self.assertEqual(tool.problems([asking]), [])
        self.assertIn("| G-99 | Keep it? | No money | Yes |", tool.render([asking]))
        self.assertIn("Status: **Awaiting authorization**", tool.render_findings([asking]))


if __name__ == "__main__":
    unittest.main()
