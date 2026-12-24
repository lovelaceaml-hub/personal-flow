// Breaks each rule on purpose, one at a time, in a copy, and confirms that a test catches it.
// Run from the repository root:  node docs/project-app/tests/break-rules.mjs
// It prints one line per rule and exits 1 if any broken rule went unnoticed.
import { execFileSync } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ONLY = process.argv[2]; // part of a rule's name, to break just that one
const BREAKS = [
  ["One matter is one row, and an earlier date stays", "rules.js", "soonest(w.id) <= row.date", "true"],
  ["A finding asked about is not shown twice", "rules.js", "if (double.size) rows", "if (false) rows"],
  ["A decision is never read as a defect", "rules.js", 'ASK_NOUN[item.ask] || "Item" : item.kindWord', '"Defect" : item.kindWord'],
  ["First five are the soonest, then the biggest", "rules.js", "const all = [...soon, ...rest];", "const all = [...rest, ...soon];"],
  ["No list is cut short", "rules.js", "rest: all.slice(5),", "rest: all.slice(5, 6),"],
  ["Seven days means seven days", "rules.js", "const isSoon = (i) => i.daysLeft != null && i.daysLeft <= 7;", "const isSoon = (i) => i.daysLeft != null && i.daysLeft < 7;"],
  ["Only Anthony's own words are a yes", "rules.js", 'if (!a || a.by !== "anthony" || !a.at) return null;', "if (!a || !a.at) return null;"],
  ["An answer needs one of the known values", "rules.js", 'if (!["yes", "no", "text", "done", "later"].includes(a.value)) return null;', ""],
  ["Silence is pending", "rules.js", 'word || "Awaiting authorization",', '"Planned",'],
  ["A yes covers only what was shown", "rules.js", "a.shown === R.shownOf(item)) ? a : null;", "true) ? a : null;"],
  ["A chat answer needs their exact words", "rules.js", '!String(s.words || "").trim() ||', ""],
  ["A chat answer covers only what was asked", "rules.js", "|| s.shown !== R.shownOf(w)) return null;", ") return null;"],
  ["An answer here comes before one in a chat", "rules.js", "R.answerOf(w.id, answers, w) || R.chatAnswerOf(w);", "R.chatAnswerOf(w) || R.answerOf(w.id, answers, w);"],
  ["Newer work after a yes needs a new yes", "rules.js", "if (head && head !== build.tip)", "if (false)"],
  ["An answered item does not read as running", "rules.js", 'yes: "Planned"', 'yes: "In progress"'],
  ["Closed is closed", "rules.js", 'w.closed ? (word && !R.isOpen(word) ? word : "Closed") : a ?', "a ?"],
  ["Answers not read are not silence", "rules.js", 'waiting: ["waiting", "answers", "holds"],', 'waiting: ["waiting"],'],
  ["Sleeping alerts are not counted", "rules.js", "fn(r) && !r.asleep).length", "fn(r)).length"],
  ["A sum with a missing part is not a number", "rules.js", "figs.some((f) => f.value == null) ? null :", ""],
  ["A no does not release", "rules.js", 'if (a.value !== "yes") return { ok: false, why: "You did not say yes." };', ""],
  ["A yes covers only the exact build shown", "rules.js", "if (!build.tip || a.forTip !== build.tip)", "if (false)"],
  ["A yes covers only its own build", "rules.js", "if (decision.build !== build.id)", "if (false)"],
  ["Made is Implemented, not Verified", "rules.js", '      done: "Implemented",\n      verified:', '      done: "Verified",\n      verified:'],
  ["Verified needs a recorded check", "rules.js", 'if (word === "Implemented" && entry.verified) return "Verified";', 'if (word === "Implemented") return "Verified";'],
  ["An unknown status is never guessed", "rules.js", "if (!word) return null;", 'if (!word) return "Identified";'],
  ["A source not read is not counted", "rules.js", "R.figure(null, null, name));", "R.figure(0, null, name));"],
  ["Every figure says its day", "rules.js", "R.figure(fn(), src[name] || null, name)", "R.figure(fn(), null, name)"],
  ["No up or down from figures that are behind", "pf_record.py", "elif through.get(source, newest) < newest:", "elif False:"],
  ["Evenings and weekends are in a report", "pf_record.py", 'begin = moment(previous["to"]) if previous and previous.get("to") else \\\n        start_of(', "begin = start_of("],
  ["What Anthony asked for is not listed as done", "pf_record.py", 'line.get("who") != "Anthony" and ', ""],
  ["Withdrawn is not answered", "pf_record.py", '("done" if ref in answers or w.get("said") else "changed")', '"done"'],
  ["A chat answer counts the same in a report", "pf_record.py", 'return s if whole and', "return s if False and"],
  ["Old pull requests stay after a new repository", "pf_record.py", "    if before and replaced(before, gh):", "    if False:"],
  ["An archive not read stops the run", "pf_record.py", 'if before and before.get("archive") and not archive:', "if False:"],
  ["The archive never holds the new repository's links", "pf_record.py", 'if any(OLD_LINK.match(x["url"] or "")', 'if False and any(OLD_LINK.match(x["url"] or "")'],
  ["A renamed repository is not the new one", "pf_record.py", 'if here["full_name"] != REPO:', "if False:"],
  ["A new pull request 1 is a new line", "pf_record.py", 'if line["id"] not in ids and old(line) not in have]', 'if line["id"] not in ids and old(line)[0] not in ids]'],
  ["An older line is not added again", "pf_record.py", " and old(line) not in have]", "]"],
  ["Links in words an answer covers stay", "pf_record.py", "if late or words or not re.fullmatch(", "if late or not re.fullmatch("],
  ["Links stored after the switch stay", "pf_record.py", "if late or words or not re.fullmatch(", "if words or not re.fullmatch("],
  ["The day's steps only show unless told to write", "pf_record.py", "        if args.write:\n", "        if True:\n"],
  ["The day's steps wait for the new repository", "pf_record.py", 'if new.get("full_name") != REPO or new["id"] == old_id:', "if False:"],
  ["The day's steps never overwrite newer work", "pf_record.py", "        if not version:\n", "        if False:\n"],
  ["The day's steps leave Anthony's own alone", "pf_record.py", 'CLAUDES = ("record", ', 'CLAUDES = ("notes", "record", '],
  ["Files of an earlier run are never saved over newer ones", "pf_record.py", 'if any(out.glob("*.json")):', "if False:"],
  ["A half stored archive can be finished", "pf_record.py", "if archive and same(archive) == same(before):", "if False:"],
  ["A refresh stays stopped until every link is stored", "pf_record.py", '(x[0] == "record/github", x[0])', "x[0]"],
  ["A report written after the switch keeps its links", "pf_record.py", 'value.get("at") or value.get("built")', 'value.get("at")'],
  ["One unknown picture does not stop the rest", "pf_record.py", "(gone & installed or gone == numbers)", "True"],
  ["An installed commit has to be in the new repository", "pf_record.py", "(gone & installed or gone == numbers)", "gone == numbers"],
  ["A commit number is never guessed", "pf_record.py", "        if len(hits) == 1:", "        if hits:"],
  ["The iPhone keeps its new number until the next install", "pf_record.py", "moved.get(source, source)", "source"],
  ["The Mac's commit is never taken from an older line", "pf_record.py", 'if row and row["version"] == version else None', "if row else None"],
  ["The Mac's commit has to be on main", "pf_record.py", "if commit and number and merged(repo, commit, ref) else", "if commit and number else"],
  ["The Mac's commit has to carry the installed version", "pf_record.py", "if script and all(", "if script or all("],
  ["A new Mac version does not keep the old commit", "pf_record.py", "if version and was == version else None", "if version else None"],
  ["An installed commit that is not known proves nothing", "pf_record.py", "bool(live) and known(live) for", "not live or known(live) for"],
  ["An unknown commit is not a test build", "pf_record.py", ' and known(item["commit"]):', ":"],
  ["An archive not read is not a zero", "rules.js", "runs: [...github.runs, ...archive.runs] } : null;", "runs: [...github.runs, ...archive.runs] } : github;"],
  ["A new pull request 1 is not the old one asleep", "rules.js", '"pr-" + pr.n + "-" + String(pr.createdAt || "").replace(/\\D/g, "")', '"pr-" + pr.n'],
  ["Who did it covers the same days as the total", "rules.js", "if (n != null && n >= first && n <= last)", "if (n != null)"],
  ["The device id stays on the Mac", "pf_record.py", '("expires_at", "build", "version", "refreshed_at", "source_commit")}', '("expires_at", "build", "version", "refreshed_at", "source_commit", "device_id")}; signing["source_commit"] = signing["device_id"]'],
  ["A lost record stops the run", "pf_record.py", "if args.previous and previous is None:", "if False:"],
  ["Each app has its own installed commit", "pf_record.py", 'commits.get("mac" if item.get("app") == "mac" else "iphone")', 'commits.get("iphone")'],
  ["A picture is live only while its code is installed", "pf_record.py", 'item["state"] = "live" if alike else "past" if earlier else "preview"', 'item["state"] = "live"'],
  ["An older picture is not called a test build", "pf_record.py", '"past" if earlier else "preview"', '"preview"'],
  ["A replaced screen is never live", "pf_record.py", 'if item.get("gone"):', "if False:"],
  ["The app's schedules are listed once", "pf_record.py", 'if not (own and j.get("desk"))]', "]"],
  ["A schedule is never dropped without its own row", "pf_record.py", 'if not (own and j.get("desk"))]', 'if not j.get("desk")]'],
  ["Numbers are never reused", "rules.js", "if (m) max = Math.max(max, +m[1]);", "if (m) max = ids.length - 1;"],
  ["A held item leaves the lists", "rules.js", "it.held = R.heldOf(it.id, holds);", "it.held = null;"],
  ["A hold needs Anthony's words", "rules.js", 'return hold && String(hold.words || "").trim() ? hold : null;', "return hold || null;"],
  ["A close deadline cannot be put to sleep", "rules.js", "row.asleep = asleep && !(row.firm && left != null && left <= 3);", "row.asleep = asleep;"],
  ["A date that may have been renewed is not called missed", "rules.js", 'row.state = "unknown";', ""],
  ["Late means its date has passed", "rules.js", "it.late = it.open && left != null && left < 0;", "it.late = left != null && left < 0;"],
  ["Nothing shows as running without a named thread", "rules.js", "if (!b.session || !b.at)", "if (false)"],
  ["Nothing shows as running after hours of silence", "rules.js", "if (!(hours >= 0) || hours > 6)", "if (false)"],
  ["A request nobody picked up is Identified", "rules.js", 'if (!b || !R.STATUS.includes(b.status)) return "Identified";', 'if (!b || !R.STATUS.includes(b.status)) return "In progress";'],
  ["A build and its decision count once", "rules.js", "!it.held && !asked.has(it.id);", "!it.held;"],
  ["Today leaves nothing out", "rules.js", "    return out;\n  };\n\n  // ------------------------------------------------------------------ the counts", "    return out.slice(0, 3);\n  };\n\n  // ------------------------------------------------------------------ the counts"],
  ["Two windows cannot take one number", "store.js", 'await lease("number-" + letter);', ""],
  ["A save reads what is stored now", "store.js", "e.before = (await readNow(path)) || undefined;", "e.before = kept[coll].get(id);"],
  ["A new number looks at what is stored", "store.js", "ids.push(...snap.docs.map((d) => d.id));", ""],
  ["A failed save stays listed", "store.js", "failed.set(path, { why, again: () => PF.edit(coll, id, change) });", ""],
  ["Saved is said only when it is", "store.js", "done.then((ok) => (ok ? PF.toast(text, done.undo)", "done.then((ok) => (true ? PF.toast(text, done.undo)"],
  ["A moment has its day in Las Vegas", "util.js", "    iso = R.localDay(iso, PF.ZONE);\n", ""],
  ["The app cannot write the record", "store.js", 'if (!MINE.includes(coll)) throw new Error("The app writes only to its own collections, not to " + coll);', ""],
  ["The assistant cannot answer for Anthony", "ask.js", "PF.used(\"action\", \"ask\");", "PF.used(\"action\", \"ask\"); PF.answer(about, \"yes\");"],
  ["No markup from data", "parts.js", "P.id = (id) => h(\"span.num\", {}, id);", "P.id = (id) => { const e = h(\"span.num\"); e.innerHTML = id; return e; };"],
  ["Screens do not count for themselves", "screens-run.js", 'P.figure("already bad on Watch", c.watchBad,', 'P.figure("already bad on Watch", bad.length,'],
];

let missed = 0;
const chosen = BREAKS.filter(([rule]) => !ONLY || rule.includes(ONLY));
for (const [rule, file, from, to] of chosen) {
  const dir = mkdtempSync(join(tmpdir(), "pf-break-"));
  try {
    for (const part of ["app", "tools", "tests"]) cpSync(join(HERE, "..", part), join(dir, part), { recursive: true });
    const python = file.endsWith(".py");
    const path = python ? join(dir, "tools", file) : join(dir, "app/js", file);
    const text = readFileSync(path, "utf8");
    if (text.split(from).length !== 2) {
      console.log(`CANNOT BREAK  ${rule}: its line was not found once in ${file}`);
      missed++;
      continue;
    }
    writeFileSync(path, text.replace(from, () => to));
    let caught = false;
    try {
      if (python) execFileSync("python3", ["-m", "unittest", "test_pf_record"], { cwd: join(dir, "tests"), stdio: "pipe" });
      else execFileSync("node", ["--test", join(dir, "tests/rules.test.js"), join(dir, "tests/store.test.js")], { stdio: "pipe" });
    } catch {
      caught = true;
    }
    console.log(`${caught ? "caught        " : "NOT CAUGHT    "}${rule}`);
    if (!caught) missed++;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
console.log(missed ? `${missed} of ${chosen.length} went unnoticed` : `All ${chosen.length} broken rules were caught`);
process.exit(missed ? 1 : 0);
