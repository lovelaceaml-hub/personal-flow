import importlib.util
import pathlib
import re
import unittest

PATH = pathlib.Path(__file__).resolve().parents[1] / "ci_scope.py"
spec = importlib.util.spec_from_file_location("ci_scope", PATH)
scope = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scope)


class ScopeTests(unittest.TestCase):
    def test_documents_and_the_register_skip_the_mac(self):
        self.assertFalse(scope.needs_mac_for_files(
            ["docs/HANDOFF.md", "docs/intelligence/register.jsonl", "README.md", "scripts/project_intelligence.py", ""]))

    def test_anything_the_mac_check_reads_starts_it(self):
        for path in ("shared/A/Sources/A.swift", "ios/PersonalFlow.xcodeproj/project.pbxproj", "scripts/verify.sh",
                     ".github/workflows/verify.yml", "bench/typing-fixtures.tsv", "family/worker/worker.mjs",
                     "ios/KeyboardCore/Sources/KeyboardCore/Resources/wordfreq-NOTICE.md", "new-folder/file"):
            self.assertTrue(scope.needs_mac_for_files(["docs/HANDOFF.md", path]), path)

    def test_reminds_when_something_is_removed_and_no_document_changed(self):
        removed = ["D\tshared/A/Sources/A/Old.swift", "D\tshared/A/Tests/OldTests.swift", "M\tmac-app/Sources/main.swift"]
        note = scope.records_reminder(removed)
        self.assertIn("removes 2 files", note)
        self.assertTrue(note.startswith("Reminder, not a failure"))
        self.assertIn("removes 1 file,", scope.records_reminder(removed[:1]))
        self.assertIn("changes the checks", scope.records_reminder(["M\t.github/workflows/verify.yml"]))
        self.assertIn("changes the checks", scope.records_reminder(["M\tscripts/verify.sh"]))
        self.assertIn("removes 1 file and changes the checks",
                      scope.records_reminder(["D\tscripts/old.sh", "M\t.github/workflows/verify.yml"]))

    def test_no_reminder_when_a_document_changed_or_nothing_was_removed(self):
        self.assertEqual(scope.records_reminder(["D\tscripts/old.sh", "M\tdocs/intelligence/register.jsonl"]), "")
        self.assertEqual(scope.records_reminder(["D\tscripts/old.sh", "M\tdocs/USER-MANUAL.md"]), "")
        self.assertEqual(scope.records_reminder(["M\tshared/A/Sources/A/Kept.swift", "A\tshared/A/Sources/A/New.swift"]), "")
        self.assertEqual(scope.records_reminder([]), "")
        # A moved file is not a removed one, and a file moved into docs is a change to the documents.
        self.assertEqual(scope.records_reminder(["R100\tscripts/old.sh\tscripts/new.sh"]), "")
        self.assertEqual(scope.records_reminder(["D\tscripts/old.sh", "R090\tNOTES.md\tdocs/NOTES.md"]), "")
        # A removed document is a change to the documents.
        self.assertEqual(scope.records_reminder(["D\tdocs/OLD.md"]), "")

    def test_no_list_means_run(self):
        self.assertTrue(scope.needs_mac_for_files([]))
        self.assertTrue(scope.needs_simulator_for_files([]))

    def test_what_the_keyboard_runs_on_starts_the_simulator(self):
        for path in ("ios/KeyboardCore/Sources/KeyboardCore/KeyboardRootView.swift", "ios/Keyboard/KeyboardViewController.swift",
                     "ios/AppCore/Sources/AppCore/SessionHost.swift", "ios/Config/Shared.xcconfig",
                     "shared/PersonalFlowContracts/Sources/PersonalFlowContracts/DictationCoordinator.swift",
                     "scripts/verify.sh", "scripts/swift-scratch.sh", "scripts/ci_scope.py",
                     ".github/workflows/verify.yml",
                     # A folder replaced by a file, and a name that Git prints in quotes.
                     "ios", "shared", '"ios/caf\\303\\251.swift"'):
            self.assertTrue(scope.needs_simulator_for_files(["docs/HANDOFF.md", path]), path)

    def test_the_mac_app_and_scripts_leave_the_simulator_alone(self):
        self.assertFalse(scope.needs_simulator_for_files(
            ["mac-app/Sources/PersonalFlowMenuBar/AppController.swift", "scripts/resign-iphone.sh",
             "family/worker/worker.mjs", "bench/typing-fixtures.tsv", "docs/HANDOFF.md", "docs/ios/note.md",
             "iosx/file", '"docs/caf\\303\\251.md"', ""]))

    def test_the_workflow_asks_for_both_answers(self):
        workflow = (PATH.parents[1] / ".github/workflows/verify.yml").read_text()
        for mode in ("files", "simulator", "runs"):
            self.assertIn(f"python3 scripts/ci_scope.py {mode})", workflow)

    def test_the_simulator_answer_reaches_the_mac_check(self):
        # Each link from the answer to the verifier's argument. Without one the check passes with no self-test.
        workflow = (PATH.parents[1] / ".github/workflows/verify.yml").read_text()
        for link in ('echo "simulator=$simulator" >> "$GITHUB_OUTPUT"',
                     "simulator: ${{ steps.scope.outputs.simulator }}",
                     '|| "${{ needs.quick.outputs.simulator }}" == true ]]; then',
                     'args=(--simulator "$device")',
                     'bash scripts/verify.sh "${args[@]}"'):
            self.assertIn(link, workflow)
        # Every path that asks for the simulator also asks for the Mac, or nothing would run it.
        for path in sorted(scope.SIMULATOR_FILES) + ["ios/a", "shared/a"]:
            self.assertTrue(scope.needs_mac_for_files([path]), path)

    def test_a_commit_is_checked_once(self):
        self.assertFalse(scope.needs_mac_for_runs(["completed failure", "completed success"]))
        # The other run may still fail, so it proves nothing yet.
        self.assertTrue(scope.needs_mac_for_runs(["in_progress null"]))

    def test_skipped_failed_or_missing_checks_do_not_count(self):
        self.assertTrue(scope.needs_mac_for_runs(["completed skipped", "completed failure", "completed cancelled"]))
        self.assertTrue(scope.needs_mac_for_runs([]))

    def test_job_names_are_plain_and_only_one_is_the_normal_check(self):
        # The workflow looks up earlier results by this exact name, and a skipped job shows a formula as it is written.
        workflow = (PATH.parents[1] / ".github/workflows/verify.yml").read_text()
        names = re.findall(r"^    name: (.+)$", workflow, re.M)
        self.assertEqual(names, ["Quick checks", "Verify Personal Flow", "Verify Personal Flow (macOS 26)"])
        self.assertIn("check_name='Verify Personal Flow' ", workflow)


if __name__ == "__main__":
    unittest.main()
