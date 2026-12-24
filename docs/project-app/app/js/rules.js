// Every count, order, status word and yes-check of the app lives here, and nowhere else.
// The screens only show what these functions return, so a number is the same wherever it appears.
// Plain functions over plain data: the tests in ../../tests run this same file in Node.
(function (root) {
  "use strict";
  const R = {};

  // ------------------------------------------------------------------ days
  // A day is "YYYY-MM-DD" in Las Vegas time. Day numbers make "in 7 days" simple and exact.
  R.dayNum = (iso) => {
    if (typeof iso !== "string" || !/^\d{4}-\d{2}-\d{2}/.test(iso)) return null;
    return Math.round(Date.UTC(+iso.slice(0, 4), +iso.slice(5, 7) - 1, +iso.slice(8, 10)) / 86400000);
  };
  R.isoOf = (n) => new Date(n * 86400000).toISOString().slice(0, 10);
  R.addDays = (iso, n) => R.isoOf(R.dayNum(iso) + n);
  R.daysUntil = (iso, today) => (R.dayNum(iso) == null ? null : R.dayNum(iso) - R.dayNum(today));
  /** The Las Vegas day of a moment written as UTC ("2026-12-30T08:00:00Z" is midnight there, December 30). */
  R.localDay = (stamp, zone) => {
    if (!stamp) return null;
    if (/^\d{4}-\d{2}-\d{2}$/.test(stamp)) return stamp;
    const d = new Date(stamp);
    if (isNaN(d)) return null;
    return new Intl.DateTimeFormat("en-CA", { timeZone: zone || "America/Los_Angeles" }).format(d);
  };

  // ------------------------------------------------------------------ the nine status words
  R.STATUS = [
    "Identified",
    "Investigating",
    "Planned",
    "In progress",
    "Awaiting authorization",
    "Blocked",
    "Implemented",
    "Verified",
    "Closed",
  ];
  const OPEN = new Set(R.STATUS.slice(0, 6));
  R.isOpen = (word) => OPEN.has(word);
  R.isDone = (word) => word === "Implemented" || word === "Verified" || word === "Closed";

  // How the register's own words (docs/intelligence/register.jsonl) read in the nine words.
  // Made is Implemented. Only an entry that says it was checked afterwards reads Verified.
  const WORDS = {
    objective: { active: "In progress", met: "Verified", retired: "Closed" },
    initiative: {
      planned: "Planned",
      active: "In progress",
      "needs-anthony": "Awaiting authorization",
      paused: "Blocked",
      done: "Implemented",
      verified: "Verified",
      stopped: "Closed",
    },
    defect: {
      open: "Identified",
      investigating: "Investigating",
      "needs-anthony": "Awaiting authorization",
      fixed: "Implemented",
      verified: "Verified",
      "not-a-defect": "Closed",
    },
    assumption: { untested: "Identified", working: "Investigating", proved: "Closed", disproved: "Closed" },
    risk: { watching: "Identified", happened: "Closed", gone: "Closed" },
    decision: { decided: "Closed", replaced: "Closed" },
    opportunity: { proposed: "Identified", accepted: "Planned", rejected: "Closed" },
    question: { open: "Identified", answered: "Closed" },
    experiment: { running: "In progress", kept: "Closed", reversed: "Closed", inconclusive: "Closed" },
    lesson: { kept: "Closed", outdated: "Closed" },
    metric: { baseline: "Closed", measured: "Closed" },
  };
  /** The status word of a register entry, or null when its own word is not one this app knows.
      Null is shown as "Status not read", never guessed. */
  R.word = function (entry) {
    if (!entry) return null;
    for (const field of ["state", "status"]) if (R.STATUS.includes(entry[field])) return entry[field];
    const word = (WORDS[entry.type] || {})[entry.status];
    if (!word) return null;
    // "done" or "fixed" with a recorded check afterwards is Verified. Nothing else is.
    if (word === "Implemented" && entry.verified) return "Verified";
    return word;
  };

  const KIND = {
    objective: "Objective",
    initiative: "Work",
    defect: "Defect",
    assumption: "Assumption",
    risk: "Risk",
    decision: "Ruling",
    opportunity: "Idea",
    question: "Open question",
    experiment: "Experiment",
    lesson: "Lesson",
    metric: "Measurement",
    governance: "Finding",
  };
  R.kindWord = (type) => KIND[type] || "Item";
  // What "The work" lists from the register. Rulings, lessons, objectives and measurements are shown elsewhere.
  const WORK_TYPES = new Set(["initiative", "defect", "governance", "risk", "assumption", "question", "opportunity", "experiment"]);

  const ASK = { D: "Decide", Q: "Answer", R: "Do", S: "Suggestion" };
  R.askWord = (kind) => ASK[kind] || "";
  const ASK_NOUN = { D: "Decision", Q: "Question", R: "Request", S: "Suggestion" };
  /** An item's number with its kind in front, wherever a number stands alone: Decision D8 is not Defect D-8. */
  R.nameOf = (item) => `${item.source === "waiting" ? ASK_NOUN[item.ask] || "Item" : item.kindWord} ${item.id}`;
  /** Register entries that are the same matter as something waiting on them now: the item names the entry in its
      links, and the entry itself waits for their yes. Gives entry number -> the waiting items. */
  R.askedBy = function (items) {
    const asked = new Map(),
      byNumber = new Map(items.map((i) => [i.id, i]));
    for (const w of items)
      if (w.source === "waiting" && w.open && !w.answer && !w.held && !w.raw.closed)
        for (const id of w.raw.links || []) {
          const e = byNumber.get(id);
          if (e && e.source === "register" && e.status === "Awaiting authorization") asked.set(id, [...(asked.get(id) || []), w]);
        }
    return asked;
  };

  // ------------------------------------------------------------------ answers: only their own words count
  /** Everything on a waiting item that an answer is given on. An answer stores this text, so a changed fact, cost,
      recommendation or build asks again instead of riding on an old yes. */
  R.shownOf = (w) => JSON.stringify([w.title, w.facts, w.cost, w.recommend, w.assume, w.where, w.build, w.tip].map((x) => x || ""));
  /** What they said on a waiting item. Anything not written by the app from their own press or typing is no answer,
      and neither is an answer to something other than what the item says now. */
  R.answerOf = function (id, answers, item) {
    const a = R.saidOn(id, answers);
    return a && (!item || item.closed || a.shown === R.shownOf(item)) ? a : null;
  };
  /** The last thing they said on it, even when the item has changed since. Shown to them, never counted. */
  R.saidOn = function (id, answers) {
    const a = answers && answers[id];
    if (!a || a.by !== "anthony" || !a.at) return null;
    if (!["yes", "no", "text", "done", "later"].includes(a.value)) return null;
    if (a.value === "text" && !String(a.text || "").trim()) return null;
    return a;
  };
  /** What they said in a chat about this item, written down by the thread they said it to, with their exact words.
      It counts only for the item as it was then, and it never releases a build: that takes their own press here. */
  R.chatAnswerOf = function (w) {
    const s = w && w.said;
    if (!s || !s.at || !String(s.words || "").trim() || !String(s.how || "").trim()) return null;
    if (!["yes", "no", "text", "done", "later"].includes(s.value) || s.shown !== R.shownOf(w)) return null;
    return { id: w.id, value: s.value, text: s.words, at: s.at, how: s.how, inChat: true };
  };
  /** Pending until they answer. A recommendation, a note or silence never counts. */
  R.isPending = (id, answers, item) => !R.answerOf(id, answers, item);
  /** The status word of a waiting item once they answered. A no needs nothing more. A step they did is made, not
      checked. A yes or words still has to be carried out, and nothing says that anyone has begun. */
  const AFTER = { yes: "Planned", text: "Planned", done: "Implemented", no: "Closed", later: "Closed" };

  /** May a build be released? Only on their own yes, given to the decision that names this build,
      and only for the exact work they were shown. If the work changed after the yes, the yes no longer covers it. */
  R.mayRelease = function (build, decision, answers, head) {
    if (!build || !decision) return { ok: false, why: "No decision asks for this release yet." };
    if (decision.build !== build.id) return { ok: false, why: "The decision is about a different build." };
    const a = R.answerOf(decision.id, answers, decision);
    if (!a) return { ok: false, why: R.saidOn(decision.id, answers) ? "What it asks changed after you answered. It needs a new answer." : "Waiting for your yes." };
    if (a.value !== "yes") return { ok: false, why: "You did not say yes." };
    if (!build.tip || a.forTip !== build.tip)
      return { ok: false, why: "The build changed after your yes. It needs a new yes." };
    // `head` is where the pull request really ended when GitHub was last read, not what the builder wrote
    if (head && head !== build.tip) return { ok: false, why: "The pull request has newer work than what you said yes to. It needs a new yes." };
    return { ok: true, why: `You said yes to commit ${build.tip.slice(0, 7)}. Whoever releases it first checks that the pull request still ends there.` };
  };

  // ------------------------------------------------------------------ holds
  /** Things they put on hold, with their exact words. They stay off the lists and out of the counts. */
  R.heldOf = (id, holds) => {
    const hold = holds && holds[id];
    return hold && String(hold.words || "").trim() ? hold : null;
  };

  // ------------------------------------------------------------------ one list of everything
  const SEVERITY = { Critical: 4, High: 3, Medium: 2, Low: 1 };
  R.weightOf = (x) => (typeof x.weight === "number" ? x.weight : SEVERITY[x.severity] || 0);
  R.weightWord = (w) => (w >= 4 ? "Critical" : w >= 3 ? "High" : w >= 2 ? "Medium" : w >= 1 ? "Low" : "");
  const byId = (a, b) => a.id.localeCompare(b.id, "en", { numeric: true });

  /** Every tracked item as one row: the register's entries, what waits on them, build requests and their reminders.
      data: { register: [entries], waiting: [docs], answers: {id: doc}, changes: [docs], builds: {id: doc},
              reminders: [docs], holds: {id: doc} }. A source that was not read is null, never an empty list. */
  R.items = function (data, today) {
    const out = [];
    const answers = data.answers || {},
      holds = data.holds || {};
    for (const e of data.register || []) {
      out.push({
        id: e.id,
        source: "register",
        kind: e.type,
        kindWord: R.kindWord(e.type),
        title: e.title,
        status: R.word(e),
        statusRaw: e.status,
        inWork: WORK_TYPES.has(e.type),
        due: e.review_by || e.due || null,
        dueWord: e.review_by ? "Look again" : "Due",
        weight: R.weightOf(e) || (e.type === "defect" || e.type === "risk" ? 2 : 1),
        owner: e.owner || "",
        added: e.added || null,
        closed: e.closed || e.implemented || null,
        raw: e,
      });
    }
    for (const w of data.waiting || []) {
      const a = R.answerOf(w.id, answers, w) || R.chatAnswerOf(w); // an answer given here comes first
      const word = R.STATUS.includes(w.status) ? w.status : null;
      out.push({
        id: w.id,
        source: "waiting",
        kind: "waiting",
        ask: w.kind,
        kindWord: R.askWord(w.kind),
        title: w.title,
        // closed is closed, whatever its status field still says
        status: w.closed ? (word && !R.isOpen(word) ? word : "Closed") : a ? AFTER[a.value] : word || "Awaiting authorization",
        inWork: true,
        due: w.by || null,
        dueWord: "By",
        weight: R.weightOf(w),
        worth: w.worth || "",
        added: w.since || null,
        closed: (w.closed && w.closed.at) || null,
        answer: a,
        stale: a ? null : R.saidOn(w.id, answers),
        raw: w,
      });
    }
    for (const c of R.requests(data)) {
      const b = (data.builds || {})[c.id] || null;
      out.push({
        id: c.id,
        source: "change",
        kind: "build",
        kindWord: "Build request",
        title: c.title,
        status: c.cancelled ? "Closed" : R.buildWord(b),
        inWork: true,
        due: null,
        dueWord: "",
        weight: 2,
        added: R.localDay(c.created),
        closed: c.cancelled ? R.localDay(c.cancelledAt) : (b && b.closed) || null,
        build: b,
        raw: c,
      });
    }
    for (const r of data.reminders || []) {
      if (r.deleted) continue; // its number stays used
      out.push({
        id: r.id,
        source: "reminder",
        kind: "reminder",
        kindWord: r.kind === "tracker" ? "Tracker" : r.kind === "followup" ? "Follow-up" : "Reminder",
        title: r.title,
        status: r.done ? "Closed" : "Planned",
        inWork: true,
        due: r.due || null,
        dueWord: "Due",
        weight: 1,
        added: R.localDay(r.created),
        closed: r.done ? R.localDay(r.doneAt) : null,
        raw: r,
      });
    }
    for (const it of out) {
      it.held = R.heldOf(it.id, holds);
      it.open = R.isOpen(it.status);
      const left = it.due ? R.daysUntil(it.due, today) : null;
      it.daysLeft = left;
      it.late = it.open && left != null && left < 0;
      it.atRisk = it.open && !it.late && ((left != null && left <= 7) || it.status === "Blocked");
    }
    // a build with a decision asking about it is one thing to do, not two: the decision stands for it
    const asked = new Set(out.filter((i) => i.source === "waiting" && !i.raw.closed && i.raw.build).map((i) => i.raw.build));
    for (const it of out) it.toTry = it.source === "change" && it.status === "Awaiting authorization" && !it.held && !asked.has(it.id);
    return out;
  };

  /** Every build request: the ones Anthony marked (changes), and the ones a Claude thread suggested, which live
      whole in the thread's own note (builds/<id>.request) so nothing is ever written among Anthony's things. */
  R.requests = function (data) {
    const own = data.changes || [];
    const ids = new Set(own.map((c) => c.id));
    const suggested = Object.values(data.builds || {}).filter((b) => b.request && b.id && !ids.has(b.id)).map((b) => ({ ...b.request, id: b.id, from: "claude" }));
    return [...own, ...suggested];
  };

  /** The word for a build request, from what the building thread last wrote. No word from a thread means
      nobody has picked it up: it reads Identified, never In progress. */
  R.buildWord = function (b) {
    if (!b || !R.STATUS.includes(b.status)) return "Identified";
    return b.status;
  };
  /** Is work on a build really going on? Only when a thread said so, named itself, and was heard from lately. */
  R.buildRunning = function (b, nowMs) {
    if (!b || b.status !== "In progress") return { running: false, why: "Nothing is running." };
    if (!b.session || !b.at) return { running: false, why: "Marked in progress, but no thread is named." };
    const hours = (nowMs - Date.parse(b.at)) / 3600000;
    if (!(hours >= 0) || hours > 6)
      return { running: false, why: "No word from the thread for " + Math.round(hours) + " hours." };
    return { running: true, why: "" };
  };

  // ------------------------------------------------------------------ waiting on them
  /** Everything that needs their yes, answer or a step only they can do, in the order to show it.
      First five: anything due within 7 days by date, then the biggest. The rest follows, all of it. */
  R.waiting = function (items, today) {
    const mine = items.filter((i) => i.source === "waiting" && i.open && !i.answer && !i.held && !i.raw.closed);
    const isSoon = (i) => i.daysLeft != null && i.daysLeft <= 7;
    const soon = mine.filter(isSoon).sort((a, b) => a.daysLeft - b.daysLeft || b.weight - a.weight || byId(a, b));
    const rest = mine
      .filter((i) => !isSoon(i))
      .sort((a, b) => b.weight - a.weight || (a.added || "9").localeCompare(b.added || "9") || byId(a, b));
    const all = [...soon, ...rest];
    return {
      top: all.slice(0, 5),
      rest: all.slice(5),
      all,
      answered: items.filter((i) => i.source === "waiting" && i.answer && !i.raw.closed && !i.held).sort(byId),
      closed: items.filter((i) => i.source === "waiting" && i.raw.closed).sort(byId),
      held: items.filter((i) => i.source === "waiting" && i.held).sort(byId),
    };
  };

  // ------------------------------------------------------------------ watch: what turns bad, and when
  /** One row per deadline, problem and thing going stale. Each has the day it turns bad.
      data.dates: dated facts about the product ({id, what, date, detail}).
      quiet: {id: {until}}: alerts they put to sleep. A sleeping alert is folded away, except that a firm
      deadline inside 3 days, or already past, always shows. Nothing is ever dropped from the list. */
  R.watch = function (data, items, today, quiet) {
    const rows = [];
    for (const d of data.dates || [])
      rows.push({ id: "date-" + d.id, kind: "deadline", what: d.what, date: d.date, detail: d.detail || "", item: d.item || null, firm: true, readAt: d.readAt || null });
    for (const it of items) {
      if (!it.open || it.held) continue;
      if (it.due && it.source !== "reminder")
        rows.push({
          id: "due-" + it.id,
          kind: it.source === "waiting" && !it.answer ? "deadline" : "review",
          what: it.title,
          date: it.due,
          detail: it.source !== "waiting" ? it.kindWord + " " + it.id : it.answer ? "Answered, not carried out yet: " + R.nameOf(it) : "Waiting on you: " + R.nameOf(it),
          item: it.id,
          firm: it.source === "waiting" && !it.answer,
        });
      if (it.source === "reminder" && it.due)
        rows.push({ id: "due-" + it.id, kind: "deadline", what: it.title, date: it.due, detail: "Your " + it.kindWord.toLowerCase(), item: it.id, firm: true });
      if (it.source === "register" && it.kind === "defect")
        rows.push({ id: "defect-" + it.id, kind: "problem", what: it.title, date: it.added, detail: "Open defect " + it.id, item: it.id, since: true });
      // a waiting item with its own date is already here as a deadline; only an undated one can go stale
      if (it.source === "waiting" && !it.answer && it.added && !it.due)
        rows.push({ id: "stale-" + it.id, kind: "stale", what: it.title, date: R.addDays(it.added, 7), detail: R.nameOf(it) + " unanswered for a week", item: it.id });
    }
    for (const it of items)
      if (it.status === "Implemented" && it.closed && !it.held && (it.kind === "initiative" || it.kind === "defect" || it.kind === "governance" || it.kind === "build"))
        rows.push({ id: "check-" + it.id, kind: "stale", what: it.title, date: R.addDays(it.closed, 7), detail: it.id + " is made, not yet checked", item: it.id });
    for (const pr of (data.github && data.github.prs) || [])
      if (pr.state === "open" && pr.updatedAt)
        rows.push({
          id: "pr-" + pr.n + "-" + String(pr.createdAt || "").replace(/\D/g, ""), // a new repository starts at number 1 again
          kind: "stale",
          what: "Pull request " + pr.n + ": " + pr.title,
          date: R.addDays(R.localDay(pr.updatedAt), 7),
          detail: pr.draft ? "Draft with no change" : "No change",
          lastDay: R.localDay(pr.updatedAt),
          link: pr.url || null,
        });
    // One matter, one row: a register entry gives way to the item that asks them about it, but only when that item
    // is here with the same day or a sooner one. An earlier date on the entry is a real date and stays.
    const asked = R.askedBy(items);
    const soonest = (id) => rows.filter((r) => r.item === id && r.date).map((r) => r.date).sort()[0];
    const twin = (row) => row.id === "due-" + row.item && (asked.get(row.item) || []).some((w) => soonest(w.id) && soonest(w.id) <= row.date);
    const double = new Set(rows.filter(twin));
    if (double.size) rows.splice(0, rows.length, ...rows.filter((r) => !double.has(r)));
    for (const row of rows) {
      const left = R.daysUntil(row.date, today);
      row.daysLeft = left;
      row.state = row.since ? "bad" : left == null ? "later" : left < 0 ? "bad" : left <= 7 ? "soon" : "later";
      // A dated fact that was last read before its own date cannot be called missed once the date passes:
      // it may have been renewed since. It reads "not known" until a run reads it again.
      if (row.readAt && row.state === "bad" && R.dayNum(R.localDay(row.readAt)) <= R.dayNum(row.date)) row.state = "unknown";
      const q = quiet && quiet[row.id];
      const asleep = !!(q && q.until && R.dayNum(q.until) > R.dayNum(today));
      // a firm deadline close at hand cannot be put out of sight
      row.asleep = asleep && !(row.firm && left != null && left <= 3);
      row.asleepUntil = asleep ? q.until : null;
    }
    const order = { bad: 0, unknown: 1, soon: 2, later: 3 };
    rows.sort((a, b) => order[a.state] - order[b.state] || (a.date || "9").localeCompare(b.date || "9") || a.id.localeCompare(b.id));
    return rows;
  };

  // ------------------------------------------------------------------ my day
  R.dueWords = (n) => (n < 0 ? `${-n} day${n === -1 ? "" : "s"} late` : n === 0 ? "due today" : n === 1 ? "due tomorrow" : `due in ${n} days`);
  /** What to work first, in order, each with its reason and its weight. Nothing is left out:
      the whole list is returned, and the screen shows all of it. */
  R.today = function (data, items, today, quiet) {
    const out = [],
      seen = new Set();
    const add = (id, row) => {
      if (seen.has(id)) return;
      seen.add(id);
      out.push({ id, ...row });
    };
    const due = R.dueWords;
    // 1. their own reminders that are due or late
    for (const it of items.filter((i) => i.source === "reminder" && i.open && !i.held && i.daysLeft != null && i.daysLeft <= 0).sort((a, b) => a.daysLeft - b.daysLeft))
      add(it.id, { item: it, reason: "Your " + it.kindWord.toLowerCase() + ", " + due(it.daysLeft), weight: "Yours" });
    const w = R.waiting(items, today);
    // 2. what waits on them and has a date inside a week
    for (const it of w.all.filter((i) => i.daysLeft != null && i.daysLeft <= 7))
      add(it.id, { item: it, reason: R.askWord(it.ask) + ", " + due(it.daysLeft), weight: it.worth || R.weightWord(it.weight) });
    // 3. builds that came back for them to try
    for (const it of items.filter((i) => i.toTry))
      add(it.id, { item: it, reason: "Built and tested. It waits for you to try it.", weight: "Your yes releases it" });
    // 4. firm deadlines inside a week that nothing above already covers
    for (const row of R.watch(data, items, today, quiet).filter((r) => r.kind === "deadline" && r.daysLeft != null && r.daysLeft <= 7 && !r.asleep))
      if (!row.item || !seen.has(row.item))
        add(row.id, { watch: row, reason: row.state === "unknown" ? "This date has passed since it was last read. Not known whether it was renewed." : "Deadline, " + due(row.daysLeft), weight: row.detail });
    // 5. everything else that waits on them, biggest first
    for (const it of w.all)
      add(it.id, { item: it, reason: R.askWord(it.ask) + (it.weight ? ", " + R.weightWord(it.weight).toLowerCase() + " weight" : ""), weight: it.worth || R.weightWord(it.weight) });
    return out;
  };

  // ------------------------------------------------------------------ the counts, each with the day it runs through
  /** A figure: its value, the day its source runs through, and where it came from.
      A source that was not read gives value null, which the screens show as "Not counted". Never zero. */
  R.figure = (value, through, source) => ({ value: value == null ? null : value, through: through || null, source: source || "" });

  R.counts = function (data, today, quiet) {
    const items = R.items(data, today);
    const live = items.filter((i) => !i.held);
    const src = data.through || {};
    // what a count needs before it can be true: an answer not read would bring answered items back as waiting
    const needs = { waiting: ["waiting", "answers", "holds"], changes: ["changes", "builds"] };
    const has = (name) => (needs[name] || [name]).every((n) => data[n] != null);
    const sum = (...figs) => (figs.some((f) => f.value == null) ? null : figs.reduce((n, f) => n + f.value, 0));
    const oldest = (...names) => (names.some((n) => !src[n]) ? null : names.map((n) => src[n]).sort()[0]);
    const fig = (name, fn) => (has(name) ? R.figure(fn(), src[name] || null, name) : R.figure(null, null, name));
    const of = (source) => live.filter((i) => i.source === source);
    const reg = () => of("register").filter((i) => i.inWork);
    const w = R.waiting(items, today);
    const watch = R.watch(data, items, today, quiet);
    const seen = has("register") && has("dates") && has("waiting");
    const watched = (fn) => (seen ? R.figure(watch.filter((r) => fn(r) && !r.asleep).length, oldest("register", "dates"), "watch") : R.figure(null, null, "watch"));
    const c = {
      waiting: fig("waiting", () => w.all.length),
      waitingDecide: fig("waiting", () => w.all.filter((i) => i.ask === "D").length),
      waitingAnswer: fig("waiting", () => w.all.filter((i) => i.ask === "Q").length),
      waitingDo: fig("waiting", () => w.all.filter((i) => i.ask === "R").length),
      suggestions: fig("waiting", () => w.all.filter((i) => i.ask === "S").length),
      waitingSoon: fig("waiting", () => w.all.filter((i) => i.daysLeft != null && i.daysLeft <= 7).length),
      answered: fig("waiting", () => w.answered.length),
      held: R.figure(items.filter((i) => i.held).length, today, "holds"),
      workOpen: fig("register", () => reg().filter((i) => i.open).length),
      // the same matters as items in "waiting": said beside workOpen, so the two are never read as separate work
      workAsked: R.figure(has("register") && has("waiting") ? [...R.askedBy(live).keys()].length : null, src.register || null, "register"),
      workLate: fig("register", () => reg().filter((i) => i.late).length),
      workAtRisk: fig("register", () => reg().filter((i) => i.atRisk).length),
      workImplemented: fig("register", () => reg().filter((i) => i.status === "Implemented").length),
      workVerified: fig("register", () => reg().filter((i) => i.status === "Verified").length),
      workClosed: fig("register", () => reg().filter((i) => i.status === "Closed").length),
      workUnread: fig("register", () => reg().filter((i) => i.status == null).length),
      defectsOpen: fig("register", () => of("register").filter((i) => i.kind === "defect" && i.open).length),
      defectsMade: fig("register", () => of("register").filter((i) => i.kind === "defect" && i.status === "Implemented").length),
      defectsChecked: fig("register", () => of("register").filter((i) => i.kind === "defect" && i.status === "Verified").length),
      builds: fig("changes", () => of("change").filter((i) => i.open).length),
      buildsToTry: fig("changes", () => of("change").filter((i) => i.toTry).length),
      remindersDue: fig("reminders", () => of("reminder").filter((i) => i.open && i.daysLeft != null && i.daysLeft <= 0).length),
      remindersOpen: fig("reminders", () => of("reminder").filter((i) => i.open).length),
      // alerts that sleep are not counted. A watch list missing a source is not a count
      watchBad: watched((r) => r.state === "bad"),
      watchSoon: watched((r) => r.state === "soon"),
      prsOpen: fig("github", () => data.github.prs.filter((p) => p.state === "open").length),
    };
    // what the Waiting on you screen holds: its badge and its "All" are this number
    c.onWaiting = R.figure(sum(c.waiting, c.buildsToTry), c.waiting.through, "waiting");
    // what needs them anywhere, reminders too: Today, the menu bar and the Dock carry this one
    c.needsYou = R.figure(sum(c.waiting, c.buildsToTry, c.remindersDue), c.waiting.through, "waiting");
    return { c, items, waiting: w, watch };
  };

  // ------------------------------------------------------------------ numbers that never change
  /** The next number for a letter. Looks at every item ever made, closed and cancelled too, so none is reused. */
  R.nextNumber = function (letter, ids) {
    let max = 0;
    const re = new RegExp("^" + letter + "(\\d+)$");
    for (const id of ids) {
      const m = re.exec(id);
      if (m) max = Math.max(max, +m[1]);
    }
    return letter + (max + 1);
  };

  /** The day a repeating reminder comes back. A month is a real month: January 31 comes back on February 28. */
  R.nextDue = function (due, repeat, today) {
    const STEP = { day: 1, week: 7, "two weeks": 14 };
    const [y, m, d] = [+due.slice(0, 4), +due.slice(5, 7), +due.slice(8, 10)];
    let next = due;
    for (let i = 1; next <= today || i === 1; i++) {
      if (repeat === "month") {
        const last = new Date(Date.UTC(y, m - 1 + i + 1, 0)).getUTCDate();
        next = new Date(Date.UTC(y, m - 1 + i, Math.min(d, last))).toISOString().slice(0, 10);
      } else next = R.addDays(due, (STEP[repeat] || 7) * i);
    }
    return next;
  };

  // ------------------------------------------------------------------ results
  /** The GitHub record with the archive's pull requests and checks beside it, once the repository was replaced by a new
      one. Null while the archive is named but not read: a count without it would be wrong. */
  R.withArchive = function (github, archive) {
    if (!github || !github.archive) return github || null;
    return archive ? { ...github, prs: [...github.prs, ...archive.prs], runs: [...github.runs, ...archive.runs] } : null;
  };

  /** Pull requests merged per day, checks per day and who did the work, from the GitHub record. */
  R.output = function (github, zone) {
    if (!github) return null;
    const days = new Map();
    const blank = (d) => ({ day: d, merged: 0, checks: 0, passed: 0, failed: 0, cancelled: 0, minutes: 0 });
    const day = (d) => days.get(d) || days.set(d, blank(d)).get(d);
    for (const p of github.prs) if (p.mergedAt) day(R.localDay(p.mergedAt, zone)).merged++;
    for (const r of github.runs || []) {
      if (r.wf !== "Verify") continue;
      const d = day(R.localDay(r.createdAt, zone));
      d.checks++;
      d.minutes += r.minutes || 0;
      if (r.conclusion === "success") d.passed++;
      else if (r.conclusion === "failure") d.failed++;
      else if (r.conclusion === "cancelled") d.cancelled++;
    }
    // every day of the span the record covers, quiet ones as zero, up to the day it runs through
    const known = [...days.keys()].sort();
    const last = R.dayNum(github.through || known[known.length - 1]);
    const first = github.from ? R.dayNum(github.from) : known.length ? R.dayNum(known[0]) : last;
    const filled = [];
    for (let n = first; n <= last; n++) filled.push(day(R.isoOf(n)));
    // who did it, over the same days as the total
    const who = new Map();
    for (const p of github.prs) {
      const n = p.mergedAt ? R.dayNum(R.localDay(p.mergedAt, zone)) : null;
      if (n != null && n >= first && n <= last) who.set(p.by || "Not named", (who.get(p.by || "Not named") || 0) + 1);
    }
    return {
      days: filled,
      merged: R.figure(filled.reduce((n, d) => n + d.merged, 0), github.through, "github"),
      who: [...who].map(([name, merged]) => ({ name, merged })).sort((a, b) => b.merged - a.merged),
    };
  };

  root.PFRules = R;
  if (typeof module !== "undefined" && module.exports) module.exports = R;
})(typeof globalThis !== "undefined" ? globalThis : this);
