"""Tests of the record tool, on a small made-up repository. Run from the repository root:
python3 -m unittest docs/project-app/tests/test_pf_record.py"""
import contextlib
import importlib.util
import io
import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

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
        target = out or self.out / "rec"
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
        with self.assertRaises(SystemExit):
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
        commit = lambda version: tool.mac_commit(self.repo.path, "HEAD", version)
        self.assertEqual((commit("2.7 build 20"), commit("2.8 build 21")), (old, new))
        self.assertEqual((commit("9.9 build 1"), commit("")), (None, None))
        shot = {"state": "live", "commit": old, "files": ["mac-app"]}
        items = tool.judge_pictures(self.repo.path, {"items": [{**shot, "app": "mac"}, {**shot, "app": "iphone"}]},
                                    {"liveCommits": {"mac": new, "iphone": old}, "installed": []})["items"]
        self.assertEqual([i["state"] for i in items], ["past", "live"])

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
        self.assertEqual([x["id"] for x in lines], ["gh-pr-1-merged", "gh-pr-2-opened", "gh-run-9"])
        have = tool.known_lines([{"id": "a", "data": {"rows": lines[:2]}}])
        self.assertEqual([x["id"] for x in tool.activity(GH, have)], ["gh-run-9"])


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
