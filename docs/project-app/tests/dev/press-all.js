// Presses every control on every screen, in the test harness, and reports what is wrong:
// A button repeated on every row is pressed on three rows; every other control is pressed once.
//   an error in the page, a control that changes nothing, the words null/undefined/NaN on screen,
//   the page scrolling sideways, or a control too small to touch on a phone.
// In the harness page run:  await pressAll()        (all screens)
//                           await pressAll(["today"])  (some screens)
//                           await pressPanels()     (the side panel of one item of every kind)
(function () {
  "use strict";
  const PF = window.PF;
  // a hidden page slows its timers to one a second, so this wait uses messages instead
  const wait = (ms) => new Promise((done) => {
    const end = performance.now() + ms,
      ch = new MessageChannel();
    ch.port1.onmessage = () => (performance.now() >= end ? done() : ch.port2.postMessage(0));
    ch.port2.postMessage(0);
  });
  const errors = [];
  addEventListener("error", (e) => errors.push(e.message));
  addEventListener("unhandledrejection", (e) => errors.push("promise: " + ((e.reason && e.reason.message) || e.reason)));
  const realError = console.error;
  console.error = (...a) => (errors.push(a.map(String).join(" ").slice(0, 200)), realError(...a));
  const SEL = "button, summary, select, a[href], input[type=color], [role=button]";
  const seen = (el) => el.offsetParent !== null || el.getClientRects().length > 0;
  const name = (el) => (el.getAttribute("aria-label") || el.textContent || el.id || el.tagName).trim().replace(/\s+/g, " ").slice(0, 60);
  const state = () => {
    const a = document.activeElement;
    return JSON.stringify([document.body.innerHTML.length, document.body.innerText, location.hash, a && (a.id || a.className), [...document.querySelectorAll("[open]")].length, [...document.querySelectorAll("select,input")].map((x) => x.value), Object.keys(window.__dev.docs()).length, document.documentElement.dataset.theme]);
  };
  const BAD = /\b(null|undefined|NaN|\[object)\b/;
  function look(where, out) {
    const t = document.body.innerText;
    const m = BAD.exec(t);
    if (m) out.push(`${where}: "${t.slice(Math.max(0, m.index - 30), m.index + 30).replace(/\n/g, " ")}" on screen`);
    if (document.documentElement.scrollWidth > innerWidth + 1) out.push(`${where}: the page scrolls sideways (${document.documentElement.scrollWidth} in ${innerWidth})`);
    const main = document.getElementById("main");
    if (!where.startsWith("panel") && main.scrollWidth > main.clientWidth + 1) out.push(`${where}: the screen scrolls sideways (${main.scrollWidth} in ${main.clientWidth})`);
    if (innerWidth <= 760)
      for (const el of document.querySelectorAll("button, summary, select, #tabbar a"))
        if (seen(el) && !el.classList.contains("link") && !(el.matches(".row-title") && el.closest(".row")) /* the whole row is the target */ && !el.classList.contains("th")) {
          const b = el.getBoundingClientRect();
          if (b.height && b.height < 28) out.push(`${where}: "${name(el)}" is ${Math.round(b.height)} high`);
        }
    for (const e of errors.splice(0)) out.push(`${where}: error ${e}`);
  }
  // a late redraw must finish first, or it would pass for the next control's effect
  async function settle() {
    for (let i = 0, was = state(); i < 20; i++) {
      await wait(40);
      const now = state();
      if (now === was) return;
      was = now;
    }
  }
  async function pressEach(where, rootSel, prepare, out) {
    await prepare();
    const n = document.querySelectorAll(`${rootSel} :is(${SEL})`).length;
    let pressed = 0;
    const times = {}; // a button that repeats on every row is pressed on three rows, everything else once
    for (let i = 0; i < n; i++) {
      await prepare();
      await settle();
      const el = document.querySelectorAll(`${rootSel} :is(${SEL})`)[i];
      if (!el || !seen(el) || el.disabled) continue;
      if (el.tagName === "A" && /^https:/.test(el.href) && !el.getAttribute("href").startsWith("#")) continue; // opens outside
      if (el.getAttribute("aria-pressed") === "true" || el.getAttribute("aria-selected") === "true" || el.getAttribute("aria-current")) continue; // already on
      const label = name(el);
      const kind = el.classList.contains("row") ? "row " + (el.closest(".rows,tbody") ? [...document.querySelectorAll(".rows,tbody")].indexOf(el.closest(".rows,tbody")) : "") : label;
      if ((times[kind] = (times[kind] || 0) + 1) > 3) continue;
      const before = state();
      if (el.tagName === "SELECT") {
        if (el.options.length < 2) continue;
        el.selectedIndex = (el.selectedIndex + 1) % el.options.length;
        el.dispatchEvent(new Event("change", { bubbles: true }));
      } else if (el.type === "color") {
        el.value = "#123456";
        el.dispatchEvent(new Event("input", { bubbles: true }));
      } else el.click();
      await wait(25);
      let after = state();
      for (const until = performance.now() + 3000; after === before && performance.now() < until; after = state()) await wait(60); // a busy computer is slow, not broken
      pressed++;
      if (after === before) out.push(`${where}: "${label}" did nothing`);
      look(`${where} > ${label}`, out);
    }
    return pressed;
  }
  const clean = async () => {
    if (PF.palette.isOpen()) PF.palette.close();
    PF.state.more = false;
    PF.state.filters = {};
    PF.state.studio = null;
    if (PF.state.panel) PF.closePanel();
    for (const id of ["toast", "keys", "more"]) document.getElementById(id).hidden = true;
    window.__dev.reset();
    await wait(60);
  };
  window.pressAll = async function (only) {
    const out = (window.__out = []),
      counts = (window.__counts = {});
    for (const id of only || Object.keys(PF.screens)) {
      const go = async () => {
        await clean();
        location.hash = "#" + id;
        await wait(20);
        PF.redraw();
      };
      await go();
      look(id, out);
      counts[id] = await pressEach(id, "#main", go, out);
    }
    await clean();
    return { width: innerWidth, dark: PF.isDark(), counts, problems: [...new Set(out)] };
  };
  window.pressPanels = async function () {
    const out = [],
      counts = {};
    const items = PF.view().items;
    const picks = {};
    for (const i of items) picks[i.source + ":" + (i.ask || i.kind)] = picks[i.source + ":" + (i.ask || i.kind)] || i.id;
    for (const [kind, id] of Object.entries(picks)) {
      counts[kind] = await pressEach("panel " + id, "#panel", async () => (await clean(), PF.openPanel({ item: id }), await wait(10)), out);
    }
    await clean();
    return { width: innerWidth, counts, problems: [...new Set(out)] };
  };
})();
