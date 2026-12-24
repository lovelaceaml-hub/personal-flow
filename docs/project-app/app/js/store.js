// The app's private database: what it reads and what it writes.
//
// Two kinds of collections, and each has exactly one writer:
//   THE RECORD, written by Claude runs and only read here:
//     record/*    the register, GitHub, the product's dates, the jobs, the Studio map and pictures, the plan
//     waiting/*   everything that needs their yes, answer or a step (D, Q, R, S), one document per number
//     builds/*    what a building thread last said about a build request
//     reports/*   the daily and weekly reports
//   ANTHONY'S OWN THINGS, written only here, never by a run and never by an update of the page:
//     answers, notes, reminders, views, settings, quiet, holds, changes, versions, drafts, usage
//   activity/*    one line per thing done, received, changed or corrected. Runs and the app both add lines;
//                 nobody rewrites one.
// Nothing here reads or writes the real project. Changes to it go through a build request and a pull request.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules;

  const RECORD = ["register", "github", "archive", "product", "jobs", "studio", "previews", "plan", "measures", "meta"];
  const LISTS = ["waiting", "builds", "reports", "activity"];
  const MINE = ["answers", "notes", "reminders", "views", "settings", "quiet", "holds", "changes", "versions", "drafts", "usage"];
  PF.MINE = MINE;

  const record = {}; // name -> the document, or null when it does not exist
  const lists = Object.fromEntries(LISTS.map((n) => [n, null])); // name -> Map(id -> doc), null until heard
  const kept = Object.fromEntries(MINE.map((n) => [n, new Map()])); // what the account holds, as last heard
  const mine = Object.fromEntries(MINE.map((n) => [n, new Map()])); // the same with their unsaved edits laid over
  const edits = new Map(); // path -> their edits still on their way, oldest first
  const heardMine = new Set();
  // how each source stands: "loading", "ready", "missing" (read, nothing there), "slow" or "error"
  const status = Object.fromEntries([...RECORD.map((n) => "record/" + n), ...LISTS, ...MINE].map((n) => [n, "loading"]));
  PF.store = { record, lists, mine, status, errors: {}, saving: { state: "idle", error: "" }, where: "starting" };

  let db = null,
    opened,
    isOpen = false;
  const whenOpen = new Promise((r) => (opened = r));
  // several changes together make one redraw, 30 ms after the first of them: later ones never put it off
  let due = false;
  const changed = () => {
    if (due) return;
    due = true;
    setTimeout(() => ((due = false), PF.changed && PF.changed()), 30);
  };

  function show(coll, id) {
    let v = kept[coll].get(id);
    for (const e of edits.get(`${coll}/${id}`) || []) {
      if (!e.sent) e.before = v;
      v = e.change(v);
    }
    if (v) mine[coll].set(id, v);
    else mine[coll].delete(id);
  }
  function heard(coll, all) {
    kept[coll] = all;
    mine[coll] = new Map(all);
    PF.store.mine[coll] = mine[coll];
    heardMine.add(coll);
    status[coll] = "ready";
    for (const path of edits.keys()) if (path.startsWith(coll + "/")) show(coll, path.slice(coll.length + 1));
  }

  /** Open the database and start listening. With no database nothing is shown as if it were there:
      every source reads "error" and the screens say what did not load. */
  PF.openStore = async function () {
    const use = window.claude && window.claude.use;
    try {
      if (use) {
        let timer;
        db = await Promise.race([use("db"), new Promise((r) => (timer = setTimeout(() => r(null), 60000)))]);
        clearTimeout(timer);
      }
    } catch (e) {
      db = null;
    }
    isOpen = true;
    opened();
    if (!db) {
      PF.store.where = "none";
      for (const k of Object.keys(status)) status[k] = "error";
      PF.store.errors.all = use
        ? "The app's database did not answer. Check that you are signed in to Claude, then reload."
        : "This page is open outside Claude, so its database is not here. Open it from Claude.";
      changed();
      return;
    }
    PF.store.where = "account";
    const watch = (key, start) => {
      const timer = setTimeout(() => {
        if (status[key] === "loading") {
          status[key] = "slow";
          changed();
        }
      }, 10000);
      const fail = (err) => {
        clearTimeout(timer);
        status[key] = "error";
        PF.store.errors[key] = (err && err.message) || "no connection";
        changed();
      };
      try {
        start(() => clearTimeout(timer), fail);
      } catch (err) {
        fail(err);
      }
    };
    for (const name of RECORD)
      watch("record/" + name, (ok, fail) =>
        db.doc("record/" + name).onSnapshot((snap) => {
          ok();
          record[name] = snap.exists ? structuredClone(snap.data()) : null;
          status["record/" + name] = snap.exists ? "ready" : "missing";
          delete PF.store.errors["record/" + name];
          changed();
        }, fail),
      );
    for (const name of LISTS)
      watch(name, (ok, fail) =>
        db.collection(name).onSnapshot((snap) => {
          ok();
          lists[name] = new Map(snap.docs.map((d) => [d.id, structuredClone(d.data())]));
          status[name] = "ready";
          delete PF.store.errors[name];
          changed();
        }, fail),
      );
    for (const name of MINE)
      watch(name, (ok, fail) =>
        db.collection(name).onSnapshot((snap) => {
          ok();
          heard(name, new Map(snap.docs.map((d) => [d.id, structuredClone(d.data())])));
          delete PF.store.errors[name];
          changed();
        }, fail),
      );
  };
  PF.hasDb = () => !!db;

  // ------------------------------------------------------------------ their edits: shown at once, saved safely, undoable
  // The database has no transactions: the last write wins. So a save takes a short lease on its document, reads what
  // is stored now, lays the change over that, and writes. Two windows or devices then add up instead of overwriting.
  const TAB = PF.id();
  const LEASE = 5000;
  const nap = (ms) => new Promise((r) => setTimeout(r, ms));
  /** The answer of a database call, or a failure after 15 seconds of silence. */
  const inTime = (p) =>
    new Promise((yes, no) => {
      const timer = setTimeout(() => no(new Error("the database did not answer")), 15000);
      p.then(yes, no).finally(() => clearTimeout(timer));
    });
  async function lease(name) {
    const ref = db.doc("locks/" + name.replace(/[^\w.-]/g, "-"));
    if (!ref.acquire) return; // a view without leases still reads fresh before it writes
    for (let i = 0; i < 12; i++) {
      const got = await inTime(ref.acquire({ holder: TAB, ttlMs: LEASE }));
      if (got.acquired) return;
      await nap(400 + Math.random() * 300);
    }
    throw new Error("another window is saving the same thing");
  }
  async function readNow(path) {
    const snap = await inTime(db.doc(path).get());
    if (snap.metadata && snap.metadata.fromCache) throw new Error("the database could not be reached");
    return snap.exists ? structuredClone(snap.data()) : null;
  }

  function putBack(now, was, did) {
    if (was === did) return now;
    if (!now || !did) return was;
    const o = { ...now },
      same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
    for (const k of Object.keys({ ...was, ...did }))
      if (!same(was && was[k], did[k])) {
        if (was && k in was) o[k] = was[k];
        else delete o[k];
      }
    return Object.keys(o).length ? o : null;
  }

  // Saves that failed. They stay on screen, with a way to try again, until they are saved or let go.
  const failed = (PF.store.failed = new Map());
  PF.retryFailed = () => {
    const again = [...failed.values()];
    failed.clear();
    changed();
    return Promise.all(again.map((f) => f.again()));
  };
  PF.letGoFailed = () => (failed.clear(), changed());

  /** Change one of their things. change: what is stored now -> what it should be, or null to delete it.
      It shows at once. If the save fails, only this edit is taken back, and it stays listed as not saved.
      The promise it returns gives true or false and has undo(), which puts back only what this edit changed. */
  PF.edit = function (coll, id, change, opts) {
    if (!MINE.includes(coll)) throw new Error("The app writes only to its own collections, not to " + coll);
    const quiet = opts && opts.quiet; // counting use is not worth a message
    const path = `${coll}/${id}`,
      line = edits.get(path) || [],
      e = { change };
    const save = async () => {
      let ok = true;
      try {
        if (!db) throw new Error("the database is not connected");
        if (!quiet) {
          PF.store.saving = { state: "saving", error: "" };
          changed();
        }
        await lease(coll + "-" + id);
        e.before = (await readNow(path)) || undefined;
        e.sent = true;
        const value = (e.after = change(e.before));
        if (value) await inTime(db.doc(path).set(structuredClone(value)));
        else if (e.before) await inTime(db.doc(path).delete());
        if (value) kept[coll].set(id, value);
        else kept[coll].delete(id);
        failed.delete(path);
        if (!quiet) PF.store.saving = { state: "saved", error: "", at: Date.now() };
      } catch (err) {
        ok = false;
        e.after = e.before; // nothing changed, so there is nothing to undo
        if (!quiet) {
          const why = (err && err.message) || "no connection";
          failed.set(path, { why, again: () => PF.edit(coll, id, change) });
          PF.store.saving = { state: "error", error: "That did not save: " + why + "." };
        }
      }
      line.splice(line.indexOf(e), 1);
      if (!line.length) edits.delete(path);
      show(coll, id);
      changed();
      return ok;
    };
    const after = line.length ? line[line.length - 1].done : whenOpen;
    line.push(e);
    edits.set(path, line);
    show(coll, id);
    changed();
    e.done = after.then(save);
    return Object.assign(e.done, { undo: () => PF.edit(coll, id, (now) => putBack(now, e.before, e.after)) });
  };
  PF.put = (coll, id, value) => PF.edit(coll, id, () => value);
  PF.pending = () => edits.size;

  /** Make a new numbered thing (T for reminders, B for build requests). The number is taken under a lease from what
      is stored at that moment in every collection that uses the letter, so two windows cannot take the same one, and
      a deleted or cancelled one keeps its number. Rejects when it could not be saved: nothing is shown as made. */
  async function numbered(letter, coll, others, build) {
    await whenOpen;
    if (!db) throw new Error("the database is not connected");
    await lease("number-" + letter);
    const ids = [];
    for (const name of [coll, ...others]) {
      const snap = await inTime(db.collection(name).get());
      if (snap.metadata && snap.metadata.fromCache) throw new Error("the database could not be reached");
      ids.push(...snap.docs.map((d) => d.id));
    }
    const id = R.nextNumber(letter, [...ids, ...kept[coll].keys()]);
    const doc = build(id);
    await inTime(db.doc(`${coll}/${id}`).set(structuredClone(doc)));
    kept[coll].set(id, doc);
    show(coll, id);
    PF.store.saving = { state: "saved", error: "", at: Date.now() };
    changed();
    return doc;
  }
  PF.failWords = (err) => "That did not save: " + ((err && err.message) || "no connection") + ". What you typed is still here.";

  /** Add one line to Activity. Lines are only ever added. */
  PF.log = async function (kind, what, ref) {
    if (!db) return;
    const at = new Date().toISOString();
    const id = "app-" + at.replace(/[-:.TZ]/g, "").slice(0, 14) + "-" + Math.random().toString(36).slice(2, 6);
    try {
      await db.doc("activity/" + id).set({ id, at, who: "Anthony", kind, what: String(what).slice(0, 300), ref: ref || "" });
    } catch (e) {
      /* the answer itself is saved; only its line in the feed is missing */
    }
  };

  // ------------------------------------------------------------------ what the rules read
  const list = (name) => (lists[name] ? [...lists[name].values()] : null);
  const asObj = (map) => Object.fromEntries(map);
  /** The GitHub record, with the archive's beside it when there is one. */
  PF.github = () => R.withArchive(record.github, record.archive);
  /** The data the rules count from. A source that did not load is null, so its counts read "Not counted". */
  PF.data = function () {
    const reg = record.register,
      product = record.product;
    return {
      register: reg ? reg.items : null,
      waiting: list("waiting"),
      answers: heardMine.has("answers") ? asObj(mine.answers) : null,
      changes: heardMine.has("changes") ? [...mine.changes.values()] : null,
      builds: lists.builds ? asObj(lists.builds) : null,
      reminders: heardMine.has("reminders") ? [...mine.reminders.values()] : null,
      holds: heardMine.has("holds") ? asObj(mine.holds) : null,
      github: PF.github(),
      dates: product ? product.dates : null,
      through: {
        register: reg && reg.through,
        dates: product && product.through,
        waiting: (record.meta && record.meta.waitingThrough) || PF.today(),
        github: record.github && record.github.through,
        changes: PF.today(),
        reminders: PF.today(),
      },
    };
  };
  let cache = null,
    cacheKey = "";
  /** Counts, items, the waiting list and the watch list, worked out once per change. */
  PF.view = function () {
    const key = PF.today() + "|" + PF.changeCount;
    if (!cache || cacheKey !== key) {
      cache = R.counts(PF.data(), PF.today(), asObj(mine.quiet));
      cache.today = R.today(PF.data(), cache.items, PF.today(), asObj(mine.quiet));
      cache.byId = new Map(cache.items.map((i) => [i.id, i]));
      cacheKey = key;
    }
    return cache;
  };
  PF.changeCount = 0;

  // ------------------------------------------------------------------ settings
  const DEFAULTS = { theme: "auto", notify: true, morning: "08:30", dense: true, shortcut: true };
  PF.settings = () => ({ ...DEFAULTS, ...(mine.settings.get("main") || {}) });
  PF.setSetting = (patch) => PF.edit("settings", "main", (s) => ({ ...(s || {}), ...patch }));

  // ------------------------------------------------------------------ their words on an item
  const stamp = () => new Date().toISOString();
  /** Save their answer to a waiting item. Only this function writes an answer, and only from their own press or typing.
      It keeps exactly what was on the screen, so the answer covers that and nothing changed later. */
  PF.answer = function (item, value, text) {
    const raw = item.raw;
    const doc = { id: item.id, value, text: text || "", at: stamp(), by: "anthony", title: item.title, shown: R.shownOf(raw) };
    if (raw.build) doc.forTip = raw.tip || "";
    const done = PF.put("answers", item.id, doc);
    const said = value === "text" ? `"${(text || "").slice(0, 120)}"` : value;
    done.then((ok) => ok && PF.log("received", `You answered ${item.id}: ${said}`, item.id));
    return Object.assign(done, { undo: () => PF.unanswer(item.id) });
  };
  PF.unanswer = function (id) {
    const done = PF.put("answers", id, null);
    done.then((ok) => ok && PF.log("corrected", `You took back your answer to ${id}`, id));
    return done;
  };
  // one document per note, so notes from two devices add up and none is ever pushed out
  PF.addNote = (item, text) => {
    const id = `${item}~${PF.id()}`;
    return PF.put("notes", id, { id, item, at: stamp(), text });
  };
  PF.dropNote = (id) => PF.put("notes", id, null);
  PF.notesOf = (item) => [...mine.notes.values()].filter((n) => n.item === item).sort((a, b) => b.at.localeCompare(a.at));
  PF.hold = (id, words) => PF.put("holds", id, { id, words, at: stamp() });
  PF.unhold = (id) => PF.put("holds", id, null);
  PF.sleep = (id, until) => PF.put("quiet", id, { id, until, at: stamp() });
  PF.wake = (id) => PF.put("quiet", id, null);

  // ---- reminders, follow-ups and trackers they set up themself
  PF.addReminder = (r) => numbered("T", "reminders", [], (id) => ({ title: "Reminder", kind: "reminder", due: PF.today(), ...r, id, created: stamp() }));
  PF.changeReminder = (id, patch) => PF.edit("reminders", id, (r) => r && { ...r, ...patch });
  /** A deleted reminder leaves every list. Its document stays, so its number is never used again. */
  PF.dropReminder = (id) => PF.changeReminder(id, { deleted: true, deletedAt: stamp() });
  /** Finish a reminder. One that repeats moves to its next day instead. */
  PF.finishReminder = function (id) {
    const r = mine.reminders.get(id);
    if (!r) return;
    if (r.repeat) {
      const due = R.nextDue(r.due, r.repeat, PF.today());
      return PF.say(PF.changeReminder(id, { due }), `Done. It comes back ${PF.date(due)}.`);
    }
    return PF.say(PF.changeReminder(id, { done: true, doneAt: stamp() }), "Done.");
  };

  // ---- build requests: a change they marked, with the before, the after and what it touches
  PF.addChange = async function (c) {
    const doc = await numbered("B", "changes", ["builds"], (id) => ({ from: "studio", needs: "code", ...c, id, created: stamp() }));
    PF.log("changed", `You asked for build request ${doc.id}: ${doc.title}`, doc.id);
    return doc;
  };
  PF.cancelChange = (id) => PF.edit("changes", id, (c) => c && { ...c, cancelled: true, cancelledAt: stamp() });

  // ---- drafts: one document each, for the same reason as notes
  PF.drafts = () => [...mine.drafts.values()].sort((a, b) => a.at.localeCompare(b.at));
  PF.setDrafts = function (list) {
    const want = new Map(list.map((d) => [d.id, d])),
      was = PF.drafts();
    const done = Promise.all([...was.filter((d) => !want.has(d.id)).map((d) => PF.put("drafts", d.id, null)), ...list.filter((d) => !was.some((w) => w.id === d.id)).map((d) => PF.put("drafts", d.id, d))]);
    return Object.assign(done.then((r) => r.every(Boolean)), { undo: () => PF.setDrafts(was) });
  };

  /** Say that something is saved only once it is. While it is on its way nothing is claimed; if it fails, the strip
      at the top says so and stays. */
  PF.say = function (done, text) {
    done.then((ok) => (ok ? PF.toast(text, done.undo) : PF.toast("That did not save. Nothing was changed.", null, "bad")));
    return done;
  };

  // ---- how they used the app, by day and window, for the improve run. Counts only.
  const used = { screens: {}, actions: {} };
  const sendUsage = PF.debounce(() => {
    if (!db) return;
    const day = PF.today(),
      add = { screens: { ...used.screens }, actions: { ...used.actions } };
    used.screens = {};
    used.actions = {};
    const id = `${day}~${TAB}`;
    PF.edit("usage", id, (u) => {
      const out = { id, day, screens: { ...((u && u.screens) || {}) }, actions: { ...((u && u.actions) || {}) } };
      for (const k in add.screens) out.screens[k] = (out.screens[k] || 0) + add.screens[k];
      for (const k in add.actions) out.actions[k] = (out.actions[k] || 0) + add.actions[k];
      return out;
    }, { quiet: true });
  }, 20000);
  PF.used = function (kind, name) {
    const bag = kind === "screen" ? used.screens : used.actions;
    bag[name] = (bag[name] || 0) + 1;
    sendUsage();
  };

  PF.storeReady = () => isOpen;
  PF.sourceState = (key) => status[key] || "loading";
})();
