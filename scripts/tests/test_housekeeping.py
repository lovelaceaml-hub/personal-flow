"""The cleanup helper, the kept Mac versions and the database copies, in throwaway folders."""
import os
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]
GIT = ("git", "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false")


class CleanWorktreeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name).resolve()
        self.main, self.tree, self.builds = root / "main", root / "tree", root / "builds"
        self.git("init", "-q", "--bare", root / "remote", at=root)
        self.git("init", "-q", self.main, at=root)
        (self.main / "file").write_text("one")
        self.git("add", "file")
        self.git("commit", "-qm", "one")
        self.git("remote", "add", "origin", root / "remote")
        self.git("push", "-q", "origin", "HEAD:main")
        self.git("worktree", "add", "-q", self.tree, "-b", "work")

    def git(self, *args, at=None):
        return subprocess.run([*GIT, "-C", str(at or self.main), *map(str, args)], check=True, capture_output=True, text=True).stdout

    def folder(self, checkout):
        total = subprocess.run(["cksum"], input=str(checkout), capture_output=True, text=True).stdout.split()[0]
        folder = self.builds / total
        (folder / "x").mkdir(parents=True)
        return folder

    def clean(self, *args):
        return subprocess.run(["bash", str(SCRIPTS / "clean-worktree.sh"), *map(str, args)], cwd=self.main,
                              env={**os.environ, "PF_BUILDS_ROOT": str(self.builds)}, capture_output=True, text=True)

    def test_removes_only_that_worktree_and_its_build_folder(self):
        mine, other = self.folder(self.tree), self.folder(self.main)
        self.assertEqual(self.clean(self.tree).returncode, 0)
        self.assertFalse(self.tree.exists() or mine.exists())
        self.assertTrue(other.exists())
        self.assertIn("work", self.git("branch", "--list", "work"))

    def test_keeps_unsaved_and_unpushed_work_and_the_main_checkout(self):
        mine, main = self.folder(self.tree), self.folder(self.main)
        self.assertIn("main checkout", self.clean(self.main).stderr)
        (self.tree / "new").write_text("draft")
        self.assertIn("Unsaved changes", self.clean(self.tree).stderr)
        self.git("add", "new", at=self.tree)
        self.git("commit", "-qm", "two", at=self.tree)
        self.assertIn("no remote branch", self.clean(self.tree).stderr)
        self.assertTrue(self.tree.exists() and mine.exists() and main.exists())

    def test_names_ignored_files_and_stops(self):
        (self.main / ".git/info/exclude").write_text("*.key\n.DS_Store\n__pycache__/\n")
        (self.tree / ".DS_Store").write_text("")
        (self.tree / "__pycache__").mkdir()
        (self.tree / "__pycache__/a.pyc").write_text("")
        (self.tree / "a.key").write_text("secret")
        result = self.clean(self.tree)
        self.assertIn("a.key", result.stderr)
        self.assertNotIn("DS_Store", result.stderr)
        self.assertTrue((self.tree / "a.key").exists())
        (self.tree / "a.key").unlink()
        self.assertEqual(self.clean(self.tree).returncode, 0)

    def test_build_folder_alone_keeps_the_checkout(self):
        mine = self.folder(self.tree)
        (self.tree / "new").write_text("draft")
        self.assertEqual(self.clean("--build-folder", self.tree).returncode, 0)
        self.assertTrue((self.tree / "new").exists())
        self.assertFalse(mine.exists())

    def test_stops_while_a_build_uses_the_folder(self):
        mine = self.folder(self.tree)
        with subprocess.Popen([sys.executable, "-c", "print(1, flush=True); input()", f"{mine}/x"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as build:
            build.stdout.readline()
            result = self.clean(self.tree)
            build.communicate(b"\n")
        self.assertIn("A build is using", result.stderr)
        self.assertTrue(self.tree.exists() and mine.exists())

    def test_list_names_the_checkout_or_says_it_has_none(self):
        self.folder(self.tree)
        (self.builds / "123").mkdir()
        lines = self.clean("--list").stdout.splitlines()
        self.assertEqual(sorted(line.split("\t")[2] for line in lines), sorted([str(self.tree), "no checkout of this repository"]))

    def test_leftover_goes_only_without_a_checkout_and_out_of_use(self):
        mine, left = self.folder(self.tree), self.builds / "123"
        left.mkdir()
        self.assertIn(str(self.tree), self.clean("--leftover", mine.name).stderr)
        with subprocess.Popen([sys.executable, "-c", "print(1, flush=True); input()", f"{left}/x"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as build:
            build.stdout.readline()
            self.assertIn("A build is using", self.clean("--leftover", "123").stderr)
            build.communicate(b"\n")
        self.assertEqual(self.clean("--leftover", "../main").returncode, 2)
        self.assertTrue(left.exists() and self.main.exists())
        self.assertEqual(self.clean("--leftover", "123").returncode, 0)
        self.assertTrue(mine.exists() and not left.exists())


@unittest.skipUnless(shutil.which("sqlite3"), "needs the sqlite3 command")
class DatabaseCopyTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.library, self.copies = Path(temp.name) / "library.db", Path(temp.name) / "copies"
        self.live = sqlite3.connect(self.library)
        self.addCleanup(self.live.close)
        self.live.executescript("pragma journal_mode=wal; create table notes(text); insert into notes values('made up');")

    def copy(self, label="9.9-build-9"):
        return subprocess.run(["bash", "-euo", "pipefail", "-c", f'source "{SCRIPTS}/database-copies.sh"; pf_copy_database "$1"', "x", label],
                              env={**os.environ, "PF_DATABASE": str(self.library), "PF_DATABASE_COPIES": str(self.copies)},
                              capture_output=True, text=True)

    def old(self, name, days):
        self.copies.mkdir(exist_ok=True)
        for item in (self.copies / name, self.copies / f"{name}-wal"):
            item.write_text("old")
            os.utime(item, (time.time() - days * 86400,) * 2)

    def names(self):
        return sorted(item.name for item in self.copies.iterdir())

    def test_copies_a_library_in_use_as_one_private_file(self):
        result = self.copy()
        self.assertEqual(result.returncode, 0, result.stderr)
        (name,) = self.names()
        self.assertRegex(name, r"^before-mac-9\.9-build-9-\d{8}-\d{6}\.db$")
        self.assertEqual((self.copies / name).stat().st_mode & 0o777, 0o600)
        with sqlite3.connect(self.copies / name) as db:
            self.assertEqual(db.execute("select text from notes").fetchall(), [("made up",)])
        db.close()

    def test_keeps_two_none_older_than_thirty_days_and_other_names(self):
        self.old("before-mac-9.7-20260101.db", 3)
        self.old("before-mac-9.8-20260102.db", 2)
        self.old("pre-v2-20260101.db", 90)
        self.assertEqual(self.copy().returncode, 0)
        names = self.names()
        self.assertEqual(len([name for name in names if name.startswith("before-mac-") and name.endswith(".db")]), 2)
        self.assertIn("before-mac-9.8-20260102.db", names)
        self.assertNotIn("before-mac-9.7-20260101.db-wal", names)
        self.assertIn("pre-v2-20260101.db", names)

    def test_a_single_older_copy_goes_when_it_passes_thirty_days(self):
        self.old("before-mac-9.8-20260102.db", 31)
        self.assertEqual(self.copy().returncode, 0)
        self.assertEqual(len(self.names()), 1)

    def test_a_bad_copy_fails_and_removes_nothing(self):
        self.old("before-mac-9.7-20260101.db", 40)
        self.live.close()
        for item in self.library.parent.glob("library.db*"):
            item.unlink()
        self.library.write_text("not a database, only text that is long enough")
        before = self.names()
        self.assertNotEqual(self.copy().returncode, 0)
        self.assertEqual(self.names(), before)

    def test_no_library_yet_is_fine_and_a_strange_label_is_not(self):
        self.assertNotEqual(self.copy("../x").returncode, 0)
        self.live.close()
        self.library.unlink()
        self.assertEqual(self.copy().returncode, 0)


@unittest.skipUnless(sys.platform == "darwin", "needs ditto and PlistBuddy")
class PreviousAppTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.app, self.kept = Path(temp.name) / "old.app", Path(temp.name) / "kept"
        self.kept.mkdir()

    def keep(self, version, build):
        contents = self.app / "Contents"
        contents.mkdir(parents=True, exist_ok=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": version, "CFBundleVersion": build}))
        result = subprocess.run(["bash", "-euo", "pipefail", "-c", f'source "{SCRIPTS}/previous-apps.sh"; pf_keep_previous "$1"', "x", str(self.app)],
                                env={**os.environ, "PF_PREVIOUS_APPS": str(self.kept)}, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"{self.kept}/Personal Flow {version} build {build}.app", result.stdout)
        return sorted(item.name for item in self.kept.iterdir())

    def test_keeps_four_and_touches_only_names_it_writes(self):
        others = ["Notes.txt", "Personal Flow 2.6 copy.app", "Personal Flow 3 notes.app"]
        for name in others:
            (self.kept / name).write_text("mine")
        (self.kept / "Personal Flow 2.8.app").mkdir()
        for version, build in (("2.9", "9"), ("2.10", "10"), ("2.11", "11"), ("2.11", "12")):
            names = self.keep(version, build)
        self.assertEqual(set(names) - set(others), {"Personal Flow 2.9 build 9.app", "Personal Flow 2.10 build 10.app",
                                                    "Personal Flow 2.11 build 11.app", "Personal Flow 2.11 build 12.app"})
        self.assertTrue(set(others) <= set(names))

    def test_the_app_just_replaced_stays_even_when_it_is_the_oldest(self):
        for build in ("9", "10", "11", "12"):
            self.keep("2.9", build)
        self.assertIn("Personal Flow 2.8 build 8.app", self.keep("2.8", "8"))
        self.assertEqual(len(list(self.kept.iterdir())), 4)

    def test_an_app_without_a_version_is_refused(self):
        with tempfile.TemporaryDirectory() as temp:
            (Path(temp) / "old.app").mkdir()
            result = subprocess.run(["bash", "-c", f'source "{SCRIPTS}/previous-apps.sh"; pf_keep_previous "$1"', "x", str(Path(temp) / "old.app")],
                                    env={**os.environ, "PF_PREVIOUS_APPS": str(Path(temp) / "kept")}, capture_output=True)
            self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
