// How the app saves, tested on the real store.js with a stand-in database: two windows at once, saves before
// loading finished, failures, undo, numbers. Run from the repository root:
//   node --test docs/project-app/tests/store.test.js
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const APP = process.env.PF_APP || path.join(__dirname, "../app");
const nap = (ms) => new Promise((r) => setTimeout(r, ms));

/** One database that several windows share. */
function database(docs = {}) {
  const subs = [],
    leases = new Map();
  const d = { docs: structuredClone(docs), fail: false, silent: new Set(), writes: [] };
  const snap = (p) => ({ id: p.split("/")[1], exists: p in d.docs, data: () => structuredClone(d.docs[p]), metadata: { fromCache: false } });
  const coll = (c) => ({ docs: Object.keys(d.docs).filter((p) => p.startsWith(c + "/")).map(snap), metadata: { fromCache: false } });
  const tell = (p) => subs.forEach((s) => (s.p === p || p.startsWith(s.p + "/")) && s.fire());
  const write = async (p, v) => {
    await nap(4);
    if (d.fail) throw new Error("no connection");
    d.writes.push(p);
    if (v) d.docs[p] = structuredClone(v);
    else delete d.docs[p];
    tell(p);
  };
  const listen = (p, make) => (cb) => {
    const s = { p, fire: () => !d.silent.has(p) && cb(make()) };
    subs.push(s);
    setTimeout(s.fire, 1);
    return () => subs.splice(subs.indexOf(s), 1);
  };
  d.api = {
    doc: (p) => ({
      get: async () => (await nap(3), d.fail ? Promise.reject(new Error("no connection")) : snap(p)),
      set: (v) => write(p, v),
      delete: () => write(p, null),
      onSnapshot: listen(p, () => snap(p)),
      acquire: async ({ holder, ttlMs }) => {
        await nap(2);
        if (d.fail) throw new Error("no connection");
        const now = leases.get(p);
        if (now && now.holder !== holder && now.until > Date.now()) return { acquired: false };
        leases.set(p, { holder, until: Date.now() + Math.min(ttlMs, 60) });
        return { acquired: true };
      },
    }),
    collection: (c) => ({ get: async () => (await nap(3), d.fail ? Promise.reject(new Error("no connection")) : coll(c)), onSnapshot: listen(c, () => coll(c)) }),
  };
  return d;
}

/** One window of the app: the real rules.js, util.js and store.js. */
async function openWindow(db, wait = 25) {
  const el = () => ({ hidden: true, dataset: {}, replaceChildren() {}, append() {}, addEventListener() {}, setAttribute() {} });
  const window = { claude: { use: async (n) => (n === "db" ? db.api : null) } };
  const ctx = vm.createContext({ window, document: { getElementById: () => null, createElement: el, createElementNS: el, createTextNode: (t) => t }, console, setTimeout, clearTimeout, structuredClone, Intl, Date, Promise, Map, Set, Error, Math, JSON });
  window.window = window;
  for (const f of ["rules.js", "util.js", "store.js"]) {
    vm.runInContext(fs.readFileSync(path.join(APP, "js", f), "utf8"), ctx, { filename: f });
    if (f === "rules.js") window.PFRules = vm.runInContext("PFRules", ctx);
  }
  const PF = window.PF;
  PF.today = () => "2026-12-23";
  PF.changed = () => PF.changeCount++;
  PF.toasts = [];
  PF.toast = (t) => PF.toasts.push(t);
  await PF.openStore();
  if (wait) await nap(wait);
  return PF;
}
const plain = (x) => JSON.parse(JSON.stringify(x));
const under = (db, c) => Object.keys(db.docs).filter((p) => p.startsWith(c + "/")).sort();

test("a reminder made before the list has loaded does not replace a stored one", async () => {
  const db = database({ "reminders/T1": { id: "T1", title: "Stored" } });
  db.silent.add("reminders");
  const w = await openWindow(db, 0);
  const made = await w.addReminder({ title: "New" });
  assert.equal(made.id, "T2");
  assert.equal(db.docs["reminders/T1"].title, "Stored");
});

test("a change made before the list has loaded is laid over what is stored, not over nothing", async () => {
  const db = database({ "settings/main": { theme: "dark", morning: "07:00" } });
  db.silent.add("settings");
  const w = await openWindow(db);
  await w.setSetting({ notify: false });
  assert.deepEqual(plain(db.docs["settings/main"]), { theme: "dark", morning: "07:00", notify: false });
});

test("two windows at once: both reminders and both build requests are kept, with their own numbers", async () => {
  const db = database();
  const [a, b] = [await openWindow(db), await openWindow(db)];
  await Promise.all([a.addReminder({ title: "A" }), b.addReminder({ title: "B" })]);
  assert.deepEqual(under(db, "reminders").map((p) => db.docs[p].title).sort(), ["A", "B"]);
  await Promise.all([a.addChange({ title: "A" }), b.addChange({ title: "B" })]);
  assert.deepEqual(under(db, "changes"), ["changes/B1", "changes/B2"]);
});

test("a build request never takes the number of one Claude suggested, even when that list has not loaded", async () => {
  const db = database({ "builds/B1": { id: "B1", status: "Verified", request: { title: "x" } } });
  db.silent.add("builds");
  const w = await openWindow(db);
  assert.equal((await w.addChange({ title: "Mine" })).id, "B2");
});

test("the number of a deleted reminder is not used again", async () => {
  const db = database();
  const w = await openWindow(db);
  await w.addReminder({ title: "One" });
  await w.dropReminder("T1");
  assert.equal((await w.addReminder({ title: "Two" })).id, "T2");
  assert.deepEqual(plain(w.view().items.filter((i) => i.source === "reminder").map((i) => i.id)), ["T2"]);
});

test("notes from two windows add up, and undoing one leaves the other", async () => {
  const db = database();
  const [a, b] = [await openWindow(db), await openWindow(db)];
  const first = a.addNote("D1", "from A");
  await Promise.all([first, b.addNote("D1", "from B")]);
  await nap(70);
  assert.equal(a.notesOf("D1").length, 2);
  await first.undo();
  await nap(70);
  assert.deepEqual(plain(b.notesOf("D1").map((n) => n.text)), ["from B"]);
});

test("changes to one thing from two windows are laid over each other", async () => {
  const db = database({ "reminders/T1": { id: "T1", title: "Old", due: "2026-12-24" } });
  const [a, b] = [await openWindow(db), await openWindow(db)];
  await Promise.all([a.changeReminder("T1", { title: "New" }), b.changeReminder("T1", { due: "2026-12-30" })]);
  assert.deepEqual(plain(db.docs["reminders/T1"]), { id: "T1", title: "New", due: "2026-12-30" });
});

test("undo after a later edit puts back only its own change", async () => {
  const db = database({ "reminders/T1": { id: "T1", title: "Old", due: "2026-12-24" } });
  const w = await openWindow(db);
  const first = w.changeReminder("T1", { title: "New" });
  await first;
  await w.changeReminder("T1", { due: "2026-12-30" });
  await first.undo();
  assert.deepEqual(plain(db.docs["reminders/T1"]), { id: "T1", title: "Old", due: "2026-12-30" });
});

test("a save that fails is taken back, said, and stays listed until it is tried again", async () => {
  const db = database({ "reminders/T1": { id: "T1", title: "Old" } });
  const w = await openWindow(db);
  db.fail = true;
  const done = w.changeReminder("T1", { title: "New" });
  assert.equal(w.store.mine.reminders.get("T1").title, "New", "shown at once");
  assert.equal(await done, false);
  assert.equal(w.store.mine.reminders.get("T1").title, "Old", "taken back");
  assert.equal(w.store.failed.size, 1);
  await assert.rejects(w.addReminder({ title: "x" }));
  assert.equal(under(db, "reminders").length, 1);
  db.fail = false;
  await w.changeReminder("T2", { title: "other" }); // another save does not hide the failed one
  assert.equal(w.store.failed.size, 1);
  await w.retryFailed();
  assert.equal(w.store.failed.size, 0);
  assert.equal(db.docs["reminders/T1"].title, "New");
});

test("nothing is called saved before it is", async () => {
  const db = database();
  const w = await openWindow(db);
  db.fail = true;
  await w.say(w.addNote("D1", "x"), "Note saved.");
  await nap(1);
  assert.ok(!w.toasts.includes("Note saved."));
});

test("an answer keeps what was on the screen, and answers not read are not counted as silence", async () => {
  const item = { id: "D1", kind: "D", title: "Pay?", cost: "5 USD", severity: "High" };
  const db = database({ "waiting/D1": item });
  const w = await openWindow(db);
  await w.answer(w.view().byId.get("D1"), "yes");
  await nap(70);
  assert.equal(w.view().c.waiting.value, 0);
  await db.api.doc("waiting/D1").set({ ...item, cost: "500 USD" });
  await nap(70);
  assert.equal(w.view().c.waiting.value, 1, "the cost changed, so the yes no longer covers it");
  db.silent.add("answers");
  const late = await openWindow(db);
  assert.equal(late.view().c.waiting.value, null);
});

test("taking an answer back is written in the feed as a correction", async () => {
  const db = database({ "waiting/D1": { id: "D1", kind: "D", title: "x" } });
  const w = await openWindow(db);
  await w.answer(w.view().byId.get("D1"), "yes");
  await w.unanswer("D1");
  await nap(70);
  assert.deepEqual(under(db, "activity").map((p) => db.docs[p].kind).sort(), ["corrected", "received"]);
});

test("the store refuses to write anything but Anthony's own collections", async () => {
  const db = database();
  const w = await openWindow(db);
  for (const c of ["record", "waiting", "builds", "reports", "activity"]) assert.throws(() => w.put(c, "x", { a: 1 }), /only to its own collections/, c);
  await w.addReminder({ title: "x" });
  await w.addNote("D1", "x");
  assert.ok(db.writes.every((p) => /^(reminders|notes|activity)\//.test(p)), db.writes.join());
});

test("the archive is read beside the GitHub record, and its absence is not a zero", async () => {
  const gh = { prs: [{ n: 1, state: "open" }], runs: [], through: "2026-12-23", archive: { prs: 1 } };
  const db = database({ "record/github": gh });
  const w = await openWindow(db);
  assert.equal(w.github(), null);
  assert.equal(w.view().c.prsOpen.value, null);
  db.docs["record/archive"] = { prs: [{ n: 1, state: "archived" }], runs: [] };
  const again = await openWindow(db);
  assert.equal(again.github().prs.length, 2);
  assert.equal(again.view().c.prsOpen.value, 1);
});

test("a moment late in the day is dated in Las Vegas, not a day ahead", () => {
  const w = { document: { addEventListener() {}, documentElement: {} }, addEventListener() {}, console, Intl, Date, setTimeout };
  w.window = w;
  vm.createContext(w);
  for (const f of ["rules.js", "util.js"]) vm.runInContext(fs.readFileSync(path.join(APP, "js", f), "utf8"), w);
  w.PF.now = () => new Date("2026-12-24T02:00:00Z");
  assert.equal(w.PF.date("2026-12-24T01:42:00Z"), "December 23");
  assert.equal(w.PF.date("2026-12-23"), "December 23", "a plain day stays itself");
  assert.equal(w.PF.weekday("2026-12-24T01:42:00Z"), "Wednesday");
  assert.equal(w.PF.date(undefined), "");
});
