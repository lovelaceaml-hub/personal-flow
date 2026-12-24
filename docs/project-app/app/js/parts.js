// Pieces every screen shares: the loading, empty and error blocks, rows, status words, and the side panel
// that opens for any item with its full record, history, notes and next step.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules,
    h = PF.h;
  const P = (PF.parts = {});

  // ------------------------------------------------------------------ the four states of a screen
  P.loading = (what) => h("div.state", { role: "status" }, h("i.spin"), h("p", {}, what || "Reading the record"));
  P.empty = (title, text, action) => h("div.state.empty", {}, h("p.state-title", {}, title), text && h("p", {}, text), action || null);
  P.error = (what, why) =>
    h(
      "div.state.error",
      { role: "alert" },
      h("p.state-title", {}, what),
      h("p", {}, why || "Check the connection."),
      h("button.btn", { type: "button", onclick: () => location.reload() }, "Try again"),
    );
  /** Show a screen only when the sources it reads are there. Otherwise say which one is loading, missing or failed. */
  const NAMES = {
    "record/register": "the register",
    "record/github": "the GitHub record",
    "record/archive": "the pull requests of the archived repository",
    "record/product": "the product's dates",
    "record/jobs": "the job list",
    "record/studio": "the map of the product",
    "record/previews": "the pictures of the product",
    "record/plan": "the plan",
    waiting: "what waits on you",
    builds: "the build notes",
    reports: "the reports",
    activity: "the activity feed",
    reminders: "your reminders",
    changes: "your build requests",
    versions: "your saved versions",
    drafts: "your drafts",
    views: "your saved views",
  };
  P.gate = function (sources, draw) {
    const st = PF.store.status;
    const gh = PF.store.record.github;
    if (gh && gh.archive && sources.includes("record/github")) sources = [...sources, "record/archive"];
    const bad = sources.find((s) => st[s] === "error");
    if (bad) return P.error(`Could not load ${NAMES[bad] || bad}.`, PF.store.errors[bad] || PF.store.errors.all);
    const wait = sources.find((s) => st[s] === "loading" || st[s] === "slow");
    if (wait) return P.loading(st[wait] === "slow" ? `Still reading ${NAMES[wait] || wait}. It is slow to arrive.` : `Reading ${NAMES[wait] || wait}`);
    const none = sources.find((s) => st[s] === "missing");
    if (none)
      return P.empty(
        `Nothing has written ${NAMES[none] || none} yet.`,
        "A Claude run fills it in. " + P.nextRunWords("figures"),
      );
    return draw();
  };
  /** When the next scheduled run of a kind happens, from the job list. Says so when no such job is switched on. */
  P.nextRunWords = function (use) {
    const jobs = (PF.store.record.jobs && PF.store.record.jobs.jobs) || [];
    const job = jobs.find((j) => j.use === use && j.on);
    if (!job) return "No run is scheduled for this yet.";
    return `Next run: ${job.when}.`;
  };

  // ------------------------------------------------------------------ small pieces
  const TONE = { Identified: "open", Investigating: "open", Planned: "open", "In progress": "open", "Awaiting authorization": "you", Blocked: "bad", Implemented: "made", Verified: "ok", Closed: "off" };
  /** The status word. A status the app could not read says so with the register's own word. */
  P.status = (item) =>
    item.status
      ? h("span.status", { data: { tone: TONE[item.status] || "open" } }, item.status)
      : h("span.status", { data: { tone: "bad" }, title: "The register's word for this is not one the app knows" }, "Status not read: " + (item.statusRaw || "none"));
  P.id = (id) => h("span.num", {}, id);
  /** D, Q, R or S as a plain mark with its word. */
  P.ask = (kind) => h("span.ask", { data: { kind }, title: R.askWord(kind) }, kind);
  P.due = function (item) {
    if (!item.due) return null;
    const n = item.daysLeft;
    const tone = item.open && n < 0 ? "bad" : item.open && n <= 7 ? "soon" : "";
    return h("span.due", { data: { tone } }, `${item.dueWord} ${PF.date(item.due, true)}`, item.open ? h("span.sub", {}, " · " + PF.inDays(n)) : null);
  };
  /** A figure with the day it runs through underneath. */
  P.figure = (label, fig, onclick) =>
    h(
      onclick ? "button.fig" : "div.fig",
      onclick ? { type: "button", onclick } : {},
      h("b", { data: { none: fig.value == null ? "1" : "" } }, PF.num(fig)),
      h("span", {}, label),
      h("small", {}, fig.value == null ? "source not read" : PF.through(fig)),
    );
  /** The register's open count, and how many of those are already in Waiting on you. */
  P.registerOpen = (c, onclick) => P.figure("open in the register" + (c.workAsked.value ? `, ${c.workAsked.value} of them waiting on you` : ""), c.workOpen, onclick);
  P.section = (title, sub, ...kids) =>
    h("section.block", {}, h("div.block-head", {}, h("h2", {}, title), sub && h("span.sub", {}, sub)), ...kids);
  P.list = (rows, emptyText) => (rows.length ? h("div.rows", {}, rows) : h("div.rows", {}, h("p.none", {}, emptyText || "Nothing here.")));
  P.link = (href, text) => (/^https:\/\//.test(href || "") ? h("a", { href, target: "_blank", rel: "noopener" }, text) : h("span", {}, text));

  /** The title of a row, as the one button that opens it. J, K and Tab move between these. */
  P.opener = (title, fn) => h("button.row-title", { type: "button", data: { open: "1" }, onclick: fn }, title);

  /** One row for any item: number, title, a line of facts. Opens the side panel. */
  P.row = function (item, opts) {
    const o = opts || {};
    const open = () => PF.openPanel({ item: item.id });
    return h(
      "div.row",
      {
        data: { id: item.id, you: item.source === "waiting" && !item.answer && item.open ? "1" : "" },
        onclick: (e) => !e.target.closest("button,a,input,textarea,select") && open(),
      },
      h("div.row-main", {}, item.ask ? P.ask(item.ask) : null, P.id(item.id), P.opener(item.title, open)),
      h(
        "div.row-facts",
        {},
        o.reason && h("span.reason", {}, o.reason),
        !item.ask && h("span.kind", {}, item.kindWord),
        o.weight ? h("span.sub", {}, o.weight) : item.worth ? h("span.sub", {}, item.worth) : null,
        P.due(item),
        !o.noStatus && P.status(item),
        item.held && h("span.status", { data: { tone: "off" } }, "On hold"),
      ),
      o.actions ? h("div.row-actions", {}, o.actions) : null,
      o.facts || o.stakes ? P.stakes(item, o.facts) : null,
    );
  };

  /** What a press would mean, beside the buttons: the facts, what yes costs, what is recommended, and what
      happens if they stay quiet. A yes is never asked for without its cost in sight. */
  P.stakes = function (item, all) {
    const w = item.raw || {};
    if (item.source !== "waiting" || item.answer) return null;
    const part = (label, text) => (text ? h("span", {}, h("b", {}, label + " "), text) : null);
    const parts = [all && w.facts ? h("p", {}, w.facts) : null, h("p", {}, part("Cost:", w.cost), " ", part("Recommended:", w.recommend), " ", part("Where:", w.where), " ", part(item.ask === "Q" ? "If you stay quiet:" : "", item.ask === "Q" ? w.assume : null))];
    if (item.stale) parts.unshift(h("p.changed", {}, `This changed after you answered “${sayWords(item.stale)}” on ${PF.moment(item.stale.at)}. That answer no longer counts, so it asks again.`));
    return parts.some((p) => p && p.textContent.trim()) ? h("div.row-stakes", {}, parts) : null;
  };

  // ------------------------------------------------------------------ answering what waits on them
  /** The buttons for a waiting item. Each press saves their own answer, shows it at once and offers Undo. */
  P.answerButtons = function (item, wide) {
    if (item.answer && item.answer.inChat) {
      return h(
        "div.answer-said",
        {},
        h("span", {}, "You said in a chat: ", h("b", {}, "“" + item.answer.text + "”"), h("span.sub", {}, " · " + PF.moment(item.answer.at))),
        h("button.link", { type: "button", onclick: () => PF.openPanel({ item: item.id, focus: "words" }) }, "Change it"),
      );
    }
    if (item.answer) {
      return h(
        "div.answer-said",
        {},
        h("span", {}, "You said: ", h("b", {}, sayWords(item.answer)), h("span.sub", {}, " · " + PF.moment(item.answer.at))),
        h("button.link", { type: "button", onclick: () => PF.say(PF.unanswer(item.id), "Answer taken back.") }, "Take back"),
      );
    }
    const say = (value, text) => {
      const done = PF.answer(item, value, text);
      PF.say(done, `${item.id}: saved. ${pickupWords()}`);
      PF.used("action", "answer-" + item.ask);
    };
    const words = () => PF.openPanel({ item: item.id, focus: "words" });
    const kind = item.ask;
    const btn = (label, fn, cls) => h("button.btn" + (cls || ""), { type: "button", onclick: fn }, label);
    if (kind === "D") return h("div.answer", {}, btn("Yes", () => say("yes"), ".you"), btn("No", () => say("no")), wide && btn("Answer in words", words));
    if (kind === "Q") return h("div.answer", {}, btn("Answer", words, ".you"), item.raw.assume && btn("Use your assumption", () => say("text", "Go with your assumption: " + item.raw.assume)));
    if (kind === "R") return h("div.answer", {}, btn("I did it", () => say("done"), ".you"), wide && btn("Answer in words", words));
    return h("div.answer", {}, btn("Do it", () => say("yes"), ".you"), btn("Not now", () => say("later")), wide && btn("Answer in words", words));
  };
  const sayWords = (a) => ({ yes: "Yes", no: "No", done: "Done", later: "Not now" })[a.value] || a.text;
  P.sayWords = sayWords;
  const pickupWords = () => {
    const jobs = (PF.store.record.jobs && PF.store.record.jobs.jobs) || [];
    const job = jobs.find((j) => j.use === "figures" && j.on);
    return job ? `A Claude run reads it at the next check (${job.when}).` : "No run is scheduled to read it yet. Tell a Claude thread.";
  };
  P.pickupWords = pickupWords;

  // ------------------------------------------------------------------ the side panel: one item, whole
  const LABELS = {
    why: "Why",
    measure: "Measured by",
    done_when: "Done when",
    evidence: "Evidence",
    result: "Result",
    impact: "If it happens",
    response: "Response",
    if_wrong: "If this is wrong",
    test: "How to test it",
    revisit_if: "Look again if",
    answer_with: "Answered by",
    apply: "What to do",
    value: "Value",
    size: "Size",
    confidence: "Confidence",
    expected: "Expected",
    owner: "Owner",
    severity: "Severity",
    where: "Where",
    cause: "Cause",
    action: "What was done or is planned",
    measured: "Measured",
    check: "How it is checked",
    checked: "Checked afterwards",
    blocked_by: "Blocked by",
    recommend: "Recommended",
    cost: "Cost",
    choice: "The choice",
    next: "Next step",
    source: "Source",
  };
  const fact = (label, value) => (value == null || value === "" ? null : h("div.fact", {}, h("dt", {}, label), h("dd", {}, value)));
  const refs = (ids) => {
    const v = PF.view();
    return h(
      "span.refs",
      {},
      [].concat(ids).map((id) => {
        const it = v.byId.get(id);
        return h("button.link", { type: "button", onclick: () => PF.openPanel({ item: id }), title: it ? it.title : "" }, it ? R.nameOf(it) : id);
      }),
    );
  };

  /** What happens next with an item, in one plain line. Never empty: an item is never a dead end. */
  P.nextStep = function (item) {
    const raw = item.raw || {};
    if (item.held) return "On hold in your words. Take it off hold to bring it back.";
    if (item.source === "waiting") {
      if (raw.closed) return "Closed: " + (raw.closed.how || "done") + ".";
      if (item.answer && item.answer.inChat) return raw.next || "Not carried out yet.";
      if (item.answer) return "Your answer is saved. " + pickupWords();
      if (item.ask === "Q" && raw.assume) return "Answer it, or stay quiet and work goes on with this: " + raw.assume;
      return { D: "Say yes or no.", Q: "Answer it.", R: "Do the step, then press I did it.", S: "Say do it, or not now." }[item.ask] || "Answer it.";
    }
    if (item.source === "change") {
      const b = item.build;
      if (raw.cancelled) return "You cancelled this request.";
      if (!b) return "Not picked up yet. " + pickupWords();
      if (item.status === "Awaiting authorization") return "Try it, then answer the decision that asks to release it.";
      const run = R.buildRunning(b, Date.now());
      if (item.status === "In progress") return run.running ? "A thread is building it now." : "Marked in progress. " + run.why;
      return b.next || "Waiting for the building thread's next note.";
    }
    if (item.source === "reminder") return item.open ? "Press Done when it is done." : "Done.";
    if (raw.next) return raw.next;
    if (item.kind === "defect" && item.open) {
      const fix = PF.view().items.find((i) => i.raw && i.raw.fixes && i.raw.fixes.includes(item.id));
      return fix ? `Fixed by ${fix.id} (${(fix.status || "").toLowerCase()}): ${fix.title}.` : "No work is planned for this yet. Ask for it with a note or a build request.";
    }
    if (item.status === "Implemented") return "Made. It still needs the real result checked before it reads Verified.";
    if (item.due && item.open) return `${item.dueWord} ${PF.date(item.due)}.`;
    if (raw.done_when && item.open) return "Done when: " + raw.done_when + ".";
    if (raw.answer_with) return "Answered by: " + raw.answer_with + ".";
    if (raw.test) return "Test: " + raw.test + ".";
    return item.open ? "Open. Add a note to say what you want done." : "Nothing more to do.";
  };

  P.panelFor = function (id, opts) {
    const v = PF.view();
    const item = v.byId.get(id);
    if (!item) return P.empty(`${id} is not in the record.`, "It may have been renamed in the register. Search for its title with Command K.");
    const raw = item.raw || {};
    const kids = [];
    const head = h(
      "header.panel-head",
      {},
      h("div.panel-id", {}, item.ask ? P.ask(item.ask) : null, P.id(item.id), h("span.kind", {}, item.ask ? R.askWord(item.ask) : item.kindWord)),
      h("h2", { id: "panel-title", tabindex: "-1" }, item.title),
      h("div.panel-facts", {}, P.status(item), P.due(item), item.worth && h("span.sub", {}, item.worth)),
    );
    kids.push(head);
    kids.push(h("p.next", {}, h("b", {}, "Next: "), P.nextStep(item)));

    if (item.stale) kids.push(h("p.changed", {}, `This changed after you answered “${sayWords(item.stale)}” on ${PF.moment(item.stale.at)}. That answer no longer counts, so it asks again.`));
    if (item.source === "waiting") kids.push(waitingBody(item, opts));
    else if (item.source === "change") kids.push(PF.studio ? PF.studio.changeBody(item) : null);
    else if (item.source === "reminder") kids.push(reminderBody(item));
    else kids.push(registerBody(item));

    // history: every Activity line that names this item
    const lines = PF.activityRows().filter((r) => r.ref === id || (r.refs || []).includes(id));
    kids.push(
      h(
        "section.panel-sec",
        {},
        h("h3", {}, "History"),
        h(
          "ul.history",
          {},
          item.added && h("li", {}, h("time", {}, PF.date(item.added, true)), "Added to the record"),
          lines
            .slice()
            .reverse()
            .map((r) => h("li", {}, h("time", {}, PF.moment(r.at)), `${r.who}: ${r.what}`)),
          item.closed && h("li", {}, h("time", {}, PF.date(item.closed, true)), "Closed in the record"),
          !item.added && !lines.length && !item.closed && h("li.none", {}, "No history lines yet."),
        ),
      ),
    );

    // their notes, which only they write and no update clears
    const note = h("textarea", { id: "note-" + id, rows: 2, placeholder: "Add a note", "aria-label": "Add a note to " + id });
    const save = () => {
      const text = note.value.trim();
      if (!text) return PF.toast("Write the note first.");
      PF.say(PF.addNote(id, text), "Note saved.").then((ok) => ok && PF.sent("note-" + id, text));
    };
    note.addEventListener("keydown", (e) => (e.metaKey || e.ctrlKey) && e.key === "Enter" && save());
    kids.push(
      h(
        "section.panel-sec",
        {},
        h("h3", {}, "Your notes"),
        h(
          "ul.notes",
          {},
          PF.notesOf(id).map((n) =>
            h("li", {}, h("p", {}, n.text), h("small", {}, PF.moment(n.at), " ", h("button.link", { type: "button", onclick: () => PF.say(PF.dropNote(n.id), "Note deleted.") }, "Delete"))),
          ),
        ),
        h("div.note-add", {}, note, h("button.btn", { type: "button", onclick: save }, "Save note")),
      ),
    );

    // hold: off the lists, in their exact words
    kids.push(holdBlock(item));
    kids.push(
      h(
        "footer.panel-foot",
        {},
        h("button.btn", { type: "button", onclick: () => PF.ask.open({ item }) }, PF.icon("spark", 15), "Ask Claude about this"),
        h("button.btn", { type: "button", onclick: () => PF.openReminderForm({ item: id, title: "Follow up on " + id, kind: "followup" }) }, PF.icon("bell", 15), "Remind me"),
      ),
    );
    return h("div.panel-body", {}, kids);
  };

  function registerBody(item) {
    const e = item.raw;
    return h(
      "dl.facts",
      {},
      fact("Kind", item.kindWord + (item.statusRaw ? ` (the register says "${item.statusRaw}")` : "")),
      Object.keys(LABELS).map((k) => fact(LABELS[k], e[k])),
      e.serves && fact("Serves", refs(e.serves)),
      e.fixes && e.fixes.length && fact("Fixes", refs(e.fixes)),
      e.after && e.after.length && fact("Comes after", refs(e.after)),
      e.review_by && fact("Look again", PF.date(e.review_by)),
      fact("Added", e.added && PF.date(e.added)),
      fact("Closed", e.closed && PF.date(e.closed)),
      e.verified && fact("Verified", typeof e.verified === "string" ? e.verified : "Yes"),
      e.reviewed && fact("Last reviewed", PF.date(e.reviewed)),
      fact("Where it lives", "docs/intelligence/register.jsonl in the repository. The app only reads it."),
    );
  }

  function waitingBody(item, opts) {
    const w = item.raw;
    const words = h("textarea", { id: "words-" + item.id, rows: 3, placeholder: "Your answer, in your own words", "aria-label": "Your answer to " + item.id });
    const send = () => {
      const text = words.value.trim();
      if (!text) return PF.toast("Write your answer first.");
      const done = PF.answer(item, "text", text);
      done.then((ok) => ok && PF.sent("words-" + item.id, text));
      PF.say(done, `${item.id}: saved. ${pickupWords()}`);
    };
    if (opts && opts.focus === "words") setTimeout(() => words.focus(), 60);
    return h(
      "div",
      {},
      h(
        "dl.facts",
        {},
        fact("The facts", w.facts),
        fact("What yes costs", w.cost),
        fact("What I recommend", w.recommend),
        fact("If you stay quiet", w.assume ? "I will assume: " + w.assume : item.ask === "D" ? "Nothing happens. Silence is not a yes." : null),
        fact("Where", w.where),
        fact("What it unblocks", w.unblocks),
        fact("Worth", w.worth),
        fact("By", w.by ? `${PF.date(w.by)} (${PF.inDays(item.daysLeft)})${w.byWhy ? ". " + w.byWhy : ""}` : "No date"),
        fact("Waiting since", w.since && PF.date(w.since)),
        fact("Source", w.source),
        w.links && w.links.length && fact("About", refs(w.links)),
        w.build && fact("Build request", refs(w.build)),
        w.url && fact("Open", P.link(w.url, w.urlText || "Open the page")),
      ),
      !w.closed &&
        h(
          "section.panel-sec",
          {},
          h("h3", {}, "Your answer"),
          P.answerButtons(item, false),
          item.answer && item.answer.inChat && h("p.sub", {}, item.answer.how),
          (!item.answer || item.answer.inChat) && h("div.note-add", {}, words, h("button.btn", { type: "button", onclick: send }, "Send answer")),
          h("p.sub", {}, "Only your own press or words count as a yes. Silence stays pending."),
        ),
    );
  }

  function reminderBody(item) {
    const r = item.raw;
    return h(
      "div",
      {},
      h("dl.facts", {}, fact("Due", PF.date(r.due)), fact("Repeats", r.repeat ? "Every " + r.repeat : "No"), fact("About", r.item ? refs(r.item) : null), fact("Note", r.note)),
      h(
        "div.answer",
        {},
        item.open && h("button.btn.primary", { type: "button", onclick: () => PF.finishReminder(r.id) }, "Done"),
        h("button.btn", { type: "button", onclick: () => PF.openReminderForm(r) }, "Change"),
        item.open && h("button.btn", { type: "button", onclick: () => PF.say(PF.changeReminder(r.id, { due: R.addDays(PF.today(), 1) }), "Moved to tomorrow.") }, "Tomorrow"),
        h("button.btn.danger", { type: "button", onclick: () => (PF.closePanel(), PF.say(PF.dropReminder(r.id), "Reminder deleted.")) }, "Delete"),
      ),
    );
  }

  function holdBlock(item) {
    if (item.held)
      return h(
        "section.panel-sec",
        {},
        h("h3", {}, "On hold"),
        h("blockquote", {}, item.held.words),
        h("p.sub", {}, "Your words, " + PF.moment(item.held.at) + ". It is off every list and count until you take it off hold."),
        h("button.btn", { type: "button", onclick: () => PF.say(PF.unhold(item.id), "Off hold.") }, "Take off hold"),
      );
    const words = h("input", { id: "hold-" + item.id, type: "text", placeholder: "Why, in your words", "aria-label": "Why this is on hold" });
    return h(
      "details.panel-sec",
      {},
      h("summary", {}, "Put on hold"),
      h("p.sub", {}, "It leaves every list and count. Your exact words are kept and shown with it."),
      h(
        "div.note-add",
        {},
        words,
        h(
          "button.btn",
          {
            type: "button",
            onclick: () => {
              const text = words.value.trim();
              if (!text) return PF.toast("Say why first. Your words are what puts it on hold.");
              PF.say(PF.hold(item.id, text), item.id + " is on hold.").then((ok) => ok && PF.sent("hold-" + item.id, text));
            },
          },
          "Hold",
        ),
      ),
    );
  }

  /** All activity lines, oldest first. A document is one line, or a day's bundle of lines. */
  PF.activityRows = function () {
    const map = PF.store.lists.activity;
    if (!map) return [];
    const rows = [];
    for (const doc of map.values()) {
      if (Array.isArray(doc.rows)) rows.push(...doc.rows);
      else if (doc.at) rows.push(doc);
    }
    return rows.sort((a, b) => String(a.at).localeCompare(String(b.at)));
  };
})();
