// Charts: change over time, one scale each, every axis labelled, and the table behind the picture.
(function () {
  "use strict";
  const PF = window.PF,
    h = PF.h;
  const NS = "http://www.w3.org/2000/svg";
  const el = (name, attrs, text) => {
    const n = document.createElementNS(NS, name);
    for (const k in attrs) n.setAttribute(k, attrs[k]);
    if (text != null) n.textContent = text;
    return n;
  };
  const niceMax = (v) => {
    if (v <= 4) return 4;
    const p = Math.pow(10, Math.floor(Math.log10(v)));
    for (const m of [1, 2, 4, 5, 8, 10]) if (v <= m * p) return m * p;
    return 10 * p;
  };

  /** A line chart over days. rows: [{day, ...}], series: [{key, label}], unit: what the numbers are.
      Returns the picture with a caption and, behind a disclosure, the same numbers as a table. */
  PF.chart = function (o) {
    const rows = o.rows,
      series = o.series;
    if (!rows || rows.length < 2)
      return h("figure.chart", {}, h("figcaption", {}, o.title), h("p.none", {}, rows && rows.length === 1 ? "Only one day of figures so far, so there is no line to draw yet. The table has the day." : "No figures yet."), table(o));
    const W = 640,
      H = 220,
      L = 40,
      Rr = 16,
      T = 14,
      B = 30;
    const max = niceMax(Math.max(1, ...rows.flatMap((r) => series.map((s) => r[s.key] || 0))));
    const x = (i) => L + (i * (W - L - Rr)) / (rows.length - 1);
    const y = (v) => T + (H - T - B) * (1 - v / max);
    const svg = el("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": `${o.title}. ${series.map((s) => s.label).join(", ")} by day, ${o.unit}. The table below has every number.` });
    for (let i = 0; i <= 4; i++) {
      const v = (max * i) / 4;
      svg.append(el("line", { x1: L, x2: W - Rr, y1: y(v), y2: y(v), class: "grid" }));
      svg.append(el("text", { x: L - 6, y: y(v) + 4, class: "tick", "text-anchor": "end" }, String(Math.round(v * 10) / 10)));
    }
    const step = Math.max(1, Math.ceil(rows.length / 7));
    rows.forEach((r, i) => {
      if (i % step === 0 || i === rows.length - 1) svg.append(el("text", { x: x(i), y: H - 10, class: "tick", "text-anchor": i === rows.length - 1 ? "end" : i === 0 ? "start" : "middle" }, PF.date(r.day, true)));
    });
    series.forEach((s, si) => {
      const pts = rows.map((r, i) => `${x(i).toFixed(1)},${y(r[s.key] || 0).toFixed(1)}`);
      if (si === 0) svg.append(el("polygon", { points: `${x(0)},${y(0)} ${pts.join(" ")} ${x(rows.length - 1)},${y(0)}`, class: "area" }));
      svg.append(el("polyline", { points: pts.join(" "), class: "line s" + si }));
      const last = rows[rows.length - 1];
      svg.append(el("circle", { cx: x(rows.length - 1), cy: y(last[s.key] || 0), r: 3.5, class: "dot s" + si }));
    });
    return h(
      "figure.chart",
      {},
      h("figcaption", {}, o.title, h("span.sub", {}, ` · ${o.unit} · through ${PF.date(rows[rows.length - 1].day, true)}`)),
      svg,
      series.length > 1 ? h("div.legend", {}, series.map((s, i) => h("span", {}, h("i.key.s" + i), s.label))) : null,
      table(o),
    );
  };
  function table(o) {
    if (!o.rows || !o.rows.length) return null;
    return h(
      "details.chart-table",
      {},
      h("summary", {}, "Table"),
      h(
        "div.table-wrap",
        {},
        h(
          "table.table",
          {},
          h("thead", {}, h("tr", {}, h("th", { scope: "col" }, "Day"), o.series.map((s) => h("th", { scope: "col" }, s.label)))),
          h(
            "tbody",
            {},
            o.rows
              .slice()
              .reverse()
              .map((r) => h("tr", {}, h("td", {}, `${PF.weekday(r.day).slice(0, 3)} ${PF.date(r.day, true)}`), o.series.map((s) => h("td.n", {}, String(r[s.key] || 0))))),
          ),
        ),
      ),
    );
  }
})();
