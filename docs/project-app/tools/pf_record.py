#!/usr/bin/env python3
"""Build the record that the Personal Flow Desk app reads, from the real project. Code only: it writes its
results to a folder you name, and a Claude run then saves them to the app's private database. Nothing here
is committed, and nothing here reads dictated text, the app's database on the Mac, or any key.

  python3 docs/project-app/tools/pf_record.py record OUT [--repo DIR] [--ref origin/main] [--github FILE]
                                              [--signing-status FILE] [--mac-app APP] [--previous DIR]
  python3 docs/project-app/tools/pf_record.py unpack OUT LISTING [LISTING ...]
  python3 docs/project-app/tools/pf_record.py pack OUT NEW --have FOLDER [--collection record]
  python3 docs/project-app/tools/pf_record.py activity OUT --github FILE [--have FOLDER]
  python3 docs/project-app/tools/pf_record.py report OUT --record FOLDER --have FOLDER --kind daily|weekly [--day YYYY-MM-DD]
  python3 docs/project-app/tools/pf_record.py links OUT --have FOLDER [--write]
  python3 docs/project-app/tools/pf_record.py commits OUT --have FOLDER --map FILE [--repo DIR] [--write]
  python3 docs/project-app/tools/pf_record.py today

`record` writes one JSON file per document of the collection `record`:
  register.json  every entry of docs/intelligence/register.jsonl at the ref, as written
  github.json    pull requests and checks of the last 30 days (from --github, or fetched with gh, or the public API)
  product.json   dated facts that can be missed, installed versions, costs and the scorecard
  studio.json    the map of the product read from the Swift source: apps, places, views, shared styles, features
  meta.json      when this was built and from which commit
  archive.json   only once the repository was replaced: the pull requests and checks of the one before it
Documents it cannot build from the repository alone (jobs, previews, plan) are written by the run itself;
docs/README of the app says how.

`unpack` turns what db_list saved (one or more pages of a collection) into one file per document, and _versions.json.
`pack` compares NEW with what `unpack` wrote and writes OUT/files.json: the `files` argument of db_write_files, with only
the documents that really changed and the version each one replaces. Nothing to write gives an empty list.

`activity` writes one document with the new lines of the Activity feed (pull requests opened and merged, failed
checks on main). Each line has an id that is the same on every run. --have is the folder with the documents of
the collection `activity`, so a line is never added twice.

`report` writes the daily or weekly report and checks the plan of the one before it. --have holds one folder for each
collection: waiting, answers, holds, activity and reports. Each report covers everything since the last of its kind.

`links` and `commits` are for the one day the repository is replaced by a new one with the same name; RUNS.md has the
order. `links` points stored pull request and check links at the archived repository. `commits` translates commit
numbers with the commit-map that git filter-repo writes. Both only show what they would change, unless --write is given.
Then they write the changed documents and OUT/files.json, the `files` argument of db_write_files. --have holds one
folder for each collection, written by `unpack`. They read and write only what Claude runs write, never Anthony's own.

`today` prints the day in Las Vegas and its weekday. A cloud computer's own clock is hours ahead: never use its day.

Standard library only, so it runs in a cloud session and on the Mac alike.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import plistlib
import re
import subprocess
import sys
import urllib.request
from pathlib import Path

REPO = "lovelaceaml-hub/personal-flow"
ARCHIVE = REPO + "-archive"  # what the old repository is called once a new one has taken its name
try:
    from zoneinfo import ZoneInfo

    VEGAS: dt.tzinfo = ZoneInfo("America/Los_Angeles")
except Exception:  # a Python with no time zone data: standard time is close enough to name the day
    VEGAS = dt.timezone(dt.timedelta(hours=-8))

MONTHS = {m: i + 1 for i, m in enumerate(
    "January February March April May June July August September October November December".split())}


def now() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def stamp(when: dt.datetime | None = None) -> str:
    return (when or now()).strftime("%Y-%m-%dT%H:%M:%SZ")


def local_day(at: str) -> str:
    """The Las Vegas day of a UTC moment."""
    if len(at) == 10:
        return at
    return dt.datetime.fromisoformat(at.replace("Z", "+00:00")).astimezone(VEGAS).date().isoformat()


def git(repo: Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True).stdout


def show(repo: Path, ref: str, path: str) -> str | None:
    done = subprocess.run(["git", "-C", str(repo), "show", f"{ref}:{path}"], capture_output=True, text=True)
    return done.stdout if done.returncode == 0 else None


def files(repo: Path, ref: str, prefix: str) -> list[str]:
    return [p for p in git(repo, "ls-tree", "-r", "--name-only", ref, prefix).splitlines() if p]


# --------------------------------------------------------------------------------------------- register
def merged(repo: Path, ref: str, into: str) -> bool:
    return subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", ref, into], capture_output=True).returncode == 0


def register(repo: Path, ref: str, where: str = "main") -> dict:
    text = show(repo, ref, "docs/intelligence/register.jsonl")
    if text is None:
        raise SystemExit("docs/intelligence/register.jsonl is not at " + ref)
    items = [json.loads(line) for line in text.splitlines() if line.strip()]
    # main is the newest there is, so what it says holds for the day it is read, also on a day without a commit
    return {"through": local_day(stamp()), "changed": local_day(git(repo, "log", "-1", "--format=%cI", ref).strip()), "commit": git(repo, "rev-parse", ref).strip(), "built": stamp(), "from": where, "items": items}


# --------------------------------------------------------------------------------------------- GitHub
def api(path: str):
    """GitHub's API: the signed-in gh if there is one, else the public API (the repository is public)."""
    try:
        done = subprocess.run(["gh", "api", path], capture_output=True, text=True, timeout=60)
        if done.returncode == 0:
            return json.loads(done.stdout)
    except (OSError, subprocess.TimeoutExpired):
        pass
    request = urllib.request.Request("https://api.github.com/" + path, headers={"User-Agent": "pf-record"})
    with urllib.request.urlopen(request, timeout=60) as reply:
        return json.load(reply)


WHO = (("claude/", "Claude"), ("codex/", "Codex"), ("copilot/", "Copilot"), ("dependabot/", "Dependabot"))


def who(branch: str) -> str:
    """Who did the work, from the branch name each assistant uses. Anything else is not named."""
    for prefix, name in WHO:
        if branch.startswith(prefix):
            return name
    return "Not named"


def github(days: int = 30) -> dict:
    here = api(f"repos/{REPO}")
    if here["full_name"] != REPO:
        raise SystemExit(f"{REPO} was renamed to {here['full_name']} and the new repository is not there yet, so nothing was written")
    since = (now() - dt.timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")
    pulls = []
    for page in range(1, 11):
        got = api(f"repos/{REPO}/pulls?state=all&per_page=100&sort=updated&direction=desc&page={page}")
        pulls += got
        if len(got) < 100 or got[-1]["updated_at"] < since:
            break
    prs = []
    for p in pulls:
        if p["state"] != "open" and (p.get("merged_at") or p["updated_at"]) < since:
            continue
        prs.append({"n": p["number"], "title": p["title"], "state": "open" if p["state"] == "open" else
                    ("merged" if p.get("merged_at") else "closed"), "draft": bool(p.get("draft")),
                    "head": p["head"]["ref"], "sha": p["head"]["sha"], "by": who(p["head"]["ref"]), "createdAt": p["created_at"],
                    "updatedAt": p["updated_at"], "mergedAt": p.get("merged_at"), "url": p["html_url"]})
    runs = []
    for page in range(1, 11):  # GitHub gives at most 1,000
        got = api(f"repos/{REPO}/actions/workflows/verify.yml/runs?per_page=100&page={page}&created=%3E{since}").get("workflow_runs", [])
        for r in got:
            start, end = r.get("run_started_at") or r["created_at"], r["updated_at"]
            minutes = max(0, round((dt.datetime.fromisoformat(end.replace("Z", "+00:00")) -
                                    dt.datetime.fromisoformat(start.replace("Z", "+00:00"))).total_seconds() / 60))
            runs.append({"id": r["id"], "wf": r["name"], "conclusion": r.get("conclusion"), "createdAt": r["created_at"],
                         "updatedAt": end, "branch": r.get("head_branch") or "", "sha": r["head_sha"][:7],
                         "minutes": minutes if r["status"] == "completed" else 0, "url": r["html_url"]})
        if len(got) < 100:
            break
    main = api(f"repos/{REPO}/commits/main")
    first = (dt.datetime.now(VEGAS).date() - dt.timedelta(days=days - 1)).isoformat()
    return {"through": local_day(stamp()), "from": first, "built": stamp(), "days": days, "prs": prs, "runs": runs,
            "repo": {"id": here["id"], "name": REPO},  # the number stays with a repository when its name does not
            "main": {"sha": main["sha"], "at": main["commit"]["committer"]["date"],
                     "title": main["commit"]["message"].splitlines()[0]}}


OLD_LINK = re.compile(rf"https://github\.com/{re.escape(REPO)}(?=/(?:pull|actions/runs)/\d)")


def replaced(before: dict, gh: dict) -> bool:
    """Is this another repository than the one read before? Its number says so. A record from before the number was
    kept is the same repository when the two share a pull request: the same number, opened at the same moment."""
    old, new = (before.get("repo") or {}).get("id"), (gh.get("repo") or {}).get("id")
    if old and new:
        return old != new
    ids = lambda doc: {(p["n"], p["createdAt"]) for p in doc["prs"]}
    return bool(ids(before)) and not ids(before) & ids(gh)


def keep_history(gh: dict, before: dict | None, archive: dict | None) -> tuple[dict, dict | None]:
    """The new GitHub record, and the archive: what the old repository held when it was last read. The archive is
    written once, when the repository was replaced, and is only carried along after that."""
    if before and before.get("archive") and not archive:
        raise SystemExit("record/archive could not be read. Without it the older pull requests would disappear, so nothing "
                         "was written. Read the collection `record` again")
    if before and replaced(before, gh):
        same = lambda doc: sorted(p["url"] for p in doc["prs"])
        if archive and same(archive) == same(before):  # it was stored, and the new GitHub record beside it was not yet
            archive = None
        if archive:
            raise SystemExit("the repository was replaced a second time, and this tool keeps one archive. Nothing was written")
        if any(OLD_LINK.match(x["url"] or "") for x in before["prs"] + before["runs"]):
            raise SystemExit("the repository was replaced, and the stored links still have the old address. A thread on the Mac "
                             "does the steps in RUNS.md, \"The day the repository is replaced\". Nothing was written")
        archive = {**{k: before[k] for k in ("through", "from", "main") if k in before}, "built": stamp(), "name": ARCHIVE, "runs": before["runs"],
                   # one that was still open there can never be finished there
                   "prs": [{**p, "state": "archived"} if p["state"] == "open" else p for p in before["prs"]]}
    if archive:
        gh = {**gh, "archive": {"name": archive["name"], "prs": len(archive["prs"]), "runs": len(archive["runs"])}}
    return gh, archive


def with_archive(gh: dict | None, archive: dict | None) -> dict | None:
    """Both repositories side by side, for counting. The same as R.withArchive in app/js/rules.js."""
    if not gh or not gh.get("archive"):
        return gh
    if not archive:
        raise SystemExit("record/archive is missing, so a count would leave out the older pull requests. Nothing was written")
    return {**gh, "prs": gh["prs"] + archive["prs"], "runs": gh["runs"] + archive["runs"]}


# --------------------------------------------------------------------------------------------- product
DATE = re.compile(r"\b(" + "|".join(MONTHS) + r") (\d{1,2}), (\d{4})\b")


def dates_in(text: str) -> list[str]:
    return [f"{int(y):04d}-{MONTHS[m]:02d}-{int(d):02d}" for m, d, y in DATE.findall(text or "")]


def handoff_installed(text: str | None) -> list[dict]:
    """The Installed table of docs/HANDOFF.md."""
    rows = []
    for line in (text or "").splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) >= 3 and cells[0] in ("Owner iPhone", "Mac", "Family iPhone"):
            rows.append({"device": cells[0], "version": cells[1], "note": cells[2].replace("`", ""),
                         "kind": "Measured", "source": "docs/HANDOFF.md"})
    return rows


SCORE = {"O-1": ["M-1"], "O-2": [], "O-3": ["M-2", "M-3", "M-4"], "O-4": [], "O-5": []}  # objective -> measurements


def mac_commit(repo: Path, ref: str, version: str, row: dict | None, previous: dict | None) -> str | None:
    """The commit the installed Mac app was built from. The app does not hold it, and two commits can carry one version
    number, so the number never decides it. The Installed table in docs/HANDOFF.md says "Installed from `1a2b3c4`". That
    counts only when that commit is on main and carries the version that is installed, so a table that is behind names
    nothing. Otherwise the last known commit stays while the version stays, and after that it is not known."""
    said = re.search(r"\bInstalled from ([0-9a-f]{7,40})\b", row["note"]) if row else None
    if said:
        done = subprocess.run(["git", "-C", str(repo), "rev-parse", "--verify", "--quiet", said[1] + "^{commit}"], capture_output=True, text=True)
        commit, number = done.stdout.strip(), re.fullmatch(r"(\S+) build (\S+)", version)
        script = show(repo, commit, "scripts/build-macapp.sh") or "" if commit and number and merged(repo, commit, ref) else ""
        if script and all(f"<key>{key}</key><string>{value}</string>" in script
                          for key, value in (("CFBundleShortVersionString", number[1]), ("CFBundleVersion", number[2]))):
            return commit
    was = next((d["version"] for d in (previous or {}).get("installed", []) if d["device"] == "Mac"), None)
    return ((previous or {}).get("liveCommits") or {}).get("mac") if version and was == version else None


def product(repo: Path, ref: str, reg: dict, gh: dict | None, signing: dict | None, mac_app: Path | None,
            previous: dict | None) -> dict:
    items = {e["id"]: e for e in reg["items"]}
    out: dict = {"through": reg["through"], "built": stamp(), "dates": [], "installed": [], "costs": [], "scorecard": []}

    # what is installed: the handoff page, corrected by anything read later from the Mac itself
    installed = handoff_installed(show(repo, ref, "docs/HANDOFF.md"))
    table = next((dict(row) for row in installed if row["device"] == "Mac"), None)  # as the page says it, before it is corrected
    old = {d["device"]: d for d in (previous or {}).get("installed", [])}
    for row in installed:
        was = old.get(row["device"])
        if was and was.get("source", "").startswith("Read on the Mac") and row["device"] != "Family iPhone":
            row.update({k: was[k] for k in ("version", "source", "readAt") if k in was})
            row["note"] = "Read on the Mac. docs/HANDOFF.md may still show an older build."
    if signing:
        for row in installed:
            if row["device"] == "Owner iPhone":
                row.update(version=f"{signing['version']} build {signing['build']}", source="Read on the Mac: the signing status file",
                           readAt=signing.get("refreshed_at"), note="Read on the Mac. docs/HANDOFF.md may still show an older build.")
        # the file on the Mac names the old commit until the next install, also after the numbers were translated
        moved = (previous or {}).get("movedCommits") or {}
        source = signing.get("source_commit")
        out["liveCommit"] = moved.get(source, source)
        if source in moved:
            out["movedCommits"] = moved
    elif previous:
        out.update({k: previous[k] for k in ("liveCommit", "movedCommits") if previous.get(k)})
    if mac_app and (mac_app / "Contents/Info.plist").exists():
        info = plistlib.loads((mac_app / "Contents/Info.plist").read_bytes())
        for row in installed:
            if row["device"] == "Mac":
                row.update(version=f"{info.get('CFBundleShortVersionString')} build {info.get('CFBundleVersion')}",
                           source="Read on the Mac: the installed app", readAt=stamp(),
                           note="Read on the Mac. docs/HANDOFF.md may still show an older build.")
    out["installed"] = installed
    # the two apps are installed on different days, so each has its own commit
    mac = next((row["version"] for row in installed if row["device"] == "Mac"), "")
    out["liveCommits"] = {"iphone": out.get("liveCommit"), "mac": mac_commit(repo, ref, mac, table, previous)}

    # dates that can be missed. The signing date comes from the Mac; a cloud run keeps the last one read and says when.
    sign = None
    if signing and signing.get("expires_at"):
        sign = {"date": local_day(signing["expires_at"]), "readAt": signing.get("refreshed_at") or stamp()}
    else:
        sign = next(({"date": d["date"], "readAt": d.get("readAt")} for d in (previous or {}).get("dates", []) if d["id"] == "signing"), None)
    if sign:
        out["dates"].append({"id": "signing", "what": "The iPhone app and keyboard stop opening unless the signing is renewed",
                             "date": sign["date"], "readAt": sign["readAt"], "item": "R-1" if "R-1" in items else None,
                             "detail": "Free Apple signing lasts 7 days. The Mac tries to renew it every other day, at 8:00 AM or 11:30 PM, and with every update."})
    for d in (previous or {}).get("dates", []):
        if d.get("keep"):  # a dated fact a run added by hand, with its source
            out["dates"].append(d)
    for e in reg["items"]:
        if e["type"] != "risk" or e.get("status") == "gone" or e["id"] == "R-1":
            continue
        found = dates_in(e.get("title", ""))
        if found:
            out["dates"].append({"id": e["id"], "what": e["title"], "date": found[0], "item": e["id"],
                                 "detail": e.get("impact", ""), "readAt": reg["through"]})

    # costs: only what the record can stand behind
    if gh:
        mins = sum(r["minutes"] for r in gh["runs"] if r["wf"] == "Verify" and local_day(r["createdAt"]) >= gh.get("from", ""))
        out["costs"].append({"what": f"Verify check run time, last {gh['days']} days", "value": f"{mins} minutes",
                             "kind": "Measured", "through": gh["through"],
                             "source": "GitHub, start to end of each run. Not billed minutes: the repository is public, so GitHub charges nothing for them."})
    for row in (previous or {}).get("costs", []):
        if row.get("keep"):
            out["costs"].append(row)

    # scorecard: each objective against the measurements the register holds for it
    for oid, mids in SCORE.items():
        if oid not in items:
            continue
        have = [items[m] for m in mids if m in items]
        if have:
            out["scorecard"].append({"objective": oid, "now": "; ".join(f"{m['title']}: {m['value']}" for m in have),
                                     "note": "; ".join(sorted({m["evidence"] for m in have})), "kind": "Measured"})
        elif oid == "O-5":
            running = [e for e in reg["items"] if e["type"] in ("initiative", "experiment") and word(e) == "In progress"]
            said = sum(1 for e in running if e.get("expected"))
            checked = sum(1 for e in reg["items"] if e["type"] in ("initiative", "experiment") and word(e) == "Verified")
            out["scorecard"].append({"objective": oid, "now": f"{said} of {len(running)} changes under way state what they expect. {checked} have a checked result",
                                     "note": "Counted from the register", "kind": "Counted"})
        else:
            out["scorecard"].append({"objective": oid, "now": "", "note": "Nothing records this yet.",
                                     "kind": "Not measured yet"})
    return out


def table_after(text: str | None, heading: str) -> list[list[str]]:
    """The rows of the first markdown table under a heading that starts with `heading`."""
    rows, inside = [], False
    for line in (text or "").splitlines():
        if line.startswith("## "):
            inside = line[3:].strip().startswith(heading)
            continue
        if inside and line.strip().startswith("|"):
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if set("".join(cells)) <= set("-: "):
                continue
            rows.append(cells)
    return rows[1:]  # without the header row


def governance_page(repo: Path, ref: str) -> tuple[list[dict], list[dict], str | None]:
    """The job list and the measurements of docs/intelligence/GOVERNANCE.md, when that page exists at the ref."""
    text = show(repo, ref, "docs/intelligence/GOVERNANCE.md")
    if text is None:
        return [], [], None
    clean = lambda cell: cell.replace("`", "")
    jobs = []
    for cells in table_after(text, "What runs by itself"):
        if len(cells) < 6:
            continue
        name, where, when, last, nxt, state = (clean(c) for c in cells[:6])
        jobs.append({"id": re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:48], "name": re.split(r",\s*[\"`]", cells[0])[0], "what": name,
                     "where": where, "when": when, "lastGood": last, "next": nxt, "state": state,
                     "on": state.lower().startswith("on"), "ok": not re.search(r"error|fail", state, re.I),
                     "source": "docs/intelligence/GOVERNANCE.md", **({"desk": True} if "project-app/RUNS.md" in state else {})})
    heading = next((line for line in text.splitlines() if line.startswith("## Measurements")), "")
    day = (dates_in(heading) or [None])[0]
    measures = []
    for c in table_after(text, "Measurements"):
        if len(c) < 3:
            continue
        value, how = clean(c[1]), clean(c[2])
        kind = "Not available" if value.lower().startswith("not available") else "Estimate" if how.lower().startswith("estimat") else "Measured"
        measures.append({"what": clean(c[0]), "value": value, "kind": kind, "how": how, "through": day,
                         "source": "docs/intelligence/GOVERNANCE.md"})
    return jobs, measures, day


# --------------------------------------------------------------------------------------------- studio map
APPS = [
    ("iphone", "iPhone app", ["ios/AppCore/Sources/", "ios/App/"]),
    ("keyboard", "iPhone keyboard", ["ios/KeyboardCore/Sources/", "ios/Keyboard/"]),
    ("widgets", "Widgets and Live Activity", ["ios/Widgets/"]),
    ("mac", "Mac app", ["mac-app/Sources/"]),
    ("shared", "Shared by both", ["shared/"]),
]
VIEW = re.compile(r"^\s*(?:(?:public|private|fileprivate|internal)\s+)?struct\s+(\w+)\s*:\s*([^{]*)\{", re.M)
TOP = re.compile(r"^(?:(?:public|private|fileprivate|internal|final|@\w+(?:\([^)]*\))?)\s+)*(?:struct|class|enum|extension|actor|protocol)\s", re.M)
PAGE = re.compile(r"(Tab|View|Page|Screen|Sheet|Panel|Window|Editor|Picker)$")
SPACING = re.compile(r"(?:\.padding\((?:\.\w+,\s*)?|spacing:\s*)(\d+(?:\.\d+)?)\)?")
SIZE = re.compile(r"(?:min|max|ideal)?(?:[wW]idth|[hH]eight):\s*(\d+(?:\.\d+)?)")
BORDER = re.compile(r"lineWidth:\s*(\d+(?:\.\d+)?)")
SHADOW = re.compile(r"\.shadow\([^)]*radius:\s*(\d+(?:\.\d+)?)")
ALIGN = re.compile(r"alignment:\s*\.(\w+)")
ICON = re.compile(r"systemImage:\s*\"([^\"]+)\"|Image\(systemName:\s*\"([^\"]+)\"\)")
BUTTON = re.compile(r"\.buttonStyle\(\.(\w+)|\.(flowProminent)\(\)")
MOTION = re.compile(r"\.(?:animation|transition)\(\.(\w+)|withAnimation\(\.(\w+)")
CORNER = re.compile(r"cornerRadius[:(]\s*(\d+(?:\.\d+)?)")
FONT = re.compile(r"\.font\(\.(\w+)")
COLOR = re.compile(r"FlowTheme\.(\w+)|\.foregroundStyle\(\.(\w+)\)")
TOKEN = re.compile(r"public static let (\w+)\s*=\s*FlowColor\(\s*light:\s*(.+?),\s*dark:\s*(.+?)\)\s*$", re.M | re.S)
RGB = re.compile(r"Color\(red:\s*([\d./ ]+),\s*green:\s*([\d./ ]+),\s*blue:\s*([\d./ ]+)\)")


def channel(text: str) -> int:
    text = text.strip()
    if "/" in text:
        a, b = text.split("/")
        return round(float(a) / float(b) * 255)
    value = float(text)
    return round(value * 255) if value <= 1 else round(value)


def colour(text: str) -> str | None:
    text = text.strip()
    if text.startswith(".white"):
        return "#ffffff"
    if text.startswith(".black"):
        return "#000000"
    m = RGB.search(text)
    return "#{:02x}{:02x}{:02x}".format(*(channel(m[i]) for i in (1, 2, 3))) if m else None


def tally(found) -> list[list]:
    counts: dict[str, int] = {}
    for value in found:
        counts[value] = counts.get(value, 0) + 1
    def key(pair):
        try:
            return (0, float(pair[0]))
        except ValueError:
            return (1, pair[0])
    return [[k, v] for k, v in sorted(counts.items(), key=key)]


def plain(name: str) -> str:
    """A view's name in plain words: HomeIOSTab reads "Home tab", HistoryHubView reads "History window page"."""
    words = re.findall(r"[A-Z]+(?=[A-Z][a-z])|[A-Z]?[a-z]+|[A-Z]+|\d+", name)
    text = " ".join(words)
    for old, new in ((" IOS Tab", " tab"), (" Hub View", " window page"), (" View", " view")):
        if text.endswith(old):
            text = text[: -len(old)] + new
    first, *rest = text.split(" ")
    return " ".join([first] + [w if w.isupper() else w.lower() for w in rest])


def studio(repo: Path, ref: str) -> dict:
    commit = git(repo, "rev-parse", ref).strip()
    when = local_day(git(repo, "log", "-1", "--format=%cI", ref).strip())
    nodes: list[dict] = []
    bodies: dict[str, str] = {}
    sources: dict[str, str] = {}
    for app, name, roots in APPS:
        nodes.append({"id": app, "name": name, "kind": "app", "app": app})
        for root in roots:
            for path in files(repo, ref, root):
                if not path.endswith(".swift") or "/Tests/" in path:
                    continue
                text = show(repo, ref, path) or ""
                sources[path] = text
                for m in VIEW.finditer(text):
                    conforms = [c.strip() for c in m[2].split(",")]
                    if "View" not in conforms:
                        continue
                    start = m.start()
                    # the view runs to the next top-level type in the file
                    end = len(text)
                    for nxt in TOP.finditer(text, m.end()):
                        if text.rfind("\n", 0, nxt.start()) + 1 == nxt.start():
                            end = nxt.start()
                            break
                    body = text[start:end]
                    node_id = f"{app}.{m[1]}"
                    if any(n["id"] == node_id for n in nodes):
                        continue
                    bodies[node_id] = body
                    nodes.append({"id": node_id, "name": m[1], "label": plain(m[1]), "kind": "page" if PAGE.search(m[1]) else "component",
                                  "app": app, "file": path, "line": text.count("\n", 0, start) + 1,
                                  "lines": body.count("\n") + 1,
                                  "styles": {"spacing": tally(SPACING.findall(body)), "corners": tally(CORNER.findall(body)),
                                             "fonts": tally(FONT.findall(body)),
                                             "sizes": tally(SIZE.findall(body)), "borders": tally(BORDER.findall(body)),
                                             "shadows": tally(SHADOW.findall(body)), "align": tally(ALIGN.findall(body)),
                                             "icons": tally(a or b for a, b in ICON.findall(body)),
                                             "buttons": tally(a or b for a, b in BUTTON.findall(body)),
                                             "motion": tally(a or b for a, b in MOTION.findall(body)),
                                             "colors": tally(a or b for a, b in COLOR.findall(body))}})
    # what uses what: a view that names another view in its body
    names = {n["name"]: n["id"] for n in nodes if n["kind"] in ("page", "component")}
    for n in nodes:
        if n["id"] not in bodies:
            continue
        body = bodies[n["id"]]
        n["uses"] = sorted({other for name, other in names.items() if other != n["id"] and re.search(rf"\b{name}\(", body)})
    for n in nodes:
        n["usedBy"] = sorted(o["id"] for o in nodes if n["id"] in o.get("uses", []))
    # places: the iPhone's tabs and the Mac window's sections, in their order
    order = 0
    for path, text in sources.items():
        for m in re.finditer(r"\.tabItem\s*\{\s*Label\(\"([^\"]+)\"", text):
            before = text[: m.start()].rstrip().splitlines()
            root = next((re.match(r"\s*(\w+)\(", line) for line in reversed(before[-6:]) if re.match(r"\s*[A-Z]\w+\(", line)), None)
            order += 1
            nodes.append({"id": f"iphone.place.{m[1]}", "name": m[1], "kind": "place", "app": "iphone", "order": order,
                          "file": path, "line": text.count("\n", 0, m.start()) + 1,
                          "uses": [names[root[1]]] if root and root[1] in names else [], "usedBy": []})
        # the newer way to write a tab: Tab("Home", systemImage: "house", value: ...) { HomeTab(host: host) }
        if path.startswith("ios/"):
            for m in re.finditer(r"\bTab\(\"([^\"]+)\",\s*systemImage:[^{]*\{\s*(\w+)\(", text):
                order += 1
                nodes.append({"id": f"iphone.place.{m[1]}", "name": m[1], "kind": "place", "app": "iphone", "order": order,
                              "file": path, "line": text.count("\n", 0, m.start()) + 1,
                              "uses": [names[m[2]]] if m[2] in names else [], "usedBy": []})
        for block in re.finditer(r"enum\s+(Section|Tab|Place)\s*:\s*String[^{]*\{(.*?)\n\s*\n", text, re.S):
            if not path.startswith("mac-app/"):
                continue
            for i, case in enumerate(re.finditer(r"case\s+(\w+)\s*=\s*\"([^\"]+)\"", block[2])):
                nodes.append({"id": f"mac.place.{case[2]}", "name": case[2], "kind": "place", "app": "mac", "order": i + 1,
                              "file": path, "line": text.count("\n", 0, block.start() + block[0].find(case[0])) + 1,
                              "uses": [], "usedBy": []})
    # shared styles: the colours both apps take from FlowTheme
    for path, text in sources.items():
        if not path.endswith("FlowTheme.swift"):
            continue
        for m in TOKEN.finditer(text):
            light, dark = colour(m[2]), colour(m[3])
            if not light or not dark:
                continue
            used = sum(1 for p, t in sources.items() if p != path and f"FlowTheme.{m[1]}" in t)
            doc = text[: m.start()].rstrip().splitlines()[-1].strip().lstrip("/ ").strip() if text[: m.start()].strip() else ""
            nodes.append({"id": f"shared.style.{m[1]}", "name": f"{m[1][0].upper()}{m[1][1:]} colour", "kind": "style", "app": "shared",
                          "file": path, "line": text.count("\n", 0, m.start()) + 1, "light": light, "dark": dark,
                          "usedIn": used, "doc": doc, "uses": [], "usedBy": []})
    # features: what the user manual says the product does
    manual = show(repo, ref, "docs/USER-MANUAL.md") or ""
    section_app = "shared"
    for line in manual.splitlines():
        m = re.match(r"(#{2,3})\s+(.+)", line)
        if not m:
            continue
        title = m[2].strip()
        if m[1] == "##":
            section_app = "mac" if "Mac" in title else "iphone" if "iPhone" in title else "shared"
        app = "keyboard" if "eyboard" in title else section_app
        nodes.append({"id": f"{app}.feature.{title}", "name": title, "kind": "feature", "app": app,
                      "file": "docs/USER-MANUAL.md", "doc": f"User manual, “{title}”", "uses": [], "usedBy": []})
    return {"through": when, "commit": commit, "built": stamp(),
            "apps": [{"id": a, "name": n} for a, n, _ in APPS], "nodes": nodes,
            "roles": [{"id": "owner", "name": "Owner"},
                      {"id": "family", "name": "Family phone", "note": "Its build lives on other branches and has no pictures."}]}


# --------------------------------------------------------------------------------------------- pictures
def judge_pictures(repo: Path, previews: dict, product: dict) -> dict:
    """Say again which pictures show what is installed. A picture names the commit it was made from and the source it
    shows. It is live only while that source is the same in the installed commit. Without both it is never live.
    One made from code that is already part of the installed version, and changed since, is "past": it is no test build.
    One of a screen that was replaced says so in `gone`, by hand, and is "old" whatever its code says.
    A commit that is not known, or that this copy of the repository does not have, proves nothing: the picture keeps the word it had, but not "live"."""
    commits = product.get("liveCommits") or {}
    versions = {"mac": "Mac", "iphone": "Owner iPhone", "keyboard": "Owner iPhone", "widgets": "Owner iPhone"}
    installed = {d["device"]: d["version"] for d in product.get("installed", [])}
    known = lambda commit: subprocess.run(["git", "-C", str(repo), "cat-file", "-e", commit + "^{commit}"], capture_output=True).returncode == 0
    here = {app: bool(live) and known(live) for app, live in commits.items()}
    items = []
    for item in previews.get("items", []):
        item = dict(item)
        live = commits.get("mac" if item.get("app") == "mac" else "iphone")
        if item.get("gone"):
            item.update(state="old", build=item["gone"])
        elif item.get("commit") and item.get("files") and here.get("mac" if item.get("app") == "mac" else "iphone") and known(item["commit"]):
            alike = bool(live) and subprocess.run(["git", "-C", str(repo), "diff", "--quiet", item["commit"], live, "--", *item["files"]],
                                                  capture_output=True).returncode == 0
            earlier = bool(live) and subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", item["commit"], live],
                                                    capture_output=True).returncode == 0
            item["state"] = "live" if alike else "past" if earlier else "preview"
            if alike:
                item["build"] = f"same code as {installed.get(versions.get(item.get('app')), 'the installed app')}"
            elif earlier:
                item["build"] = f"made at {item['commit'][:7]}. {installed.get(versions.get(item.get('app')), 'What is installed')} is newer and may look a little different"
            else:
                item["build"] = f"made at {item['commit'][:7]}, not the same code as what is installed"
        elif item.get("state") == "live":
            item.update(state="preview", build="not known to be what is installed")
        items.append(item)
    return {**previews, "items": items}


# --------------------------------------------------------------------------------------------- activity
def known_lines(have: list) -> set[tuple]:
    """The lines in a list of activity documents (with or without a "data" wrapper): each id with its moment."""
    docs = [x.get("data", x) for x in have]
    return {(row["id"], row.get("at")) for doc in docs for row in doc.get("rows", [doc]) if row.get("id")}


def activity(gh: dict, have: set[tuple]) -> list[dict]:
    """New lines for the feed, each with an id that never changes, so a rerun adds nothing twice. A pull request is named
    by its number and the moment it was opened, because a new repository starts at number 1 again. Older lines have the
    number alone. One of those is the same line only when its moment is the same too."""
    lines, ids = [], {i for i, _ in have}
    opened = lambda p: re.sub(r"\D", "", p["createdAt"])
    old = lambda line: (re.sub(r"^(gh-pr-\d+)-\d+-", r"\1-", line["id"]), line["at"])
    for p in gh["prs"]:
        if p["mergedAt"]:
            lines.append({"id": f"gh-pr-{p['n']}-{opened(p)}-merged", "at": p["mergedAt"], "who": p["by"], "kind": "done",
                          "what": f"Pull request {p['n']} merged: {p['title']}", "link": p["url"]})
        if p["state"] == "open":
            lines.append({"id": f"gh-pr-{p['n']}-{opened(p)}-opened", "at": p["createdAt"], "who": p["by"], "kind": "doing",
                          "what": f"Pull request {p['n']} opened{' as a draft' if p['draft'] else ''}: {p['title']}", "link": p["url"]})
    for r in gh["runs"]:
        if r["wf"] == "Verify" and r["conclusion"] == "failure" and r["branch"] == "main":
            lines.append({"id": f"gh-run-{r['id']}", "at": r["updatedAt"], "who": "GitHub", "kind": "received",
                          "what": f"The Verify check failed on main at {r['sha']}", "link": r["url"]})
    return [line for line in lines if line["id"] not in ids and old(line) not in have]


# --------------------------------------------------------------------------------------------- the day the repository is replaced
CLAUDES = ("record", "waiting", "builds", "reports", "activity")  # what Claude runs write. Every other collection is Anthony's


def point_links(docs: dict[str, dict], until: str | None = None) -> tuple[dict[str, dict], list[str], list[str]]:
    """Point stored pull request and check links at the archive. Gives the changed documents, one line per change, and
    one per link left alone, for a person to look at: inside a sentence, in words that an answer covers, or written after `until`,
    the moment the new repository was made, because it can be about a new pull request with an old number."""
    changed, did, left = {}, [], []

    def walk(value, where, late):
        if isinstance(value, dict):
            # its own moment counts first. A report or a plan has no `at`, only when it was built
            moment_of = value.get("at") or value.get("built")
            if until and isinstance(moment_of, str):
                late = moment_of >= until
            return {k: walk(v, f"{where}.{k}", late) for k, v in value.items()}
        if isinstance(value, list):
            return [walk(v, f"{where}[{i}]", late) for i, v in enumerate(value)]
        if not isinstance(value, str) or not OLD_LINK.search(value):
            return value
        # an answer covers the exact words of these parts, so a change there would ask Anthony again
        words = re.match(r"waiting/[^.]+\.(title|facts|cost|recommend|assume|where|build|tip|said)\b", where)
        if late or words or not re.fullmatch(OLD_LINK.pattern + r"\S+", value):
            left.append(f"{where}: " + ("written after the new repository was made" if late else "part of what an answer covers" if words else "inside a sentence"))
            return value
        new = OLD_LINK.sub(f"https://github.com/{ARCHIVE}", value)
        did.append(f"{where}: {value} -> {new}")
        return new
    for path, doc in docs.items():
        new = walk(doc, path, False)
        if new != doc:
            changed[path] = new
    return changed, did, left


def was_replaced(old_id: int | None) -> tuple[str | None, str | None]:
    """Why the links cannot be changed yet, or None, and the moment the new repository was made."""
    def read(name):
        try:
            return api("repos/" + name)
        except OSError:
            return {}
    archive, new = read(ARCHIVE), read(REPO)
    if archive.get("full_name") != ARCHIVE:
        return f"{ARCHIVE} cannot be read from here", None
    if not old_id or archive["id"] != old_id:
        return f"{ARCHIVE} is not the repository that the stored record was read from", None
    if new.get("full_name") != REPO or new["id"] == old_id:
        return f"no new repository has the name {REPO} yet", None
    return None, new["created_at"]


def read_map(text: str) -> dict[str, str | None]:
    """git filter-repo's commit-map: old number, new number. All zeros is a commit that was left out: None."""
    pairs = [m.groups() for m in re.finditer(r"^([0-9a-f]{40})\s+([0-9a-f]{40})\s*$", text, re.M)]
    if not pairs:
        raise SystemExit("no commit numbers were found in the map, so nothing was changed")
    return {old: None if set(new) == {"0"} else new for old, new in pairs}


def translate(previews: dict | None, prod: dict, table: dict[str, str | None]) -> tuple[dict | None, dict, list[str], list[str]]:
    """The pictures and the installed commits with their new numbers. A number that is new already stays, so a second
    run changes nothing. One the map does not know stays too and is named. Only one the map says was left out goes."""
    did, left = [], []
    olds, news = sorted(table), {n for n in table.values() if n}

    def new_of(commit, where):
        hits = [old for old in olds if old.startswith(commit)]
        if len(hits) == 1:
            new = table[hits[0]] and table[hits[0]][:len(commit)]
            if new != commit:
                did.append(f"{where}: {commit} -> {new or 'left out of the new history'}")
            return new
        if not any(n.startswith(commit) for n in news):
            left.append(f"{where}: {commit} " + ("fits more than one commit" if hits else "is not in the map"))
        return commit
    prod = json.loads(json.dumps(prod))
    source = prod.get("liveCommit")
    if source:
        prod["liveCommit"] = new_of(source, "record/product.liveCommit")
        if prod["liveCommit"] != source:
            prod["movedCommits"] = {source: prod["liveCommit"]}
    for app, commit in (prod.get("liveCommits") or {}).items():
        if commit:
            prod["liveCommits"][app] = new_of(commit, f"record/product.liveCommits.{app}")
    if previews:
        items = []
        for p in previews["items"]:
            new = new_of(p["commit"], f"record/previews {p.get('id', '')}") if p.get("commit") else None
            items.append({**p, "commit": new} if new else {k: v for k, v in p.items() if k != "commit"})
        previews = {**previews, "items": items}
    return previews, prod, did, left


def hand_over(out: Path, have: Path, changed: dict[str, dict]) -> None:
    """Write the changed documents and the list for db_write_files, each over the version that was read."""
    listed = []
    # record/github goes last: until it is stored, a refresh stops, so a save that was cut short can be done again
    for path, doc in sorted(changed.items(), key=lambda x: (x[0] == "record/github", x[0])):
        collection, name = path.split("/")
        version = (load(str(have / collection / "_versions.json")) or {}).get(name)
        if not version:
            raise SystemExit(f"the version of {path} is not known, so it could overwrite newer work. Nothing was written")
        listed.append({"op": "set", "path": path, "file_path": str((out / collection / f"{name}.json").resolve()), "ifVersion": version})
    for path, doc in changed.items():
        write(out / path.split("/")[0], path.split("/")[1] + ".json", doc)
    write(out, "files.json", listed)


# --------------------------------------------------------------------------------------------- reports
STATUS = ["Identified", "Investigating", "Planned", "In progress", "Awaiting authorization", "Blocked",
          "Implemented", "Verified", "Closed"]
OLD_WORDS = {"planned": "Planned", "active": "In progress", "needs-anthony": "Awaiting authorization", "paused": "Blocked",
             "done": "Implemented", "stopped": "Closed", "open": "Identified", "investigating": "Investigating",
             "fixed": "Implemented", "verified": "Verified", "not-a-defect": "Closed"}


def word(entry: dict) -> str | None:
    """The status word of a work item or defect. The same mapping as app/js/rules.js; a test keeps the two alike."""
    status = entry.get("status")
    found = status if status in STATUS else OLD_WORDS.get(status)
    return "Verified" if found == "Implemented" and entry.get("verified") else found


def shown_of(w: dict) -> str:
    """What an answer is given on. The same text as R.shownOf in app/js/rules.js; a test keeps the two alike."""
    return json.dumps([str(w.get(k) or "") for k in ("title", "facts", "cost", "recommend", "assume", "where", "build", "tip")],
                      ensure_ascii=False, separators=(",", ":"))


def answered(w: dict, answers: dict) -> dict | None:
    """Anthony's answer to what the item says now, given in the app or in a chat, or None. Silence, and an answer to
    older words, are None. The same as R.answerOf and R.chatAnswerOf in app/js/rules.js."""
    a, s = answers.get(w["id"]), w.get("said") or {}
    if a and a.get("by") == "anthony" and a.get("at") and a.get("shown") == shown_of(w):
        return a
    whole = all(str(s.get(k) or "").strip() for k in ("at", "words", "how"))
    return s if whole and s.get("value") in ("yes", "no", "text", "done", "later") and s.get("shown") == shown_of(w) else None


def moment(text: str) -> dt.datetime:
    return dt.datetime.fromisoformat(text.replace("Z", "+00:00"))


def start_of(day: str) -> dt.datetime:
    return dt.datetime.combine(dt.date.fromisoformat(day), dt.time(), VEGAS)


FLOWS = ("Pull requests merged", "Checks run on GitHub", "Checks that failed")  # counted over the span of a report


def report(kind: str, day: str, record: dict, waiting: list[dict], answers: dict, holds: dict, lines: list[dict],
           previous: dict | None, at: dt.datetime | None = None) -> dict:
    """One report. It covers everything since the last report of its kind, so evenings and weekends are in it too."""
    at = at or now()
    reg, gh = record["register"], record.get("github")
    begin = moment(previous["to"]) if previous and previous.get("to") else \
        start_of(day if kind == "daily" else (dt.date.fromisoformat(day) - dt.timedelta(days=6)).isoformat())
    in_span = lambda when: bool(when) and begin < moment(when if len(when) > 10 else when + "T20:00:00Z") <= at
    # done is what was made or put right. What Anthony answered or asked for is not something that was done
    done = [{"what": line["what"], "ref": line.get("ref", ""), "link": line.get("link", "")}
            for line in sorted(lines, key=lambda x: x["at"]) if line.get("kind") in ("done", "corrected") and line.get("who") != "Anthony" and in_span(line["at"])]
    on_list = [w for w in waiting if w["id"] not in holds]
    open_wait = [w for w in on_list if not w.get("closed") and not answered(w, answers)]
    items = reg["items"]
    count = lambda fn: sum(1 for e in items if fn(e))
    verify = [r for r in gh["runs"] if r["wf"] == "Verify" and in_span(r["createdAt"])] if gh else []
    figures = {
        "Pull requests merged": sum(1 for p in gh["prs"] if in_span(p.get("mergedAt"))) if gh else None,
        "Checks run on GitHub": len(verify) if gh else None,
        "Checks that failed": sum(1 for r in verify if r["conclusion"] == "failure") if gh else None,
        "Open defects": count(lambda e: e["type"] == "defect" and word(e) in STATUS[:6]),
        "Defects fixed, not yet checked": count(lambda e: e["type"] == "defect" and word(e) == "Implemented"),
        "Pieces of work open": count(lambda e: e["type"] == "initiative" and word(e) in STATUS[:6]),
        "Waiting on you": len(open_wait),
        "Decisions waiting": sum(1 for w in open_wait if w["kind"] == "D"),
    }
    through = {"register": reg["through"], **({"github": gh["through"]} if gh else {})}
    hours = (at - begin).total_seconds() / 3600
    compare = {"with": previous["day"] if previous else None, "rows": []}
    if previous:
        before = {b["label"]: b["value"] for b in previous.get("breakdown", [])}
        before_hours = (moment(previous["to"]) - moment(previous["from"])).total_seconds() / 3600 if previous.get("from") else None
        newest = max(through.values())
        for label, value in figures.items():
            was, why = before.get(label), None
            source = "github" if label in FLOWS else "waiting" if "aiting" in label else "register"
            if was is None or value is None:
                why = "One of the two was not counted"
            elif through.get(source, newest) < newest:
                why = f"The {source} runs through {through[source]}, behind the rest, so no up or down is shown"
            elif label in FLOWS and (before_hours is None or max(hours, before_hours) > 1.5 * max(1, min(hours, before_hours))):
                why = "The two reports cover different lengths of time"
            compare["rows"].append({"label": label, "before": was, "now": value, "delta": None if why else value - was, **({"why": why} if why else {})})
    else:
        compare["why"] = f"This is the first {kind} report, so there is nothing to compare with yet."
    # the plan: every answer that has a day within the week, the biggest others, then the work under way
    week = (dt.date.fromisoformat(day) + dt.timedelta(days=7)).isoformat()
    soon = sorted((w for w in open_wait if w.get("by") and w["by"] <= week), key=lambda w: w["by"])
    plan = [{"what": f"Your answer on {w['id']}, by {w['by']}: {w['title']}", "ref": w["id"]} for w in soon]
    plan += [{"what": f"Carry on with: {e['title']}", "ref": e["id"]} for e in items if e["type"] == "initiative" and word(e) == "In progress"]
    last_plan, by_id, waits = [], {e["id"]: e for e in items}, {w["id"]: w for w in waiting}
    for p in (previous or {}).get("plan", []):
        ref, outcome, note = p.get("ref", ""), "open", "Still open in the record"
        if ref in waits:
            w = waits[ref]
            if w.get("closed"):
                outcome, note = ("done" if ref in answers or w.get("said") else "changed"), w["closed"].get("how", "Closed")
            elif answered(w, answers):
                outcome, note = "done", "You answered it"
            elif ref in holds:
                outcome, note = "changed", "You put it on hold"
        elif ref in by_id:
            state = word(by_id[ref])
            if state in ("Implemented", "Verified"):
                outcome, note = "done", "The register shows it made" + (" and checked" if state == "Verified" else ", not yet checked")
            elif state == "Closed":
                outcome, note = "changed", "The register closed it: " + (by_id[ref].get("result") or "no reason given")
        else:
            outcome, note = "changed", "It is no longer in the record under this number"
        last_plan.append({**p, "outcome": outcome, "note": note})
    n = len(done)
    lead = (f"{n} thing{'s' if n != 1 else ''} recorded as done. " if n else "Nothing was recorded as done. ") + \
           (f"{len(open_wait)} waiting on you." if open_wait else "Nothing is waiting on you.")
    return {"id": f"{kind}-{day}", "kind": kind, "day": day, "built": stamp(at.astimezone(dt.timezone.utc)), "through": through, "lead": lead,
            "from": stamp(begin.astimezone(dt.timezone.utc)), "to": stamp(at.astimezone(dt.timezone.utc)),
            "done": done, "breakdown": [{"label": k, "value": v, "note": ""} for k, v in figures.items()],
            "compare": compare, "waiting": {"n": len(open_wait), "top": [{"id": w["id"], "title": w["title"]} for w in open_wait[:5]]},
            "plan": plan, "lastPlan": last_plan,
            "notChecked": ["Whether text landed where it was meant to: nothing records it yet (W-4).",
                           "The iPhone itself: no run can see the device."]}


# --------------------------------------------------------------------------------------------- to and from the database
def documents(text: str) -> list[dict]:
    """The documents in what db_list saved or showed: JSON objects with id, data and version, one per line or in a list."""
    found = []

    def take(value):
        if isinstance(value, list):
            for x in value:
                take(x)
        elif isinstance(value, dict):
            if "id" in value and "data" in value:
                found.append(value)
            else:
                for key in ("docs", "documents", "items", "results"):
                    take(value.get(key, []))
    try:
        take(json.loads(text))
    except ValueError:
        for line in text.splitlines():
            line = line.strip().rstrip(",")
            if line.startswith("{"):
                try:
                    take(json.loads(line))
                except ValueError as error:
                    raise SystemExit(f"a document in the listing could not be read, so nothing was unpacked: {error}")
    return found


def same(a, b) -> bool:
    """Alike apart from when they were written."""
    strip = lambda d: {k: v for k, v in d.items() if k != "built"} if isinstance(d, dict) else d
    return strip(a) == strip(b)


def pack(new: Path, have: Path, collection: str) -> list[dict]:
    versions = load(str(have / "_versions.json")) or {}
    out = []
    for path in sorted(new.glob("*.json")):
        if path.name.startswith("_"):
            continue
        before = load(str(have / path.name))
        if before is not None and same(before, load(str(path))) and path.stem != "meta":
            continue
        item = {"op": "set", "path": f"{collection}/{path.stem}", "file_path": str(path.resolve())}
        if path.stem in versions:
            item["ifVersion"] = versions[path.stem]
        out.append(item)
    return out


# --------------------------------------------------------------------------------------------- command line
def write(folder: Path, name: str, doc) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    (folder / name).write_text(json.dumps(doc, ensure_ascii=False, indent=1) + "\n")


def load(path: str | None):
    return json.loads(Path(path).read_text()) if path and Path(path).exists() else None


def folder_of(folder) -> list[dict]:
    """Every document in a folder that `unpack` wrote."""
    return [load(str(p)) for p in sorted(Path(folder).glob("*.json")) if not p.name.startswith("_")] if folder else []


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    rec = sub.add_parser("record")
    rec.add_argument("out")
    rec.add_argument("--repo", default=".")
    rec.add_argument("--ref", default="origin/main")
    rec.add_argument("--github")
    rec.add_argument("--signing-status")
    rec.add_argument("--mac-app")
    rec.add_argument("--previous")
    rec.add_argument("--records-ref", help="a branch that holds newer project records (docs/intelligence) and is not merged yet. "
                                           "Used for the register, the job list and the measurements only, and said so in the app. "
                                           "Ignored once it is merged or gone")
    unp = sub.add_parser("unpack")
    unp.add_argument("out")
    unp.add_argument("listing", nargs="+")
    pak = sub.add_parser("pack")
    pak.add_argument("out")
    pak.add_argument("new")
    pak.add_argument("--have", required=True)
    pak.add_argument("--collection", default="record")
    act = sub.add_parser("activity")
    act.add_argument("out")
    act.add_argument("--github", required=True)
    act.add_argument("--have")
    lin = sub.add_parser("links")
    com = sub.add_parser("commits")
    for step in (lin, com):
        step.add_argument("out")
        step.add_argument("--have", required=True)
        step.add_argument("--write", action="store_true", help="write the changed documents. Without it they are only shown")
    com.add_argument("--map", required=True)
    com.add_argument("--repo", default=".")
    sub.add_parser("today")
    rep = sub.add_parser("report")
    rep.add_argument("out")
    rep.add_argument("--record", required=True)
    rep.add_argument("--have", required=True)
    rep.add_argument("--kind", choices=("daily", "weekly"), required=True)
    rep.add_argument("--day", default=local_day(stamp()))
    args = parser.parse_args(argv)
    out = Path(getattr(args, "out", "."))

    if args.cmd == "record":
        if any(out.glob("*.json")):
            raise SystemExit(f"{out} holds the files of an earlier run, and old ones could be saved over newer ones. Give a new, empty folder")
        repo = Path(args.repo)
        records, where = args.ref, "main"
        if args.records_ref:
            known = subprocess.run(["git", "-C", str(repo), "rev-parse", "--verify", "-q", args.records_ref], capture_output=True)
            if known.returncode == 0 and not merged(repo, args.records_ref, args.ref):
                records, where = args.records_ref, args.records_ref.removeprefix("origin/") + ", not merged yet"
        reg = register(repo, records, where)
        gh = load(args.github) or github()
        previous = load(str(Path(args.previous) / "product.json")) if args.previous else None
        if args.previous and previous is None:
            raise SystemExit(f"{args.previous}/product.json could not be read. Without it the signing dates that only the Mac "
                             "knows would disappear, so nothing was written. Read the collection `record` again")
        signing = load(args.signing_status)
        if signing:
            signing = {k: signing.get(k) for k in ("expires_at", "build", "version", "refreshed_at", "source_commit")}  # never the device id
        if not signing and not any(d["id"] == "signing" for d in (previous or {}).get("dates", [])):
            print("WARNING: no signing date is known. Say so in the report", file=sys.stderr)
        if args.previous:
            before = load(str(Path(args.previous) / "github.json"))
            if before is None:
                raise SystemExit(f"{args.previous}/github.json could not be read, so it is not known whether older pull requests would be "
                                 "lost. Nothing was written. Read the collection `record` again")
            gh, archive = keep_history(gh, before, load(str(Path(args.previous) / "archive.json")))
        else:
            archive = None
        prod = product(repo, args.ref, reg, with_archive(gh, archive), signing, Path(args.mac_app) if args.mac_app else None, previous)
        write(out, "register.json", reg)
        write(out, "github.json", gh)
        if archive:
            write(out, "archive.json", archive)
        write(out, "product.json", prod)
        write(out, "studio.json", studio(repo, args.ref))
        jobs, measures, day = governance_page(repo, records)
        if jobs:
            # jobs a run added itself (the app's own schedules) are kept beside the project's list
            before = load(str(Path(args.previous) / "jobs.json")) if args.previous else None
            own = [j for j in (before or {}).get("jobs", []) if j.get("keep")]
            # the project's one row for those schedules would show them a second time. It stays when the app has no rows of its own
            listed = [{k: v for k, v in j.items() if k != "desk"} for j in jobs if not (own and j.get("desk"))]
            write(out, "jobs.json", {"through": day or reg["through"], "built": stamp(), "from": where, "jobs": listed + own})
            write(out, "measures.json", {"through": day or reg["through"], "built": stamp(), "from": where, "rows": measures})
        previews = load(str(Path(args.previous) / "previews.json")) if args.previous else None
        if previews:
            judged = judge_pictures(repo, previews, prod)
            if judged != previews:
                write(out, "previews.json", {**judged, "built": stamp()})
        write(out, "meta.json", {"built": stamp(), "through": max(reg["through"], gh["through"]), "commit": reg["commit"]})
        print(f"register {len(reg['items'])} entries through {reg['through']}; github {len(gh['prs'])} pull requests, "
              f"{len(gh['runs'])} runs through {gh['through']}; product {len(prod['dates'])} dates")
    elif args.cmd == "unpack":
        docs = [d for name in args.listing for d in documents(Path(name).read_text())]
        if any(d.get("tooLarge") for d in docs):
            raise SystemExit("a document was too large to be listed. Read it with db_get first")
        out.mkdir(parents=True, exist_ok=True)
        for d in docs:
            write(out, d["id"] + ".json", d["data"])
        write(out, "_versions.json", {d["id"]: d.get("version") for d in docs if d.get("version")})
        print(f"{len(docs)} documents")
    elif args.cmd == "pack":
        listed = pack(Path(args.new), Path(args.have), args.collection)
        write(out, "files.json", listed)
        print(f"{len(listed)} to write: " + ", ".join(x["path"] for x in listed))
    elif args.cmd == "activity":
        have = known_lines(folder_of(args.have))
        lines = activity(load(args.github), have)
        if lines:
            name = "github-" + now().strftime("%Y%m%d-%H%M%S")
            write(out, name + ".json", {"id": name, "at": stamp(), "rows": lines})
        print(f"{len(lines)} new lines")
    elif args.cmd in ("links", "commits"):
        have = Path(args.have)
        needed = CLAUDES if args.cmd == "links" else ("record",)
        for name in needed:
            if not (have / name).is_dir():
                raise SystemExit(f"{have / name} is missing, so something would be left behind. Nothing was written")
        docs = {f"{name}/{p.stem}": load(str(p)) for name in needed for p in sorted((have / name).glob("*.json")) if not p.name.startswith("_")}
        stop = None
        if args.cmd == "links":
            if "record/archive" in docs:
                raise SystemExit("record/archive is there already: this was done, and links stored since then are the new repository's")
            stop, made = was_replaced((docs.get("record/github", {}).get("repo") or {}).get("id"))
            changed, did, left = point_links(docs, made)
        else:
            table = read_map(Path(args.map).read_text())
            previews, prod, did, left = translate(docs.get("record/previews"), docs["record/product"], table)
            new = {"record/previews": previews, "record/product": prod}
            changed = {k: v for k, v in new.items() if v and v != docs[k]}
            new_ones = [n for n in table.values() if n]
            installed = {c for c in (prod.get("liveCommits") or {}).values() if c}
            numbers = {c for c in installed | {p.get("commit") for p in (previews or {}).get("items", [])} if c and any(n.startswith(c) for n in new_ones)}
            gone = {c for c in numbers if subprocess.run(["git", "-C", args.repo, "cat-file", "-e", c + "^{commit}"], capture_output=True).returncode}
            # an installed commit is on main, so it has to be there. A picture can be from a branch that was not carried over
            if gone and (gone & installed or gone == numbers):
                stop = f"{len(gone)} of the {len(numbers)} new commit numbers are not in {args.repo}. Is this map from that repository, and is it up to date?"
            else:
                left += [f"the picture of {c}: that commit is not in {args.repo}, so it keeps the word it has" for c in sorted(gone)]
        for line in did:
            print("change  " + line)
        for line in left:
            print("leave   " + line)
        print(f"{len(did)} changes in {len(changed)} documents, {len(left)} left as they are")
        if stop:
            print("NOT YET: " + stop)
        if args.write:
            if stop:
                raise SystemExit("Nothing was written")
            hand_over(out, have, changed)
        else:
            print("Only shown. Nothing was written")
    elif args.cmd == "today":
        day = local_day(stamp())
        print(day, dt.date.fromisoformat(day).strftime("%A"))
    else:
        record = {name: load(str(Path(args.record) / f"{name}.json")) for name in ("register", "github")}
        have = Path(args.have)
        for name in ("waiting", "answers", "holds", "activity", "reports"):
            if not (have / name).is_dir():
                raise SystemExit(f"{have / name} is missing. A report without it would be wrong, so none was written")
        by_id = lambda name: {d.get("id"): d for d in folder_of(have / name)}
        lines = [row for d in folder_of(have / "activity") for row in d.get("rows", [d])]
        old = sorted((d for d in folder_of(have / "reports") if d["kind"] == args.kind and d["day"] < args.day), key=lambda d: d["day"])
        record["github"] = with_archive(record["github"], load(str(Path(args.record) / "archive.json")))
        doc = report(args.kind, args.day, record, folder_of(have / "waiting"), by_id("answers"), by_id("holds"), lines, old[-1] if old else None)
        write(out, doc["id"] + ".json", doc)
        print(doc["id"], doc["lead"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
