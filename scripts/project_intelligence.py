#!/usr/bin/env python3
"""Check docs/intelligence/register.jsonl and write the status page and the record from it.

  check   exit 1 if the register is malformed or a written page is out of date
  render  rewrite README.md (status), RECORD.md and FINDINGS.md in docs/intelligence
  due     list what needs another look (--on YYYY-MM-DD for another day)

Work, defects and governance findings use Anthony's nine status words. Implemented means the change was
made. Verified means someone looked at the real result afterwards, and "checked" says how.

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

NINE = {"Identified", "Investigating", "Planned", "In progress", "Awaiting authorization", "Blocked",
        "Implemented", "Verified", "Closed"}
# What the first register called these, so an entry written the old way says how to fix it.
OLD_WORDS = {"open": "Identified", "proposed": "Identified", "planned": "Planned", "active": "In progress",
             "needs-anthony": "Awaiting authorization", "paused": "Blocked", "fixed": "Implemented",
             "done": "Implemented", "stopped": "Closed", "not-a-defect": "Closed"}
TRACKED = {"owner", "next", "review_by"}
# The fields of section 9 of the cloud-first rules. Say "Not established", "None" or "Not measured" rather
# than leaving one out, so a gap is a statement and not an oversight.
GOVERNANCE = {"where", "evidence", "severity", "priority", "cause", "action", "owner", "review_by", "blocked_by",
              "expected", "measured", "check", "checked", "reviewed", "next"}

# type: (statuses, fields it must have besides id, type, title, status and added)
TYPES = {
    "objective": ({"active", "met", "retired"}, {"why", "measure"}),
    "initiative": (NINE, {"why", "serves", "done_when", "size"}),
    "defect": (NINE, {"confidence", "evidence"}),
    "governance": (NINE, GOVERNANCE),
    # "gone": what the assumption was about no longer exists, so it can never be tested.
    "assumption": ({"untested", "working", "proved", "disproved", "gone"}, {"confidence", "evidence", "if_wrong", "test", "review_by"}),
    "risk": ({"watching", "happened", "gone"}, {"impact", "evidence", "response", "review_by"}),
    "decision": ({"decided", "replaced"}, {"why", "revisit_if"}),
    "opportunity": ({"proposed", "accepted", "rejected"}, {"evidence", "size"}),
    "question": ({"open", "answered"}, {"why", "answer_with"}),
    "experiment": ({"running", "kept", "reversed", "inconclusive"}, {"expected", "measure", "review_by"}),
    "lesson": ({"kept", "outdated"}, {"why", "apply"}),
    "metric": ({"baseline", "measured"}, {"value", "evidence"}),
}
# Nothing here needs another look. Implemented is not in the list: it waits until someone checks it.
CLOSED = {"Verified", "Closed", "proved", "disproved", "happened", "gone", "rejected",
          "answered", "kept", "reversed", "inconclusive", "replaced", "met", "retired", "outdated"}
# Reaching one of these must say what happened, or the next person learns nothing.
FINISHED = CLOSED | {"Implemented"}
NEEDS_RESULT = {"initiative", "defect", "risk", "question", "experiment", "opportunity", "objective"}
WORK = ("In progress", "Awaiting authorization", "Investigating", "Planned", "Identified", "Blocked")
SEVERITIES = ("Critical", "High", "Medium", "Low")


def load(path=FOLDER / "register.jsonl"):
    items = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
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
        if not re.fullmatch(r"[A-Z]+-[0-9]+", str(name)):
            found.append(f"{name}: an id looks like G-12")
        if kind not in TYPES:
            found.append(f"{name}: unknown type {kind}")
            continue
        statuses, fields = TYPES[kind]
        status = item.get("status")
        if kind in ("initiative", "defect") and status not in CLOSED:
            fields = fields | TRACKED
        if kind in ("initiative", "defect", "governance") and status == "Awaiting authorization":
            fields = fields | {"choice", "cost", "recommend"}
        for field in sorted(fields | {"id", "title", "status", "added"}):
            if item.get(field) in (None, ""):
                found.append(f"{name}: missing {field}")
        if status not in statuses:
            hint = f". Use {OLD_WORDS[status]}" if statuses is NINE and status in OLD_WORDS else ""
            found.append(f"{name}: a {kind} cannot be {status}{hint}")
        if kind in NEEDS_RESULT and status in FINISHED and not item.get("result"):
            found.append(f"{name}: {'closed' if status in CLOSED else 'Implemented'} without a result")
        if status == "Verified" and str(item.get("checked") or "Not").startswith("Not"):
            found.append(f"{name}: Verified without saying how the result was checked")
        if kind == "governance":
            if item.get("severity") not in SEVERITIES:
                found.append(f"{name}: unknown severity {item.get('severity')}")
            if type(item.get("priority")) is not int:
                found.append(f"{name}: priority is not a whole number")
            if status == "Closed" and not item.get("result"):
                found.append(f"{name}: closed without a result")
        for field in ("added", "review_by", "reviewed", "implemented", "closed"):
            if field in item and not as_date(item[field]):
                found.append(f"{name}: {field} is not a date")
        links = [*(item.get("fixes") or []), *(item.get("after") or []), *([item["serves"]] if item.get("serves") else [])]
        found += [f"{name}: points to missing {link}" for link in links if link not in ids]
    return found


def due(items, today):
    waiting = [i for i in items if i.get("review_by") and i["status"] not in CLOSED
               and as_date(i["review_by"]) <= today]
    return sorted(waiting, key=lambda i: i["review_by"])


def table(head, rows):
    clean = [[str(cell).replace("|", "\\|") for cell in row] for row in rows]
    return ["| " + " | ".join(head) + " |", "|" + " --- |" * len(head),
            *("| " + " | ".join(row) + " |" for row in clean), ""]


def page(lines):
    return re.sub(r"\.\.(\s)", r".\1", "\n".join(lines).rstrip() + "\n")


def number(item):
    return int(item["id"].split("-")[1])


def urgency(item):
    return (item["priority"], SEVERITIES.index(item["severity"]), number(item))


def render(items):
    def of(kind, *statuses):
        return [i for i in items if i["type"] == kind and (not statuses or i["status"] in statuses)]

    work = sorted(of("initiative", *WORK), key=lambda i: (WORK.index(i["status"]), number(i)))
    fixing = {d: w["id"] for w in of("initiative") for d in w.get("fixes") or []}
    findings = of("governance")
    out = ["# Project intelligence", "",
           "Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page.", "",
           "[Record](RECORD.md) · [Governance](GOVERNANCE.md) · [Findings](FINDINGS.md) · [Project map](world-model.md) · [Directive](DIRECTIVE.md) · [Research](research/)", ""]
    waiting = [i for i in items if i["status"] == "Awaiting authorization"]
    if waiting:
        waiting.sort(key=lambda i: urgency(i) if i["type"] == "governance" else (0, 0, number(i)))
        out += ["## Waiting for Anthony", "",
                *table(["", "Choice", "Cost", "Recommended"],
                       [[i["id"], i["choice"], i["cost"], i["recommend"]] for i in waiting])]
    kept = {name: len(rows) for name, rows in record_parts(items) if rows}
    if kept:
        notes = {"Made, not yet verified": ", each still waiting for someone to see the real result"}
        out += ["## On the record page", "", "[RECORD.md](RECORD.md) holds what is not listed here:", "",
                *(f"- {name}: {count}{notes.get(name, '')}" for name, count in kept.items()), ""]
    if findings:
        left = [i for i in findings if i["status"] not in CLOSED]
        out += ["## Systems, privacy, cost and jobs", "",
                f"{len(findings)} findings, {len(left)} not yet verified or closed. [All findings](FINDINGS.md)", ""]
    out += ["## Work", "", *table(["", "Work", "State", "Done when", "Next"],
                                   [[i["id"], i["title"], i["status"], i["done_when"], i["next"]] for i in work])]
    out += ["```mermaid", "flowchart LR"]
    for i in work:
        label = i["title"].replace('"', "'")
        out.append(f'  {i["id"].replace("-", "")}["{i["id"]} {label}"]')
    live = {i["id"] for i in work}
    for i in work:
        out += [f'  {a.replace("-", "")} --> {i["id"].replace("-", "")}' for a in i.get("after") or [] if a in live]
    out += ["```", ""]
    out += ["## Objectives", "",
            *table(["", "Objective", "Measured by"], [[i["id"], i["title"], i["measure"]] for i in of("objective", "active")]),
            "## Measurements", "", *table(["", "What", "Value", "Source"],
                                            [[i["id"], i["title"], i["value"], i["evidence"]] for i in of("metric")]),
            "## Open defects", "", *table(["", "Defect", "State", "Checked", "Fixed by", "Next"],
                                            [[i["id"], i["title"], i["status"], i["confidence"], fixing.get(i["id"], ""), i["next"]]
                                             for i in of("defect", *WORK)]),
            "## Risks and assumptions", "", *table(["", "What", "State", "Look again"],
                                                     [[i["id"], i["title"], i["status"], i["review_by"]]
                                                      for i in of("risk", "watching") + of("assumption")
                                                      if i["status"] not in CLOSED])]
    for heading, kind, statuses, field in (("Experiments", "experiment", ("running",), "expected"),
                                           ("Open questions", "question", ("open",), "why"),
                                           ("Decisions", "decision", ("decided",), "why")):
        rows = of(kind, *statuses)
        if rows:
            out += [f"## {heading}", "", *(f"- **{i['id']}** {i['title']}. {i[field]}." for i in rows), ""]
    return page(out)


def record_parts(items):
    """What the status page leaves out: work that is in but unseen, what was learned, ideas, and what is finished."""
    def of(kind, *statuses):
        return [i for i in items if i["type"] == kind and i["status"] in statuses]

    done = [i for i in items if i["type"] in ("initiative", "defect", "experiment") and i.get("result") and i["status"] in CLOSED]
    return (("Made, not yet verified", of("initiative", "Implemented") + of("defect", "Implemented")),
            ("Lessons", of("lesson", "kept")),
            ("Opportunities", of("opportunity", "proposed", "accepted")),
            ("Verified or closed", done))


def render_record(items):
    lines = {"Made, not yet verified": lambda i: f"- **{i['id']}** {i['title']}. {i['result']}. Next: {i['next']}.",
             "Lessons": lambda i: f"- **{i['id']}** {i['title']}. {i['apply']}.",
             "Opportunities": lambda i: f"- **{i['id']}** {i['title']}. {i['evidence']}.",
             "Verified or closed": lambda i: f"- **{i['id']}** {i['title']} ({i['status']}). {i['result']}."}
    notes = {"Made, not yet verified": "The change is in. Nobody has yet seen the real result it was for."}
    out = ["# Record", "",
           "Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page. "
           "What waits for the owner, is in work or is still to be fixed is on the [status page](README.md). "
           "The first section here is not finished either: each entry has an owner, a next step and a date.", ""]
    for name, rows in record_parts(items):
        if rows:
            out += [f"## {name}", "", *([notes[name], ""] if name in notes else []), *(lines[name](i) for i in rows), ""]
    return page(out)


def render_findings(items):
    findings = sorted((i for i in items if i["type"] == "governance"), key=urgency)
    out = ["# Governance findings", "",
           "Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page. "
           "What the words mean and how reviews run: [GOVERNANCE.md](GOVERNANCE.md).", "",
           *table(["", "Finding", "Severity", "Status", "Due"],
                  [[f"[{i['id']}](#{i['id'].lower()})", i["title"], i["severity"], i["status"], i["review_by"]] for i in findings])]
    for i in findings:
        out += [f"## {i['id']}", "", f"**{i['title']}**", "",
                f"- Found: {i['added']}. Where: {i['where']}",
                f"- Evidence: {i['evidence']}",
                f"- Severity {i['severity']}, priority {i['priority']}. Status: **{i['status']}**",
                f"- Cause: {i['cause']}",
                f"- Action: {i['action']}",
                f"- Owner: {i['owner']}. Due: {i['review_by']}. Blocked by: {i['blocked_by']}",
                f"- Expected: {i['expected']}. Measured: {i['measured']}",
                f"- Check: {i['check']}. Result: {i['checked']}"]
        if i["status"] == "Awaiting authorization":
            out += [f"- Choice: {i['choice']} Cost: {i['cost']}. Recommended: {i['recommend']}"]
        if i.get("result"):
            out += [f"- Outcome: {i['result']}"]
        out += [f"- Next: {i['next']}. Last review: {i['reviewed']}", ""]
    return page(out)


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
    pages = {FOLDER / "README.md": render(items), FOLDER / "RECORD.md": render_record(items),
             FOLDER / "FINDINGS.md": render_findings(items)}
    for path, text in pages.items():
        if options.action == "render":
            path.write_text(text, encoding="utf-8")
        elif options.action == "check" and (not path.exists() or path.read_text(encoding="utf-8") != text):
            print(f"{path.relative_to(ROOT)} is out of date. Run: python3 scripts/project_intelligence.py render")
            return 1
    for item in due(items, options.on):
        print(f"Due {item['review_by']}: {item['id']} {item['title']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
