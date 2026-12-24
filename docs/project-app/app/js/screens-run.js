// Run it: Today, Waiting on you, The work, Reminders, Watch and Activity.
// These screens only lay out what rules.js returns. They do not count or sort anything themselves.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules,
    h = PF.h,
    P = PF.parts,
    S = PF.screens;

  const figs = (...list) => h("div.figs", {}, list);
  const throughLine = () => {
    const rec = PF.store.record;
    const part = (name, doc) => (doc && doc.through ? `${name} through ${PF.date(doc.through, true)}` : `${name} not read`);
    const from = rec.register && rec.register.from && rec.register.from !== "main" ? ` (${rec.register.from})` : "";
    return [part("Register", rec.register) + from, part("GitHub", rec.github)].join(" · ");
  };

  // ------------------------------------------------------------------ Today: what to work first, in order
  S.today = {
    title: "Today",
    group: "Today",
    icon: "sun",
    sources: ["record/register", "record/product", "reminders", "waiting", "answers", "holds", "builds"],
    sub: () => `${PF.weekday(PF.today())} ${PF.date(PF.today())}. What to work first, in order.`,
    draw() {
      const v = PF.view(),
        c = v.c;
      const row = (t, i) => {
        const rank = h("span.rank", {}, String(i + 1));
        if (t.item) {
          const el = P.row(t.item, { reason: t.reason, weight: t.weight, noStatus: true, stakes: true, actions: t.item.source === "waiting" ? P.answerButtons(t.item, false) : t.item.source === "reminder" ? h("button.btn", { type: "button", onclick: () => PF.finishReminder(t.item.id) }, "Done") : null });
          el.prepend(rank);
          return el;
        }
        const w = t.watch;
        return h(
          "div.row",
          { onclick: (e) => !e.target.closest("button") && PF.go("watch"), data: { you: "1", id: t.id } },
          rank,
          h("div.row-main", {}, P.opener(w.what, () => PF.go("watch"))),
          h("div.row-facts", {}, h("span.reason", {}, t.reason), h("span.sub", {}, w.detail), h("span.due", { data: { tone: w.state === "bad" ? "bad" : "soon" } }, PF.date(w.date, true))),
        );
      };
      const first = v.today.slice(0, 5),
        then = v.today.slice(5);
      return h(
        "div",
        {},
        figs(
          P.figure("need you", c.needsYou, () => PF.go("waiting")),
          P.figure("of them due within 7 days", c.waitingSoon, () => PF.go("waiting")),
          P.figure("already bad on Watch", c.watchBad, () => PF.go("watch")),
          P.registerOpen(c, () => ((PF.state.filters.work = { ...(PF.state.filters.work || {}), show: "open", kind: "register", q: "" }), PF.go("work"))),
        ),
        P.section("Work these first", "Dated things by date, then the biggest", P.list(first.map(row), "Nothing needs you right now.")),
        then.length ? P.section("Then", `${then.length} more, all shown`, P.list(then.map((t, i) => row(t, i + 5)))) : null,
        runningNow(),
        h("p.foot-note", {}, throughLine()),
      );
    },
  };
  /** What is really being worked on now: only threads that named themselves and were heard from lately. */
  function runningNow() {
    const rec = PF.store.record.meta;
    const threads = (rec && rec.threads) || [];
    const builds = PF.view().items.filter((i) => i.kind === "build" && i.status === "In progress");
    const rows = [
      ...builds.map((b) => {
        const run = R.buildRunning(b.build, Date.now());
        return h("div.row", { data: { id: b.id } }, h("div.row-main", {}, P.id(b.id), P.opener(b.title, () => PF.openPanel({ item: b.id }))), h("div.row-facts", {}, h("span.sub", {}, run.running ? `Being built by ${b.build.sessionTitle || "a thread"}, last heard ${PF.moment(b.build.at)}` : run.why)));
      }),
      ...threads.map((t) => h("div.row.plain", {}, h("div.row-main", {}, h("span.row-title", {}, t.title)), h("div.row-facts", {}, h("span.sub", {}, `${t.state}, as of ${PF.moment(rec.threadsAt)}`), t.gives && h("span.sub", {}, "Hands back: " + t.gives)))),
    ];
    return P.section("Being worked on", rec && rec.threadsAt ? "Threads as last recorded, not live" : "", P.list(rows, "Nothing is recorded as running."));
  }

  // ------------------------------------------------------------------ Waiting on you
  S.waiting = {
    title: "Waiting on you",
    group: "Today",
    icon: "inbox",
    sources: ["waiting", "answers", "holds", "builds"],
    sub: "Everything that needs your yes, your answer, or a step only you can do. D decide, Q answer, R do, S suggestion.",
    draw() {
      const v = PF.view(),
        w = v.waiting,
        c = v.c,
        f = PF.state.filters.waiting || "all";
      const keep = (i) => f === "all" || i.ask === f;
      const chip = (id, label, fig) => h("button.chip", { type: "button", "aria-pressed": f === id ? "true" : "false", onclick: () => ((PF.state.filters.waiting = id), PF.redraw()) }, label, fig ? h("b", {}, PF.num(fig)) : null);
      const row = (i) => P.row(i, { actions: P.answerButtons(i, true), noStatus: true, facts: true, reason: i.daysLeft != null && i.daysLeft <= 7 ? R.dueWords(i.daysLeft) : null });
      const builds = v.items.filter((i) => i.toTry);
      return h(
        "div",
        {},
        h("div.chips", { role: "group", "aria-label": "Show" }, chip("all", "All", c.onWaiting), chip("D", "Decide", c.waitingDecide), chip("Q", "Answer", c.waitingAnswer), chip("R", "Do", c.waitingDo), chip("S", "Suggestions", c.suggestions)),
        P.section("First five", "Due within 7 days by date, then the biggest", P.list(w.top.filter(keep).map(row), f === "all" ? "Nothing is waiting on you." : "None of this kind in the first five.")),
        w.rest.length ? P.section("The rest", `${w.rest.length} more, all shown`, P.list(w.rest.filter(keep).map(row), "None of this kind here.")) : null,
        builds.length ? P.section("Built, waiting for you to try", "", P.list(builds.map((i) => P.row(i)))) : null,
        w.answered.length ? P.section("Answered, not yet carried out", w.answered.every((i) => i.answer.inChat) ? "" : P.pickupWords(), P.list(w.answered.filter(keep).map((i) => P.row(i, { actions: P.answerButtons(i, false), reason: i.answer.inChat ? i.raw.next : null })))) : null,
        w.held.length ? P.section("On hold", "Off the counts, in your words", P.list(w.held.map((i) => P.row(i, { reason: "“" + i.held.words + "”" })))) : null,
        w.closed.length ? h("details.block", {}, h("summary", {}, `Closed (${w.closed.length})`), P.list(w.closed.map((i) => P.row(i, { reason: i.raw.closed.how })))) : null,
        rulings(),
        h("p.foot-note", {}, "Reply here, or in any chat with the number: “D1 yes, D3 no”. Numbers never change and are never used twice. A defect or risk in the register is written with a dash (D-7, R-1) and is a different thing."),
      );
    },
  };
  /** What they already ruled on, so the same thing is not asked twice. */
  function rulings() {
    const v = PF.view();
    const reg = v.items.filter((i) => i.kind === "decision");
    const own = ((PF.store.record.plan && PF.store.record.plan.ruled) || []).map((r) => h("div.row.plain", {}, h("div.row-main", {}, h("span.row-title", {}, r.what)), h("div.row-facts", {}, h("span.sub", {}, r.when ? PF.date(r.when, true) : ""), h("span.sub", {}, r.source))));
    if (!reg.length && !own.length) return null;
    return h("details.block", {}, h("summary", {}, `What you already ruled on (${reg.length + own.length})`), P.list([...own, ...reg.map((i) => P.row(i, { reason: i.raw.why, noStatus: true }))]));
  }

  // ------------------------------------------------------------------ The work: the full list
  const COLS = [
    ["id", "No."],
    ["kindWord", "Kind"],
    ["title", "What"],
    ["status", "Status"],
    ["due", "Date"],
    ["weight", "Weight"],
  ];
  S.work = {
    title: "The work",
    group: "Work",
    icon: "list",
    sources: ["record/register", "changes", "reminders", "waiting", "answers", "holds", "builds"],
    sub: () => "Every tracked item: the register, what waits on you, build requests and your reminders.",
    draw() {
      const v = PF.view(),
        c = v.c;
      const f = (PF.state.filters.work = { q: "", show: "open", kind: "all", sort: "status", dir: 1, ...(PF.state.filters.work || {}) });
      const all = v.items.filter((i) => i.inWork && !i.held);
      const kinds = [...new Set(all.map((i) => i.kindWord))].sort();
      const SHOW = { open: (i) => i.open, late: (i) => i.late, risk: (i) => i.atRisk, made: (i) => i.status === "Implemented", verified: (i) => i.status === "Verified", done: (i) => R.isDone(i.status), all: () => true };
      const q = f.q.trim().toLowerCase();
      let rows = all.filter((i) => (SHOW[f.show] || SHOW.all)(i) && (f.kind === "all" || (f.kind === "register" ? i.source === "register" : i.kindWord === f.kind)) && (!q || (i.id + " " + i.title + " " + i.kindWord + " " + (i.status || "")).toLowerCase().includes(q)));
      const rank = (i) => (f.sort === "status" ? R.STATUS.indexOf(i.status) : f.sort === "weight" ? -i.weight : f.sort === "due" ? i.due || "9999" : String(i[f.sort] || ""));
      rows = rows.sort((a, b) => {
        const x = rank(a),
          y = rank(b);
        return (typeof x === "number" ? x - y : String(x).localeCompare(String(y), "en", { numeric: true })) * f.dir || a.id.localeCompare(b.id, "en", { numeric: true });
      });
      const set = (patch) => (Object.assign(f, patch), PF.redraw());
      const search = h("input", { id: "work-q", type: "search", placeholder: "Search the work", value: f.q, "aria-label": "Search the work" });
      search.addEventListener("input", PF.debounce(() => ((f.q = search.value), redrawTable()), 120));
      const sel = (id, label, value, opts, on) => h("label.field.inline", { for: id }, h("span", {}, label), h("select", { id, onchange: (e) => on(e.target.value) }, opts.map(([val, text]) => h("option", { value: val, selected: value === val }, text))));
      const table = h("div#work-table");
      const redrawTable = () => PF.redraw();
      const head = h(
        "tr",
        {},
        COLS.map(([key, label]) =>
          h("th", { scope: "col", "aria-sort": f.sort === key ? (f.dir > 0 ? "ascending" : "descending") : null }, h("button.th", { type: "button", onclick: () => set(f.sort === key ? { dir: -f.dir } : { sort: key, dir: 1 }) }, label, f.sort === key ? PF.icon(f.dir > 0 ? "arrowUp" : "arrowDown", 12) : null)),
        ),
      );
      const body = rows.map((i) =>
        h(
          "tr",
          { class: "row", onclick: (e) => !e.target.closest("button") && PF.openPanel({ item: i.id }), data: { id: i.id, you: i.source === "waiting" && !i.answer && i.open ? "1" : "" } },
          h("td", {}, P.id(i.id)),
          h("td.kind-col", {}, i.kindWord),
          h("td.wide", {}, P.opener(i.title, () => PF.openPanel({ item: i.id }))),
          h("td", {}, P.status(i)),
          h("td", {}, i.due ? h("span.due", { data: { tone: i.late ? "bad" : i.atRisk ? "soon" : "" } }, PF.date(i.due, true)) : ""),
          h("td", {}, R.weightWord(i.weight)),
        ),
      );
      table.append(rows.length ? h("div.table-wrap", {}, h("table.table", {}, h("thead", {}, head), h("tbody", {}, body))) : P.empty("Nothing matches.", "Change the search or the filters."));
      return h(
        "div",
        {},
        figs(
          P.registerOpen(c, () => set({ show: "open", kind: "register", q: "" })),
          P.figure("late", c.workLate, () => set({ show: "late", kind: "register", q: "" })),
          P.figure("at risk", c.workAtRisk, () => set({ show: "risk", kind: "register", q: "" })),
          P.figure("made, not yet checked", c.workImplemented, () => set({ show: "made", kind: "register", q: "" })),
          P.figure("verified", c.workVerified, () => set({ show: "verified", kind: "register", q: "" })),
        ),
        c.workUnread.value ? h("p.warn", {}, `${c.workUnread.value} register entries have a status word the app does not know. They are listed, with the register's own word.`) : null,
        h(
          "div.toolbar",
          {},
          search,
          sel("work-show", "Show", f.show, [["open", "Open"], ["late", "Late"], ["risk", "At risk"], ["made", "Made, not checked"], ["verified", "Verified"], ["done", "Done"], ["all", "Everything"]], (val) => set({ show: val })),
          sel("work-kind", "Kind", f.kind, [["all", "All kinds"], ["register", "In the register"], ...kinds.map((k) => [k, k])], (val) => set({ kind: val })),
          savedViews(f, set),
        ),
        h("p.sub.count-line", {}, `${PF.plural(rows.length, "item")} shown of ${all.length}. Open means not yet made. Late means its date has passed. At risk means its date is within 7 days, or it is blocked.`),
        table,
        heldList(v),
        h("p.foot-note", {}, throughLine()),
      );
    },
  };
  function heldList(v) {
    const held = v.items.filter((i) => i.held);
    if (!held.length) return null;
    return h("details.block", {}, h("summary", {}, `On hold (${held.length})`), P.list(held.map((i) => P.row(i, { reason: "“" + i.held.words + "”" }))));
  }
  function savedViews(f, set) {
    const views = [...PF.store.mine.views.values()].sort((a, b) => a.name.localeCompare(b.name));
    const pick = h("select", { id: "work-view", "aria-label": "Saved views", onchange: (e) => {
      const view = PF.store.mine.views.get(e.target.value);
      if (view) set({ ...view.filters });
    } }, h("option", { value: "" }, views.length ? "Saved views" : "No saved views"), views.map((x) => h("option", { value: x.id }, x.name)));
    const name = h("input", { id: "view-name", type: "text", placeholder: "Name this view", "aria-label": "Name for this view" });
    const save = () => {
      const n = name.value.trim();
      if (!n) return PF.toast("Give the view a name first.");
      const id = PF.id();
      PF.forget("view-name");
      name.value = "";
      PF.say(PF.put("views", id, { id, name: n, screen: "work", filters: { q: f.q, show: f.show, kind: f.kind, sort: f.sort, dir: f.dir } }), `View “${n}” saved.`);
    };
    const drop = () => {
      const id = pick.value;
      if (!id) return PF.toast("Pick a saved view first.");
      PF.say(PF.put("views", id, null), "View deleted.");
    };
    return h("div.views", {}, pick, h("details.pop", {}, h("summary.btn", {}, "Views"), h("div.pop-body", {}, name, h("button.btn", { type: "button", onclick: save }, "Save this view"), h("button.btn", { type: "button", onclick: drop }, "Delete picked view"))));
  }

  // ------------------------------------------------------------------ Reminders, follow-ups and trackers they set up
  S.reminders = {
    title: "Reminders",
    group: "Work",
    icon: "bell",
    sources: ["reminders"],
    sub: "Reminders, follow-ups and trackers you set up yourself. Nothing else writes here.",
    tools: () => h("button.btn.primary", { type: "button", onclick: () => PF.openReminderForm() }, PF.icon("plus", 15), "New reminder"),
    draw() {
      const v = PF.view();
      const mine = v.items.filter((i) => i.source === "reminder" && !i.held);
      const open = mine.filter((i) => i.open).sort((a, b) => (a.due || "9").localeCompare(b.due || "9"));
      const done = mine.filter((i) => !i.open);
      const acts = (i) => [h("button.btn", { type: "button", onclick: () => PF.finishReminder(i.id) }, "Done"), h("button.btn", { type: "button", onclick: () => PF.say(PF.changeReminder(i.id, { due: R.addDays(PF.today(), 1) }), "Moved to tomorrow.") }, "Tomorrow")];
      const group = (title, list) => (list.length ? P.section(title, "", P.list(list.map((i) => P.row(i, { actions: acts(i), noStatus: true, reason: i.raw.repeat ? "Every " + i.raw.repeat : null })))) : null);
      if (!mine.length) return P.empty("You have no reminders yet.", "Add one here, or press Remind me on any item to follow it up.", h("button.btn.primary", { type: "button", onclick: () => PF.openReminderForm() }, "New reminder"));
      return h(
        "div",
        {},
        group("Late and today", open.filter((i) => i.daysLeft <= 0)),
        group("Next 7 days", open.filter((i) => i.daysLeft > 0 && i.daysLeft <= 7)),
        group("Later", open.filter((i) => i.daysLeft > 7)),
        done.length ? h("details.block", {}, h("summary", {}, `Done (${done.length})`), P.list(done.map((i) => P.row(i)))) : null,
      );
    },
  };

  // ------------------------------------------------------------------ Watch: what turns bad, and the day it does
  const KIND_WORD = { deadline: "Deadline", review: "Look again", problem: "Problem", stale: "Going stale" };
  S.watch = {
    title: "Watch",
    group: "Watch",
    icon: "eye",
    sources: ["record/product", "record/register", "record/github", "waiting", "answers", "holds", "builds"],
    sub: "Deadlines, problems and things going stale. Each has the day it turns bad.",
    draw() {
      const v = PF.view(),
        f = PF.state.filters.watch || "all";
      const rows = v.watch.filter((r) => f === "all" || r.kind === f);
      const awake = rows.filter((r) => !r.asleep),
        asleep = rows.filter((r) => r.asleep);
      const laterRest = awake.filter((r) => r.state === "later" && !r.firm);
      const chip = (id, label) => h("button.chip", { type: "button", "aria-pressed": f === id ? "true" : "false", onclick: () => ((PF.state.filters.watch = id), PF.redraw()) }, label, h("b", {}, v.watch.filter((r) => id === "all" || r.kind === id).length));
      const sleepMenu = (r) =>
        r.asleepUntil
          ? h("button.btn", { type: "button", onclick: () => PF.say(PF.wake(r.id), "Awake again.") }, "Wake")
          : h(
              "details.pop",
              {},
              h("summary.btn", {}, "Sleep"),
              h(
                "div.pop-body",
                {},
                [1, 3, 7, 30].map((n) => h("button.btn", { type: "button", onclick: () => PF.say(PF.sleep(r.id, R.addDays(PF.today(), n)), `Asleep until ${PF.date(R.addDays(PF.today(), n))}.`) }, n === 1 ? "Until tomorrow" : `For ${n} days`)),
                r.firm && h("p.sub", {}, "A firm deadline shows again 3 days before it, asleep or not."),
              ),
            );
      const row = (r) =>
        h(
          "div.row",
          { class: r.item ? "" : "plain", data: { tone: r.state, id: r.id }, onclick: (e) => r.item && !e.target.closest("button,a,.pop") && PF.openPanel({ item: r.item }) },
          h("div.row-main", {}, h("span.kind", {}, KIND_WORD[r.kind]), r.item ? P.opener(r.what, () => PF.openPanel({ item: r.item })) : h("span.row-title", {}, r.what)),
          h(
            "div.row-facts",
            {},
            h("span.due", { data: { tone: r.state === "bad" ? "bad" : r.state === "soon" || r.state === "unknown" ? "soon" : "" } }, r.since ? "Bad since " + PF.date(r.date, true) : (r.state === "bad" ? "Turned bad " : r.state === "unknown" ? "Was due " : "Turns bad ") + PF.date(r.date, true)),
            !r.since && r.daysLeft != null && h("span.sub", {}, PF.inDays(r.daysLeft)),
            r.state === "unknown" && h("span.sub", {}, `Last read ${PF.date(R.localDay(r.readAt), true)}, before that date. Not known whether it was renewed.`),
            r.readAt && r.state !== "unknown" && r.firm && h("span.sub", {}, "Read " + PF.date(R.localDay(r.readAt), true)),
            h("span.sub", {}, r.detail + (r.lastDay ? " since " + PF.date(r.lastDay, true) : "")),
            r.asleepUntil && h("span.status", { data: { tone: "off" } }, r.asleep ? "Asleep until " + PF.date(r.asleepUntil, true) : "Shown anyway: the date is close"),
            r.link && P.link(r.link, "Open"),
          ),
          h("div.row-actions", {}, sleepMenu(r)),
        );
      const group = (title, sub, list) => (list.length ? P.section(title, sub, P.list(list.map(row))) : null);
      return h(
        "div",
        {},
        h("div.chips", { role: "group", "aria-label": "Show" }, chip("all", "All"), chip("deadline", "Deadlines"), chip("problem", "Problems"), chip("stale", "Going stale"), chip("review", "Look again")),
        group("Already bad", "", awake.filter((r) => r.state === "bad")),
        group("Not known", "The date passed after it was last read", awake.filter((r) => r.state === "unknown")),
        group("Turns bad within 7 days", "", awake.filter((r) => r.state === "soon")),
        group("Later deadlines", "", awake.filter((r) => r.state === "later" && r.firm)),
        laterRest.length ? h("details.block", { open: f !== "all" }, h("summary", {}, `Later checks (${laterRest.length})`), h("p.sub", {}, "Review dates and things that go stale after next week. Nothing here is a deadline."), P.list(laterRest.map(row))) : null,
        !awake.length ? P.empty("Nothing to watch in this view.", "") : null,
        asleep.length ? h("details.block", {}, h("summary", {}, `Asleep (${asleep.length})`), P.list(asleep.map(row))) : null,
        jobsBlock(),
        h("p.foot-note", {}, "Dates from the product record" + (PF.store.record.product ? " through " + PF.date(PF.store.record.product.through, true) : "") + ". " + throughLine()),
      );
    },
  };
  /** The jobs that run by themselves, and when each last ran well. */
  function jobsBlock() {
    const rec = PF.store.record.jobs;
    if (!rec) return P.section("What runs by itself", "", P.empty("The job list was not read.", ""));
    return h(
      "details.block",
      { open: true },
      h("summary", {}, `What runs by itself (${rec.jobs.length})`),
      h(
        "div.table-wrap",
        {},
        h(
          "table.table",
          {},
          h("thead", {}, h("tr", {}, ["Job", "Where", "When", "Last good run", "State"].map((x) => h("th", { scope: "col" }, x)))),
          h("tbody", {}, rec.jobs.map((j) => h("tr", {}, h("td.wide", {}, h("b", {}, j.name), h("div.sub", {}, j.what)), h("td", {}, j.where), h("td", {}, j.when), h("td", {}, j.lastGood || "Not recorded"), h("td", {}, h("span.status", { data: { tone: j.on ? (j.ok === false ? "bad" : "ok") : "off" } }, j.state))))),
        ),
      ),
      h("p.sub", {}, "As recorded " + PF.date(rec.through) + ". The app does not start, stop or change any job."),
    );
  }

  // ------------------------------------------------------------------ Activity: what was done, received, changed and corrected
  const KINDS = ["doing", "done", "received", "changed", "corrected"];
  S.activity = {
    title: "Activity",
    group: "Watch",
    icon: "pulse",
    sources: ["activity"],
    sub: "What is being done, was done, was received, changed and corrected. New lines appear by themselves.",
    draw() {
      const f = PF.state.filters.activity || "all";
      const all = PF.activityRows().slice().reverse();
      const rows = all.filter((r) => f === "all" || r.kind === f);
      const chip = (id, label) => h("button.chip", { type: "button", "aria-pressed": f === id ? "true" : "false", onclick: () => ((PF.state.filters.activity = id), PF.redraw()) }, label, h("b", {}, all.filter((r) => id === "all" || r.kind === id).length));
      if (!all.length) return P.empty("No activity lines yet.", "Each chat and scheduled run adds a line when it finishes, receives, changes or corrects something.");
      const days = new Map();
      for (const r of rows) {
        const d = R.localDay(r.at, PF.ZONE);
        (days.get(d) || days.set(d, []).get(d)).push(r);
      }
      return h(
        "div",
        {},
        h("div.chips", { role: "group", "aria-label": "Show" }, chip("all", "All"), ...KINDS.map((k) => chip(k, k[0].toUpperCase() + k.slice(1)))),
        [...days].map(([day, list]) =>
          P.section(
            `${PF.weekday(day)} ${PF.date(day)}`,
            PF.plural(list.length, "line"),
            h(
              "ul.feed",
              {},
              list.map((r) =>
                h(
                  "li",
                  { data: { kind: r.kind } },
                  h("time", {}, /T/.test(r.at) ? PF.time(r.at) : ""),
                  h("span.feed-kind", {}, r.kind),
                  h("span.feed-what", {}, h("b", {}, r.who + ": "), r.what, " ", r.ref && PF.view().byId.has(r.ref) ? h("button.link", { type: "button", onclick: () => PF.openPanel({ item: r.ref }) }, r.ref) : null, " ", r.link ? P.link(r.link, "Open") : null),
                ),
              ),
            ),
          ),
        ),
        !rows.length ? P.empty("No lines of this kind.", "") : null,
      );
    },
  };
})();
