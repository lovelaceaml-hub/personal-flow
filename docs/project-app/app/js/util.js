// Small helpers every screen uses: building elements, dates in Las Vegas time, toasts with Undo.
(function () {
  "use strict";
  const PF = (window.PF = window.PF || {});
  const R = window.PFRules;
  PF.ZONE = "America/Los_Angeles";
  PF.screens = {}; // each screen file adds its own

  /** Build an element. Text always goes in as text, never as markup. */
  PF.h = function (tag, props, ...kids) {
    const [name, ...classes] = tag.split(".");
    const el = document.createElement(name || "div");
    if (classes.length) el.className = classes.join(" ");
    for (const [k, v] of Object.entries(props || {})) {
      if (v == null || v === false) continue;
      if (k === "class") el.className += (el.className ? " " : "") + v;
      else if (k === "text") el.textContent = v;
      else if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
      else if (k === "data") for (const [dk, dv] of Object.entries(v)) el.dataset[dk] = dv;
      else if (v === true) el.setAttribute(k, "");
      else el.setAttribute(k, String(v));
    }
    for (const kid of kids.flat(Infinity)) {
      if (kid == null || kid === false) continue;
      el.append(kid.nodeType ? kid : document.createTextNode(String(kid)));
    }
    return el;
  };
  const h = PF.h;
  /** Replace what an element holds, leaving out anything empty (the browser would write the word "null"). */
  PF.fill = (el, ...kids) => el.replaceChildren(...kids.flat(Infinity).filter((k) => k != null && k !== false));

  // ------------------------------------------------------------------ icons: one small family, drawn as lines
  const ICONS = {
    sun: "M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6l1.4 1.4M17 17l1.4 1.4M5.6 18.4 7 17M17 7l1.4-1.4|c12,12,4",
    inbox: "M3 13h5l1.5 3h5L16 13h5M5 5h14l2 8v6H3v-6z",
    list: "M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01",
    bell: "M6 16V11a6 6 0 0 1 12 0v5l2 2H4zM10 20a2 2 0 0 0 4 0",
    eye: "M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z|c12,12,3",
    pulse: "M3 12h4l3-8 4 16 3-8h4",
    chart: "M4 20V4M4 20h16M8 16v-5M12 16V8M16 16v-9",
    report: "M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6",
    coin: "M12 7v10M9.5 9.5c0-1 1-1.6 2.5-1.6s2.5.6 2.5 1.6c0 2.4-5 1.4-5 3.9 0 1 1 1.7 2.5 1.7s2.5-.7 2.5-1.7|c12,12,9",
    map: "M9 4 3 6v14l6-2 6 2 6-2V4l-6 2zM9 4v14M15 6v14",
    layers: "M12 3 3 8l9 5 9-5zM3 13l9 5 9-5M3 17l9 5 9-5",
    branch: "M6 4v12M18 8a6 6 0 0 1-6 6H6|c6,18,2|c18,6,2",
    gear: "M4 7h9M19 7h1M4 17h1M11 17h9|c16,7,2.6|c8,17,2.6",
    search: "M21 21l-4.3-4.3|c11,11,7",
    x: "M6 6l12 12M18 6 6 18",
    check: "M5 12.5 10 17.5 19 7",
    plus: "M12 5v14M5 12h14",
    chevron: "M9 6l6 6-6 6",
    spark: "M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM19 16l.7 2.3L22 19l-2.3.7L19 22l-.7-2.3L16 19l2.3-.7z",
    moon: "M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z",
    undo: "M4 9h10a5 5 0 0 1 0 10H8M4 9l4-4M4 9l4 4",
    pin: "M12 21s-6-5.2-6-10a6 6 0 0 1 12 0c0 4.8-6 10-6 10z|c12,11,2",
    clock: "M12 7v5l3 2|c12,12,9",
    more: "M5 12h.01M12 12h.01M19 12h.01",
    arrowUp: "M12 19V5M6 11l6-6 6 6",
    arrowDown: "M12 5v14M6 13l6 6 6-6",
    link: "M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1",
    wave: "M4 10v4M8 6v12M12 3v18M16 6v12M20 10v4",
  };
  PF.icon = function (name, size) {
    const NS = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(NS, "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("width", size || 18);
    svg.setAttribute("height", size || 18);
    svg.setAttribute("class", "icon");
    svg.setAttribute("aria-hidden", "true");
    for (const part of (ICONS[name] || ICONS.more).split("|")) {
      if (part[0] === "c" && /^c[\d.,]+$/.test(part)) {
        const [cx, cy, r] = part.slice(1).split(",");
        const c = document.createElementNS(NS, "circle");
        c.setAttribute("cx", cx);
        c.setAttribute("cy", cy);
        c.setAttribute("r", r);
        svg.append(c);
      } else {
        const p = document.createElementNS(NS, "path");
        p.setAttribute("d", part);
        svg.append(p);
      }
    }
    return svg;
  };

  // ------------------------------------------------------------------ dates, in plain words
  PF.today = () => new Intl.DateTimeFormat("en-CA", { timeZone: PF.ZONE }).format(PF.now());
  PF.now = () => new Date();
  const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
  /** "December 30" this year, "February 26, 2027" in another. A moment gives its day in Las Vegas, not in UTC. */
  PF.date = function (iso, short) {
    iso = R.localDay(iso, PF.ZONE);
    const n = R.dayNum(iso);
    if (n == null) return "";
    const [y, m, d] = [+iso.slice(0, 4), +iso.slice(5, 7), +iso.slice(8, 10)];
    const month = short ? MONTHS[m - 1].slice(0, 3) : MONTHS[m - 1];
    return `${month} ${d}` + (y === +PF.today().slice(0, 4) ? "" : `, ${y}`);
  };
  PF.weekday = (iso) => DAYS[new Date(R.dayNum(R.localDay(iso, PF.ZONE)) * 86400000).getUTCDay()];
  /** "Wednesday December 23, 3:38 PM" in Las Vegas time. */
  PF.moment = function (stamp) {
    const d = new Date(stamp);
    if (isNaN(d)) return "";
    const day = R.localDay(stamp, PF.ZONE);
    const time = new Intl.DateTimeFormat("en-US", { timeZone: PF.ZONE, hour: "numeric", minute: "2-digit" }).format(d);
    return `${PF.date(day)}, ${time}`;
  };
  PF.time = (stamp) => new Intl.DateTimeFormat("en-US", { timeZone: PF.ZONE, hour: "numeric", minute: "2-digit" }).format(new Date(stamp));
  /** "in 7 days", "today", "3 days ago". */
  PF.inDays = function (n) {
    if (n == null) return "";
    if (n === 0) return "today";
    if (n === 1) return "tomorrow";
    if (n === -1) return "yesterday";
    return n > 0 ? `in ${n} days` : `${-n} days ago`;
  };
  PF.plural = (n, one, many) => `${n} ${n === 1 ? one : many || one + "s"}`;
  PF.id = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  PF.debounce = function (fn, ms) {
    let t;
    return (...a) => {
      clearTimeout(t);
      t = setTimeout(() => fn(...a), ms);
    };
  };

  // ------------------------------------------------------------------ a figure on screen: the number and the day it runs through
  /** A count as text. A source that was not read says so; it is never shown as zero. */
  PF.num = (fig) => (fig && fig.value != null ? String(fig.value) : "Not counted");
  PF.through = (fig) => (fig && fig.through ? "through " + PF.date(fig.through, true) : "");

  // ------------------------------------------------------------------ toasts, with Undo
  PF.undos = []; // what can be undone, newest last
  PF.undoLast = function () {
    const undo = PF.undos.pop();
    if (!undo) return PF.toast("Nothing to undo.");
    Promise.resolve(undo()).then((ok) => PF.toast(ok === false ? "That could not be undone." : "Undone.", null, ok === false ? "bad" : ""));
  };
  let toastTimer;
  PF.toast = function (text, undo, kind) {
    const box = document.getElementById("toast");
    if (!box) return;
    clearTimeout(toastTimer);
    PF.fill(box,
      h("span", { text }),
      undo && h("button.link", { type: "button", onclick: PF.undoLast }, "Undo"),
      h("button.icon-btn", { type: "button", "aria-label": "Dismiss", onclick: () => (box.hidden = true) }, PF.icon("x", 14)),
    );
    box.dataset.kind = kind || "";
    box.hidden = false;
    if (undo) PF.undos = [...PF.undos, undo].slice(-30);
    toastTimer = setTimeout(() => (box.hidden = true), undo ? 9000 : 4500);
  };

  /** What was typed is saved: empty its field, unless more was typed since. */
  PF.sent = function (id, text) {
    const el = document.getElementById(id);
    if (el && el.value.trim() !== text) return;
    PF.forget(id);
    if (el) el.value = "";
  };

  /** Copy text after a press. Says so plainly when the browser refuses. */
  PF.copy = async function (text, what) {
    try {
      await navigator.clipboard.writeText(text);
      PF.toast((what || "Text") + " copied.");
    } catch (e) {
      PF.toast("Copying was refused here. Select the text and copy it by hand.", null, "bad");
    }
  };
})();
