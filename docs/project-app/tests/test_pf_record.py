"""Tests of the record tool, on a small made-up repository. Run from the repository root:
python3 -m unittest docs/project-app/tests/test_pf_record.py"""
import contextlib
import importlib.util
import io
import json
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("pf_record", HERE.parent / "tools/pf_record.py")
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

HOME = '''import SwiftUI
public struct PersonalFlowView: View {
    public var body: some View {
        TabView {
            HomeIOSTab(host: host)
                .tag(0)
                .tabItem { Label("Home", systemImage: "house") }
        }
    }
}

private struct HomeIOSTab: View {
    var body: some View { VStack(spacing: 12) { StatTile().padding(8).padding(.top, 8) }.font(.headline) }
}

struct StatTile: View { var body: some View { Text("x").foregroundStyle(FlowTheme.accent) } }
struct NotAView: Codable { let a: Int }
'''
THEME = '''public enum FlowTheme {
    /// The accent.
    public static let accent = FlowColor(light: Color(red: 0, green: 109 / 255, blue: 112 / 255),
                                         dark: Color(red: 98 / 255, green: 216 / 255, blue: 208 / 255))
    public static let onAccent = FlowColor(light: .white, dark: .black)
}
'''
GOVERNANCE = '''# Governance
## What runs by itself

| Job | Where | When | Last good | Next | State |
| --- | --- | --- | --- | --- | --- |
| Renewal, `a.b` | Mac | 10 AM | Dec 1 | Dec 2 | On. 4 errors in the last 20 runs |
| Review | Claude | Monday | Never | Not scheduled | Text ready, no schedule yet |

## Measurements, December 23, 2026

| What | Value | How sure |
| --- | --- | --- |
| Free disk | 30 GiB | Measured |
| Spend | 1 USD | Estimated from prices |
'''


def entry(i, kind, status, **more):
    return {"id": i, "type": kind, "title": "Entry " + i, "status": status, "added": "2026-12-01", **more}


class Repo:
    def __init__(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = Path(self.dir.name)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "test@example.com")
        self.git("config", "user.name", "Test")
        self.write("docs/intelligence/register.jsonl", "\n".join(json.dumps(e) for e in [
            entry("O-1", "objective", "active", measure="m", why="w"),
            entry("M-1", "metric", "baseline", value="1 of 2", evidence="counted"),
            entry("R-2", "risk", "watching", title="A model retires on February 26, 2027", impact="It stops")]))
        self.write("docs/HANDOFF.md", "| Device | Version | Notes |\n| --- | --- | --- |\n| Owner iPhone | 1.0 build 1 | n |\n| Mac | 1.0 build 1 | n |\n")
        self.write("docs/USER-MANUAL.md", "## Mac Controls\n## iPhone Controls\n### Keyboard features\n")
        self.write("ios/AppCore/Sources/AppCore/PersonalFlowView.swift", HOME)
        self.write("shared/P/Sources/P/FlowTheme.swift", THEME)
        self.commit()

    def git(self, *args):
        subprocess.run(["git", "-C", str(self.path), *args], check=True, capture_output=True)

    def write(self, name, text):
        path = self.path / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def commit(self):
        self.git("add", "-A")
        self.git("commit", "-qm", "x")


GH = {"through": "2026-12-23", "built": "2026-12-23T20:00:00Z", "days": 30, "main": {"sha": "a", "at": "2026-12-23T20:00:00Z", "title": "t"},
      "prs": [{"n": 1, "title": "One", "state": "merged", "draft": False, "by": "Claude", "createdAt": "2026-12-22T18:00:00Z", "updatedAt": "2026-12-23T18:00:00Z", "mergedAt": "2026-12-23T18:00:00Z", "url": "https://x"},
              {"n": 2, "title": "Two", "state": "open", "draft": True, "by": "Codex", "createdAt": "2026-12-22T18:00:00Z", "updatedAt": "2026-12-22T18:00:00Z", "mergedAt": None, "url": "https://y"}],
      "runs": [{"id": 9, "wf": "Verify", "conclusion": "failure", "status": "completed", "createdAt": "2026-12-23T18:00:00Z", "updatedAt": "2026-12-23T18:07:00Z", "branch": "main", "sha": "abc", "minutes": 7, "url": "https://z"}]}


class RecordTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo()
        self.addCleanup(self.repo.dir.cleanup)
        self.out = Path(tempfile.mkdtemp(dir=self.repo.dir.name))

    def run_record(self, *more, out=None):
        gh = self.out / "gh.json"
        gh.write_text(json.dumps(GH))
        target = out or Path(tempfile.mkdtemp(dir=self.out))
        with contextlib.redirect_stdout(io.StringIO()):
            tool.main(["record", str(target), "--repo", str(self.repo.path), "--ref", "main", "--github", str(gh), *more])
        return {p.stem: json.loads(p.read_text()) for p in target.glob("*.json")}

    def test_map_reads_places_views_styles_from_the_source(self):
        nodes = {n["id"]: n for n in self.run_record()["studio"]["nodes"]}
        self.assertNotIn("iphone.NotAView", nodes)
        self.assertEqual(nodes["iphone.place.Home"]["uses"], ["iphone.HomeIOSTab"])
        self.assertEqual(nodes["iphone.HomeIOSTab"]["label"], "Home tab")
        self.assertEqual(nodes["iphone.HomeIOSTab"]["styles"]["spacing"], [["8", 2], ["12", 1]])
        self.assertEqual(nodes["iphone.HomeIOSTab"]["styles"]["fonts"], [["headline", 1]])
        self.assertEqual(nodes["iphone.StatTile"]["usedBy"], ["iphone.HomeIOSTab"])
        accent = nodes["shared.style.accent"]
        self.assertEqual((accent["light"], accent["dark"], accent["usedIn"]), ("#006d70", "#62d8d0", 1))

    def test_a_new_view_appears_without_anyone_rebuilding_studio(self):
        before = len(self.run_record()["studio"]["nodes"])
        self.repo.write("ios/AppCore/Sources/AppCore/New.swift", "struct NewPage: View { var body: some View { Text(\"n\") } }\n")
        self.repo.commit()
        nodes = self.run_record()["studio"]["nodes"]
        self.assertEqual(len(nodes), before + 1)

    def test_the_device_id_never_leaves_the_signing_file(self):
        status = self.out / "status.json"
        status.write_text(json.dumps({"device_id": "SECRET-DEVICE", "expires_at": "2026-12-30T08:00:00Z", "build": "35", "version": "3.6",
                                      "refreshed_at": "2026-12-23T22:00:00Z", "source_commit": "abc"}))
        record = self.run_record("--signing-status", str(status))
        self.assertNotIn("SECRET-DEVICE", json.dumps(record))
        signing = next(d for d in record["product"]["dates"] if d["id"] == "signing")
        self.assertEqual(signing["date"], "2026-12-30")
        self.assertEqual(record["product"]["installed"][0]["version"], "3.6 build 35")

    def test_a_cloud_run_keeps_what_only_the_mac_can_read_and_says_when_it_was_read(self):
        status = self.out / "status.json"
        status.write_text(json.dumps({"expires_at": "2026-12-30T08:00:00Z", "build": "35", "version": "3.6", "refreshed_at": "2026-12-23T22:00:00Z"}))
        first = self.out / "first"
        self.run_record("--signing-status", str(status), out=first)
        kept = json.loads((first / "product.json").read_text())
        kept["dates"].append({"id": "hand", "what": "x", "date": "2027-01-01", "readAt": "2026-12-23", "keep": True})
        (first / "product.json").write_text(json.dumps(kept))
        product = self.run_record("--previous", str(first))["product"]
        dates = {d["id"]: d for d in product["dates"]}
        self.assertEqual((dates["signing"]["date"], dates["signing"]["readAt"]), ("2026-12-30", "2026-12-23T22:00:00Z"))
        self.assertIn("hand", dates)
        self.assertEqual(product["installed"][0]["version"], "3.6 build 35")

    def test_a_lost_previous_record_stops_the_run_instead_of_losing_the_signing_date(self):
        with self.assertRaisesRegex(SystemExit, "product.json could not be read"):
            self.run_record("--previous", str(self.out / "nothing"))

    def test_a_dated_risk_becomes_a_deadline(self):
        dates = {d["id"]: d["date"] for d in self.run_record()["product"]["dates"]}
        self.assertEqual(dates, {"R-2": "2027-02-26"})

    def test_records_on_a_branch_are_used_and_named_until_merged(self):
        self.repo.git("checkout", "-qb", "records")
        self.repo.write("docs/intelligence/GOVERNANCE.md", GOVERNANCE)
        self.repo.commit()
        record = self.run_record("--records-ref", "records")
        self.assertEqual(record["register"]["from"], "records, not merged yet")
        self.assertEqual([(j["name"], j["on"], j["ok"]) for j in record["jobs"]["jobs"]], [("Renewal", True, False), ("Review", False, True)])
        self.assertEqual([m["kind"] for m in record["measures"]["rows"]], ["Measured", "Estimate"])
        self.repo.git("checkout", "-q", "main")
        self.repo.git("merge", "-q", "records")
        self.assertEqual(self.run_record("--records-ref", "records")["register"]["from"], "main")
        self.assertEqual(self.run_record("--records-ref", "gone")["register"]["from"], "main")

    def test_the_apps_own_jobs_are_kept(self):
        self.repo.write("docs/intelligence/GOVERNANCE.md", GOVERNANCE)
        self.repo.commit()
        first = self.out / "first"
        jobs = self.run_record(out=first)["jobs"]
        jobs["jobs"].append({"id": "desk", "name": "Desk", "keep": True})
        (first / "jobs.json").write_text(json.dumps(jobs))
        self.assertEqual([j["name"] for j in self.run_record("--previous", str(first))["jobs"]["jobs"]], ["Renewal", "Review", "Desk"])

    def test_the_apps_schedules_are_listed_once_and_never_lost(self):
        row = "| Desk app: figures and report | Claude cloud | Weekdays | Never | Not switched on | Off. [Texts](../project-app/RUNS.md) |\n"
        self.repo.write("docs/intelligence/GOVERNANCE.md", GOVERNANCE.replace("no schedule yet |\n", "no schedule yet |\n" + row, 1))
        self.repo.commit()
        first = self.out / "first"
        jobs = self.run_record(out=first)["jobs"]
        self.assertEqual([j["name"] for j in jobs["jobs"]], ["Renewal", "Review", "Desk app: figures and report"])
        jobs["jobs"] = jobs["jobs"][:2] + [{"id": "desk-morning", "name": "Desk: morning", "keep": True}]
        (first / "jobs.json").write_text(json.dumps(jobs))
        self.assertEqual([j["name"] for j in self.run_record("--previous", str(first))["jobs"]["jobs"]], ["Renewal", "Review", "Desk: morning"])


    def test_a_picture_is_live_only_while_its_code_is_what_is_installed(self):
        head = lambda: subprocess.run(["git", "-C", str(self.repo.path), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
        first = head()
        pictures = {"items": [{"id": "a", "app": "mac", "state": "live", "commit": first, "files": ["ios/AppCore"]},
                              {"id": "b", "app": "mac", "state": "live"}]}
        states = lambda live: [p["state"] for p in tool.judge_pictures(self.repo.path, pictures, {"liveCommits": {"mac": live, "iphone": first}, "installed": []})["items"]]
        self.assertEqual(states(first), ["live", "preview"])
        self.assertEqual(states(None), ["preview", "preview"])
        self.repo.write("docs/other.md", "x")
        self.repo.commit()
        self.assertEqual(states(head()), ["live", "preview"])
        self.repo.write("ios/AppCore/Sources/AppCore/PersonalFlowView.swift", HOME + "// changed")
        self.repo.commit()
        self.assertEqual(states(head()), ["past", "preview"])

    def test_a_picture_from_a_branch_is_a_test_build_and_an_older_one_is_not(self):
        head = lambda: tool.git(self.repo.path, "rev-parse", "HEAD").strip()
        old = head()
        self.repo.git("checkout", "-qb", "trial")
        self.repo.write("mac-app/Hub.swift", "// trial")
        self.repo.commit()
        trial = head()
        self.repo.git("checkout", "-q", "main")
        self.repo.write("mac-app/Hub.swift", "// installed")
        self.repo.commit()
        shot = {"app": "mac", "files": ["mac-app"]}
        items = tool.judge_pictures(self.repo.path, {"items": [{**shot, "commit": old}, {**shot, "commit": trial}, {**shot, "commit": head()},
                                                               {**shot, "commit": head(), "gone": "Replaced in 2.8"}, {"app": "mac", "state": "past", "build": "By hand"}]},
                                    {"liveCommits": {"mac": head()}, "installed": [{"device": "Mac", "version": "2.9 build 23"}]})["items"]
        self.assertEqual([i["state"] for i in items], ["past", "preview", "live", "old", "past"])
        self.assertIn("2.9 build 23 is newer", items[0]["build"])
        self.assertEqual((items[3]["build"], items[4]["build"]), ("Replaced in 2.8", "By hand"))

    def test_each_app_is_compared_with_its_own_installed_commit(self):
        script = lambda v, b: self.repo.write("scripts/build-macapp.sh", f"<key>CFBundleShortVersionString</key><string>{v}</string>\n<key>CFBundleVersion</key><string>{b}</string>\n")
        head = lambda: tool.git(self.repo.path, "rev-parse", "HEAD").strip()
        script("2.7", 20)
        self.repo.commit()
        old = head()
        script("2.8", 21)
        self.repo.write("mac-app/Hub.swift", "// new")
        self.repo.commit()
        new = head()
        self.repo.write("scripts/build-macapp.sh", (self.repo.path / "scripts/build-macapp.sh").read_text() + "# later\n")
        self.repo.commit()
        shot = {"state": "live", "commit": old, "files": ["mac-app"]}
        items = tool.judge_pictures(self.repo.path, {"items": [{**shot, "app": "mac"}, {**shot, "app": "iphone"}]},
                                    {"liveCommits": {"mac": new, "iphone": old}, "installed": []})["items"]
        self.assertEqual([i["state"] for i in items], ["past", "live"])

    def test_the_macs_commit_comes_from_the_record_of_the_install(self):
        head = lambda: tool.git(self.repo.path, "rev-parse", "HEAD").strip()
        table = lambda version, note: self.repo.write("docs/HANDOFF.md", f"| Device | Version | Notes |\n| --- | --- | --- |\n| Mac | {version} | {note} |\n")
        self.repo.write("scripts/build-macapp.sh", "<key>CFBundleShortVersionString</key><string>2.14</string>\n<key>CFBundleVersion</key><string>29</string>\n")
        self.repo.commit()
        first_with_the_number = head()
        self.repo.write("shared/Fix.swift", "// merged later, with the same number")
        self.repo.commit()
        installed = head()
        self.repo.git("checkout", "-qb", "trial")
        self.repo.write("shared/Fix.swift", "// never merged")
        self.repo.commit()
        trial = head()
        self.repo.git("checkout", "-q", "main")

        def commit(version, note, *more, out=None):
            table(version, note)
            self.repo.git("commit", "-qam", "x", "--allow-empty")
            return self.run_record(*more, out=out)["product"]["liveCommits"]["mac"]
        first = self.out / "first"
        self.assertEqual(commit("2.14 build 29", f"The app. Installed from `{installed[:7]}`. More.", out=first), installed)
        self.assertNotEqual(installed, first_with_the_number)
        for note in ("no commit named", f"Installed from `{trial[:7]}`", "Installed from `eeeeeee`"):
            self.assertIsNone(commit("2.14 build 29", note), "nothing is guessed from the number: " + note)
            self.assertEqual(commit("2.14 build 29", note, "--previous", str(first)), installed, "the last known one stays: " + note)
        # a newer version whose line still names the commit of the older one
        self.assertIsNone(commit("2.15 build 30", f"Installed from `{installed[:7]}`", "--previous", str(first)))

    def test_a_table_that_is_behind_the_mac_does_not_name_its_commit(self):
        app = self.out / "Personal Flow.app"
        (app / "Contents").mkdir(parents=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "1.1", "CFBundleVersion": "2"}))
        self.repo.write("scripts/build-macapp.sh", "<key>CFBundleShortVersionString</key><string>1.0</string>\n<key>CFBundleVersion</key><string>1</string>\n")
        self.repo.commit()
        built = tool.git(self.repo.path, "rev-parse", "HEAD").strip()
        self.repo.write("docs/HANDOFF.md", f"| Mac | 1.0 build 1 | Installed from `{built[:7]}` |\n")
        self.repo.commit()
        self.assertEqual(self.run_record()["product"]["liveCommits"]["mac"], built)
        product = self.run_record("--mac-app", str(app))["product"]
        self.assertEqual((product["installed"][0]["version"], product["liveCommits"]["mac"]), ("1.1 build 2", None))

    def test_the_iphone_keeps_its_new_number_until_the_next_install(self):
        status = self.out / "status.json"
        signed = lambda commit: status.write_text(json.dumps({"expires_at": "2026-12-30T08:00:00Z", "build": "35", "version": "3.6",
                                                              "refreshed_at": "2026-12-23T22:00:00Z", "source_commit": commit}))
        signed("old")
        first = self.out / "first"
        self.run_record("--signing-status", str(status), out=first)
        moved = {**json.loads((first / "product.json").read_text()), "liveCommit": "new", "movedCommits": {"old": "new"}}
        (first / "product.json").write_text(json.dumps(moved))
        for more in ((), ("--signing-status", str(status))):
            product = self.run_record("--previous", str(first), *more)["product"]
            self.assertEqual((product["liveCommits"]["iphone"], product["movedCommits"]), ("new", {"old": "new"}))
        signed("newer")
        product = self.run_record("--previous", str(first), "--signing-status", str(status))["product"]
        self.assertEqual(product["liveCommits"]["iphone"], "newer")
        self.assertNotIn("movedCommits", product)

    def test_the_first_refresh_from_a_new_repository_keeps_the_old_pull_requests(self):
        first = self.out / "first"
        self.run_record(out=first)
        old = github(1, "2026-12-20T18:00:00Z", OLD)
        (first / "github.json").write_text(json.dumps(old))
        record = self.run_record("--previous", str(first))
        self.assertEqual([p["url"] for p in record["archive"]["prs"]], [OLD + "/pull/1"])
        self.assertEqual(record["github"]["archive"]["prs"], 1)
        self.assertIn("14 minutes", [c["value"] for c in record["product"]["costs"]], "the checks of both are counted")
        (first / "github.json").unlink()
        with self.assertRaisesRegex(SystemExit, "github.json could not be read"):
            self.run_record("--previous", str(first))

    def test_files_of_an_earlier_run_are_never_saved_over_newer_ones(self):
        first = self.out / "first"
        self.run_record(out=first)
        with self.assertRaisesRegex(SystemExit, "new, empty folder"):
            self.run_record(out=first)

    def test_a_number_that_was_left_out_does_not_come_back(self):
        first = self.out / "first"
        self.run_record(out=first)
        kept = {**json.loads((first / "product.json").read_text()), "liveCommit": None, "movedCommits": {"old": None}}
        (first / "product.json").write_text(json.dumps(kept))
        second = self.out / "second"
        self.run_record("--previous", str(first), out=second)
        status = self.out / "status.json"
        status.write_text(json.dumps({"expires_at": "2026-12-30T08:00:00Z", "build": "35", "version": "3.6", "refreshed_at": "2026-12-23T22:00:00Z", "source_commit": "old"}))
        self.assertIsNone(self.run_record("--previous", str(second), "--signing-status", str(status))["product"]["liveCommits"]["iphone"])

    def test_a_picture_with_an_unknown_commit_is_not_called_a_test_build(self):
        head = tool.git(self.repo.path, "rev-parse", "HEAD").strip()
        shot = {"app": "mac", "files": ["ios"], "commit": "f" * 40}
        states = lambda live: [i["state"] for i in tool.judge_pictures(self.repo.path, {"items": [{**shot, "state": "past"}, {**shot, "state": "live"}, {**shot, "commit": head, "state": "past"}]},
                                                                       {"liveCommits": {"mac": live}, "installed": []})["items"]]
        self.assertEqual(states(head), ["past", "preview", "live"])
        self.assertEqual(states("e" * 40), ["past", "preview", "past"])
        self.assertEqual(states(None), ["past", "preview", "past"])

    def test_both_ways_to_write_a_tab_are_places(self):
        self.repo.write("ios/AppCore/Sources/AppCore/PersonalFlowView.swift", HOME.replace(
            """            HomeIOSTab(host: host)
                .tag(0)
                .tabItem { Label("Home", systemImage: "house") }
""", """            Tab("Home", systemImage: "waveform", value: AppTab.home) { HomeIOSTab(host: host) }
            Tab("Records", systemImage: "tray", value: AppTab.records) { StatTile(host: host, records: host.records) }
"""))
        self.repo.commit()
        places = [(n["id"], n["order"], n["uses"]) for n in self.run_record()["studio"]["nodes"] if n["kind"] == "place"]
        self.assertEqual(places, [("iphone.place.Home", 1, ["iphone.HomeIOSTab"]), ("iphone.place.Records", 2, ["iphone.StatTile"])])


class ActivityTests(unittest.TestCase):
    def test_a_line_is_never_added_twice(self):
        lines = tool.activity(GH, set())
        self.assertEqual([x["id"] for x in lines], ["gh-pr-1-20261222180000-merged", "gh-pr-2-20261222180000-opened", "gh-run-9"])
        have = tool.known_lines([{"id": "a", "data": {"rows": lines[:2]}}])
        self.assertEqual([x["id"] for x in tool.activity(GH, have)], ["gh-run-9"])

    def test_a_new_pull_request_1_is_not_taken_for_the_old_one(self):
        old = [{"id": "gh-pr-1-merged", "at": "2026-12-23T18:00:00Z"}, {"id": "gh-pr-2-opened", "at": "2026-12-22T18:00:00Z"}]
        have = tool.known_lines([{"id": "a", "rows": old}])
        self.assertEqual([x["id"] for x in tool.activity(GH, have)], ["gh-run-9"], "lines written before the date was in the id are known")
        fresh = {**GH, "runs": [], "prs": [{**p, "createdAt": "2026-12-29T18:00:00Z", "mergedAt": p["mergedAt"] and "2026-12-29T19:00:00Z"} for p in GH["prs"]]}
        self.assertEqual([x["id"] for x in tool.activity(fresh, have)], ["gh-pr-1-20261229180000-merged", "gh-pr-2-20261229180000-opened"])


SITE = "https://github.com/" + tool.REPO
OLD = "https://github.com/" + tool.ARCHIVE


def github(repo_id, opened, site=SITE, run=9, state="merged"):
    """A made-up GitHub record with one pull request, number 1, and one check."""
    return {"through": opened[:10], "from": "2026-12-01", "built": opened, "days": 30, "repo": {"id": repo_id, "name": tool.REPO},
            "main": {"sha": "a", "at": opened, "title": "t"},
            "prs": [{"n": 1, "title": f"Of {repo_id}", "state": state, "draft": False, "by": "Claude", "createdAt": opened, "updatedAt": opened,
                     "mergedAt": opened if state == "merged" else None, "url": site + "/pull/1", "sha": "b" * 40}],
            "runs": [{"id": run, "wf": "Verify", "conclusion": "success", "createdAt": opened, "updatedAt": opened, "branch": "main", "sha": "abc",
                      "minutes": 7, "url": f"{site}/actions/runs/{run}"}]}


class NewRepositoryTests(unittest.TestCase):
    before = github(1, "2026-12-20T18:00:00Z", OLD)
    after = github(2, "2026-12-29T18:00:00Z", run=10)

    def test_the_old_pull_requests_and_checks_stay_beside_the_new_ones(self):
        gh, archive = tool.keep_history(self.after, self.before, None)
        self.assertEqual([p["title"] for p in gh["prs"]], ["Of 2"])
        self.assertEqual((archive["name"], archive["through"], [p["title"] for p in archive["prs"]]), (tool.ARCHIVE, "2026-12-20", ["Of 1"]))
        both = tool.with_archive(gh, archive)
        self.assertEqual([(p["n"], p["url"]) for p in both["prs"]], [(1, SITE + "/pull/1"), (1, OLD + "/pull/1")])
        self.assertEqual([r["id"] for r in both["runs"]], [10, 9])
        later, kept = tool.keep_history(github(2, "2026-12-30T18:00:00Z"), gh, archive)
        self.assertEqual((kept, later["archive"]), (archive, {"name": tool.ARCHIVE, "prs": 1, "runs": 1}), "the next refreshes carry it along")

    def test_the_same_repository_makes_no_archive(self):
        self.assertIsNone(tool.keep_history(github(1, "2026-12-21T18:00:00Z"), self.before, None)[1])
        unnamed = {k: v for k, v in github(1, "2026-12-20T18:00:00Z").items() if k != "repo"}
        self.assertIsNone(tool.keep_history(self.before, unnamed, None)[1], "a record from before the number was kept")
        self.assertTrue(tool.replaced(unnamed, self.after))

    def test_a_pull_request_left_open_there_is_not_open_work(self):
        archive = tool.keep_history(self.after, github(1, "2026-12-20T18:00:00Z", OLD, state="open"), None)[1]
        self.assertEqual(archive["prs"][0]["state"], "archived")

    def test_a_refresh_stops_instead_of_losing_history_or_keeping_wrong_links(self):
        gh, archive = tool.keep_history(self.after, self.before, None)
        with self.assertRaisesRegex(SystemExit, "old address"):
            tool.keep_history(self.after, github(1, "2026-12-20T18:00:00Z"), None)
        with self.assertRaisesRegex(SystemExit, "record/archive could not be read"):
            tool.keep_history(self.after, gh, None)
        with self.assertRaisesRegex(SystemExit, "second time"):
            tool.keep_history(github(3, "2027-01-20T18:00:00Z"), gh, archive)
        with self.assertRaisesRegex(SystemExit, "record/archive is missing"):
            tool.with_archive(gh, None)

    def test_an_archive_stored_without_the_new_record_beside_it_can_be_finished(self):
        gh, archive = tool.keep_history(self.after, self.before, None)
        again = tool.keep_history(self.after, self.before, archive)
        self.assertEqual((again[0], again[1]["prs"]), (gh, archive["prs"]))

    def test_a_renamed_repository_is_not_read_as_the_new_one(self):
        with mock.patch.object(tool, "api", lambda path: {"id": 1, "full_name": tool.ARCHIVE}):
            with self.assertRaisesRegex(SystemExit, "was renamed"):
                tool.github()


class LinkTests(unittest.TestCase):
    docs = {"record/github": github(1, "2026-12-20T18:00:00Z"),
            "waiting/D1": {"id": "D1", "url": SITE + "/pull/1", "facts": f"See {SITE}/pull/1 first", "where": SITE + "/pull/1", "said": {"shown": f'["{SITE}/pull/1"]'}},
            "waiting/D2": {"id": "D2", "url": SITE + "/blob/main/README.md"},
            "builds/B1": {"id": "B1", "pr": SITE + "/pull/1", "tip": "b" * 40},
            "reports/daily": {"done": [{"what": "x", "link": SITE + "/pull/1"}]},
            "activity/a": {"rows": [{"id": "x", "at": "2026-12-20T18:00:00Z", "link": SITE + "/actions/runs/9"},
                                    {"id": "y", "at": "2026-12-29T18:00:00Z", "link": SITE + "/pull/1"}]}}
    names = {tool.ARCHIVE: {"id": 1, "full_name": tool.ARCHIVE}, tool.REPO: {"id": 2, "full_name": tool.REPO, "created_at": "2026-12-28T18:00:00Z"}}

    def folder(self):
        """The made-up database as `unpack` leaves it, with a collection of Anthony's own beside it."""
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root)
        for name in (*tool.CLAUDES, "notes"):
            docs = {"n": {"text": "mine", "link": SITE + "/pull/1"}} if name == "notes" else \
                {k.split("/")[1]: v for k, v in self.docs.items() if k.startswith(name + "/")}
            tool.write(root / "have" / name, "_versions.json", {k: 3 for k in docs})
            for key, doc in docs.items():
                tool.write(root / "have" / name, f"{key}.json", doc)
        return root

    def run_links(self, root, *more, names=None):
        said = io.StringIO()
        with mock.patch.object(tool, "api", lambda path: (names or self.names)[path.removeprefix("repos/")]), contextlib.redirect_stdout(said):
            tool.main(["links", str(root / "out"), "--have", str(root / "have"), *more])
        return said.getvalue()

    def test_links_go_to_the_archive_and_words_that_an_answer_covers_stay(self):
        changed, did, left = tool.point_links(self.docs, "2026-12-28T18:00:00Z")
        self.assertEqual(sorted(changed), ["activity/a", "builds/B1", "record/github", "reports/daily", "waiting/D1"])
        self.assertEqual(changed["builds/B1"]["pr"], changed["record/github"]["prs"][0]["url"], "a build is matched to its pull request by address")
        self.assertEqual(changed["builds/B1"]["pr"], OLD + "/pull/1")
        self.assertEqual([r["link"] for r in changed["activity/a"]["rows"]], [OLD + "/actions/runs/9", SITE + "/pull/1"], "what came after is the new repository's")
        rest = lambda doc: {k: v for k, v in doc.items() if k != "url"}
        self.assertEqual(rest(changed["waiting/D1"]), rest(self.docs["waiting/D1"]))
        self.assertEqual((len(did), len(left)), (6, 4))
        self.assertEqual(tool.point_links(changed, "2026-12-28T18:00:00Z")[0], {}, "a second time changes nothing")

    def test_what_was_written_after_the_switch_is_left_and_named(self):
        old, new, link = "2026-12-20T18:00:00Z", "2026-12-29T18:00:00Z", SITE + "/pull/1"
        docs = {"reports/new": {"built": new, "to": new, "done": [{"link": link}]}, "record/plan": {"built": new, "next": [{"link": link}]},
                "reports/old": {"built": old, "to": old, "done": [{"link": link}]},
                "activity/a": {"at": new, "rows": [{"id": "x", "at": old, "link": link}]},
                "waiting/D1": {"said": {"words": link}}}
        changed, _, left = tool.point_links(docs, "2026-12-28T18:00:00Z")
        self.assertEqual(sorted(changed), ["activity/a", "reports/old"], "a line's own moment counts, not when it was saved")
        self.assertEqual([x.split(".")[0] for x in left], ["reports/new", "record/plan", "waiting/D1"])

    def test_it_only_shows_unless_told_to_write_and_never_touches_anthonys_own(self):
        root = self.folder()
        said = self.run_links(root)
        self.assertIn("6 changes in 5 documents, 4 left as they are", said)
        self.assertIn("Nothing was written", said)
        self.assertFalse((root / "out").exists())
        self.assertNotIn("notes/", self.run_links(root, "--write"))
        listed = json.loads((root / "out/files.json").read_text())
        self.assertEqual([(f["path"], f["ifVersion"]) for f in listed], [(p, 3) for p in ("activity/a", "builds/B1", "reports/daily", "waiting/D1", "record/github")],
                         "a refresh stays stopped until the last one is stored")
        self.assertEqual(json.loads(Path(listed[1]["file_path"]).read_text())["pr"], OLD + "/pull/1")

    def test_it_does_not_write_before_the_new_repository_is_there(self):
        root = self.folder()
        same = {**self.names, tool.REPO: self.names[tool.ARCHIVE]}
        self.assertIn("NOT YET", self.run_links(root, names=same))
        for names in (same, {**self.names, tool.ARCHIVE: {"id": 5, "full_name": tool.ARCHIVE}}):
            with self.assertRaises(SystemExit):
                self.run_links(root, "--write", names=names)
        self.assertFalse((root / "out").exists())

    def test_it_is_done_once_and_never_over_newer_work(self):
        root = self.folder()
        (root / "have/builds/_versions.json").write_text("{}")
        with self.assertRaisesRegex(SystemExit, "version of builds/B1"):
            self.run_links(root, "--write")
        self.assertFalse((root / "out").exists())
        (root / "have/record/archive.json").write_text("{}")
        with self.assertRaisesRegex(SystemExit, "was done"):
            self.run_links(root)


class CommitTests(unittest.TestCase):
    table = tool.read_map("old                                      new\n" + "".join(f"{a * 40} {b * 40}\n" for a, b in ("a1", "b2", "c0")))
    pictures = {"items": [{"id": "p1", "commit": "a" * 7}, {"id": "p2", "commit": "d" * 7}, {"id": "p3", "commit": "c" * 7}, {"id": "p4"}]}
    product = {"liveCommit": "b" * 40, "liveCommits": {"iphone": "b" * 40, "mac": "a" * 40}}

    def test_numbers_are_translated_and_never_guessed(self):
        previews, product, did, left = tool.translate(self.pictures, self.product, self.table)
        self.assertEqual([p.get("commit") for p in previews["items"]], ["1" * 7, "d" * 7, None, None])
        self.assertEqual(product["liveCommits"], {"iphone": "2" * 40, "mac": "1" * 40})
        self.assertEqual(product["movedCommits"], {"b" * 40: "2" * 40})
        self.assertEqual((len(did), left), (5, ["record/previews p2: ddddddd is not in the map"]))
        self.assertEqual(self.product["liveCommit"], "b" * 40, "the document that was read is not changed")
        self.assertEqual(tool.translate(previews, product, self.table)[:3], (previews, product, []), "a second time changes nothing")
        with self.assertRaises(SystemExit):
            tool.read_map("nothing here")

    def test_the_command_translates_what_it_can_and_checks_the_new_repository(self):
        repo = Repo()
        self.addCleanup(repo.dir.cleanup)
        head = tool.git(repo.path, "rev-parse", "HEAD").strip()
        root = Path(tempfile.mkdtemp(dir=repo.dir.name))

        def run(pictures, installed, *more, out="out"):
            tool.write(root / "have/record", "previews.json", {"items": [{"id": c[:1], "commit": c} for c in pictures]})
            tool.write(root / "have/record", "product.json", {"liveCommit": installed, "liveCommits": {"iphone": installed}})
            tool.write(root / "have/record", "_versions.json", {"previews": 3, "product": 4})
            (root / "map").write_text(f"old new\n{'a' * 40} {head}\n{'b' * 40} {'2' * 40}\n")
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                tool.main(["commits", str(root / out), "--have", str(root / "have"), "--map", str(root / "map"), "--repo", str(repo.path), *more])
            return said.getvalue()
        said = run(["a" * 7, "b" * 7, "d" * 7], "a" * 40, "--write")
        self.assertIn("ddddddd is not in the map", said)
        self.assertIn("the picture of 2222222", said)
        self.assertEqual([p["commit"] for p in json.loads((root / "out/record/previews.json").read_text())["items"]], [head[:7], "2" * 7, "d" * 7])
        self.assertEqual(json.loads((root / "out/record/product.json").read_text())["liveCommits"], {"iphone": head})
        for pictures, installed in ((["a" * 7], "b" * 40), (["b" * 7], None)):
            self.assertIn("NOT YET", run(pictures, installed))
            with self.assertRaises(SystemExit):
                run(pictures, installed, "--write", out="none")
        self.assertFalse((root / "none").exists())

    def test_a_short_number_that_fits_two_commits_is_left_and_named(self):
        table = {"ab" + "1" * 38: "1" * 40, "ab" + "2" * 38: "2" * 40}
        previews, _, did, left = tool.translate({"items": [{"id": "p", "commit": "ab"}]}, {}, table)
        self.assertEqual((previews["items"][0]["commit"], did, left), ("ab", [], ["record/previews p: ab fits more than one commit"]))


class PackTests(unittest.TestCase):
    def test_only_changed_documents_are_written_each_over_the_version_that_was_read(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            listing = root / "page.txt"
            listing.write_text('{"count": 3}\n<tag>\n' + "\n".join(json.dumps({"id": i, "version": v, "data": {"built": "old", "x": i}}) for i, v in (("a", 4), ("b", 7), ("meta", 2))) + "\n</tag>")
            with contextlib.redirect_stdout(io.StringIO()):
                tool.main(["unpack", str(root / "have"), str(listing)])
                (root / "new").mkdir()
                for name, x in (("a", "a"), ("b", "changed"), ("c", "new"), ("meta", "meta")):
                    (root / "new" / f"{name}.json").write_text(json.dumps({"built": "now", "x": x}))
                tool.main(["pack", str(root / "out"), str(root / "new"), "--have", str(root / "have")])
            files = json.loads((root / "out/files.json").read_text())
        self.assertEqual([(f["path"], f.get("ifVersion")) for f in files], [("record/b", 7), ("record/c", None), ("record/meta", 2)])


def at(text):
    return tool.moment(text)


class ReportTests(unittest.TestCase):
    reg = {"through": "2026-12-23", "items": [entry("D-1", "defect", "fixed"), entry("D-2", "defect", "Identified"), entry("W-1", "initiative", "active")]}
    waiting = [{"id": "D1", "kind": "D", "title": "a", "by": "2026-12-28"}, {"id": "D2", "kind": "D", "title": "b", "closed": {"at": "2026-12-20", "how": "Withdrawn"}}]
    lines = [{"at": "2026-12-23T18:00:00Z", "kind": "done", "what": "Merged", "who": "Claude"}, {"at": "2026-12-20T18:00:00Z", "kind": "done", "what": "Old", "who": "Claude"},
             {"at": "2026-12-23T18:00:00Z", "kind": "changed", "what": "You asked for build request B1", "who": "Anthony"},
             {"at": "2026-12-23T18:00:00Z", "kind": "corrected", "what": "You took back your answer to D1", "who": "Anthony"}]
    end = "2026-12-24T00:35:00Z"  # 4:35 PM on December 23 in Las Vegas

    def make(self, kind="daily", day="2026-12-23", reg=None, previous=None, waiting=None, answers=None, holds=None, gh=GH, end=None, lines=None):
        return tool.report(kind, day, {"register": reg or self.reg, "github": gh}, waiting or self.waiting, answers or {}, holds or {},
                           self.lines if lines is None else lines, previous, at(end or self.end))

    def yes(self, item, **more):
        return {item["id"]: {"id": item["id"], "value": "yes", "by": "anthony", "at": "2026-12-23T18:00:00Z", "shown": tool.shown_of(item), **more}}

    def value(self, doc, label):
        return next(b["value"] for b in doc["breakdown"] if b["label"] == label)

    def test_counts_and_span(self):
        day, week = self.make(), self.make("weekly")
        self.assertEqual(([d["what"] for d in day["done"]], [d["what"] for d in week["done"]]), (["Merged"], ["Old", "Merged"]))
        self.assertEqual((self.value(day, "Open defects"), self.value(day, "Defects fixed, not yet checked"), self.value(day, "Waiting on you")), (1, 1, 1))

    def test_evenings_and_weekends_are_in_the_next_report(self):
        friday = self.make(day="2026-12-18", end="2026-12-19T00:35:00Z", lines=[])
        weekend = [{"at": "2026-12-19T04:00:00Z", "kind": "done", "what": "Friday night", "who": "Claude"}, {"at": "2026-12-20T18:00:00Z", "kind": "done", "what": "Sunday", "who": "Claude"}]
        monday = self.make(day="2026-12-21", end="2026-12-22T00:35:00Z", previous=friday, lines=weekend)
        self.assertEqual([d["what"] for d in monday["done"]], ["Friday night", "Sunday"])
        row = next(r for r in monday["compare"]["rows"] if r["label"] == "Pull requests merged")
        self.assertIn("different lengths", row["why"])

    def test_the_next_report_checks_the_last_plan(self):
        first = self.make(day="2026-12-22", end="2026-12-23T00:35:00Z")
        self.assertEqual([p["ref"] for p in first["plan"]], ["D1", "W-1"])
        outcome = lambda **more: [(p["ref"], p["outcome"], p["note"]) for p in self.make(previous=first, **more)["lastPlan"]]
        self.assertEqual(outcome(answers=self.yes(self.waiting[0]))[0], ("D1", "done", "You answered it"))
        self.assertEqual(outcome()[1], ("W-1", "open", "Still open in the record"))
        withdrawn = [{**self.waiting[0], "closed": {"at": "2026-12-23", "how": "Withdrawn"}}]
        self.assertEqual(outcome(waiting=withdrawn)[0], ("D1", "changed", "Withdrawn"), "closed is not the same as answered")
        stopped = {**self.reg, "items": [entry("W-1", "initiative", "Closed", result="Not worth it")]}
        self.assertEqual(outcome(reg=stopped)[1][1], "changed", "stopped is not the same as made")

    def test_an_answer_given_in_a_chat_counts_as_in_the_app(self):
        item = self.waiting[0]
        said = {"value": "yes", "words": "yes", "at": "2026-12-23T18:00:00Z", "how": "To a thread", "shown": tool.shown_of(item)}
        waits = lambda **more: self.value(self.make(waiting=[{**item, "said": {**said, **more}}]), "Waiting on you")
        self.assertEqual((waits(), waits(words=" "), waits(shown="other"), waits(value="maybe")), (0, 1, 1, 1))

    def test_an_answer_to_older_words_does_not_count(self):
        item = self.waiting[0]
        old = self.yes({**item, "cost": "5 USD"})
        self.assertEqual(self.value(self.make(answers=old), "Waiting on you"), 1)
        self.assertEqual(self.value(self.make(answers=self.yes(item)), "Waiting on you"), 0)
        self.assertEqual(self.value(self.make(answers=self.yes(item, by="claude")), "Waiting on you"), 1)
        self.assertEqual(self.value(self.make(holds={"D1": {}}), "Waiting on you"), 0)

    def test_no_up_or_down_from_a_register_that_is_behind(self):
        first = self.make(day="2026-12-22", end="2026-12-23T00:35:00Z")
        late = self.make(reg={**self.reg, "through": "2026-12-20", "items": []}, previous=first)
        row = next(r for r in late["compare"]["rows"] if r["label"] == "Open defects")
        self.assertIsNone(row["delta"])
        self.assertIn("behind", row["why"])
        fresh = next(r for r in self.make(previous=first)["compare"]["rows"] if r["label"] == "Open defects")
        self.assertEqual(fresh["delta"], 0)

    def test_github_not_read_is_not_zero(self):
        self.assertIsNone(self.value(self.make(gh=None), "Pull requests merged"))

    def test_the_command_reads_the_folders_and_refuses_when_one_is_missing(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name, docs in (("record", {"register": self.reg, "github": GH}), ("have/waiting", {w["id"]: w for w in self.waiting}), ("have/answers", {}),
                               ("have/holds", {}), ("have/activity", {"x": {"id": "x", "rows": self.lines}}), ("have/reports", {})):
                (root / name).mkdir(parents=True)
                for key, doc in docs.items():
                    (root / name / f"{key}.json").write_text(json.dumps(doc))
            command = ["report", str(root / "out"), "--record", str(root / "record"), "--have", str(root / "have"), "--kind", "daily", "--day", "2026-12-23"]
            with contextlib.redirect_stdout(io.StringIO()):
                tool.main(command)
            self.assertTrue((root / "out/daily-2026-12-23.json").exists())
            (root / "have/answers").rmdir()
            with self.assertRaises(SystemExit):
                tool.main(command)

    def test_the_day_is_the_one_in_las_vegas(self):
        self.assertEqual(tool.local_day("2026-12-24T00:35:00Z"), "2026-12-23")
        self.assertEqual(tool.local_day("2027-01-01T07:59:00Z"), "2026-12-31")

    def test_made_is_never_called_verified_and_matches_the_app(self):
        self.assertEqual(tool.word({"status": "fixed"}), "Implemented")
        self.assertEqual(tool.word({"status": "fixed", "verified": "seen"}), "Verified")
        js = (HERE.parent / "app/js/rules.js").read_text()
        block = {k: re.search(k + r": \{(.*?)\}", js, re.S)[1] for k in ("initiative", "defect")}
        for text in block.values():
            for old, new in re.findall(r'"?([\w-]+)"?: "([^"]+)"', text):
                self.assertEqual(tool.OLD_WORDS[old], new, old)

    def test_what_an_answer_covers_is_the_same_text_as_in_the_app(self):
        item = {"title": 'A "quoted" title · é', "facts": "Line\nbreak", "cost": "99 USD", "tip": "abc"}
        script = "const R=require(process.argv[1]);process.stdout.write(R.shownOf(JSON.parse(process.argv[2])))"
        done = subprocess.run(["node", "-e", script, str(HERE.parent / "app/js/rules.js"), json.dumps(item)], capture_output=True, text=True, check=True)
        self.assertEqual(done.stdout, tool.shown_of(item))


if __name__ == "__main__":
    unittest.main()
