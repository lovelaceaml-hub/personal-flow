// Test harness only: a stand-in for the database Claude gives a published page, so the app can be opened and
// every control pressed in a real browser on this Mac. The documents come from the test server (/__data/db.json),
// which reads a folder outside the repository. Writes are kept in this tab's localStorage.
//   ?fail=1        every save is refused, to test what a failed save looks like
//   ?slow=1        the database answers after 12 seconds, to test the slow-loading state
//   ?nodb=1        no database at all, to test the error state
//   ?empty=1       an empty database, to test the empty states
//   ?mine=1        made-up things of Anthony's own: reminders, drafts, a version, a view, a hold, a note, an answer,
//                  a build request and a sleeping alert, so the buttons on those can be pressed too
//   ?reset=1       forget the writes kept in this tab
(function () {
  "use strict";
  const q = new URLSearchParams(location.search);
  const KEY = "pf-dev-writes";
  if (q.has("reset")) localStorage.removeItem(KEY);
  const writes = JSON.parse(localStorage.getItem(KEY) || "{}"); // path -> doc or null
  let docs = {};
  const subs = [];
  const loaded = (q.has("empty") ? Promise.resolve({}) : fetch("/__data/db.json").then((r) => (r.ok ? r.json() : {}))).then((d) => {
    docs = { ...d };
    if (q.has("mine")) {
      const at = new Date(Date.now() - 3600000).toISOString(),
        day = (n) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const edit = (id, text) => ({ id, at, from: "you", nodeName: "Home", app: "iphone", node: "iphone.place.Home", what: "rename", scope: "one", before: "Home", after: "Start", text, files: [] });
      const waits = Object.values(docs).filter((x) => x.kind === "D" && x.facts && !x.closed);
      Object.assign(docs, {
        "reminders/T1": { id: "T1", title: "Made-up reminder, late", kind: "reminder", due: day(-3), created: at },
        "reminders/T2": { id: "T2", title: "Made-up tracker", kind: "tracker", due: day(3), repeat: "month", created: at },
        "reminders/T3": { id: "T3", title: "Made-up follow-up, done", kind: "followup", due: day(-1), done: true, doneAt: at, created: at },
        "drafts/a": edit("a", "Made-up draft one"),
        "drafts/b": edit("b", "Made-up draft two"),
        "versions/v1": { id: "v1", name: "Made-up version", at, edits: [edit("a", "Made-up draft one"), edit("c", "Made-up draft three")] },
        "views/w1": { id: "w1", name: "Made-up view", screen: "work", filters: { q: "", show: "all", kind: "all", sort: "id", dir: 1 } },
        "changes/B2": { id: "B2", title: "Made-up build request", created: at, from: "studio", needs: "code", edits: [edit("a", "Made-up draft one")], affects: [] },
        "quiet/x": { id: "x", until: day(9), at },
      });
      if (waits[0]) docs["holds/" + waits[0].id] = { id: waits[0].id, words: "made-up reason", at };
      if (waits[1]) {
        docs["answers/" + waits[1].id] = { id: waits[1].id, value: "yes", text: "", at, by: "anthony", shown: window.PFRules ? window.PFRules.shownOf(waits[1]) : "" };
        docs["notes/" + waits[1].id + "~n1"] = { id: waits[1].id + "~n1", item: waits[1].id, at, text: "Made-up note" };
      }
      if (waits[2]) docs["answers/" + waits[2].id] = { id: waits[2].id, value: "no", text: "", at, by: "anthony", shown: "older words" };
      docs["quiet/defect-D-7"] = { id: "defect-D-7", until: day(9), at };
    }
    for (const [p, v] of Object.entries(writes)) if (v === null) delete docs[p]; else docs[p] = v;
  });
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const ready = loaded.then(() => wait(q.has("slow") ? 12000 : 30));
  const snapDoc = (path) => ({ metadata: { fromCache: false, hasPendingWrites: false }, exists: path in docs, id: path.split("/").pop(), data: () => Object.freeze(structuredClone(docs[path])) });
  const snapColl = (name) => ({ metadata: { fromCache: false }, docs: Object.keys(docs).filter((p) => p.startsWith(name + "/") && p.split("/").length === 2).sort().map(snapDoc) });
  const tell = (path) => subs.forEach((s) => (s.path === path || (s.coll && path.startsWith(s.coll + "/"))) && s.fire());
  const save = async (path, value) => {
    await wait(120);
    if (new URLSearchParams(location.search).has("fail") || window.__failSaves) throw new Error("the test harness refused this save");
    if (value === null) delete docs[path]; else docs[path] = structuredClone(value);
    writes[path] = value === null ? null : structuredClone(value);
    localStorage.setItem(KEY, JSON.stringify(writes));
    tell(path);
  };
  const db = {
    doc: (path) => ({
      get: () => ready.then(() => snapDoc(path)),
      acquire: async () => ({ acquired: true }), // one tab only here; tests/store.test.js tests two windows
      set: (v) => save(path, v),
      update: (v) => save(path, { ...(docs[path] || {}), ...v }),
      delete: () => save(path, null),
      onSnapshot(cb) { const s = { path, fire: () => cb(snapDoc(path)) }; subs.push(s); ready.then(s.fire); return () => subs.splice(subs.indexOf(s), 1); },
    }),
    collection: (name) => ({
      onSnapshot(cb) { const s = { coll: name, fire: () => cb(snapColl(name)) }; subs.push(s); ready.then(s.fire); return () => subs.splice(subs.indexOf(s), 1); },
      get: () => ready.then(() => snapColl(name)),
    }),
  };
  // Ask Claude in the harness answers with a fixed line that says what it is, so the chat can be pressed.
  const sample = async (input, o) => { await wait(200); const text = "[Test harness: Claude is not connected here. The published app asks the real one.]"; o && o.onText && o.onText({ text }); return { text, truncated: false }; };
  sample.json = async () => ({ proposals: [] });
  // ?hot=1 stands in for an update of the page: what the page hands over is given back to it after a reload
  const HOT = "pf-dev-hot";
  let hand = null;
  const hot = { data: JSON.parse(sessionStorage.getItem(HOT) || "null"), snapshot: (fn) => (hand = fn), ready: (cb) => setTimeout(() => cb(hot.data || {}), 0) };
  if (q.has("hot")) addEventListener("pagehide", () => hand && sessionStorage.setItem(HOT, JSON.stringify(hand())));
  window.claude = { ...(q.has("hot") ? { hot } : {}), use: async (name) => (q.has("nodb") ? null : name === "db" ? db : name === "sample" ? sample : null) };
  let first = null;
  loaded.then(() => (first = structuredClone(docs)));
  window.__dev = {
    docs: () => docs,
    writes,
    /** Put every document back as it was when the page opened. */
    reset() {
      for (const p of new Set([...Object.keys(docs), ...Object.keys(first)])) if (p in first) docs[p] = structuredClone(first[p]); else delete docs[p];
      for (const p of Object.keys(writes)) delete writes[p];
      localStorage.removeItem(KEY);
      subs.forEach((s) => s.fire());
    },
  };
})();
