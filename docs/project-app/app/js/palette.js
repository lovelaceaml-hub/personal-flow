// Command K: find any item, screen, part of the product or action, and go there with the keyboard.
(function () {
  "use strict";
  const PF = window.PF,
    h = PF.h;
  let open = false,
    at = 0,
    hits = [],
    before = null;

  function all() {
    const out = [];
    for (const [id, s] of Object.entries(PF.screens)) out.push({ kind: "Screen", text: s.title, more: "g then " + PF.KEYS[id], run: () => PF.go(id) });
    out.push(
      { kind: "Action", text: "New reminder", more: "n", run: () => PF.openReminderForm() },
      { kind: "Action", text: "Ask Claude about this screen", more: "a", run: () => PF.ask.open({}) },
      { kind: "Action", text: "Show keyboard shortcuts", more: "?", run: () => PF.showKeys() },
      { kind: "Action", text: "Use the light theme", run: () => PF.setSetting({ theme: "light" }).then(PF.applyTheme) },
      { kind: "Action", text: "Use the dark theme", run: () => PF.setSetting({ theme: "dark" }).then(PF.applyTheme) },
      { kind: "Action", text: "Match the system theme", run: () => PF.setSetting({ theme: "auto" }).then(PF.applyTheme) },
    );
    for (const i of PF.view().items) out.push({ kind: i.kindWord, text: `${window.PFRules.nameOf(i)}  ${i.title}`, more: i.held ? "On hold" : i.status || "", run: () => PF.openPanel({ item: i.id }) });
    const map = PF.store.record.studio;
    if (map) for (const n of map.nodes) out.push({ kind: "Product", text: n.label || n.name, more: n.file || n.kind, run: () => (PF.go("studio"), PF.studio.pick(n.id)) });
    const reports = PF.store.lists.reports;
    if (reports) for (const r of reports.values()) out.push({ kind: "Report", text: `${r.kind === "weekly" ? "Weekly" : "Daily"} report ${r.day}`, run: () => ((PF.state.filters.report = r.id), PF.go("reports"), PF.redraw()) });
    return out;
  }
  function search(q) {
    const words = q.toLowerCase().split(/\s+/).filter(Boolean);
    const list = all();
    if (!words.length) return list.filter((x) => x.kind === "Screen" || x.kind === "Action");
    return list
      .map((x) => {
        const t = (x.text + " " + x.kind).toLowerCase();
        if (!words.every((w) => t.includes(w))) return null;
        const first = x.text.toLowerCase();
        return { x, score: (first.startsWith(words[0]) ? 0 : 1) + (x.kind === "Screen" || x.kind === "Action" ? 0 : 0.5) };
      })
      .filter(Boolean)
      .sort((a, b) => a.score - b.score)
      .map((r) => r.x);
  }
  function draw() {
    const box = document.getElementById("palette");
    box.hidden = !open;
    if (!open) return box.replaceChildren();
    const input = h("input", { id: "palette-q", type: "text", role: "combobox", "aria-expanded": "true", "aria-controls": "palette-list", "aria-label": "Find anything", placeholder: "Find an item, a screen, a part of the product or an action", autocomplete: "off" });
    const list = h("div#palette-list", { role: "listbox" });
    const show = () => {
      hits = search(input.value);
      at = Math.min(at, Math.max(0, hits.length - 1));
      const shown = hits.slice(0, 60);
      PF.fill(list,
        ...shown.map((x, i) => h("div.hit", { role: "option", id: "hit-" + i, "aria-selected": i === at ? "true" : "false", onclick: () => run(i), onmousemove: () => i !== at && ((at = i), mark()) }, h("span.kind", {}, x.kind), h("span.hit-text", {}, x.text), x.more && h("span.sub", {}, x.more))),
        hits.length > shown.length ? h("p.none", {}, `${hits.length - shown.length} more match. Type more to narrow it.`) : null,
        !hits.length ? h("p.none", {}, "Nothing matches.") : null,
      );
      input.setAttribute("aria-activedescendant", "hit-" + at);
    };
    const mark = () => {
      [...list.querySelectorAll(".hit")].forEach((el, i) => el.setAttribute("aria-selected", i === at ? "true" : "false"));
      const el = document.getElementById("hit-" + at);
      if (el) el.scrollIntoView({ block: "nearest" });
      input.setAttribute("aria-activedescendant", "hit-" + at);
    };
    const run = (i) => {
      const x = hits[i];
      if (!x) return;
      close();
      x.run();
      PF.used("action", "palette");
    };
    input.addEventListener("input", () => ((at = 0), show()));
    input.addEventListener("keydown", (e) => {
      if (e.key === "ArrowDown") (e.preventDefault(), (at = Math.min(Math.min(hits.length, 60) - 1, at + 1)), mark());
      else if (e.key === "ArrowUp") (e.preventDefault(), (at = Math.max(0, at - 1)), mark());
      else if (e.key === "Enter") (e.preventDefault(), run(at));
    });
    PF.fill(box, h("div.palette-card", { role: "dialog", "aria-modal": "true", "aria-label": "Find anything" }, input, list));
    box.onclick = (e) => e.target === box && close();
    show();
    input.focus();
  }
  function close() {
    open = false;
    draw();
    if (before && document.contains(before)) before.focus();
  }
  PF.palette = {
    open() {
      before = document.activeElement;
      open = true;
      at = 0;
      draw();
    },
    close,
    toggle() {
      open ? close() : this.open();
    },
    isOpen: () => open,
  };
})();
