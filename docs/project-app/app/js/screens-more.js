// Results, Reports, Cost, Plan and ideas, and Options.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules,
    h = PF.h,
    P = PF.parts,
    S = PF.screens;
  const figs = (...list) => h("div.figs", {}, list);
  const tbl = (heads, rows) => h("div.table-wrap", {}, h("table.table", {}, h("thead", {}, h("tr", {}, heads.map((x) => h("th", { scope: "col" }, x)))), h("tbody", {}, rows)));
  const KIND_TONE = { Measured: "ok", Counted: "ok", Estimate: "made", "Not available": "off", "Not measured yet": "off" };
  const kindPill = (k) => h("span.status", { data: { tone: KIND_TONE[k] || "open" } }, k);

  // ------------------------------------------------------------------ Results
  S.results = {
    title: "Results",
    group: "Results",
    icon: "chart",
    sources: ["record/register", "record/github", "record/product", "record/plan"],
    sub: "Output, trends, the scorecard against the project's objectives, and who did what.",
    draw() {
      const v = PF.view(),
        c = v.c,
        gh = PF.github(),
        product = PF.store.record.product;
      const out = R.output(gh, PF.ZONE);
      const items = v.items;
      const score = (product.scorecard || []).map((s) => {
        const o = v.byId.get(s.objective);
        return h(
          "tr",
          {},
          h("td", {}, P.id(s.objective)),
          h("td.wide", {}, o ? P.opener(o.title, () => PF.openPanel({ item: s.objective })) : s.objective, h("div.sub", {}, "Measured by: " + (o ? o.raw.measure : ""))),
          h("td.wide", {}, s.now || "Not measured yet", s.note && h("div.sub", {}, s.note)),
          h("td", {}, kindPill(s.kind)),
        );
      });
      const measures = items.filter((i) => i.kind === "metric").map((m) => h("tr", {}, h("td", {}, P.id(m.id)), h("td.wide", {}, P.opener(m.title, () => PF.openPanel({ item: m.id }))), h("td", {}, h("b", {}, m.raw.value)), h("td.wide.sub", {}, m.raw.evidence)));
      return h(
        "div",
        {},
        figs(
          P.figure("pull requests merged, last 30 days", out.merged),
          P.figure("defects open", c.defectsOpen),
          P.figure("defects fixed, not yet checked", c.defectsMade),
          P.figure("defects checked afterwards", c.defectsChecked),
        ),
        P.section("Scorecard", "Each objective against what can be measured today", score.length ? tbl(["", "Objective", "Now", "Kind"], score) : P.empty("No scorecard yet.", "")),
        targets(),
        P.section(
          "Output over time",
          "",
          PF.chart({ title: "Pull requests merged", unit: "count per day", rows: out.days, series: [{ key: "merged", label: "Merged" }] }),
          PF.chart({ title: "Checks on GitHub", unit: "runs per day", rows: out.days, series: [{ key: "passed", label: "Passed" }, { key: "failed", label: "Failed" }, { key: "cancelled", label: "Cancelled" }] }),
        ),
        P.section("Who did what", "Merged pull requests by who opened the branch, last 30 days", tbl(["Who", "Merged"], out.who.map((w) => h("tr", {}, h("td.wide", {}, w.name), h("td.n", {}, String(w.merged)))))),
        P.section("Product measurements", "From the register. These count what the app sent, not what you dictated.", measures.length ? tbl(["", "What", "Value", "Source"], measures) : P.empty("No measurements in the register.", "")),
        projectMeasures(),
        installed(product),
        h("p.foot-note", {}, `GitHub through ${PF.date(gh.through)}. Register through ${PF.date(PF.store.record.register.through)}. Nothing here is a saving: these are counts.`),
      );
    },
  };
  /** The few targets the project really set, with their day. An objective without one is shown without one. */
  function targets() {
    const list = PF.store.record.plan.targets || [];
    return P.section("Targets", "Set by the project, each with its day", list.length ? tbl(["What", "Target", "By", "Last measured", "Kind"], list.map((t) => h("tr", {}, h("td.wide", {}, t.what), h("td", {}, h("b", {}, t.target)), h("td", {}, t.by ? PF.date(t.by, true) : ""), h("td.wide", {}, t.now, t.through ? h("span.sub", {}, " · " + PF.date(t.through, true)) : null), h("td", {}, kindPill(t.kind))))) : P.empty("No target has been set.", ""));
  }
  function projectMeasures() {
    const m = PF.store.record.measures;
    if (!m) return P.section("Project measurements", "", P.empty("The project's measurements were not read.", ""));
    return P.section("Project measurements", `Taken ${PF.date(m.through, true)}, read from ${m.from}`, tbl(["What", "Value", "Kind", "How"], m.rows.map((x) => h("tr", {}, h("td.wide", {}, x.what), h("td.wide", {}, h("b", {}, x.value)), h("td", {}, kindPill(x.kind)), h("td.wide.sub", {}, x.how)))));
  }
  function installed(product) {
    const rows = (product.installed || []).map((d) => h("tr", {}, h("td.wide", {}, d.device), h("td", {}, d.version), h("td", {}, d.readAt ? "Read " + PF.moment(d.readAt) : "From the handoff page"), h("td.wide.sub", {}, d.note || ""), h("td", {}, kindPill(d.kind || "Measured"))));
    return P.section("What is live", "Installed versions, each with when it was read", rows.length ? tbl(["Device", "Version", "When read", "Note", "Kind"], rows) : P.empty("Not recorded.", ""));
  }

  // ------------------------------------------------------------------ Reports: daily and weekly, kept inside the app
  S.reports = {
    title: "Reports",
    group: "Results",
    icon: "report",
    sources: ["reports"],
    sub: () => "What was done, compared with the report before, and how the last plan turned out. " + P.nextRunWords("report"),
    draw() {
      const all = [...PF.store.lists.reports.values()].sort((a, b) => String(b.day).localeCompare(String(a.day)) || String(b.kind).localeCompare(String(a.kind)));
      if (!all.length) return P.empty("No report has been written yet.", P.nextRunWords("report"));
      const pick = PF.state.filters.report && all.find((r) => r.id === PF.state.filters.report);
      const r = pick || all[0];
      const li = (list, fn) => h("ul.plain", {}, (list || []).map((x) => h("li", {}, fn(x))));
      const ref = (id) => (id && PF.view().byId.has(id) ? h("button.link", { type: "button", onclick: () => PF.openPanel({ item: id }) }, id) : id ? h("span.num", {}, id) : null);
      const OUT = { done: "Done", "not done": "Not done", changed: "Changed", open: "Still open" };
      return h(
        "div.split",
        {},
        h(
          "div.split-list",
          { role: "list" },
          all.map((x) => h("button.pick", { type: "button", role: "listitem", "aria-current": x.id === r.id ? "true" : null, onclick: () => ((PF.state.filters.report = x.id), PF.redraw()) }, h("b", {}, x.kind === "weekly" ? "Week ending " + PF.date(x.day, true) : `${PF.weekday(x.day).slice(0, 3)} ${PF.date(x.day, true)}`), h("span.sub", {}, x.kind === "weekly" ? "Weekly" : "Daily"))),
        ),
        h(
          "article.report",
          {},
          h("h2", {}, (r.kind === "weekly" ? "Weekly report, week ending " : "Daily report, ") + PF.date(r.day)),
          r.from && h("p.sub", {}, `Covers ${PF.moment(r.from)} to ${PF.moment(r.to)}: everything since the ${r.kind} report before it, evenings and weekends too.`),
          h("p.sub", {}, `Written ${PF.moment(r.built)}. ` + Object.entries(r.through || {}).map(([k, d]) => `${k === "github" ? "GitHub" : k[0].toUpperCase() + k.slice(1)} through ${PF.date(d, true)}`).join(" · ")),
          r.lead && h("p.lead", {}, r.lead),
          h("h3", {}, "What was done"),
          (r.done || []).length ? li(r.done, (d) => [d.what, " ", ref(d.ref), " ", d.link ? P.link(d.link, "Open") : null]) : h("p.none", {}, "Nothing was recorded as done."),
          h("h3", {}, "Breakdown"),
          tbl(["What", "Count", "Note"], (r.breakdown || []).map((b) => h("tr", {}, h("td.wide", {}, b.label), h("td.n", {}, b.value == null ? "Not counted" : String(b.value)), h("td.wide.sub", {}, b.note || "")))),
          h("h3", {}, r.compare && r.compare.with ? "Compared with " + PF.date(r.compare.with, true) : "Compared with the one before"),
          r.compare && (r.compare.rows || []).length
            ? tbl(["What", "Before", "Now", "Change"], r.compare.rows.map((x) => h("tr", {}, h("td.wide", {}, x.label), h("td.n", {}, x.before == null ? "Not counted" : String(x.before)), h("td.n", {}, x.now == null ? "Not counted" : String(x.now)), h("td.wide", {}, x.delta == null ? h("span.sub", {}, x.why || "No comparison") : x.delta === 0 ? "Same" : (x.delta > 0 ? "Up " : "Down ") + Math.abs(x.delta)))))
            : h("p.none", {}, (r.compare && r.compare.why) || "This is the first report, so there is nothing to compare with yet."),
          h("h3", {}, "Waiting on you"),
          r.waiting ? [h("p", {}, PF.plural(r.waiting.n, "item") + " when this was written."), li(r.waiting.top, (w) => [ref(w.id), " ", w.title])] : h("p.none", {}, "Not counted."),
          h("h3", {}, "The plan"),
          (r.plan || []).length ? li(r.plan, (p) => [p.what, " ", ref(p.ref)]) : h("p.none", {}, "No plan was written."),
          h("h3", {}, "How the last plan turned out"),
          (r.lastPlan || []).length ? tbl(["Planned", "Outcome", "Note"], r.lastPlan.map((p) => h("tr", {}, h("td.wide", {}, p.what, " ", ref(p.ref)), h("td", {}, OUT[p.outcome] || p.outcome), h("td.wide.sub", {}, p.note || "")))) : h("p.none", {}, "No earlier plan to check."),
          (r.notChecked || []).length ? [h("h3", {}, "Not checked"), li(r.notChecked, (x) => x)] : null,
        ),
      );
    },
  };

  // ------------------------------------------------------------------ Cost
  S.cost = {
    title: "Cost",
    group: "Results",
    icon: "coin",
    sources: ["record/product", "record/github", "waiting", "answers", "holds", "builds"],
    sub: "What the project spends or could spend. Each line says whether it was measured.",
    draw() {
      const product = PF.store.record.product,
        gh = PF.github();
      const out = R.output(gh, PF.ZONE);
      const costs = product.costs || [];
      const money = PF.view().items.filter((i) => i.source === "waiting" && i.open && !i.held && i.raw.money);
      return h(
        "div",
        {},
        P.section("Costs", "", costs.length ? tbl(["What", "Amount", "Kind", "Through", "Source"], costs.map((x) => h("tr", {}, h("td.wide", {}, x.what), h("td", {}, h("b", {}, x.value)), h("td", {}, kindPill(x.kind)), h("td", {}, x.through ? PF.date(x.through, true) : ""), h("td.wide.sub", {}, x.source || "")))) : P.empty("No costs recorded.", "")),
        P.section("Checks on GitHub", "Run time of the Verify check, from the start and end of each run", PF.chart({ title: "Verify run time", unit: "minutes per day, start to end, not billed minutes", rows: out.days, series: [{ key: "minutes", label: "Minutes" }] })),
        money.length ? P.section("Decisions that cost money", "Nothing is bought without your yes", P.list(money.map((i) => P.row(i, { actions: P.answerButtons(i, false), noStatus: true, facts: true })))) : null,
        h("p.foot-note", {}, "No saving is claimed anywhere on this screen. An estimate is marked as one."),
      );
    },
  };

  // ------------------------------------------------------------------ Plan and ideas
  S.plan = {
    title: "Plan and ideas",
    group: "Plan",
    icon: "map",
    sources: ["record/register", "record/plan", "waiting", "answers", "holds", "builds"],
    sub: "What happens next, suggestions, and what was not checked and why.",
    draw() {
      const v = PF.view(),
        plan = PF.store.record.plan;
      const work = v.items.filter((i) => i.kind === "initiative" && i.open && !i.held).sort((a, b) => R.STATUS.indexOf(b.status) - R.STATUS.indexOf(a.status) || a.id.localeCompare(b.id, "en", { numeric: true }));
      const sugg = v.waiting.all.filter((i) => i.ask === "S");
      const ideas = v.items.filter((i) => i.kind === "opportunity" && i.open && !i.held);
      const questions = v.items.filter((i) => i.kind === "question" && i.open);
      const lessons = v.items.filter((i) => i.kind === "lesson");
      return h(
        "div",
        {},
        P.section("Next", plan.through ? "Plan written " + PF.date(plan.through, true) : "", (plan.next || []).length ? h("ol.plan", {}, plan.next.map((n) => h("li", {}, h("b", {}, n.when ? n.when + ": " : ""), n.what, " ", n.ref && v.byId.has(n.ref) ? h("button.link", { type: "button", onclick: () => PF.openPanel({ item: n.ref }) }, n.ref) : null, n.needs && h("div.sub", {}, "Depends on: " + n.needs)))) : P.empty("No next steps were written.", "")),
        P.section("Work in the register, in order", "", P.list(work.map((i) => P.row(i, { reason: i.raw.after ? "After " + i.raw.after.join(", ") : null })), "No open work.")),
        P.section("Suggestions", "Improvements that are not problems yet. Say do it, or not now.", P.list(sugg.map((i) => P.row(i, { actions: P.answerButtons(i, false), noStatus: true, facts: true })), "No suggestions are waiting.")),
        P.section("Ideas in the register", "", P.list(ideas.map((i) => P.row(i, { reason: i.raw.size ? "Size " + i.raw.size : null })), "None.")),
        P.section("Open questions the work must answer", "", P.list(questions.map((i) => P.row(i, { reason: i.raw.answer_with ? "Answered by " + i.raw.answer_with : null })), "None.")),
        P.section("Not checked, and why", "", (plan.notChecked || []).length ? h("ul.plain.limits", {}, plan.notChecked.map((x) => h("li", {}, h("b", {}, x.what + ". "), x.why))) : P.empty("Nothing is listed as unchecked.", "")),
        lessons.length ? h("details.block", {}, h("summary", {}, `Lessons kept (${lessons.length})`), P.list(lessons.map((i) => P.row(i, { reason: i.raw.apply, noStatus: true })))) : null,
      );
    },
  };

  // ------------------------------------------------------------------ Options
  // What changed in the page itself, newest first. The scheduled runs change the record, not the page.
  PF.CHANGES = [
    { v: "5", day: "2026-12-24", what: ["Ready for a new repository: Results, Cost, Versions and Watch keep the older pull requests and checks beside the new ones, and a new pull request never counts as an older one with the same number."] },
    { v: "4", day: "2026-12-24", what: ["An answer you gave in a chat shows as answered, in your exact words, until it is carried out. You can change it here."] },
    { v: "3", day: "2026-12-23", what: ["Studio marks a picture that is older than what is installed as Earlier, no longer as a test build.", "Pictures of screens that were replaced are kept apart under Old screens."] },
    { v: "2", day: "2026-12-23", what: ["Studio compares each picture with the version of its own app, because the Mac and the iPhone can be on different ones.", "Studio reads the new layout's tabs.", "A picture taken in the evening has the right day."] },
    { v: "1", day: "2026-12-23", what: ["First version. Today, Waiting on you, The work, Reminders, Watch, Activity, Results, Reports, Cost, Plan and ideas, Workbench and Versions, all on the real record.", "Installs as a Mac app with a menu bar item, notifications and a shortcut that works anywhere."] },
  ];
  S.options = {
    title: "Options",
    group: "",
    icon: "gear",
    sources: [],
    sub: "Look, alerts, the Mac app, and how this app works.",
    draw() {
      const s = PF.settings();
      const seg = (name, value, opts) =>
        h("div.seg", { role: "group", "aria-label": name }, opts.map(([val, label]) => h("button", { type: "button", "aria-pressed": value === val ? "true" : "false", onclick: () => (PF.setSetting({ [name]: val }).then(PF.applyTheme), setTimeout(PF.applyTheme, 0), PF.toast("Saved.")) }, label)));
      const rec = PF.store.record;
      const src = [
        ["The register", rec.register, "docs/intelligence/register.jsonl, read from " + ((rec.register && rec.register.from) || "main")],
        ["GitHub", rec.github, "pull requests and checks"],
        ...(rec.archive ? [["GitHub, the archived repository", rec.archive, "its pull requests and checks, as last read. They no longer change"]] : []),
        ["The product's dates", rec.product, "signing, provider dates, installed versions, costs"],
        ["The job list", rec.jobs, "what runs by itself"],
        ["The map of the product", rec.studio, "read from the Swift source"],
        ["The pictures", rec.previews, "real screens from the simulator and from GitHub"],
        ["The plan", rec.plan, "next steps and what was not checked"],
        ["The measurements", rec.measures, "docs/intelligence/GOVERNANCE.md"],
      ];
      return h(
        "div",
        {},
        P.section("Look", "", h("div.opt", {}, h("span", {}, "Theme"), seg("theme", s.theme, [["auto", "Match the system"], ["light", "Light"], ["dark", "Dark"]]))),
        PF.desktopOptions ? PF.desktopOptions() : null,
        P.section(
          "How fresh the record is",
          "",
          tbl(["Source", "Runs through", "Written", "What it is"], src.map(([name, doc, what]) => h("tr", {}, h("td.wide", {}, name), h("td", {}, doc && doc.through ? PF.date(doc.through, true) : h("span.sub", {}, "Not read")), h("td", {}, doc && doc.built ? PF.moment(doc.built) : ""), h("td.wide.sub", {}, what)))),
          h("p.sub", {}, "Fresh figures go into the app's database. The page itself changes rarely, so the Mac app does not keep asking for permissions."),
        ),
        P.section(
          "What this app can and cannot do",
          "",
          h(
            "ul.plain.limits",
            {},
            [
              ["It reads the project and writes only to its own database.", "Your answers, notes, reminders, holds, saved views, drafts and settings are yours. No run and no update of the page clears them."],
              ["It never merges, releases, deletes or buys.", "A yes here is saved as your answer. A Claude thread carries it out and reports back in Activity."],
              ["Studio shows real pictures, not a running app.", "Personal Flow is a native iPhone and Mac app, and this page cannot run one inside itself. Each picture names the build and the day it was taken. A change you mark becomes a build request, because every change to a native app needs code."],
              ["It shows work as running only when a thread said so.", "A build request reads In progress only with a named thread heard from in the last 6 hours."],
              ["It keeps counts, not content.", "Nothing you dictated is here. The repository holds the app's code and no data."],
            ].map(([a, b]) => h("li", {}, h("b", {}, a + " "), b)),
          ),
        ),
        P.section("What changed", "In the page itself", h("ul.plain", {}, PF.CHANGES.map((c) => h("li", {}, h("b", {}, `Version ${c.v}, ${PF.date(c.day)}. `), c.what.join(" "))))),
        P.section("Keyboard", "", h("button.btn", { type: "button", onclick: PF.showKeys }, "Show the shortcuts"), h("p.sub", {}, "Command K finds any item, screen or action.")),
        P.section("How you use it", "", h("p.sub", {}, "The app counts which screens you open and which buttons you press, by day, in its own private database. An improve run reads those counts to fix what misled you. " + P.nextRunWords("improve") + " It records no text.")),
      );
    },
  };
})();
