// Test harness only: a stand-in for the database Claude gives a published page, so the app can be opened and
// every control pressed in a real browser on this Mac. The documents come from the test server (/__data/db.json),
// which reads a folder outside the repository. Writes are kept in this tab's localStorage.
//   ?fail=1        every save is refused, to test what a failed save looks like
//   ?slow=1        the database answers after 12 seconds, to test the slow-loading state
//   ?nodb=1        no database at all, to test the error state
//   ?empty=1       an empty database, to test the empty states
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
