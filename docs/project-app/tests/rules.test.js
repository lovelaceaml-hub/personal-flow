// The app's rules, tested on made-up data. Run from the repository root:
//   node --test docs/project-app/tests/rules.test.js
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const R = require(process.env.PF_RULES || "../app/js/rules.js");

const TODAY = "2026-12-23";
const wait = (id, o) => ({ id, kind: id[0], title: "Item " + id, since: "2026-12-20", severity: "Medium", ...o });
const reg = (id, type, status, o) => ({ id, type, status, title: "Entry " + id, added: "2026-12-01", ...o });
// an answer to the item as it stands; `on` gives the item when it is not a plain one
const said = (id, value, o, on) => ({ id, value, text: "", at: "2026-12-23T18:00:00Z", by: "anthony", shown: R.shownOf(on || wait(id)), ...o });
const data = (o) => ({ register: [], waiting: [], answers: {}, changes: [], builds: {}, reminders: [], holds: {}, github: { prs: [], runs: [], through: TODAY }, dates: [], through: { register: TODAY, dates: TODAY, waiting: TODAY, github: TODAY, changes: TODAY, reminders: TODAY }, ...o });
const view = (o, quiet) => R.counts(data(o), TODAY, quiet || {});

test("first five: due within 7 days by date, then the biggest; the rest follows and nothing is cut", () => {
  const w = [wait("D1", { severity: "Low" }), wait("D2", { severity: "Critical" }), wait("D3", { by: "2026-12-30", severity: "Low" }), wait("D4", { by: "2026-12-24", severity: "Low" }), wait("D5", { by: "2027-02-01", severity: "High" }), wait("Q1"), wait("R1"), wait("S1", { severity: "Low" }), wait("D10")];
  const v = view({ waiting: w });
  assert.deepEqual(v.waiting.top.map((i) => i.id), ["D4", "D3", "D2", "D5", "D10"]);
  assert.equal(v.waiting.top.length + v.waiting.rest.length, w.length);
  assert.equal(v.c.waiting.value, w.length);
});

test("a day exactly 7 days off is soon, 8 days off is not", () => {
  const v = view({ waiting: [wait("D1", { by: "2026-12-30" }), wait("D2", { by: "2026-12-31" })] });
  assert.equal(v.c.waitingSoon.value, 1);
});

test("only their own words are a yes", () => {
  assert.equal(R.answerOf("D1", {}), null);
  assert.equal(R.answerOf("D1", { D1: said("D1", "yes", { by: "claude" }) }), null);
  assert.equal(R.answerOf("D1", { D1: { id: "D1", value: "yes", at: "2026-12-23T18:00:00Z" } }), null);
  assert.equal(R.answerOf("D1", { D1: said("D1", "maybe") }), null);
  assert.equal(R.answerOf("D1", { D1: said("D1", "text") }), null, "an empty text is no answer");
  assert.equal(R.answerOf("D1", { D1: said("D1", "yes") }).value, "yes");
});

test("an answer given in a chat counts with their exact words, only for what was asked, and never releases a build", () => {
  const plain = wait("D1", { cost: "Nothing" });
  const chat = (o) => ({ value: "yes", words: "yes", at: "2026-12-23T18:00:00Z", how: "Said to a thread", shown: R.shownOf(plain), ...o });
  const row = (w, answers) => view({ waiting: [w], answers: answers || {} });
  const v = row({ ...plain, said: chat() });
  assert.equal(v.c.waiting.value, 0);
  assert.deepEqual(v.waiting.answered.map((i) => [i.id, i.status, i.answer.text]), [["D1", "Planned", "yes"]]);
  for (const bad of [{ words: " " }, { how: "" }, { at: "" }, { value: "maybe" }, { shown: "" }])
    assert.equal(row({ ...plain, said: chat(bad) }).c.waiting.value, 1, JSON.stringify(bad));
  assert.equal(row({ ...plain, cost: "99 USD", said: chat() }).c.waiting.value, 1, "a changed cost asks again");
  const no = row({ ...plain, said: chat() }, { D1: said("D1", "no", {}, plain) });
  assert.equal(no.items.find((i) => i.id === "D1").status, "Closed", "what they pressed here comes first");
  const release = { ...wait("D2", { build: "B1", tip: "abc" }) };
  release.said = chat({ shown: R.shownOf(release) });
  assert.equal(R.mayRelease({ id: "B1", tip: "abc" }, release, {}, "abc").ok, false);
});

test("silence, a recommendation and an assumption all stay pending", () => {
  const v = view({ waiting: [wait("D1", { recommend: "Yes", cost: "Nothing" }), wait("Q1", { assume: "It stays on" })] });
  assert.deepEqual(v.waiting.all.map((i) => [i.id, i.status]), [["D1", "Awaiting authorization"], ["Q1", "Awaiting authorization"]]);
  assert.equal(R.isPending("D1", {}), true);
});

test("an answered item leaves the waiting count and shows as answered", () => {
  const v = view({ waiting: [wait("D1"), wait("D2")], answers: { D1: said("D1", "yes") } });
  assert.equal(v.c.waiting.value, 1);
  assert.deepEqual(v.waiting.answered.map((i) => i.id), ["D1"]);
});

test("release needs their yes, on the decision for this build, for exactly this build", () => {
  const b = { id: "B1", tip: "abc" },
    d = wait("D9", { build: "B1" });
  const ok = (answers, build = b, dec = d, head) => R.mayRelease(build, dec, answers, head).ok;
  const said = (id, value, o) => ({ id, value, text: "", at: "2026-12-23T18:00:00Z", by: "anthony", shown: R.shownOf(d), ...o });
  assert.equal(ok({}), false);
  assert.equal(ok({ D9: said("D9", "no", { forTip: "abc" }) }), false);
  assert.equal(ok({ D9: said("D9", "text", { text: "looks fine", forTip: "abc" }) }), false);
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "old" }) }), false, "the build changed after the yes");
  assert.equal(ok({ D9: said("D9", "yes") }), false);
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "abc", by: "claude" }) }), false);
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "abc" }) }, { id: "B2", tip: "abc" }), false);
  assert.equal(R.mayRelease(b, null, {}).ok, false);
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "abc" }) }), true);
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "abc" }) }, b, d, "abc"), true);
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "abc" }) }, b, d, "def"), false, "someone pushed after the yes");
  assert.equal(ok({ D9: said("D9", "yes", { forTip: "abc" }) }, b, { ...d, cost: "Now 500 USD" }), false, "the cost changed after the yes");
});

test("a yes covers only what was shown: a changed fact, cost or recommendation asks again", () => {
  const item = wait("D1", { facts: "Two files", cost: "5 USD", recommend: "Yes" });
  const answers = { D1: said("D1", "yes", {}, item) };
  assert.equal(view({ waiting: [item], answers }).c.waiting.value, 0);
  for (const change of [{ facts: "All files" }, { cost: "500 USD" }, { recommend: "No" }, { title: "Something else" }]) {
    const v = view({ waiting: [{ ...item, ...change }], answers });
    assert.equal(v.c.waiting.value, 1, JSON.stringify(change));
    assert.equal(v.waiting.all[0].stale.value, "yes", "the old answer is still shown to them");
  }
  assert.equal(view({ waiting: [{ ...item, severity: "Low", by: "2026-12-30" }], answers }).c.waiting.value, 0, "its date or weight may move");
});

test("after an answer nothing reads as running, and a no or a step done asks for nothing", () => {
  const status = (value, text) => view({ waiting: [wait("D1", { by: "2026-12-25" })], answers: { D1: said("D1", value, { text: text || "" }, wait("D1", { by: "2026-12-25" })) } });
  assert.deepEqual(["yes", "text", "done", "no", "later"].map((v) => status(v, "words").items[0].status), ["Planned", "Planned", "Implemented", "Closed", "Closed"]);
  assert.ok(!status("yes").watch.some((r) => r.kind === "deadline"), "an answered item is no longer a deadline for them");
  assert.equal(R.today(data({}), status("yes").items, TODAY, {}).length, 0);
});

test("closed is closed, whatever the status field says", () => {
  const v = view({ waiting: [wait("D1", { by: "2026-12-24", closed: { at: TODAY, how: "Done" } }), wait("D2", { status: "Awaiting authorization", closed: { at: TODAY, how: "Done" } }), wait("D3", { status: "Verified", closed: { at: TODAY, how: "Seen" } })] });
  assert.deepEqual(v.items.map((i) => [i.status, i.open]), [["Closed", false], ["Closed", false], ["Verified", false]]);
  assert.equal(v.watch.length, 0);
});

test("made is Implemented; Verified only when a check is recorded", () => {
  assert.equal(R.word(reg("W-1", "initiative", "done")), "Implemented");
  assert.equal(R.word(reg("D-1", "defect", "fixed")), "Implemented");
  assert.equal(R.word(reg("D-1", "defect", "fixed", { verified: "Seen on the phone" })), "Verified");
  assert.equal(R.word(reg("G-1", "governance", "Verified")), "Verified");
  assert.equal(R.word(reg("W-1", "initiative", "In progress")), "In progress");
});

test("a status word the app does not know is said to be unread, never guessed", () => {
  const v = view({ register: [reg("D-1", "defect", "sideways"), reg("D-2", "defect", "open")] });
  assert.equal(v.items[0].status, null);
  assert.equal(v.c.workUnread.value, 1);
  assert.equal(v.c.workOpen.value, 1);
});

test("the nine status words, in order", () => {
  assert.deepEqual(R.STATUS, ["Identified", "Investigating", "Planned", "In progress", "Awaiting authorization", "Blocked", "Implemented", "Verified", "Closed"]);
});

test("a source that was not read counts as not counted, never as zero", () => {
  const v = view({ register: null, waiting: null, github: null });
  for (const k of ["waiting", "workOpen", "defectsOpen", "prsOpen", "needsYou", "watchBad", "watchSoon"]) assert.equal(v.c[k].value, null, k);
  const one = (o) => view({ waiting: [wait("D1")], ...o }).c;
  assert.equal(one({ answers: null }).waiting.value, null, "answers not read would bring answered items back");
  assert.equal(one({ holds: null }).waiting.value, null);
  assert.equal(one({ reminders: null }).needsYou.value, null);
  assert.equal(one({ builds: null }).onWaiting.value, null);
  assert.equal(one({ dates: null }).watchBad.value, null);
});

test("sleeping alerts are not in the count", () => {
  const o = { register: [reg("D-1", "defect", "open"), reg("D-2", "defect", "open")] };
  assert.equal(view(o).c.watchBad.value, 2);
  assert.equal(view(o, { "defect-D-1": { until: "2027-01-10" } }).c.watchBad.value, 1);
});

test("every figure carries the day it runs through", () => {
  const v = view({ through: { register: "2026-12-21", dates: "2026-12-20", waiting: TODAY, github: "2026-12-22", changes: TODAY, reminders: TODAY } });
  for (const [k, f] of Object.entries(v.c)) assert.ok(f.through, k + " has no day");
  assert.equal(v.c.workOpen.through, "2026-12-21");
  assert.equal(v.c.watchBad.through, "2026-12-20", "a list of several sources runs only through the oldest");
});

test("numbers are never reused, not even after an item is closed or cancelled", () => {
  assert.equal(R.nextNumber("B", ["B1", "B2", "B10"]), "B11");
  assert.equal(R.nextNumber("B", []), "B1");
  assert.equal(R.nextNumber("D", ["D-18", "D16", "BD40"]), "D17", "register entries with a dash are a different series");
});

test("a held item leaves every list and count, and keeps their exact words", () => {
  const o = { waiting: [wait("D1", { by: "2026-12-24" }), wait("D2")], holds: { D1: { words: "not before January" } } };
  const v = view(o);
  assert.equal(v.c.waiting.value, 1);
  assert.equal(v.waiting.held[0].held.words, "not before January");
  assert.ok(!R.today(data(o), v.items, TODAY, {}).some((r) => r.id === "D1"));
  assert.ok(!v.watch.some((r) => r.item === "D1"));
  assert.equal(R.heldOf("D1", { D1: { words: "  " } }), null, "a hold without words is no hold");
});

test("a firm deadline cannot sleep inside its last 3 days or once it is past", () => {
  const dates = [{ id: "a", what: "Signing ends", date: "2026-12-26" }, { id: "b", what: "Later", date: "2027-01-20" }, { id: "c", what: "Past", date: "2026-12-20" }];
  const quiet = Object.fromEntries(["date-a", "date-b", "date-c"].map((k) => [k, { until: "2027-01-10" }]));
  const by = Object.fromEntries(view({ dates }, quiet).watch.map((r) => [r.id, r]));
  assert.equal(by["date-a"].asleep, false);
  assert.equal(by["date-c"].asleep, false);
  assert.equal(by["date-b"].asleep, true);
  assert.equal(view({ dates }, { "date-b": { until: TODAY } }).watch.find((r) => r.id === "date-b").asleep, false, "a sleep that ended is over");
});

test("a finding and the item that asks about it are one row on Watch, and no earlier date is lost", () => {
  const f = (id, by, status) => reg(id, "governance", status || "Awaiting authorization", { review_by: by });
  const o = {
    register: [f("G-1", "2027-01-15"), f("G-2", "2027-01-15"), f("G-3", "2027-01-15", "Identified"), f("G-4", "2027-01-15")],
    waiting: [wait("D1", { by: "2026-12-30", links: ["G-1", "G-3"] }), wait("D2", { by: "2027-02-26", links: ["G-2"] })],
  };
  const dues = (v) => v.watch.map((r) => r.item).sort();
  const v = view(o);
  assert.deepEqual(dues(v), ["D1", "D2", "G-2", "G-3", "G-4"], "G-1 is D1. G-2 comes before D2, G-3 waits for nobody, G-4 is asked by nothing");
  assert.equal(v.c.workOpen.value, 4, "the register's own count stays true");
  assert.equal(v.c.workAsked.value, 2);
  const held = view({ ...o, holds: { D1: { words: "not now" } } });
  assert.ok(dues(held).includes("G-1"), "with D1 on hold, the finding speaks for itself again");
  const answered = view({ ...o, answers: { D1: said("D1", "yes", {}, o.waiting[0]) } });
  assert.ok(dues(answered).includes("G-1"), "once D1 is answered, the finding still has to be done");
});

test("a number that stands alone says its kind: a decision is never read as a defect", () => {
  const v = view({ register: [reg("D-8", "defect", "Identified")], waiting: [wait("D8"), wait("Q1"), wait("R1"), wait("S1")] });
  assert.deepEqual(v.items.map(R.nameOf).sort(), ["Decision D8", "Defect D-8", "Question Q1", "Request R1", "Suggestion S1"]);
});

test("watch keeps every row, asleep or not", () => {
  const dates = Array.from({ length: 40 }, (_, i) => ({ id: "n" + i, what: "Date " + i, date: R.addDays(TODAY, i) }));
  const quiet = Object.fromEntries(dates.map((d) => ["date-" + d.id, { until: "2027-03-01" }]));
  assert.equal(view({ dates }, quiet).watch.length, 40);
});

test("a date read before it passed is not called missed: it is not known", () => {
  const row = (d) => view({ dates: [d] }).watch[0];
  assert.equal(row({ id: "s", what: "Signing", date: "2026-12-20", readAt: "2026-12-18T18:00:00Z" }).state, "unknown");
  assert.equal(row({ id: "s", what: "Signing", date: "2026-12-20", readAt: "2026-12-22T18:00:00Z" }).state, "bad");
  assert.equal(row({ id: "s", what: "Signing", date: "2026-12-20" }).state, "bad");
});

test("today keeps everything that waits, each once, with a reason", () => {
  const o = { waiting: [wait("D1"), wait("D2", { by: "2026-12-25" }), wait("Q1"), wait("S1")], reminders: [{ id: "T1", title: "Call", due: "2026-12-22" }], dates: [{ id: "x", what: "Signing", date: "2026-12-29" }] };
  const list = R.today(data(o), view(o).items, TODAY, {});
  assert.deepEqual(list.map((r) => r.id), ["T1", "D2", "date-x", "D1", "Q1", "S1"]);
  assert.ok(list.every((r) => r.reason));
});

test("late and at risk", () => {
  const v = view({ register: [reg("W-1", "initiative", "active", { review_by: "2026-12-22" }), reg("W-2", "initiative", "active", { review_by: "2026-12-30" }), reg("W-3", "initiative", "paused"), reg("W-4", "initiative", "done", { review_by: "2026-12-01" }), reg("W-5", "initiative", "active", { review_by: "2027-03-01" })] });
  assert.equal(v.c.workLate.value, 1);
  assert.equal(v.c.workAtRisk.value, 2);
});

test("a build request is Identified until a thread writes, and runs only with a named thread heard from lately", () => {
  const now = Date.parse("2026-12-23T20:00:00Z");
  assert.equal(R.buildWord(null), "Identified");
  assert.equal(R.buildWord({ status: "busy" }), "Identified");
  const b = { status: "In progress", session: "local_x", at: "2026-12-23T19:00:00Z" };
  assert.equal(R.buildRunning(b, now).running, true);
  assert.equal(R.buildRunning({ ...b, session: "" }, now).running, false);
  assert.equal(R.buildRunning({ ...b, at: "2026-12-23T12:00:00Z" }, now).running, false);
  assert.equal(R.buildRunning({ ...b, status: "Implemented" }, now).running, false);
  assert.equal(R.buildRunning(null, now).running, false);
});

test("a build Claude suggested is listed beside Anthony's own, and never takes the place of one", () => {
  const request = { title: "Suggested", created: "2026-12-23T18:00:00Z", edits: [] };
  const v = view({ changes: [{ id: "B1", title: "Mine", created: TODAY }], builds: { B1: { id: "B1", status: "Planned", request }, B2: { id: "B2", status: "Implemented", request } } });
  assert.deepEqual(v.items.map((i) => [i.id, i.title, i.status]), [["B1", "Mine", "Planned"], ["B2", "Suggested", "Implemented"]]);
});

test("the count on the side bar is waiting plus builds to try plus reminders due", () => {
  const v = view({ waiting: [wait("D1")], changes: [{ id: "B1", title: "x", created: TODAY }], builds: { B1: { status: "Awaiting authorization" } }, reminders: [{ id: "T1", title: "a", due: TODAY }, { id: "T2", title: "b", due: "2027-01-01" }] });
  assert.equal(v.c.needsYou.value, 3);
  assert.equal(v.c.onWaiting.value, 2);
});

test("a build and the decision about it count once", () => {
  const o = { waiting: [wait("D18", { build: "B1", tip: "abc" })], changes: [{ id: "B1", title: "x", created: TODAY }], builds: { B1: { status: "Awaiting authorization" } } };
  const v = view(o);
  assert.equal(v.c.needsYou.value, 1);
  assert.deepEqual(R.today(data(o), v.items, TODAY, {}).map((r) => r.id), ["D18"]);
});

test("a reminder comes back on real days and months", () => {
  assert.equal(R.nextDue("2026-01-31", "month", "2026-01-31"), "2026-02-28");
  assert.equal(R.nextDue("2026-01-31", "month", "2026-03-05"), "2026-03-31");
  assert.equal(R.nextDue("2026-12-31", "month", "2026-12-31"), "2027-01-31");
  assert.equal(R.nextDue("2026-12-01", "week", "2026-12-23"), "2026-12-29");
  assert.equal(R.nextDue("2026-12-30", "day", "2026-12-23"), "2026-12-31");
});

test("output per day: quiet days are zero, days are Las Vegas days", () => {
  const out = R.output({ through: TODAY, prs: [{ mergedAt: "2026-12-20T07:30:00Z", by: "Claude" }, { mergedAt: "2026-12-22T20:00:00Z", by: "Codex" }], runs: [{ wf: "Verify", createdAt: "2026-12-22T20:00:00Z", conclusion: "failure", minutes: 7 }, { wf: "Copilot", createdAt: "2026-12-22T20:00:00Z", conclusion: "success", minutes: 9 }] });
  assert.deepEqual(out.days.map((d) => [d.day, d.merged, d.failed, d.minutes]), [["2026-12-19", 1, 0, 0], ["2026-12-20", 0, 0, 0], ["2026-12-21", 0, 0, 0], ["2026-12-22", 1, 1, 7], ["2026-12-23", 0, 0, 0]]);
  assert.equal(out.merged.value, 2);
});

test("the archive's pull requests and checks count beside the new repository's, and never as the same ones", () => {
  const pr = (o) => ({ n: 1, title: "x", state: "merged", by: "Claude", createdAt: "2026-12-20T18:00:00Z", ...o });
  const gh = { from: "2026-12-20", through: TODAY, prs: [pr({ mergedAt: "2026-12-22T20:00:00Z", url: "new" })], runs: [], archive: { prs: 2 } };
  const archive = { prs: [pr({ mergedAt: "2026-12-21T20:00:00Z", url: "old" }), pr({ n: 2, mergedAt: "2026-11-01T20:00:00Z" })], runs: [{ wf: "Verify", createdAt: "2026-12-21T20:00:00Z", conclusion: "success", minutes: 3 }] };
  const both = R.withArchive(gh, archive);
  assert.deepEqual(both.prs.map((p) => p.url), ["new", "old", undefined]);
  const out = R.output(both);
  assert.deepEqual([out.merged.value, out.who], [2, [{ name: "Claude", merged: 2 }]], "who did it covers the same days as the total");
  assert.equal(out.days.find((d) => d.day === "2026-12-21").passed, 1);
  assert.equal(R.withArchive(gh, null), null, "an archive not read is not left out in silence");
  assert.equal(R.withArchive({ prs: [] }, null).prs.length, 0);
  assert.equal(R.withArchive(null, null), null);
});

test("a stale pull request 1 of a new repository is not the sleeping one of the old", () => {
  const pr = (createdAt) => ({ n: 1, title: "x", state: "open", createdAt, updatedAt: createdAt });
  const rows = (createdAt, quiet) => view({ github: { prs: [pr(createdAt)], runs: [], through: TODAY } }, quiet).watch.filter((r) => /^pr-/.test(r.id));
  const quiet = { [rows("2026-12-01T18:00:00Z")[0].id]: { until: "2027-01-30" } };
  assert.equal(rows("2026-12-01T18:00:00Z", quiet)[0].asleep, true);
  assert.equal(rows("2026-12-10T18:00:00Z", quiet)[0].asleep, false);
});

// ------------------------------------------------------------------ rules about the source itself
const absent = (text, re, f) => assert.ok(!re.test(text), `${f} has ${(re.exec(text) || [""])[0]}`);
const APP = process.env.PF_APP || path.join(__dirname, "../app");
const js = Object.fromEntries(fs.readdirSync(path.join(APP, "js")).map((f) => [f, fs.readFileSync(path.join(APP, "js", f), "utf8")]));

test("the app writes only their own collections and activity lines, never the record", () => {
  const mine = /const MINE = \[([^\]]+)\]/.exec(js["store.js"])[1].match(/"(\w+)"/g).map((x) => x.slice(1, -1));
  for (const name of ["record", "waiting", "builds", "reports", "activity"]) assert.ok(!mine.includes(name), name + " belongs to the runs");
  for (const [f, text] of Object.entries(js)) if (f !== "store.js") assert.ok(!/\bdb\b|\.collection\(|use\("db"\)/.test(text), f + " must save through store.js");
  const direct = js["store.js"].match(/db\.doc\([^)]*\)\.(set|delete|update)/g);
  assert.deepEqual([...new Set(direct)].sort(), ["db.doc(\"activity/\" + id).set", "db.doc(`${coll}/${id}`).set", "db.doc(path).delete", "db.doc(path).set"].sort());
});

test("nothing in the app can merge, release, send or run a command", () => {
  const all = Object.values(js).join("\n");
  assert.doesNotMatch(all, /childProcess|\.pty|desk\.fs|desktop\.fs|full-access|use\("mcp"\)|fetch\(/);
  const page = fs.readFileSync(path.join(APP, "index.html"), "utf8");
  assert.deepEqual(JSON.parse(/claude-artifacts-manifest">(.*?)<\/script>/.exec(page)[1]).permissions, ["notifications", "shortcuts", "menu-bar"]);
});

test("only the answer function writes an answer, and the assistant cannot", () => {
  const writers = Object.entries(js).flatMap(([f, t]) => (t.match(/(put|edit)\("answers"/g) || []).map(() => f));
  assert.deepEqual(writers, ["store.js", "store.js"]); // PF.answer and PF.unanswer
  assert.doesNotMatch(js["ask.js"], /PF\.answer\(|PF\.put\(|PF\.edit\(/);
});

test("text goes on the page as text, never as markup", () => {
  for (const [f, t] of Object.entries(js)) absent(t, /innerHTML|insertAdjacentHTML|outerHTML|document\.write/, f);
});

test("screens do not count for themselves: every figure tile takes a figure from rules.js", () => {
  for (const f of ["screens-run.js", "screens-more.js", "studio.js"]) for (const m of js[f].matchAll(/P\.figure\("[^"]+", ([\w.]+)/g)) assert.match(m[1], /^(c|out)\.\w+$/, `${f}: ${m[0]}`);
});

test("no sample data in the app: the page holds no record of its own", () => {
  for (const [f, t] of Object.entries(js)) absent(t, /lorem|sample data|placeholder data|@gmail\.com|\b[DQRS]1?\d: /i, f);
});

test("plain words: no long dashes in the app", () => {
  for (const [f, t] of Object.entries(js)) absent(t, /[\u2013\u2014]/, f);
});
