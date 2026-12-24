import importlib.util
import pathlib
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

    def test_no_list_means_run(self):
        self.assertTrue(scope.needs_mac_for_files([]))

    def test_a_commit_is_checked_once(self):
        self.assertFalse(scope.needs_mac_for_runs(["completed failure", "completed success"]))
        # The other run may still fail, so it proves nothing yet.
        self.assertTrue(scope.needs_mac_for_runs(["in_progress null"]))

    def test_skipped_failed_or_missing_checks_do_not_count(self):
        self.assertTrue(scope.needs_mac_for_runs(["completed skipped", "completed failure", "completed cancelled"]))
        self.assertTrue(scope.needs_mac_for_runs([]))


if __name__ == "__main__":
    unittest.main()
