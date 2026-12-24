// Studio: a workbench over the real product.
//
// Personal Flow is a native iPhone and Mac app. A web page cannot run one inside itself, so Studio is honest
// about what it shows:
//   Explorer   every app, place, view, shared style and feature, read from the Swift source by tools/pf_record.py
//   Preview    real pictures of the real screens (simulator and GitHub check), each with its build and day
//   Inspector  the real values found in the source for what is selected, and controls to say what should change
//   Drafts     what they changed here. A draft changes nothing in the product.
//   Build request  drafts they send become a tracked item (B1, B2 ...) with the before, the after and the files
//                  touched. Every change to a native app needs code, so nothing here pretends to be a setting.
(function () {
  "use strict";
  const PF = window.PF,
    R = window.PFRules,
    h = PF.h,
    P = PF.parts,
    S = PF.screens;
  const ST = () => (PF.state.studio = { node: null, q: "", size: "phone", theme: "any", state: "any", role: "owner", pic: null, tab: "preview", a: null, b: null, ...(PF.state.studio || {}) });
  const set = (patch) => (Object.assign(ST(), patch), PF.redraw());
  const map = () => PF.store.record.studio;
  const pics = () => (PF.store.record.previews && PF.store.record.previews.items) || [];
  const nodeOf = (id) => map().nodes.find((n) => n.id === id);
  const named = (n) => n.label || n.name; // plain words; the name in the source is shown in the inspector
  const drafts = () => PF.drafts();
  const saveDrafts = (fn) => PF.setDrafts(fn(drafts()));
  const src = (p) => (p.asset && /^[\w-]+$/.test(p.asset) ? "/_blob/" + p.asset : p.url && p.url.startsWith("/_blob/") ? p.url : "");

  const SIZES = [
    ["phone", "Phone"],
    ["foldable", "Foldable"],
    ["tablet", "Tablet"],
    ["desktop", "Desktop"],
    ["tv", "TV"],
    ["keyboard", "Keyboard"],
  ];
  const NO_SIZE = {
    tablet: "Personal Flow has no iPad layout of its own, so there is no tablet picture. The open iPhone Duo is the widest iPhone screen, under Foldable.",
    tv: "There is no TV app. Nothing to show at this size.",
  };
  const STATE_WORD = { live: "Live", code: "Code", preview: "Preview", past: "Earlier", old: "Old screen", draft: "Draft" };
  const KIND_WORD = { app: "App", place: "Place", page: "View", component: "View", style: "Shared style", feature: "Feature" };

  // ------------------------------------------------------------------ Explorer
  function explorer() {
    const s = ST(),
      m = map(),
      q = s.q.trim().toLowerCase();
    const hit = (n) => !q || (named(n) + " " + n.name + " " + (n.file || "") + " " + KIND_WORD[n.kind]).toLowerCase().includes(q);
    const search = h("input", { id: "studio-q", type: "search", placeholder: "Search apps, places, views, styles", value: s.q, "aria-label": "Search the product" });
    search.addEventListener("input", PF.debounce(() => { s.q = search.value; const t = document.getElementById("studio-tree"); if (t) t.replaceWith(tree()); }, 100));
    const leaf = (n) =>
      h(
        "button.leaf",
        { type: "button", "aria-current": s.node === n.id ? "true" : null, onclick: () => pick(n.id), data: { kind: n.kind } },
        h("span.leaf-name", {}, named(n)),
        h("span.sub", {}, KIND_WORD[n.kind]),
        drafts().some((d) => d.node === n.id) ? h("span.dot", { title: "Has a draft change" }) : null,
      );
    const tree = () =>
      h(
        "div#studio-tree.tree",
        {},
        m.apps.map((app) => {
          const kids = m.nodes.filter((n) => n.app === app.id && n.kind !== "app" && hit(n));
          const places = kids.filter((n) => n.kind === "place").sort((a, b) => a.order - b.order);
          const views = kids.filter((n) => n.kind === "page" || n.kind === "component").sort((a, b) => a.name.localeCompare(b.name));
          const styles = kids.filter((n) => n.kind === "style");
          const feats = kids.filter((n) => n.kind === "feature");
          if (q && !kids.length) return null;
          const appNode = m.nodes.find((n) => n.id === app.id);
          const group = (label, list) => (list.length ? h("div.tree-group", {}, h("p", {}, `${label} (${list.length})`), list.map(leaf)) : null);
          return h("details.tree-app", { open: !!q || s.node === app.id || kids.some((k) => k.id === s.node) || app.id === "iphone" }, h("summary", {}, h("b", {}, app.name), h("span.sub", {}, PF.plural(kids.length, "part"))), appNode ? leaf({ ...appNode, name: "The whole of it" }) : null, group("Places", places), group("Shared styles", styles), group("Views", views), group("Features", feats));
        }),
      );
    return h("div.studio-col.explorer", {}, search, tree(), h("p.sub", {}, `Read from the source at ${m.commit.slice(0, 7)}, ${PF.date(m.through, true)}. New views appear here after the next refresh, with nobody rebuilding Studio.`));
  }

  // ------------------------------------------------------------------ Preview: the real pictures
  function matching() {
    const s = ST(),
      n = s.node && nodeOf(s.node);
    const list = pics().filter((p) => p.role === s.role || (!p.role && s.role === "owner"));
    return n ? picturesOf(n, list) : list;
  }
  /** The pictures a part appears in: its own first, then those of the place that shows it. */
  function picturesOf(n, list) {
    if (n.kind === "app") return list.filter((p) => p.app === n.id);
    const places = map().nodes.filter((x) => x.kind === "place" && (x.uses || []).includes(n.id)).map((x) => x.id);
    const shows = (p, ids) => ids.includes(p.node) || (p.shows || []).some((x) => ids.includes(x));
    return [...new Set([...list.filter((p) => p.node === n.id), ...list.filter((p) => shows(p, [n.id])), ...list.filter((p) => shows(p, places))])];
  }
  /** Select a part, and go to a size that has a picture of it when this one has none. */
  function pick(id) {
    const n = nodeOf(id),
      list = n ? picturesOf(n, pics().filter((p) => p.state !== "old")) : [];
    const s = ST();
    set({ node: id, pic: null, tab: "preview", size: !list.length || list.some((p) => p.size === s.size) ? s.size : list[0].size, theme: "any", state: "any" });
  }
  function preview() {
    const s = ST(),
      n = s.node && nodeOf(s.node);
    // screens that were replaced come up only when asked for, and their number is always on the chip
    const every = matching(),
      all = every.filter((p) => (p.state === "old") === (s.state === "old"));
    const inSize = all.filter((p) => p.size === s.size);
    const count = (st) => every.filter((p) => p.size === s.size && p.state === st).length;
    let list = inSize.filter((p) => (s.theme === "any" || p.theme === s.theme) && (s.state === "any" || p.state === s.state));
    const pic = list.find((p) => p.id === s.pic) || list[0] || null;
    s.shown = pic ? pic.id : null;
    const chip = (key, val, label, count) => h("button.chip", { type: "button", "aria-pressed": s[key] === val ? "true" : "false", onclick: () => set({ [key]: val, pic: null }), data: { none: count === 0 ? "1" : "" } }, label, count != null ? h("b", {}, count) : null);
    const stage = pic
      ? h(
          "figure.stage",
          { data: { size: pic.size } },
          h(
            "div.shot",
            {},
            h("img", { src: src(pic), alt: `${pic.title}, ${STATE_WORD[pic.state]} picture, ${pic.build}`, width: pic.w, height: pic.h, onclick: (e) => pinAt(e, pic), onerror: (e) => e.target.replaceWith(h("p.none", {}, "This picture did not load. It is still in the app's files; try again.")) }),
            drafts().filter((d) => d.pic === pic.id && d.x != null).map((d, i) => h("span.pinmark", { style: `left:${d.x}%;top:${d.y}%`, title: d.text }, String(i + 1))),
          ),
          h(
            "figcaption",
            {},
            h("span.state-tag", { data: { state: pic.state } }, STATE_WORD[pic.state]),
            h("b", {}, pic.title),
            h("span.sub", {}, ` ${pic.build} · taken ${PF.date(pic.taken, true)}${pic.branch ? " · branch " + pic.branch : ""}`),
            pic.note && h("div.sub", {}, pic.note),
            h("div.sub", {}, "A picture, not a running app. Click a spot on it to point at something."),
          ),
        )
      : h(
          "div.state.empty",
          {},
          h("p.state-title", {}, NO_SIZE[s.size] ? "Nothing at this size" : n ? `No picture of ${named(n)} here yet` : "No picture matches"),
          h("p", {}, NO_SIZE[s.size] || (s.role === "family" ? "The family phone runs its own build from other branches. No pictures of it have been taken." : inSize.length ? "Change light, dark or the version above." : "Pictures come from the simulator and from the GitHub check. Ask for one and it becomes a build request.")),
          !NO_SIZE[s.size] && n ? h("button.btn", { type: "button", onclick: () => addDraft({ node: n.id, what: "picture", scope: "one", before: "No picture", after: `A ${s.size} picture`, text: `Take a ${s.size} picture of ${named(n)}${s.theme !== "any" ? " in " + s.theme : ""}` }) }, "Ask for this picture") : null,
        );
    return h(
      "div.studio-col.preview",
      {},
      h("div.chips", { role: "group", "aria-label": "Size" }, SIZES.map(([id, label]) => chip("size", id, label, all.filter((p) => p.size === id).length))),
      h(
        "div.chips",
        { role: "group", "aria-label": "Look and version" },
        chip("theme", "any", "Light and dark"),
        chip("theme", "light", "Light", inSize.filter((p) => p.theme === "light").length),
        chip("theme", "dark", "Dark", inSize.filter((p) => p.theme === "dark").length),
        h("span.gap"),
        chip("state", "any", "Any version"),
        chip("state", "live", "Live", count("live")),
        chip("state", "preview", "Preview", count("preview")),
        chip("state", "past", "Earlier", count("past")),
        chip("state", "old", "Old screens", count("old")),
        h("span.gap"),
        chip("role", "owner", "As owner"),
        chip("role", "family", "As family phone"),
      ),
      stage,
      list.length > 1
        ? h(
            "div.strip",
            { role: "list", "aria-label": "Other pictures" },
            list.map((p) => h("button.thumb", { type: "button", role: "listitem", "aria-current": pic && p.id === pic.id ? "true" : null, onclick: () => set({ pic: p.id }), title: p.title }, h("img", { src: src(p), alt: "", loading: "lazy" }), h("span", {}, p.title), h("span.state-tag", { data: { state: p.state } }, STATE_WORD[p.state]))),
          )
        : null,
    );
  }
  function pinAt(e, pic) {
    const box = e.currentTarget.getBoundingClientRect();
    const x = Math.round(((e.clientX - box.left) / box.width) * 1000) / 10,
      y = Math.round(((e.clientY - box.top) / box.height) * 1000) / 10;
    ST().pin = { pic: pic.id, x, y, title: pic.title };
    ST().tab = "inspect";
    PF.redraw();
    setTimeout(() => {
      const f = document.getElementById("pin-note");
      if (f) f.focus();
    }, 50);
  }

  // ------------------------------------------------------------------ Inspector
  function addDraft(d) {
    const n = d.node ? nodeOf(d.node) : null;
    const edit = { id: PF.id(), at: new Date().toISOString(), from: "you", nodeName: n ? named(n) : "", app: n ? n.app : "", files: n && n.file ? [n.file] : [], ...d };
    PF.say(saveDrafts((list) => [...list, edit]), "Added to your drafts. Nothing in the product changed.");
    PF.used("action", "draft-" + d.what);
  }
  PF.addDraft = addDraft;
  const field = (id, label, el) => h("label.field", { for: id }, h("span", {}, label), el);
  const gh = (n) => (n.file ? `https://github.com/lovelaceaml-hub/personal-flow/blob/${map().commit}/${n.file}${n.line ? "#L" + n.line : ""}` : null);

  function inspector() {
    const s = ST(),
      m = map(),
      n = s.node && nodeOf(s.node);
    const blocks = [];
    if (s.pin) {
      const note = h("textarea", { id: "pin-note", rows: 2, placeholder: "What should change here?" });
      blocks.push(
        h(
          "section.insp",
          {},
          h("h3", {}, `Point on “${s.pin.title}”`),
          h("p.sub", {}, `At ${s.pin.x}% across, ${s.pin.y}% down.`),
          note,
          h(
            "div.answer",
            {},
            h("button.btn.primary", { type: "button", onclick: () => { const text = note.value.trim(); if (!text) return PF.toast("Write what should change first."); PF.forget("pin-note"); const pin = s.pin; s.pin = null; addDraft({ node: s.node || null, what: "note", scope: "one", pic: pin.pic, x: pin.x, y: pin.y, before: "As in the picture", after: text, text }); } }, "Add to drafts"),
            h("button.btn", { type: "button", onclick: () => set({ pin: null }) }, "Cancel"),
          ),
        ),
      );
    }
    if (!n) blocks.push(P.empty("Nothing selected.", "Pick an app, place, view or style on the left, or click a spot on a picture."));
    else {
      const link = gh(n);
      const ids = (list) => (list || []).map((id) => nodeOf(id)).filter(Boolean);
      const jump = (x) => h("button.link", { type: "button", onclick: () => pick(x.id) }, named(x));
      blocks.push(
        h(
          "section.insp",
          {},
          h("h3", {}, named(n)),
          h(
            "dl.facts",
            {},
            h("div.fact", {}, h("dt", {}, "Kind"), h("dd", {}, KIND_WORD[n.kind])),
            n.label && n.label !== n.name && h("div.fact", {}, h("dt", {}, "In the source"), h("dd", {}, n.name)),
            n.file && h("div.fact", {}, h("dt", {}, "Where"), h("dd", {}, link ? P.link(link, `${n.file}${n.line ? ", line " + n.line : ""}`) : n.file)),
            n.lines && h("div.fact", {}, h("dt", {}, "Size"), h("dd", {}, PF.plural(n.lines, "line"))),
            n.doc && h("div.fact", {}, h("dt", {}, "In the manual"), h("dd", {}, n.doc)),
            h("div.fact", {}, h("dt", {}, "Uses"), h("dd", {}, ids(n.uses).length ? ids(n.uses).map((x, i) => [i ? ", " : "", jump(x)]) : "Nothing else in the map")),
            h("div.fact", {}, h("dt", {}, "Used by"), h("dd", {}, ids(n.usedBy).length ? ids(n.usedBy).map((x, i) => [i ? ", " : "", jump(x)]) : n.kind === "style" ? PF.plural(n.usedIn || 0, "file") : "Nothing else in the map")),
          ),
          h("p.sub", {}, "What a change here also touches: " + (ids(n.usedBy).length ? ids(n.usedBy).map(named).join(", ") + "." : n.kind === "style" ? `every screen that uses it (${n.usedIn || 0} files).` : "only this part.")),
        ),
      );
      blocks.push(controls(n));
    }
    blocks.push(draftsBlock());
    blocks.push(assistantBlock(n));
    return h("div.studio-col.inspector", {}, blocks);
  }

  /** Only the controls that make sense for what is selected. Each one names whether it changes this one part
      or a shared style everywhere. */
  function controls(n) {
    const out = [];
    const scopeNote = (shared, count) => h("p.scope", { data: { shared: shared ? "1" : "" } }, shared ? `Shared style: this changes it everywhere it is used (${count} files).` : "This one part only.");
    if (n.kind === "style") {
      const light = h("input", { id: "tok-light", type: "color", value: n.light });
      const dark = h("input", { id: "tok-dark", type: "color", value: n.dark });
      out.push(
        h(
          "section.insp",
          {},
          h("h3", {}, "Colour"),
          scopeNote(true, n.usedIn || 0),
          h("div.swatches", {}, h("span.swatch", { style: `background:${n.light}` }), h("span", {}, "Light now " + n.light), h("span.swatch", { style: `background:${n.dark}` }), h("span", {}, "Dark now " + n.dark)),
          field("tok-light", "New light value", light),
          field("tok-dark", "New dark value", dark),
          h("button.btn", { type: "button", onclick: () => { if (light.value.toLowerCase() === n.light.toLowerCase() && dark.value.toLowerCase() === n.dark.toLowerCase()) return PF.toast("Pick a different colour first."); addDraft({ node: n.id, what: "colour", scope: "shared", before: `light ${n.light}, dark ${n.dark}`, after: `light ${light.value}, dark ${dark.value}`, text: `Change ${n.name} to light ${light.value} and dark ${dark.value}` }); } }, "Add to drafts"),
        ),
      );
    }
    if (n.kind === "place") {
      const sibs = map().nodes.filter((x) => x.kind === "place" && x.app === n.app).sort((a, b) => a.order - b.order);
      const i = sibs.findIndex((x) => x.id === n.id);
      const name = h("input", { id: "place-name", type: "text", value: n.name });
      out.push(
        h(
          "section.insp",
          {},
          h("h3", {}, "Place"),
          scopeNote(false),
          h("p.sub", {}, `Now number ${i + 1} of ${sibs.length}: ${sibs.map((x) => x.name).join(", ")}.`),
          field("place-name", "Name", name),
          h(
            "div.answer",
            {},
            h("button.btn", { type: "button", onclick: () => { const v = name.value.trim(); if (!v || v === n.name) return PF.toast("Type a different name first."); PF.forget("place-name"); addDraft({ node: n.id, what: "rename", scope: "one", before: n.name, after: v, text: `Rename the place ${n.name} to ${v}` }); } }, "Rename"),
            i > 0 && h("button.btn", { type: "button", onclick: () => addDraft({ node: n.id, what: "order", scope: "one", before: `Number ${i + 1}`, after: `Number ${i}`, text: `Move ${n.name} before ${sibs[i - 1].name}` }) }, "Move earlier"),
            i < sibs.length - 1 && h("button.btn", { type: "button", onclick: () => addDraft({ node: n.id, what: "order", scope: "one", before: `Number ${i + 1}`, after: `Number ${i + 2}`, text: `Move ${n.name} after ${sibs[i + 1].name}` }) }, "Move later"),
            h("button.btn", { type: "button", onclick: () => addDraft({ node: n.id, what: "hide", scope: "one", before: "Shown", after: "Hidden", text: `Hide the place ${n.name}` }) }, "Hide"),
            i !== 0 && h("button.btn", { type: "button", onclick: () => addDraft({ node: n.id, what: "home", scope: "one", before: `Home screen is ${sibs[0].name}`, after: `Home screen is ${n.name}`, text: `Make ${n.name} the home screen` }) }, "Make it the home screen"),
          ),
          sibs.length > 1 && h("div.ctl-row", {}, h("select", { id: "place-into", "aria-label": "Put it inside" }, sibs.filter((x) => x.id !== n.id).map((x) => h("option", { value: x.name }, "Inside " + x.name))), h("button.btn", { type: "button", onclick: () => { const into = document.getElementById("place-into").value; addDraft({ node: n.id, what: "group", scope: "one", before: "Its own place", after: "Inside " + into, text: `Put ${n.name} inside ${into}` }); } }, "Group")),
          h("p.sub", {}, "Hidden or grouped it is only a draft: remove the draft to show it again. Moving where things are in the app is yours to approve. It comes back to you before any release."),
        ),
      );
    }
    if (n.kind === "page" || n.kind === "component") {
      const st = n.styles || {};
      const group = (key, label, unit) => {
        const vals = st[key] || [];
        if (!vals.length) return null;
        const pick = h("select", { id: `st-${key}-from`, "aria-label": `${label} now` }, vals.map(([v, c]) => h("option", { value: v }, `${v}${unit} (${c} here)`)));
        const to = h("input", { id: `st-${key}-to`, type: unit ? "number" : "text", placeholder: "New value", min: 0, "aria-label": `New ${label.toLowerCase()}` });
        const scope = h("select", { id: `st-${key}-scope`, "aria-label": `Where ${label.toLowerCase()} changes` }, h("option", { value: "one" }, "Only in this view"), h("option", { value: "shared" }, "Everywhere this value is used"));
        return h(
          "div.ctl",
          {},
          h("b", {}, label),
          h("div.ctl-row", {}, pick, h("span", {}, "to"), to, scope, h("button.btn", { type: "button", onclick: () => { const after = String(to.value).trim(); if (!after || after === pick.value) return PF.toast("Give a different value first."); PF.forget(`st-${key}-to`); const shared = scope.value === "shared"; addDraft({ node: n.id, what: key, scope: scope.value, before: pick.value + unit, after: after + unit, text: `${label} ${pick.value}${unit} to ${after}${unit} ${shared ? "everywhere it is used" : "in " + named(n)}` }); } }, "Add")),
        );
      };
      const LOOK = [["spacing", "Spacing", " pt"], ["sizes", "Size", " pt"], ["corners", "Corners", " pt"], ["borders", "Borders", " pt"], ["shadows", "Shadows", " pt"], ["fonts", "Type", ""], ["align", "Alignment", ""], ["icons", "Icons", ""], ["buttons", "Button style", ""], ["motion", "Motion", ""]];
      const any = LOOK.some(([k]) => (st[k] || []).length);
      out.push(
        h(
          "section.insp",
          {},
          h("h3", {}, "Look"),
          any ? h("p.sub", {}, "Values found in this view's source. Pick one, give the new value, and say whether it is this view only or everywhere.") : h("p.sub", {}, "No fixed values were found in this view's source. It takes them from the system or from its parent."),
          LOOK.map(([k, label, unit]) => group(k, label, unit)),
          any ? h("p.sub", {}, "Not found here: " + LOOK.filter(([k]) => !(st[k] || []).length).map(([, l]) => l.toLowerCase()).join(", ") + ". Ask for those in words below.") : null,
          (st.colors || []).length ? h("p.sub", {}, "Colours used here: " + st.colors.map(([c, k]) => `${c} (${k})`).join(", ") + ". Change a shared colour under Shared styles.") : null,
        ),
      );
    }
    // every kind: say it in words (behaviour, motion, navigation, actions, another way through a task, a new feature)
    const kind = h("select", { id: "say-kind" }, [["behaviour", "What it does"], ["layout", "Layout or position"], ["navigation", "Navigation"], ["motion", "Motion"], ["wording", "Wording"], ["flow", "Another way through a task"], ["feature", "A new feature"]].map(([v, t]) => h("option", { value: v }, t)));
    const where = h("select", { id: "say-where" }, ["On every size", "On the phone", "On the closed Duo", "On the open Duo", "On the Mac", "On the keyboard"].map((x) => h("option", { value: x }, x)));
    const text = h("textarea", { id: "say-text", rows: 3, placeholder: "Say what should be different" });
    out.push(
      h(
        "section.insp",
        {},
        h("h3", {}, "Say it in words"),
        field("say-kind", "About", kind),
        field("say-where", "Where", where),
        text,
        h("button.btn", { type: "button", onclick: () => { const v = text.value.trim(); if (!v) return PF.toast("Write the change first."); PF.forget("say-text"); text.value = ""; addDraft({ node: n.id, what: kind.value, scope: "one", before: "As it is now", after: v, text: where.value === "On every size" ? v : `${where.value}: ${v}` }); } }, "Add to drafts"),
      ),
    );
    return h("div", {}, out);
  }

  function draftsBlock() {
    const list = drafts();
    const title = h("input", { id: "build-title", type: "text", placeholder: "Name this change", value: list.length === 1 ? list[0].text.slice(0, 80) : "" });
    const send = () => {
      const t = title.value.trim();
      if (!t) return PF.toast("Give the change a name first.");
      const edits = drafts();
      const files = [...new Set(edits.flatMap((e) => e.files || []))];
      PF.addChange({ title: t, edits, affects: files, pics: [...new Set(edits.map((e) => e.pic).filter(Boolean))] }).then((made) => {
        PF.forget("build-title");
        saveDrafts(() => []);
        PF.toast(`${made.id} is tracked. ${P.pickupWords()}`);
        PF.openPanel({ item: made.id });
      }, (err) => PF.toast(PF.failWords(err), null, "bad"));
    };
    return h(
      "section.insp.drafts",
      {},
      h("h3", {}, h("span.state-tag", { data: { state: "draft" } }, "Draft"), ` Your drafts (${list.length})`),
      list.length
        ? [
            h("ul.plain", {}, list.map((d) => h("li", {}, h("div", {}, h("b", {}, d.nodeName ? d.nodeName + ": " : ""), d.text), h("div.sub", {}, `${d.before} → ${d.after} · ${d.scope === "shared" ? "shared style, everywhere" : "this part only"}${d.from === "assistant" ? " · proposed by Claude" : ""}`), h("button.link", { type: "button", onclick: () => PF.say(saveDrafts((l) => l.filter((x) => x.id !== d.id)), "Draft removed.") }, "Remove")))),
            h("p.sub", {}, "Drafts change nothing in the product. Every one needs code, so sending them makes one build request."),
            field("build-title", "Name", title),
            h("div.answer", {}, h("button.btn.primary", { type: "button", onclick: send }, "Ask for this to be built"), h("button.btn", { type: "button", onclick: () => PF.go("versions") }, "Save as a version")),
          ]
        : h("p.none", {}, "No drafts. Change something above, or click a spot on a picture."),
    );
  }

  function assistantBlock(n) {
    const s = ST();
    const q = h("textarea", { id: "studio-ask", rows: 2, placeholder: n ? `Ask about ${named(n)}, or ask for ideas` : "Ask for ideas about the product" });
    const out = h("div#studio-proposals", {});
    const show = () => {
      const props = s.proposals || [];
      PF.fill(out,
        s.asking ? P.loading("Claude is thinking") : null,
        s.askError ? h("p.warn", {}, s.askError) : null,
        ...props.map((p) => h("div.proposal", {}, h("p", {}, h("b", {}, p.title)), h("div.cmp", {}, h("div", {}, h("small", {}, "Now"), h("p", {}, p.before)), h("div", {}, h("small", {}, "Proposed"), h("p", {}, p.after))), p.why && h("p.sub", {}, p.why), h("p.sub", {}, p.scope === "shared" ? "Shared style, everywhere." : "This part only."), h("button.btn", { type: "button", onclick: () => addDraft({ node: n ? n.id : null, what: "proposal", scope: p.scope === "shared" ? "shared" : "one", before: p.before, after: p.after, text: p.title, from: "assistant" }) }, "Add to drafts"))),
      );
    };
    const ask = async () => {
      const text = q.value.trim();
      if (!text) return PF.toast("Write your question first.");
      s.asking = true;
      s.askError = "";
      s.proposals = [];
      show();
      try {
        s.proposals = await PF.ask.propose(text, n, drafts(), { picture: pics().find((p) => p.id === s.shown), pin: s.pin });
        if (!s.proposals.length) s.askError = "Claude had no concrete change to propose. Ask in another way.";
      } catch (err) {
        s.askError = PF.ask.errorWords(err);
      }
      s.asking = false;
      show();
    };
    show();
    return h(
      "section.insp",
      {},
      h("h3", {}, PF.icon("spark", 15), " Assistant"),
      h("p.sub", {}, "It knows what you selected, which picture is up and the spot you pointed at, the real values in the source, what depends on it and your drafts. It proposes changes side by side with what you have now. It builds nothing."),
      q,
      h("button.btn", { type: "button", onclick: ask }, "Ask"),
      out,
    );
  }

  S.studio = {
    title: "Workbench",
    group: "Studio",
    icon: "layers",
    sources: ["record/studio", "record/previews", "drafts", "changes"],
    sub: "The real product: its parts from the source, real pictures of its screens, and what you want changed.",
    draw() {
      const s = ST();
      const tab = (id, label) => h("button", { type: "button", role: "tab", "aria-selected": s.tab === id ? "true" : "false", onclick: () => set({ tab: id }) }, label);
      return h(
        "div",
        {},
        h("div.studio-tabs", { role: "tablist", "aria-label": "Workbench parts" }, tab("explore", "Explorer"), tab("preview", "Preview"), tab("inspect", `Inspector${drafts().length ? " (" + drafts().length + ")" : ""}`)),
        h("div.studio", { data: { tab: s.tab } }, explorer(), preview(), inspector()),
        h("p.foot-note", {}, "Studio cannot run the app, change a setting in it or show a change before it is built. What it shows is real: the source map and pictures of real builds."),
      );
    },
  };

  // ------------------------------------------------------------------ a build request in the side panel
  /** Where the pull request of a build ended when GitHub was last read. */
  const headOf = (b) => {
    const prs = (PF.store.record.github && PF.store.record.github.prs) || [];
    const pr = b && b.pr && prs.find((p) => p.url === b.pr);
    return pr ? pr.sha : null;
  };
  PF.studio = {
    pick,
    changeBody(item) {
      const c = item.raw,
        b = item.build;
      const run = R.buildRunning(b, Date.now());
      const decision = PF.view().items.find((i) => i.source === "waiting" && i.raw.build === c.id && !i.raw.closed);
      const release = decision ? R.mayRelease({ id: c.id, tip: b && b.tip }, decision.raw, Object.fromEntries(PF.store.mine.answers), headOf(b)) : { ok: false, why: "No decision asks for this release yet." };
      const shots = ((b && b.pics) || []).map((id) => pics().find((p) => p.id === id)).filter(Boolean);
      return h(
        "div",
        {},
        h(
          "section.panel-sec",
          {},
          h("h3", {}, "Before and after"),
          h("ul.plain", {}, (c.edits || []).map((e) => h("li", {}, h("b", {}, (e.nodeName ? e.nodeName + ": " : "") + e.text), h("div.cmp", {}, h("div", {}, h("small", {}, "Before"), h("p", {}, e.before)), h("div", {}, h("small", {}, "After"), h("p", {}, e.after))), h("div.sub", {}, e.scope === "shared" ? "Shared style, everywhere it is used" : "This part only")))),
        ),
        h("dl.facts", {}, h("div.fact", {}, h("dt", {}, "What it touches"), h("dd", {}, (c.affects || []).length ? c.affects.join(", ") : "No file is named yet. The builder works it out.")), h("div.fact", {}, h("dt", {}, "Needs"), h("dd", {}, "Code. Nothing in the product changes until it is built, tested and released on your yes.")), h("div.fact", {}, h("dt", {}, "Asked"), h("dd", {}, `${c.from === "claude" ? "Suggested by Claude" : "By you"}, ${PF.moment(c.created)}`))),
        h(
          "section.panel-sec",
          {},
          h("h3", {}, "Building"),
          !b
            ? h("p", {}, "Not picked up yet. Nothing is running. " + P.pickupWords())
            : h(
                "dl.facts",
                {},
                h("div.fact", {}, h("dt", {}, "Status"), h("dd", {}, P.status(item), item.status === "In progress" && !run.running ? h("span.sub", {}, " " + run.why) : null)),
                b.sessionTitle && h("div.fact", {}, h("dt", {}, "Thread"), h("dd", {}, b.sessionTitle)),
                b.at && h("div.fact", {}, h("dt", {}, "Last heard"), h("dd", {}, PF.moment(b.at))),
                b.branch && h("div.fact", {}, h("dt", {}, "Branch"), h("dd", {}, b.branch + " (away from the live version)")),
                b.pr && h("div.fact", {}, h("dt", {}, "Pull request"), h("dd", {}, P.link(b.pr, "Open the pull request"))),
                b.checks && h("div.fact", {}, h("dt", {}, "Tests"), h("dd", {}, b.checks)),
                b.tried && h("div.fact", {}, h("dt", {}, "How to try it"), h("dd", {}, b.tried)),
                b.note && h("div.fact", {}, h("dt", {}, "Note"), h("dd", {}, b.note)),
              ),
          shots.length ? h("div.strip", {}, shots.map((p) => h("button.thumb", { type: "button", onclick: () => ((PF.state.studio = { ...ST(), pic: p.id, size: p.size, state: "any", theme: "any", node: null }), PF.closePanel(), PF.go("studio")) }, h("img", { src: src(p), alt: p.title, loading: "lazy" }), h("span", {}, p.title)))) : null,
        ),
        h(
          "section.panel-sec",
          {},
          h("h3", {}, "Release"),
          decision ? h("p", {}, "Decision ", h("button.link", { type: "button", onclick: () => PF.openPanel({ item: decision.id }) }, decision.id), ": " + release.why) : h("p", {}, release.why + " It will appear in Waiting on you when the build is ready to try."),
          h("p.sub", {}, "This app never merges or releases. Your yes is saved, and a Claude thread on this Mac carries it out and reports in Activity."),
        ),
        c.from !== "claude" && !c.cancelled && !R.isDone(item.status) ? h("button.btn.danger", { type: "button", onclick: () => PF.say(PF.cancelChange(c.id), `${c.id} cancelled. Its number stays used.`) }, "Cancel this request") : null,
      );
    },
  };

  // ------------------------------------------------------------------ Versions
  S.versions = {
    title: "Versions",
    group: "Studio",
    icon: "branch",
    sources: ["record/studio", "record/previews", "record/product", "record/github", "versions", "drafts", "changes"],
    sub: "Draft, preview, code and live, always marked. Save, name, compare and restore your drafts.",
    draw() {
      const s = ST(),
        product = PF.store.record.product,
        gh = PF.store.record.github,
        v = PF.view();
      const tag = (st) => h("span.state-tag", { data: { state: st } }, STATE_WORD[st]);
      const previews = pics().filter((p) => p.state === "preview");
      const branches = [...new Set(previews.map((p) => p.branch).filter(Boolean))];
      const builds = v.items.filter((i) => i.kind === "build" && i.open);
      const where = h(
        "div.rows",
        {},
        h("div.row.plain", {}, h("div.row-main", {}, tag("live"), h("span.row-title", {}, "On your devices")), h("div.row-facts", {}, (product.installed || []).map((d) => h("span.sub", {}, `${d.device}: ${d.version}${d.readAt ? ", read " + PF.date(R.localDay(d.readAt), true) : ""}`)))),
        h("div.row.plain", {}, h("div.row-main", {}, tag("code"), h("span.row-title", {}, "Merged, in the repository")), h("div.row-facts", {}, gh.main ? [h("span.sub", {}, `main at ${gh.main.sha.slice(0, 7)}, ${PF.moment(gh.main.at)}`), h("span.sub", {}, gh.main.title)] : h("span.sub", {}, "Not read"), gh.main ? [["mac", "Mac"], ["iphone", "iPhone"]].map(([id, name]) => { const at = (product.liveCommits || {})[id]; return h("span.sub", {}, !at ? `${name}: installed commit not known` : at === gh.main.sha ? `${name}: same as main` : `${name}: older than main, from ${at.slice(0, 7)}`); }) : null)),
        h("div.row.plain", {}, h("div.row-main", {}, tag("preview"), h("span.row-title", {}, "Test builds that are not what is installed")), h("div.row-facts", {}, branches.length ? branches.map((b) => h("span.sub", {}, `${b}: ${PF.plural(previews.filter((p) => p.branch === b).length, "picture")}`)) : h("span.sub", {}, "No branch has pictures"), h("span.sub", {}, `${PF.plural(gh.prs.filter((p) => p.state === "open").length, "open pull request")}`))),
        h("div.row.plain", {}, h("div.row-main", {}, tag("draft"), h("span.row-title", {}, "Only in this app")), h("div.row-facts", {}, h("span.sub", {}, PF.plural(drafts().length, "unsent draft")), h("span.sub", {}, PF.plural(builds.length, "open build request")), h("span.sub", {}, PF.plural(PF.store.mine.versions.size, "saved version")))),
      );
      // saved versions of their drafts
      const name = h("input", { id: "ver-name", type: "text", placeholder: "Name this version" });
      const save = () => {
        const n = name.value.trim();
        if (!n) return PF.toast("Give the version a name first.");
        if (!drafts().length) return PF.toast("There are no drafts to save. Make a draft in the Workbench first.");
        const id = PF.id();
        PF.forget("ver-name");
        name.value = "";
        PF.say(PF.put("versions", id, { id, name: n, at: new Date().toISOString(), edits: drafts() }), `Version “${n}” saved.`);
      };
      const saved = [...PF.store.mine.versions.values()].sort((a, b) => b.at.localeCompare(a.at));
      const diff = (ver) => {
        const now = new Set(drafts().map((d) => d.text)),
          then = new Set(ver.edits.map((d) => d.text));
        return { only: ver.edits.filter((d) => !now.has(d.text)), gone: drafts().filter((d) => !then.has(d.text)) };
      };
      const open = s.cmp && saved.find((x) => x.id === s.cmp);
      const verRow = (ver) =>
        h(
          "div.row.plain",
          {},
          h("div.row-main", {}, tag("draft"), h("span.row-title", {}, ver.name)),
          h("div.row-facts", {}, h("span.sub", {}, `${PF.plural(ver.edits.length, "change")} · saved ${PF.moment(ver.at)}`)),
          h(
            "div.row-actions",
            {},
            h("button.btn", { type: "button", "aria-expanded": open && open.id === ver.id ? "true" : "false", onclick: () => set({ cmp: s.cmp === ver.id ? null : ver.id }) }, "Compare"),
            h("button.btn", { type: "button", onclick: () => PF.say(saveDrafts(() => ver.edits.slice()), `Drafts now match “${ver.name}”.`) }, "Restore"),
            h("button.btn", { type: "button", onclick: () => { const n = prompted(ver); if (n) PF.say(PF.edit("versions", ver.id, (x) => x && { ...x, name: n }), "Renamed."); } }, "Rename"),
            h("button.btn.danger", { type: "button", onclick: () => PF.say(PF.put("versions", ver.id, null), "Version deleted.") }, "Delete"),
          ),
          open && open.id === ver.id
            ? (() => {
                const d = diff(ver);
                return h("div.cmp.wide", {}, h("div", {}, h("small", {}, "In this version, not in your drafts now"), d.only.length ? h("ul.plain", {}, d.only.map((x) => h("li", {}, x.text))) : h("p.none", {}, "Nothing.")), h("div", {}, h("small", {}, "In your drafts now, not in this version"), d.gone.length ? h("ul.plain", {}, d.gone.map((x) => h("li", {}, x.text))) : h("p.none", {}, "Nothing.")));
              })()
            : null,
        );
      // rename uses the same field as the new name, so no browser dialog is needed
      function prompted() {
        const n = name.value.trim();
        if (!n) {
          PF.toast("Type the new name in the box above, then press Rename.");
          name.focus();
          return null;
        }
        PF.forget("ver-name");
        name.value = "";
        return n;
      }
      // compare two real pictures side by side
      const all = pics();
      const sel = (key, label) => h("label.field", { for: "cmp-" + key }, h("span", {}, label), h("select", { id: "cmp-" + key, onchange: (e) => set({ [key]: e.target.value || null }) }, h("option", { value: "" }, "Pick a picture"), all.map((p) => h("option", { value: p.id, selected: s[key] === p.id }, `${STATE_WORD[p.state]} · ${p.size} · ${p.title} · ${p.build}`))));
      const shot = (id) => {
        const p = all.find((x) => x.id === id);
        return p ? h("figure.stage", { data: { size: p.size } }, h("div.shot", {}, h("img", { src: src(p), alt: `${p.title}, ${STATE_WORD[p.state]}, ${p.build}`, loading: "lazy" })), h("figcaption", {}, tag(p.state), h("b", {}, p.title), h("span.sub", {}, ` ${p.build} · ${PF.date(p.taken, true)}`))) : h("div.state.empty", {}, h("p", {}, "Pick a picture."));
      };
      return h(
        "div",
        {},
        P.section("Where each version stands", "", where),
        P.section("Your saved versions", "A version is a named set of drafts. Restoring one replaces your current drafts, and Undo brings them back.", h("div.toolbar", {}, name, h("button.btn.primary", { type: "button", onclick: save }, "Save current drafts")), P.list(saved.map(verRow), "No saved versions yet.")),
        P.section("Compare two pictures", "Real pictures, side by side", all.length ? [h("div.toolbar", {}, sel("a", "Left"), sel("b", "Right")), h("div.side-by-side", {}, shot(s.a), shot(s.b))] : P.empty("No pictures to compare yet.", "")),
        h("p.foot-note", {}, "Live is what is installed. Code is what is merged. Preview is a test build that is not what is installed. Earlier is a picture from before what is installed. An old screen was replaced and no longer exists. Draft exists only here."),
      );
    },
  };
})();
