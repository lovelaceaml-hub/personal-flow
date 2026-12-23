#!/usr/bin/env python3
"""Check docs/intelligence/register.jsonl and write the status page from it.

  check   exit 1 if the register is malformed or the status page is out of date
  render  rewrite docs/intelligence/README.md
  due     list what needs another look (--on YYYY-MM-DD for another day)

A passed review date is only a warning, so the calendar can never block an urgent fix.
"""
import argparse
import datetime
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
FOLDER = ROOT / "docs/intelligence"

# type: (statuses, fields it must have besides id, type, title, status and added)
TYPES = {
    "objective": ({"active", "met", "retired"}, {"why", "measure"}),
    "initiative": ({"active", "planned", "needs-anthony", "paused", "done", "stopped"}, {"why", "serves", "done_when", "size"}),
    "defect": ({"open", "needs-anthony", "fixed", "not-a-defect"}, {"confidence", "evidence"}),
    "assumption": ({"untested", "working", "proved", "disproved"}, {"confidence", "evidence", "if_wrong", "test", "review_by"}),
    "risk": ({"watching", "happened", "gone"}, {"impact", "evidence", "response", "review_by"}),
    "decision": ({"decided", "replaced"}, {"why", "revisit_if"}),
    "opportunity": ({"proposed", "accepted", "rejected"}, {"evidence", "size"}),
    "question": ({"open", "answered"}, {"why", "answer_with"}),
    "experiment": ({"running", "kept", "reversed", "inconclusive"}, {"expected", "measure", "review_by"}),
    "lesson": ({"kept", "outdated"}, {"why", "apply"}),
    "metric": ({"baseline", "measured"}, {"value", "evidence"}),
}
# Closing one of these must say what happened, or the next person learns nothing.
CLOSED = {"done", "stopped", "fixed", "not-a-defect", "proved", "disproved", "happened", "gone", "rejected",
          "answered", "kept", "reversed", "inconclusive", "replaced", "met", "retired", "outdated"}
NEEDS_RESULT = {"initiative", "defect", "risk", "question", "experiment", "opportunity", "objective"}


def load(path=FOLDER / "register.jsonl"):
    items = []
    for number, line in enumerate(path.read_text().splitlines(), 1):
        try:
            items.append(json.loads(line))
        except ValueError as error:
            raise SystemExit(f"{path.name}:{number}: {error}")
    return items


def as_date(value):
    try:
        return datetime.date.fromisoformat(value)
    except (TypeError, ValueError):
        return None


def problems(items):
    found, ids = [], [item.get("id") for item in items]
    for name in sorted({i for i in ids if ids.count(i) > 1}, key=str):
        found.append(f"{name}: used more than once")
    for item in items:
        name, kind = item.get("id", "(no id)"), item.get("type")
        if kind not in TYPES:
            found.append(f"{name}: unknown type {kind}")
            continue
        statuses, fields = TYPES[kind]
        for field in sorted(fields | {"id", "title", "status", "added"}):
            if not item.get(field):
                found.append(f"{name}: missing {field}")
        if item.get("status") not in statuses:
            found.append(f"{name}: a {kind} cannot be {item.get('status')}")
        if kind in NEEDS_RESULT and item.get("status") in CLOSED and not item.get("result"):
            found.append(f"{name}: closed without a result")
        for field in ("added", "review_by", "closed"):
            if field in item and not as_date(item[field]):
                found.append(f"{name}: {field} is not a date")
        links = [*item.get("fixes", []), *item.get("after", []), *([item["serves"]] if "serves" in item else [])]
        found += [f"{name}: points to missing {link}" for link in links if link not in ids]
    return found


def due(items, today):
    waiting = [i for i in items if i.get("review_by") and i["status"] not in CLOSED
               and as_date(i["review_by"]) <= today]
    return sorted(waiting, key=lambda i: i["review_by"])


def render(items):
    def of(kind, *statuses):
        return [i for i in items if i["type"] == kind and (not statuses or i["status"] in statuses)]

    def table(head, rows):
        clean = [[str(cell).replace("|", "\\|") for cell in row] for row in rows]
        return ["| " + " | ".join(head) + " |", "|" + " --- |" * len(head),
                *("| " + " | ".join(row) + " |" for row in clean), ""]

    order = {"active": 0, "needs-anthony": 1, "planned": 2, "paused": 3}
    work = sorted(of("initiative", *order), key=lambda i: (order[i["status"]], int(i["id"][2:])))
    fixing = {d: w["id"] for w in of("initiative") for d in w.get("fixes", [])}
    out = ["# Project intelligence", "",
           "Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page.", "",
           "[Project map](world-model.md) · [Directive](DIRECTIVE.md) · [Research](research/)", "",
           "## Work", "", *table(["", "Work", "State", "Done when"],
                                   [[i["id"], i["title"], i["status"].replace("-", " "), i["done_when"]] for i in work])]
    out += ["```mermaid", "flowchart LR"]
    for i in work:
        label = i["title"].replace('"', "'")
        out.append(f'  {i["id"].replace("-", "")}["{i["id"]} {label}"]')
    live = {i["id"] for i in work}
    for i in work:
        out += [f'  {a.replace("-", "")} --> {i["id"].replace("-", "")}' for a in i.get("after", []) if a in live]
    out += ["```", ""]
    waiting = [i for i in items if i["status"] == "needs-anthony"]
    if waiting:
        out += ["## Waiting for Anthony", "", *(f"- **{i['id']}** {i['title']}. {i.get('evidence') or i['why']}" for i in waiting), ""]
    out += ["## Objectives", "",
            *table(["", "Objective", "Measured by"], [[i["id"], i["title"], i["measure"]] for i in of("objective", "active")]),
            "## Measurements", "", *table(["", "What", "Value", "Source"],
                                            [[i["id"], i["title"], i["value"], i["evidence"]] for i in of("metric")]),
            "## Open defects", "", *table(["", "Defect", "Checked", "Fixed by"],
                                            [[i["id"], i["title"], i["confidence"], fixing.get(i["id"], "")]
                                             for i in of("defect", "open", "needs-anthony")]),
            "## Risks and assumptions", "", *table(["", "What", "State", "Look again"],
                                                     [[i["id"], i["title"], i["status"], i["review_by"]]
                                                      for i in of("risk", "watching") + of("assumption")])]
    for heading, kind, statuses, field in (("Experiments", "experiment", ("running",), "expected"),
                                           ("Opportunities", "opportunity", ("proposed", "accepted"), "evidence"),
                                           ("Open questions", "question", ("open",), "why"),
                                           ("Decisions", "decision", ("decided",), "why"),
                                           ("Lessons", "lesson", ("kept",), "apply")):
        rows = of(kind, *statuses)
        if rows:
            out += [f"## {heading}", "", *(f"- **{i['id']}** {i['title']}. {i[field]}." for i in rows), ""]
    done = [i for i in items if i["type"] in ("initiative", "defect", "experiment") and i.get("result")]
    if done:
        out += ["## Finished", "", *(f"- **{i['id']}** {i['title']}. {i['result']}" for i in done), ""]
    return re.sub(r"\.\.(\s)", r".\1", "\n".join(out).rstrip() + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["check", "render", "due"])
    parser.add_argument("--on", type=datetime.date.fromisoformat, default=datetime.date.today())
    options = parser.parse_args()
    items = load()
    found = problems(items)
    if found:
        print("\n".join(found))
        return 1
    page = FOLDER / "README.md"
    if options.action == "render":
        page.write_text(render(items))
    elif options.action == "check" and (not page.exists() or page.read_text() != render(items)):
        print("docs/intelligence/README.md is out of date. Run: python3 scripts/project_intelligence.py render")
        return 1
    for item in due(items, options.on):
        print(f"Due {item['review_by']}: {item['id']} {item['title']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
