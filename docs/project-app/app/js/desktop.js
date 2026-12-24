// What the app does when it is installed as a Mac app from the Claude desktop app: its own icon and window,
// the menu bar at the top, an item at the right of the menu bar with what needs them, notifications, and a
// shortcut that brings it up from anywhere. In a browser none of this exists and the app works without it.
// It asks for three permissions only: notifications, shortcuts and the menu bar item. It never asks to read
// files or run commands.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules,
    h = PF.h,
    P = PF.parts;
  let desk = null,
    perms = {},
    inApp = false,
    install = null,
    installState = "unavailable";
  const SHORTCUT = "Alt+Shift+F";
  const SEEN = "personal-flow-desk-told";

  /** The icon: the product's five-bar waveform in its teal, on a dark tile. template: black on clear for the menu bar. */
  function icon(px, template) {
    const c = document.createElement("canvas");
    c.width = c.height = px;
    const g = c.getContext("2d"),
      k = px / 256;
    g.scale(k, k);
    if (!template) {
      const r = 57;
      g.beginPath();
      g.moveTo(r + 12, 12);
      g.arcTo(244, 12, 244, 244, r);
      g.arcTo(244, 244, 12, 244, r);
      g.arcTo(12, 244, 12, 12, r);
      g.arcTo(12, 12, 244, 12, r);
      g.closePath();
      const bg = g.createLinearGradient(0, 0, 0, 256);
      bg.addColorStop(0, "#232929");
      bg.addColorStop(1, "#121515");
      g.fillStyle = bg;
      g.fill();
    }
    g.strokeStyle = template ? "#000" : "#62D8D0";
    g.lineWidth = template ? 26 : 20;
    g.lineCap = "round";
    const bars = [44, 84, 128, 84, 44];
    bars.forEach((half, i) => {
      const x = 64 + i * 32;
      g.beginPath();
      g.moveTo(x, 128 - half);
      g.lineTo(x, 128 + half);
      g.stroke();
    });
    return c.toDataURL("image/png");
  }

  const ok = (name) => perms[name] === "granted";
  async function look() {
    try {
      perms = await desk.permissions.state();
    } catch (e) {
      perms = {};
    }
  }

  PF.openDesktop = async function () {
    const use = window.claude && window.claude.use;
    try {
      desk = use ? await use("desktop") : null;
    } catch (e) {
      desk = null;
    }
    if (!desk) return;
    if (!desk.window) {
      // in a browser or beside a chat: at most an install button
      install = desk.install || null;
      if (install) installState = await install.state().catch(() => "unavailable");
      if (PF.state.screen === "options") PF.redraw();
      return;
    }
    inApp = true;
    document.documentElement.classList.add("inapp");
    desk.app.dock.setIcon(icon(256)).catch(() => {});
    desk.window.setOptions({ titleBarStyle: "hiddenInset", dragHeight: 14, width: 1320, height: 860, minWidth: 380, minHeight: 560 }).catch(() => {});
    await look();
    menus();
    tick();
    shortcut();
    setInterval(tick, 60000);
    if (PF.state.screen === "options") PF.redraw();
  };

  function menus() {
    const go = (id, key) => ({ label: PF.screens[id].title, accelerator: key ? "CmdOrCtrl+" + key : undefined, click: () => PF.go(id) });
    desk.Menu.setApplicationMenu([
      { role: "editMenu" },
      {
        label: "Go",
        submenu: [go("today", "1"), go("waiting", "2"), go("work", "3"), go("reminders", "4"), go("watch", "5"), go("activity", "6"), go("results", "7"), go("plan", "8"), go("studio", "9"), { type: "separator" }, go("reports"), go("cost"), go("versions"), go("options", ",")],
      },
      {
        label: "Do",
        submenu: [
          { label: "Find anything", accelerator: "CmdOrCtrl+K", click: () => PF.palette.open() },
          { label: "New reminder", accelerator: "CmdOrCtrl+N", click: () => PF.openReminderForm() },
          { label: "Ask Claude about this screen", accelerator: "CmdOrCtrl+J", click: () => PF.ask.open({}) },
        ],
      },
      { role: "windowMenu" },
    ]).catch(() => {});
  }

  /** The menu bar item: how many things need them, and the first five. */
  async function bar() {
    if (!ok("menu-bar")) return;
    const v = PF.view(),
      n = v.c.needsYou.value;
    const words = n == null ? "The record is not loaded" : n ? `${n} need you` : "Nothing needs you";
    const open = (fn) => () => desk.window.show().then(fn, fn);
    const top = v.waiting.top.map((i) => ({ label: `${i.id}  ${i.title}`.slice(0, 70), click: open(() => PF.openPanel({ item: i.id })) }));
    const dates = v.watch.filter((r) => r.kind === "deadline" && r.state !== "later" && !r.asleep),
      soon = dates.slice(0, 5);
    desk.tray
      .set({
        icon: icon(64, true),
        title: n == null ? "" : n ? String(n) : "",
        toolTip: words,
        menu: [
          { label: words, enabled: false },
          ...top,
          v.waiting.rest.length ? { label: `${v.waiting.rest.length} more`, click: open(() => PF.go("waiting")) } : null,
          { type: "separator" },
          ...soon.map((r) => ({ label: `${PF.date(r.date, true)}: ${r.what}`.slice(0, 70), click: open(() => PF.go("watch")) })),
          dates.length > soon.length ? { label: `${dates.length - soon.length} more dates this week`, click: open(() => PF.go("watch")) } : null,
          soon.length ? { type: "separator" } : null,
          { label: "Open Today", click: open(() => PF.go("today")) },
          { label: "New reminder", click: open(() => PF.openReminderForm()) },
        ].filter(Boolean),
      })
      .catch(() => {});
    desk.app.dock.setBadge(n ? String(n) : "").catch(() => {});
  }

  function shortcut() {
    if (!ok("shortcuts") || !PF.settings().shortcut) return;
    desk.globalShortcut.register(SHORTCUT, () => desk.window.show().then(() => PF.go("today"))).catch(() => {});
  }

  // ---- notifications: something new waits on them, a firm date is 3 days off, a reminder is due, the morning count
  const told = () => {
    try {
      return JSON.parse(localStorage.getItem(SEEN) || "{}");
    } catch (e) {
      return {};
    }
  };
  const remember = (t) => {
    try {
      localStorage.setItem(SEEN, JSON.stringify(t));
    } catch (e) {
      /* without storage it may tell them twice; never silently less */
    }
  };
  function notify() {
    if (!ok("notifications") || !PF.settings().notify) return;
    if (PF.sourceState("waiting") !== "ready") return;
    const v = PF.view(),
      t = told(),
      today = PF.today(),
      say = (key, body) => {
        if (t[key]) return;
        t[key] = today;
        desk.notification.show({ body: body.slice(0, 280) }).catch(() => {});
      };
    if (!t.started) {
      // first run: what is already there is not news
      for (const i of v.waiting.all) t["w-" + i.id] = today;
      t.started = today;
    }
    for (const i of v.waiting.all) say("w-" + i.id, `${i.id} is waiting on you: ${i.title}`);
    for (const r of v.watch) if (r.firm && !r.asleep && r.daysLeft != null && r.daysLeft <= 3 && r.daysLeft >= 0) say(`d-${r.id}-${today}`, `${r.what}: ${R.dueWords(r.daysLeft)} (${PF.date(r.date)})`);
    for (const i of v.items) if (i.source === "reminder" && i.open && i.daysLeft === 0) say(`r-${i.id}-${today}`, "Reminder: " + i.title);
    const now = new Intl.DateTimeFormat("en-GB", { timeZone: PF.ZONE, hour: "2-digit", minute: "2-digit" }).format(new Date());
    if (now >= PF.settings().morning && v.c.needsYou.value) say("m-" + today, `${v.c.needsYou.value} need you. First: ${v.waiting.top[0] ? v.waiting.top[0].id + " " + v.waiting.top[0].title : "see Today"}`);
    for (const k of Object.keys(t)) if (/-\d{4}-\d{2}-\d{2}$/.test(k) && k.slice(-10) < R.addDays(today, -14)) delete t[k];
    remember(t);
  }
  function tick() {
    if (!inApp) return;
    bar();
    notify();
  }
  PF.desktopTick = PF.debounce(tick, 400);

  /** The Mac app part of Options: install it, and switch each of its three permissions on. */
  PF.desktopOptions = function () {
    const s = PF.settings();
    if (!inApp) {
      const btn =
        install && installState === "available"
          ? h("button.btn.primary", { type: "button", onclick: () => install.request().then((r) => { installState = r === "installed" ? "installed" : installState; PF.redraw(); }, () => PF.toast("Installing was refused here.", null, "bad")) }, "Install as a Mac app")
          : install && installState === "installed" && install.open
            ? h("button.btn", { type: "button", onclick: () => install.open().catch(() => {}) }, "Open the Mac app")
            : null;
      return P.section(
        "Mac app",
        "",
        h("p", {}, installState === "installed" ? "The Mac app is installed on this computer." : "Installed as a Mac app it has its own window and Dock icon, a menu bar item with what needs you, notifications, and a shortcut that brings it up from anywhere."),
        btn || h("p.sub", {}, "To install it: open this page in the Claude desktop app, open the page's menu and choose Install as app."),
      );
    }
    const ask = (name) => () => desk.permissions.request([name]).then(async () => { await look(); if (name === "shortcuts") shortcut(); tick(); PF.redraw(); }, () => PF.toast("The Mac did not allow asking just now. Click in the window and try again.", null, "bad"));
    const row = (name, label, what) => {
      const st = perms[name] || "unavailable";
      return h(
        "div.opt",
        {},
        h("span", {}, h("b", {}, label), h("div.sub", {}, what)),
        st === "granted" ? h("span.status", { data: { tone: "ok" } }, "On") : st === "denied" ? h("button.btn", { type: "button", onclick: () => desk.permissions.manage().then(async () => { await look(); PF.redraw(); }, () => {}) }, "Open permissions") : st === "prompt" ? h("button.btn", { type: "button", onclick: ask(name) }, "Allow") : h("span.status", { data: { tone: "off" } }, "Not available here"),
      );
    };
    const toggle = (key, label) => h("div.opt", {}, h("span", {}, label), h("button.btn", { type: "button", "aria-pressed": s[key] ? "true" : "false", onclick: () => PF.setSetting({ [key]: !s[key] }) }, s[key] ? "On" : "Off"));
    const morning = h("input", { id: "opt-morning", type: "time", value: s.morning, onchange: (e) => PF.setSetting({ morning: e.target.value || "08:30" }) });
    return P.section(
      "Mac app",
      "Each permission is asked once per version of the page, which is why the page changes rarely",
      row("menu-bar", "Menu bar item", "The count of what needs you and the first five, at the top right of the screen"),
      row("notifications", "Notifications", "A new item waiting on you, a firm date 3 days off, a reminder due, and one morning count"),
      row("shortcuts", "Shortcut from anywhere", "Option Shift F brings the app up on Today"),
      toggle("notify", "Send notifications"),
      h("div.opt", {}, h("label", { for: "opt-morning" }, "Morning count at"), morning),
      h("p.sub", {}, "The app never asks to read your files or run commands."),
    );
  };
})();
