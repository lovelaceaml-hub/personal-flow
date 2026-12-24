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

  const RECORD = ["register", "github", "product", "jobs", "studio", "previews", "plan", "measures", "meta"];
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
  const changed = PF.debounce(() => PF.changed && PF.changed(), 40);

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
      db = use ? await Promise.race([use("db"), new Promise((r) => setTimeout(() => r(null), 60000))]) : null;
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

  // ------------------------------------------------------------------ their edits: shown at once, saved in order, undoable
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
  /** Change one of their things. change: what is there now -> what it should be, or null to delete it.
      It shows at once. If the save fails, only this edit is taken back and they are told.
      The promise it returns has undo(), which puts back only what this edit changed. */
  PF.edit = function (coll, id, change) {
    if (!MINE.includes(coll)) throw new Error("The app writes only to its own collections, not to " + coll);
    const path = `${coll}/${id}`,
      line = edits.get(path) || [],
      e = { change };
    const save = async () => {
      let ok = true;
      try {
        if (!db) throw new Error("the database is not connected");
        if (!heardMine.has(coll)) {
          const snap = await db.doc(path).get();
          if (!heardMine.has(coll)) {
            if (snap.exists) kept[coll].set(id, structuredClone(snap.data()));
            else kept[coll].delete(id);
          }
        }
        e.before = kept[coll].get(id);
        e.sent = true;
        const value = (e.after = change(e.before));
        PF.store.saving.state = "saving";
        changed();
        if (value) await db.doc(path).set(structuredClone(value));
        else await db.doc(path).delete();
        if (value) kept[coll].set(id, value);
        else kept[coll].delete(id);
        PF.store.saving = { state: "saved", error: "", at: Date.now() };
      } catch (err) {
        ok = false;
        e.after = e.before; // nothing changed, so there is nothing to undo
        PF.store.saving = { state: "error", error: "That did not save: " + ((err && err.message) || "no connection") + "." };
        PF.toast("That did not save. Nothing was changed. Check the connection and try again.", null, "bad");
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

  /** Add one line to Activity. Lines are only ever added. */
  PF.log = async function (kind, what, ref) {
    if (!db) return;
    const at = new Date().toISOString();
    const id = at.replace(/[-:.TZ]/g, "").slice(0, 14) + "-" + Math.random().toString(36).slice(2, 6);
    try {
      await db.doc("activity/" + id).set({ at, who: "Anthony", kind, what: String(what).slice(0, 300), ref: ref || "" });
    } catch (e) {
      /* the answer itself is saved; only its line in the feed is missing */
    }
  };

  // ------------------------------------------------------------------ what the rules read
  const list = (name) => (lists[name] ? [...lists[name].values()] : null);
  const asObj = (map) => Object.fromEntries(map);
  /** The data the rules count from. A source that did not load is null, so its counts read "Not counted". */
  PF.data = function () {
    const reg = record.register,
      product = record.product;
    return {
      register: reg ? reg.items : null,
      waiting: list("waiting"),
      answers: asObj(mine.answers),
      changes: heardMine.has("changes") ? [...mine.changes.values()] : null,
      builds: lists.builds ? asObj(lists.builds) : {},
      reminders: heardMine.has("reminders") ? [...mine.reminders.values()] : null,
      holds: asObj(mine.holds),
      github: record.github || null,
      dates: product ? product.dates : null,
      through: {
        register: reg && reg.through,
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

  /** The newest day any part of the record runs through, for "check against the later source". */
  PF.latestThrough = function () {
    let best = null;
    for (const name of RECORD) {
      const t = record[name] && record[name].through;
      if (t && (!best || t > best)) best = t;
    }
    return best;
  };

  // ------------------------------------------------------------------ settings
  const DEFAULTS = { theme: "auto", notify: true, morning: "08:30", dense: true, shortcut: true };
  PF.settings = () => ({ ...DEFAULTS, ...(mine.settings.get("main") || {}) });
  PF.setSetting = (patch) => PF.edit("settings", "main", (s) => ({ ...(s || {}), ...patch }));

  // ------------------------------------------------------------------ their words on an item
  const stamp = () => new Date().toISOString();
  /** Save their answer to a waiting item. Only this function writes an answer, and only from their own press or typing. */
  PF.answer = function (item, value, text, extra) {
    const doc = { id: item.id, value, text: text || "", at: stamp(), by: "anthony", title: item.title, ...(extra || {}) };
    const done = PF.put("answers", item.id, doc);
    const said = value === "text" ? `"${(text || "").slice(0, 120)}"` : value;
    done.then((ok) => ok && PF.log("received", `You answered ${item.id}: ${said}`, item.id));
    return done;
  };
  PF.unanswer = (id) => PF.put("answers", id, null);
  PF.addNote = (id, text) =>
    PF.edit("notes", id, (n) => ({ id, notes: [{ at: stamp(), text }, ...((n && n.notes) || [])].slice(0, 200) }));
  PF.dropNote = (id, at) =>
    PF.edit("notes", id, (n) => {
      const notes = ((n && n.notes) || []).filter((x) => x.at !== at);
      return notes.length ? { id, notes } : null;
    });
  PF.notesOf = (id) => (mine.notes.get(id) || {}).notes || [];
  PF.hold = (id, words) => PF.put("holds", id, { id, words, at: stamp() });
  PF.unhold = (id) => PF.put("holds", id, null);
  PF.sleep = (id, until) => PF.put("quiet", id, { id, until, at: stamp() });
  PF.wake = (id) => PF.put("quiet", id, null);

  // ---- reminders, follow-ups and trackers they set up themself
  PF.addReminder = function (r) {
    const id = R.nextNumber("T", [...kept.reminders.keys(), ...mine.reminders.keys()]);
    const doc = { id, title: "Reminder", kind: "reminder", due: PF.today(), created: stamp(), ...r };
    PF.put("reminders", id, doc);
    return doc;
  };
  PF.changeReminder = (id, patch) => PF.edit("reminders", id, (r) => r && { ...r, ...patch });
  const STEP = { day: 1, week: 7, "two weeks": 14, month: 30 };
  /** Finish a reminder. One that repeats moves to its next day instead. */
  PF.finishReminder = function (id) {
    const r = mine.reminders.get(id);
    if (!r) return;
    if (r.repeat && STEP[r.repeat]) {
      let due = r.due;
      do due = R.addDays(due, STEP[r.repeat]);
      while (due <= PF.today());
      PF.toast(`Done. It comes back ${PF.date(due)}.`, PF.changeReminder(id, { due }).undo);
      return;
    }
    PF.toast("Done.", PF.changeReminder(id, { done: true, doneAt: stamp() }).undo);
  };

  // ---- build requests: a change they marked, with the before, the after and what it touches
  PF.addChange = function (c) {
    const id = R.nextNumber("B", [...kept.changes.keys(), ...mine.changes.keys(), ...(lists.builds ? lists.builds.keys() : [])]);
    const doc = { id, created: stamp(), from: "studio", needs: "code", ...c };
    const done = PF.put("changes", id, doc);
    done.then((ok) => ok && PF.log("changed", `You asked for build request ${id}: ${doc.title}`, id));
    return Object.assign(done, { doc });
  };
  PF.cancelChange = (id) => PF.edit("changes", id, (c) => c && { ...c, cancelled: true, cancelledAt: stamp() });

  // ---- how they used the app, by day, for the twice-weekly improve run. Counts only.
  const used = { day: "", screens: {}, actions: {} };
  const sendUsage = PF.debounce(() => {
    if (!db || !used.day) return;
    const day = used.day,
      add = { screens: { ...used.screens }, actions: { ...used.actions } };
    used.screens = {};
    used.actions = {};
    PF.edit("usage", day, (u) => {
      const out = { day, screens: { ...((u && u.screens) || {}) }, actions: { ...((u && u.actions) || {}) } };
      for (const k in add.screens) out.screens[k] = (out.screens[k] || 0) + add.screens[k];
      for (const k in add.actions) out.actions[k] = (out.actions[k] || 0) + add.actions[k];
      return out;
    });
  }, 20000);
  PF.used = function (kind, name) {
    used.day = PF.today();
    const bag = kind === "screen" ? used.screens : used.actions;
    bag[name] = (bag[name] || 0) + 1;
    sendUsage();
  };

  PF.storeReady = () => isOpen;
  PF.sourceState = (key) => status[key] || "loading";
})();
