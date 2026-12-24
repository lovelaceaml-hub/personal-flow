// The shell: which screen is up, the side bar, the bottom bar on a phone, the side panel, keyboard shortcuts,
// and putting everything back after the page is updated.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules,
    h = PF.h,
    P = PF.parts;

  // Screens grouped by what they do. Each names the sources it reads, so it can say which one is missing.
  const GROUPS = ["Today", "Work", "Watch", "Results", "Plan", "Studio"];
  const ORDER = ["today", "waiting", "work", "reminders", "watch", "activity", "results", "reports", "cost", "plan", "studio", "versions", "options"];
  const KEYS = { today: "t", waiting: "w", work: "l", reminders: "r", watch: "a", activity: "f", results: "s", reports: "e", cost: "c", plan: "p", studio: "u", versions: "v", options: "o" };
  PF.KEYS = KEYS;

  PF.state = { screen: "today", panel: null, filters: {}, more: false };
  const typed = {}; // what they have typed and not sent, by field id, so an update of the page does not lose it

  // ------------------------------------------------------------------ moving between screens
  const fromHash = () => {
    const name = location.hash.replace(/^#/, "");
    return PF.screens[name] ? name : null;
  };
  PF.go = function (name) {
    if (!PF.screens[name]) return;
    PF.state.more = false;
    if (location.hash !== "#" + name) location.hash = name;
    else show(name);
  };
  function show(name) {
    if (PF.state.screen !== name) window.scrollTo(0, 0);
    PF.state.screen = name;
    PF.used("screen", name);
    draw(true);
    const main = document.getElementById("main");
    if (main) main.scrollTop = 0;
  }
  addEventListener("hashchange", () => show(fromHash() || "today"));

  // ------------------------------------------------------------------ drawing
  const busy = (root) => {
    const a = document.activeElement;
    return !!(a && root.contains(a) && /^(INPUT|TEXTAREA|SELECT)$/.test(a.tagName));
  };
  // Which folded parts are open, by their place on the screen, so a redraw does not close what was opened.
  const foldsOf = (root) => [...root.querySelectorAll("details")].map((d) => [(d.querySelector("summary") || {}).textContent.replace(/\d+/g, ""), d.open]);
  function putFolds(root, folds) {
    [...root.querySelectorAll("details")].forEach((d, i) => {
      const was = folds[i];
      if (was && was[0] === d.querySelector("summary").textContent.replace(/\d+/g, "") && !d.classList.contains("pop")) d.open = was[1];
    });
  }
  let drawn = "";
  let dirty = false;
  function draw(force) {
    const main = document.getElementById("main"),
      panel = document.getElementById("panel");
    drawSide();
    drawTabs();
    drawSaved();
    // a field they are typing in is never rebuilt under them: the screen waits until they leave it
    if (!force && (busy(main) || busy(panel))) {
      dirty = true;
      return;
    }
    dirty = false;
    // a forced redraw puts the cursor back in the field it was in (what was typed is refilled below)
    const held = document.activeElement && document.activeElement.id && /^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement.tagName) ? document.activeElement.id : null;
    const screen = PF.screens[PF.state.screen] || PF.screens.today;
    const top = main.scrollTop;
    const folds = drawn === PF.state.screen ? foldsOf(main) : null;
    let body;
    try {
      body = P.gate(screen.sources || [], () => screen.draw());
    } catch (err) {
      console.error(err);
      body = P.error("This screen could not be drawn.", String((err && err.message) || err));
    }
    PF.fill(main, 
      h("header.screen-head", {}, h("h1", {}, screen.title), screen.sub && h("p.sub", {}, typeof screen.sub === "function" ? screen.sub() : screen.sub), screen.tools ? h("div.screen-tools", {}, screen.tools()) : null),
      body,
    );
    if (folds) putFolds(main, folds);
    drawn = PF.state.screen;
    main.scrollTop = top;
    drawPanel(force);
    refill();
    if (held) {
      const again = document.getElementById(held);
      if (again && document.activeElement !== again) again.focus({ preventScroll: true });
    }
  }
  PF.redraw = () => draw(true);
  addEventListener("focusout", () => dirty && setTimeout(() => !busy(document.body) && draw(), 0));
  PF.changed = () => {
    PF.changeCount++;
    PF.applyTheme(); // it may have been changed in another window
    draw();
    PF.desktopTick && PF.desktopTick();
  };

  function drawSide() {
    const side = document.getElementById("side");
    const c = PF.view().c;
    const badge = { waiting: c.needsYou, watch: c.watchBad, reminders: c.remindersDue };
    const item = (id) => {
      const s = PF.screens[id];
      const n = badge[id] && badge[id].value;
      return h(
        "a.nav",
        { href: "#" + id, "aria-current": PF.state.screen === id ? "page" : null, title: `${s.title} (g then ${KEYS[id]})` },
        PF.icon(s.icon, 17),
        h("span", {}, s.title),
        n ? h("b.badge", { data: { you: id === "waiting" ? "1" : "" }, "aria-label": { waiting: `${n} need you`, watch: `${n} already bad`, reminders: `${n} due` }[id] }, n) : null,
      );
    };
    PF.fill(side, 
      h("div.brand", {}, h("span.mark", {}, PF.icon("wave", 18)), h("span", {}, "Personal Flow Desk")),
      h("button.search", { type: "button", onclick: () => PF.palette.open(), "aria-label": "Find anything" }, PF.icon("search", 15), h("span", {}, "Find anything"), h("kbd", {}, "⌘K")),
      h(
        "nav",
        { "aria-label": "Screens" },
        GROUPS.map((g) => h("div.nav-group", {}, h("p", {}, g), ORDER.filter((id) => PF.screens[id] && PF.screens[id].group === g).map(item))),
      ),
      h("div.side-foot", {}, item("options"), h("div#saved.saved", { role: "status" })),
    );
  }
  function drawSaved() {
    const el = document.getElementById("saved");
    if (!el) return;
    const s = PF.store.saving,
      meta = PF.store.record.meta;
    const line =
      PF.store.where === "none"
        ? "Not connected. Nothing can be saved."
        : s.state === "saving" || PF.pending()
          ? "Saving"
          : s.state === "error"
            ? s.error
            : s.state === "saved"
              ? "Saved " + PF.time(s.at)
              : "";
    el.dataset.state = PF.store.where === "none" || s.state === "error" ? "bad" : "";
    PF.fill(el, h("span", {}, line), meta && meta.built ? h("small", {}, "Record written " + PF.moment(meta.built)) : null);
  }
  function drawTabs() {
    const bar = document.getElementById("tabbar");
    const c = PF.view().c;
    const tab = (id, label) =>
      h("a", { href: "#" + id, "aria-current": PF.state.screen === id ? "page" : null }, PF.icon(PF.screens[id].icon, 20), h("span", {}, label || PF.screens[id].title), id === "waiting" && c.needsYou.value ? h("b.badge", { data: { you: "1" } }, c.needsYou.value) : null);
    const main4 = ["today", "waiting", "work", "watch"];
    PF.fill(bar, 
      ...main4.map((id) => tab(id, id === "waiting" ? "Waiting" : id === "work" ? "Work" : null)),
      h(
        "button",
        { type: "button", "aria-expanded": PF.state.more ? "true" : "false", "aria-current": !main4.includes(PF.state.screen) ? "page" : null, onclick: () => ((PF.state.more = !PF.state.more), drawMore()) },
        PF.icon("more", 20),
        h("span", {}, "More"),
      ),
    );
    drawMore();
  }
  function drawMore() {
    const sheet = document.getElementById("more");
    sheet.hidden = !PF.state.more;
    if (!PF.state.more) return;
    PF.fill(sheet, 
      h("div.sheet-head", {}, h("b", {}, "All screens"), h("button.icon-btn", { type: "button", "aria-label": "Close", onclick: () => ((PF.state.more = false), drawMore()) }, PF.icon("x", 16))),
      ...ORDER.filter((id) => PF.screens[id]).map((id) => h("a.nav", { href: "#" + id, "aria-current": PF.state.screen === id ? "page" : null }, PF.icon(PF.screens[id].icon, 18), h("span", {}, PF.screens[id].title))),
      h("button.nav", { type: "button", onclick: () => ((PF.state.more = false), drawMore(), PF.palette.open()) }, PF.icon("search", 18), h("span", {}, "Find anything")),
    );
  }

  // ------------------------------------------------------------------ the side panel
  let lastFocus = null,
    drawnItem = "";
  PF.openPanel = function (panel) {
    if (!PF.state.panel) lastFocus = document.activeElement;
    PF.state.panel = panel;
    PF.used("action", "open-item");
    drawPanel(true);
    const title = document.getElementById("panel-title");
    if (title && !(panel && panel.focus)) title.focus();
  };
  PF.closePanel = function () {
    PF.state.panel = null;
    drawPanel(true);
    if (lastFocus && document.contains(lastFocus)) lastFocus.focus();
  };
  function drawPanel(force) {
    const el = document.getElementById("panel"),
      p = PF.state.panel;
    document.getElementById("app").dataset.panel = p ? "1" : "";
    el.hidden = !p;
    if (!p) return el.replaceChildren();
    if (!force && busy(el)) return;
    let body;
    try {
      body = p.custom ? p.custom() : P.panelFor(p.item, p);
    } catch (err) {
      console.error(err);
      body = P.error("This item could not be shown.", String((err && err.message) || err));
    }
    const top = el.scrollTop;
    const folds = drawnItem === p.item ? foldsOf(el) : null;
    drawnItem = p.item;
    PF.fill(el, h("button.icon-btn.panel-close", { type: "button", "aria-label": "Close panel", onclick: PF.closePanel }, PF.icon("x", 18)), body);
    if (folds) putFolds(el, folds);
    el.scrollTop = top;
    if (p.focus) p.focus = null;
    refill();
  }

  // ------------------------------------------------------------------ a small form: new or changed reminder
  PF.openReminderForm = function (r) {
    const editing = r && r.id && PF.store.mine.reminders.has(r.id);
    const f = { title: "", due: PF.today(), kind: "reminder", repeat: "", note: "", ...(r || {}) };
    const input = (id, label, el) => h("label.field", { for: id }, h("span", {}, label), el);
    const title = h("input", { id: "rem-title", type: "text", value: f.title, required: true });
    const due = h("input", { id: "rem-due", type: "date", value: f.due });
    const kind = h("select", { id: "rem-kind" }, [["reminder", "Reminder"], ["followup", "Follow-up"], ["tracker", "Tracker"]].map(([v, t]) => h("option", { value: v, selected: f.kind === v }, t)));
    const repeat = h("select", { id: "rem-repeat" }, [["", "Does not repeat"], ["day", "Every day"], ["week", "Every week"], ["two weeks", "Every two weeks"], ["month", "Every month"]].map(([v, t]) => h("option", { value: v, selected: (f.repeat || "") === v }, t)));
    const note = h("textarea", { id: "rem-note", rows: 2 }, f.note || "");
    const save = (e) => {
      e.preventDefault();
      const doc = { title: title.value.trim() || "Reminder", due: due.value || PF.today(), kind: kind.value, repeat: repeat.value || null, note: note.value.trim() || null, item: f.item || null };
      for (const id of ["rem-title", "rem-due", "rem-note"]) delete typed[id];
      if (editing) PF.toast("Reminder changed.", PF.changeReminder(r.id, doc).undo);
      else {
        const made = PF.addReminder(doc);
        PF.toast(`${made.id} saved for ${PF.date(doc.due)}.`, () => PF.put("reminders", made.id, null));
      }
      PF.used("action", "reminder-save");
      PF.closePanel();
    };
    PF.openPanel({
      custom: () =>
        h(
          "form.panel-body",
          { onsubmit: save },
          h("header.panel-head", {}, h("h2", { id: "panel-title", tabindex: "-1" }, editing ? "Change " + r.id : "New reminder")),
          input("rem-title", "What", title),
          input("rem-due", "When", due),
          input("rem-kind", "Kind", kind),
          input("rem-repeat", "Repeat", repeat),
          input("rem-note", "Note", note),
          f.item && h("p.sub", {}, "About " + f.item),
          h("div.answer", {}, h("button.btn.primary", { type: "submit" }, "Save"), h("button.btn", { type: "button", onclick: PF.closePanel }, "Cancel")),
        ),
      focus: "form",
    });
    setTimeout(() => title.focus(), 50);
  };

  // ------------------------------------------------------------------ keyboard
  let gWait = 0;
  const rowsNow = () => [...document.querySelectorAll("#main .row[tabindex]")];
  addEventListener("keydown", (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
      e.preventDefault();
      return PF.palette.toggle();
    }
    if (e.key === "Escape") {
      if (PF.palette.isOpen()) return PF.palette.close();
      if (PF.state.more) return (PF.state.more = false), drawMore();
      if (document.getElementById("keys") && !document.getElementById("keys").hidden) return (document.getElementById("keys").hidden = true);
      if (PF.state.panel) return PF.closePanel();
      return;
    }
    const t = e.target;
    if (/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName) || t.isContentEditable || e.metaKey || e.ctrlKey || e.altKey || PF.palette.isOpen()) return;
    const k = e.key;
    if (Date.now() - gWait < 1200) {
      gWait = 0;
      const id = Object.keys(KEYS).find((s) => KEYS[s] === k.toLowerCase());
      if (id) {
        e.preventDefault();
        PF.go(id);
      }
      return;
    }
    if (k === "g") return (gWait = Date.now());
    if (k === "j" || k === "k") {
      const rows = rowsNow();
      if (!rows.length) return;
      const i = rows.indexOf(document.activeElement);
      const next = rows[Math.max(0, Math.min(rows.length - 1, i < 0 ? 0 : i + (k === "j" ? 1 : -1)))];
      next.focus();
      e.preventDefault();
    } else if (k === "/") {
      const f = document.querySelector("#main input[type=search]");
      if (f) {
        e.preventDefault();
        f.focus();
      }
    } else if (k === "n") {
      e.preventDefault();
      PF.openReminderForm();
    } else if (k === "z") {
      if (PF.lastUndo) {
        const u = PF.lastUndo;
        PF.lastUndo = null;
        u();
        PF.toast("Undone.");
      } else PF.toast("Nothing to undo.");
    } else if (k === "a") {
      e.preventDefault();
      PF.ask.open({});
    } else if (k === "?") {
      e.preventDefault();
      showKeys();
    }
  });
  function showKeys() {
    const box = document.getElementById("keys");
    const row = (keys, what) => h("div.keyrow", {}, h("span", {}, keys.map((x) => h("kbd", {}, x))), h("span", {}, what));
    PF.fill(box, 
      h("div.sheet-head", {}, h("b", {}, "Keyboard"), h("button.icon-btn", { type: "button", "aria-label": "Close", onclick: () => (box.hidden = true) }, PF.icon("x", 16))),
      row(["⌘", "K"], "Find anything"),
      ...Object.keys(KEYS).filter((id) => PF.screens[id]).map((id) => row(["g", KEYS[id]], PF.screens[id].title)),
      row(["j"], "Next row"),
      row(["k"], "Row above"),
      row(["Enter"], "Open the row"),
      row(["Esc"], "Close"),
      row(["/"], "Search this list"),
      row(["n"], "New reminder"),
      row(["a"], "Ask Claude about this screen"),
      row(["z"], "Undo"),
      row(["?"], "This list"),
    );
    box.hidden = false;
  }
  PF.showKeys = showKeys;

  // ------------------------------------------------------------------ theme
  const hostTheme = document.documentElement.getAttribute("data-theme");
  PF.applyTheme = function () {
    const t = PF.settings().theme;
    if (t === "light" || t === "dark") document.documentElement.setAttribute("data-theme", t);
    else if (hostTheme) document.documentElement.setAttribute("data-theme", hostTheme);
    else document.documentElement.removeAttribute("data-theme");
  };
  PF.isDark = () => {
    const t = document.documentElement.getAttribute("data-theme");
    return t ? t === "dark" : matchMedia("(prefers-color-scheme: dark)").matches;
  };

  // ------------------------------------------------------------------ after an update of the page
  // A new version reloads the page. Which screen was up, which item was open, the filters and anything typed
  // and not yet sent are handed over and put back.
  addEventListener(
    "input",
    (e) => {
      const t = e.target;
      if (t && t.id && /^(INPUT|TEXTAREA)$/.test(t.tagName) && t.type !== "password") typed[t.id] = t.value;
    },
    true,
  );
  function refill() {
    for (const id of Object.keys(typed)) {
      const el = document.getElementById(id);
      if (el && el.value === "" && typed[id]) el.value = typed[id];
    }
  }
  PF.forget = (id) => delete typed[id];
  const snapshot = () => ({ screen: PF.state.screen, panel: PF.state.panel && PF.state.panel.item ? { item: PF.state.panel.item } : null, filters: PF.state.filters, studio: PF.state.studio || null, typed: { ...typed } });

  function start(kept) {
    const k = kept || {};
    if (k.filters) PF.state.filters = k.filters;
    if (k.studio) PF.state.studio = k.studio;
    if (k.typed) Object.assign(typed, k.typed);
    PF.state.screen = fromHash() || (PF.screens[k.screen] ? k.screen : "today");
    if (k.panel && k.panel.item) PF.state.panel = k.panel;
    draw(true);
    PF.openStore().then(() => {
      PF.applyTheme();
      draw(true);
    });
    PF.openDesktop && PF.openDesktop();
    PF.ask.init();
    setInterval(() => draw(), 60000); // the day turns, "in 3 days" changes
  }
  const hot = window.claude && window.claude.hot;
  if (hot && hot.snapshot) hot.snapshot(snapshot);
  if (hot && hot.ready) hot.ready(start);
  else start((hot && hot.data) || {});
})();
