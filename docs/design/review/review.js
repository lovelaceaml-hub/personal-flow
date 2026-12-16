"use strict";

const version = "pf-ios-20261216-r1";
const $ = (id) => document.getElementById(id);
const wave = '<span class="wave-mark" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i></span>';
const directions = [
  {
    id: "wave", name: "Flow Wave", sub: "Voice beside the words",
    mark: wave,
    keyboard: ["Writing tone", "Typing · Swipe", "Privacy · Layout"],
    app: ["Live Transcription", "Keyboard & Audio", "Connections"],
    detail: "The teal waveform sits to the right of suggestions. During capture, the caption fills the key area. The gear opens four settings categories and links directly to the companion app.",
    trade: "Common keyboard options are grouped by task. The writing tone stays visible when settings open.",
  },
  {
    id: "deck", name: "Voice Deck", sub: "A separate voice control",
    mark: '<span class="deck-mark" aria-hidden="true"><i></i></span>',
    keyboard: ["Typing / Voice", "Predictive", "Swipe behavior", "Correction"],
    app: ["Practice & check", "Configure", "Sync & session"],
    detail: "A wide indigo key with an arc glyph gives voice its own physical shape. A two-position picker swaps compact rule lists in the keyboard. The companion uses a vertically divided index for tools and configuration.",
    trade: "Voice gets a clearer visual boundary. Switching between types of settings takes more taps.",
  },
];

const items = [
  { id: "direction", name: "Design direction", view: "directions", ask: "Which voice control and settings structure should we explore?" },
  { id: "mic", name: "Mic & live caption", view: "prototype", ask: "Can you find the waveform quickly and tell when words are live?" },
  { id: "keyboard", name: "Keyboard settings", view: "prototype", ask: "Are the settings you use while typing easy to reach?" },
  { id: "app", name: "App settings", view: "prototype", ask: "Can you find dictation setup, a practice field, and provider keys?" },
  { id: "icon", name: "App icon", view: "evidence", ask: "Check recognition at Home Screen size and in dark mode." },
];
const views = ["directions", "prototype", "evidence", "review"];
const storageKey = `personal-flow-review:${version}`;
const media = matchMedia("(prefers-color-scheme: dark)");

function readLocal(key) {
  try { return JSON.parse(localStorage.getItem(key)); } catch { return null; }
}
function writeLocal(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
    return true;
  } catch { return false; }
}
function setTheme(theme) {
  $("theme").value = theme;
  document.documentElement.dataset.theme = theme === "auto" ? (media.matches ? "dark" : "light") : theme;
}
setTheme(readLocal(storageKey + ":theme") || "auto");
media.addEventListener("change", () => setTheme($("theme").value));
$("theme").onchange = () => {
  writeLocal(storageKey + ":theme", $("theme").value);
  setTheme($("theme").value);
};

$("version").textContent = version;
function show(view, focus = false) {
  $("workspace").dataset.view = view;
  $("saved-json").hidden = true;
  for (const panel of views) $(panel).hidden = panel !== view;
  document.querySelectorAll("[data-view]").forEach((button) => {
    if (button.dataset.view === view) button.setAttribute("aria-current", "page");
    else button.removeAttribute("aria-current");
  });
  if (focus) {
    const heading = $(view).querySelector("h2");
    heading.tabIndex = -1;
    heading.focus();
  }
}
document.querySelectorAll("[data-view]").forEach((button) => button.onclick = () => show(button.dataset.view));
function specimen(label, rows) {
  return `<figure class="specimen"><figcaption>${label}</figcaption><div class="mini">${rows.map((row) => `<div>${row}</div>`).join("")}</div></figure>`;
}
$("direction-cards").innerHTML = directions.map((d) => `
  <article class="direction-card ${d.id}">
    <header><div><h3>${d.name}</h3><p>${d.sub}</p></div><button data-preview="${d.id}">${d.id === "wave" ? "Try this direction" : "Review this direction"}</button></header>
    <div class="specimens">
      <figure class="specimen"><figcaption>Dictation key</figcaption><div class="sample-mic">${d.mark}</div></figure>
      ${specimen("Keyboard settings", d.keyboard)}
      ${specimen("App settings", d.app)}
    </div>
    <p>${d.trade}</p><details><summary>Design details</summary><p>${d.detail}</p></details>
  </article>`).join("");
document.querySelectorAll("[data-preview]").forEach((button) => button.onclick = () => {
  if (button.dataset.preview === "wave") show("prototype", true);
  else {
    openItem(0);
    $("choice").value = "deck";
    show("review", true);
  }
});

const defaults = {
  tone: "Smart Auto", predict: true, phrase: false, emoji: true, swipe: true, auto: true,
  previous: true, wordDelete: true, correction: true, correctionUndo: true, privateTyping: false,
  adaptive: true, accepted: true, learn: false, haptics: false, capitalize: true, period: true,
  layout: "Full width", realtime: true, timeout: "1 hour",
};
const sample = "Please send the revised schedule on Friday morning.";
const rawSample = "please send the revised schedule on friday morning";
let settings, screen, page, phase, text, practice, note, original, inserted, caps, symbols, emojiPanel, timer;
function resetDemo() {
  clearTimeout(timer);
  settings = { ...defaults };
  screen = "keyboard";
  page = "";
  phase = "idle";
  text = "";
  practice = "";
  note = "";
  original = "";
  inserted = false;
  caps = false;
  symbols = false;
  emojiPanel = false;
  $("scenario").value = "live";
  renderPhone();
}
function pickScreen(next) {
  cancelCapture();
  screen = next;
  page = "";
  note = "";
  renderPhone();
}
$("show-keyboard").onclick = () => pickScreen("keyboard");
$("show-app").onclick = () => pickScreen("app");
$("reset-demo").onclick = resetDemo;
$("scenario").onchange = () => {
  cancelCapture();
  renderPhone();
};
function cancelCapture() {
  clearTimeout(timer);
  phase = "idle";
}

function button(label, action, classes = "", title = "") {
  return `<button type="button" class="${classes}" data-action="${action}"${title ? ` aria-label="${title}" title="${title}"` : ""}>${label}</button>`;
}
function toggle(label, key) {
  return `<label class="toggle-row"><span>${label}</span><input type="checkbox" role="switch" data-setting="${key}" ${settings[key] ? "checked" : ""}></label>`;
}
function select(label, key, values) {
  return `<label class="setting-row"><span>${label}</span><select data-setting="${key}">${values.map((value) => `<option${settings[key] === value ? " selected" : ""}>${value}</option>`).join("")}</select></label>`;
}
function goto(label, id) { return button(`<span>${label}</span><b aria-hidden="true">›</b>`, id, "group-row"); }
function keyboardSettings() {
  const writing = select("Writing tone", "tone", ["Smart Auto", "Personal", "Work & Direct", "Email", "Technical", "Casual"]);
  const typography = [
    toggle("Predictive text", "predict"), settings.predict ? toggle("Phrase suggestions", "phrase") : "",
    toggle("Emoji suggestions", "emoji"), toggle("Automatic typo correction", "correction"),
    toggle("Correction Undo", "correctionUndo"), toggle("Auto-capitalization", "capitalize"),
    toggle("Double-space period", "period"),
  ].join("");
  const swipeSettings = toggle("Swipe to Type", "swipe")
    + (settings.swipe ? toggle("Auto-insert swipes", "auto")
      + (settings.auto && settings.predict ? toggle("Correct previous swipe", "previous") : "")
      + toggle("Delete swipe by word", "wordDelete") : "");
  const privacy = toggle("Private typing", "privateTyping")
    + (settings.privateTyping ? "<p>Learning, saved words and emoji recents are paused. Dictation still uses your chosen provider.</p>" :
      toggle("Adaptive swipe calibration", "adaptive")
      + (settings.adaptive ? toggle("Learn from accepted swipes", "accepted") : "")
      + toggle("Learn swipe corrections", "learn")
      + goto("Review learned preferences", "learned")
      + button("Reset swipe calibration", "reset-calibration"));
  const layout = select("One-handed layout", "layout", ["Left", "Full width", "Right"])
    + toggle("Keyboard haptics", "haptics");
  const categories = [
    ["Typing", "typing", "Aa", "Typing"],
    ["Swipe", "swipe", "◇", "Swipe to Type"],
    ["Privacy", "privacy", "◈", "Privacy & Learning"],
    ["Layout", "layout", "⌨", "Layout & Feedback"],
  ].map(([label, action, icon, full]) => button(
    `<span class="category-icon" aria-hidden="true">${icon}</span>
    <span class="category-short">${label}</span><span class="category-full">${full}</span><span aria-hidden="true">›</span>`,
    action, "category-tile", full)).join("");
  const content = {
    gear: `<div class="settings-group">${writing}</div><div class="category-grid">${categories}</div>`,
    typing: typography, swipe: swipeSettings, privacy, learned: "<p>No learned preferences in this sample.</p>", layout,
    "reset-calibration": '<p>Reset the sample swipe adjustment?</p>' + button("Reset calibration", "confirm-calibration") + button("Cancel", "privacy"),
  };
  const titles = { typing: "Typing", swipe: "Swipe to Type", privacy: "Privacy & Learning", learned: "Learned preferences", layout: "Layout & Feedback", "reset-calibration": "Reset swipe calibration" };
  const landing = page === "gear";
  const back = ["learned", "reset-calibration"].includes(page) ? "privacy" : "gear";
  return `<div class="key-settings"><div class="phone-head key-settings-head">
    ${landing ? '<h3 class="gear-header-title">Keyboard settings</h3><a class="icon-key app-link" href="#prototype" data-action="app" aria-label="Open App Settings" title="Open App Settings"><span aria-hidden="true">↗</span></a>'
      : button("‹", back, "icon-key", back === "gear" ? "Back to keyboard settings" : "Back to Privacy & Learning")}
    ${button("Done", "done")}
    </div><div class="settings-list" tabindex="0" aria-label="Keyboard settings options">
    ${landing ? '<h3 class="gear-body-title">Keyboard settings</h3>' : `<h3>${titles[page]}</h3>`}
    ${content[page]}</div></div>`;
}
function alphabetRows() {
  const rows = symbols ? ["1234567890", "@#$&-+()", "%*!=?"] : ["qwertyuiop", "asdfghjkl", "zxcvbnm"];
  return rows.map((row, index) => `<div class="keyrow">
    ${index === 2 ? button("⇧", "shift", "key special", "Shift") : ""}
    ${Array.from(row, (letter) => {
      const char = caps ? letter.toUpperCase() : letter;
      const safeChar = char === "&" ? "&amp;" : char;
      return button(safeChar, "type-" + safeChar, "key", char === "&" ? "Ampersand" : "");
    }).join("")}
    ${index === 2 ? button("⌫", "delete", "key special", "Delete") : ""}
  </div>`).join("");
}
function keybed() {
  const suggestions = settings.predict && !settings.privateTyping ? ["Please", "Thanks", "Today"]
    .map((word) => button(word, "suggest-" + word, "suggestion")).join("") : '<span class="suggestion"></span>';
  return `<div class="key-tools">${button("⚙", "gear", "icon-key", "Keyboard settings")}
    ${suggestions}${button(wave, "start", "icon-key mic", "Start dictation")}</div>
    ${emojiPanel ? `<div class="keyrow">${["🙂", "👍", "🎉", "✨"].map((emoji) => button(emoji, "type-" + emoji, "key")).join("")}</div>` : alphabetRows()}
    <div class="keyrow">${button(symbols ? "ABC" : "123", "symbols", "key special", "Switch letters and numbers")}
      ${button("☺", "emoji", "key special", "Emoji keyboard")}
      ${button("space", "type- ", "key space")}
      ${button("return", "return", "key special")}</div>`;
}
function capturePanel() {
  const variant = $("scenario").value;
  if (phase === "starting" || phase === "recording") {
    const batch = variant === "batch" || !settings.realtime;
    const caption = phase === "starting" ? "Getting ready…" :
      batch ? "Words appear after you tap Done." :
      variant === "live" ? "Please send the revised schedule…" : "Waiting for words…";
    return `<div class="capture"><h3>${phase === "starting" ? "Starting microphone…" : "Listening"}</h3>
      <p class="caption" role="status">${caption}</p>
      <div class="actions">${button("Cancel", "cancel")}${button("Done", "stop", "primary")}</div></div>`;
  }
  if (phase === "processing") return '<div class="capture"><h3 role="status">Finishing dictation…</h3></div>';
  if (phase === "error" || phase === "empty") {
    const message = phase === "error" ? "Microphone unavailable in this example." : "No speech detected.";
    return `<div class="capture"><h3 class="error" role="status">${message}</h3><p>Choose the live example to try a successful dictation.</p><div class="actions">${button("Dismiss", "cancel")}${button("Try live example", "retry", "primary")}</div></div>`;
  }
  return keybed();
}
function appSettings() {
  const apis = [
    ["openai", "OpenAI", "Transcription and text cleanup"],
    ["anthropic", "Anthropic", "Text cleanup"],
    ["groq", "Groq", "Optional Turbo provider"],
    ["deepgram", "Deepgram", "Live transcription when streaming is enabled"],
  ];
  const tabs = ["Home", "Notes", "History", "Library", "Settings"];
  const status = settings.realtime ? "Configured with Deepgram" : "Off";
  const description = settings.realtime
    ? "Preview words on the keyboard while you speak. The preview can change before insertion."
    : "Transcription starts after you stop recording.";
  const pages = {
    "": `<div class="settings-group"><div class="live-settings-summary">${wave}<div><h3>Live Transcription</h3>
      <p role="status">${status}</p></div></div>
      ${toggle("Stream while recording", "realtime")}<p class="settings-help">${description}</p></div>
      <h3>Keyboard &amp; Audio</h3><div class="settings-group">${goto("Keyboard Setup & Practice", "practice")}${goto("Microphone Check", "audio")}
      ${select("Idle Timeout", "timeout", ["15 minutes", "30 minutes", "1 hour", "2 hours"])}</div>
      <h3>Connections</h3><div class="settings-group">${goto("Set Up from Mac", "qr")}${goto("Provider Keys", "providers")}${goto("Encrypted Sync", "sync")}</div>`,
    practice: `<h3>Add Personal Flow</h3><ol><li>Open iPhone Settings → General → Keyboard → Keyboards.</li>
      <li>Add Personal Flow and allow Full Access for cloud dictation.</li><li>Hold the globe in a text field and choose Personal Flow.</li></ol>
      <label for="practice-text">Keyboard practice</label><textarea id="practice-text" class="setting-input" rows="3" placeholder="Type here"></textarea>
      ${button("Clear Practice Text", "clear-practice")}${goto("Swipe Check", "swipe-check")}`,
    "swipe-check": "<p>Try the phrase “Hello world good morning” in Keyboard.</p>" + goto("Open sample keyboard", "keyboard"),
    audio: "<p>The review uses a simulated microphone check.</p>" + button("Run sample check", "check-mic", "primary"),
    qr: "<p>Scan your Mac’s setup code in Personal Flow. Camera access is disabled in the review.</p>",
    providers: `<div class="settings-group">${apis.map(([id, name]) =>
      goto(`<span>${name}<small>${id === "deepgram" ? "Key saved (sample)" : "Add a key"}</small></span>`, id)).join("")}</div>
      <p class="settings-help">Provider keys are stored in Keychain and shared with the Personal Flow keyboard.</p>`,
    sync: "<p>Scan a setup code from your Mac to connect encrypted sync.</p>",
  };
  for (const [id, name, purpose] of apis) {
    const label = id === "deepgram" ? "Replacement API key" : "API key";
    pages[id] = `<label>${label}<input class="setting-input" type="password" placeholder="Example only" disabled></label>
      <button disabled>Save Key</button><p class="settings-help">${purpose} · ${name}</p>`;
  }
  const provider = apis.find(([id]) => id === page);
  const title = provider?.[1] || ({ practice: "Keyboard Setup", "swipe-check": "Swipe Check", audio: "Microphone Check", qr: "Set Up from Mac", providers: "Provider Keys", sync: "Encrypted Sync" })[page] || "Settings";
  return `<div class="phone-head">${page ? button(provider ? "‹ Provider Keys" : "‹ Settings", provider ? "providers" : "root") : ""}<h3>${title}</h3></div>
    <div class="app-settings"><div class="settings-list" tabindex="0" aria-label="App settings options">${pages[page]}</div><p role="status" id="demo-status"></p></div>
    <div class="app-tabs" aria-label="App tabs">${tabs.map((tab) => `<button type="button" data-action="${tab === "Settings" ? "root" : "app-tab"}" ${tab === "Settings" ? 'aria-current="page"' : ""}>${tab}</button>`).join("")}</div>`;
}

function renderPhone(focusAction, retainScroll = false) {
  const scrollTop = retainScroll ? $("phone").querySelector(".settings-list")?.scrollTop : 0;
  $("show-keyboard").setAttribute("aria-pressed", screen === "keyboard");
  $("show-app").setAttribute("aria-pressed", screen === "app");
  $("phone").innerHTML = screen === "app" ? appSettings() : `
    <div class="phone-head"><h3>Practice field</h3></div>
    <div class="editor-wrap"><label for="message">Sample message</label><textarea id="message" rows="2"></textarea>
      <p role="status" id="demo-status"></p>
      ${inserted ? `<div class="actions">${button("Undo", "undo-text")}${button("Use Raw", "raw-text")}</div>` : ""}
    </div>
    ${page ? keyboardSettings() : `<div class="keyboard">${capturePanel()}</div>`}`;
  $("demo-status").textContent = note;
  const message = $("message");
  if (message) {
    message.value = text;
    message.oninput = () => { text = message.value; inserted = false; };
  }
  const practiceInput = $("practice-text");
  if (practiceInput) {
    practiceInput.value = practice;
    practiceInput.oninput = () => { practice = practiceInput.value; };
  }
  if (scrollTop) $("phone").querySelector(".settings-list").scrollTop = scrollTop;
  const target = [...$("phone").querySelectorAll("[data-action], [data-setting]")]
    .find((node) => focusAction && (node.dataset.action === focusAction || node.dataset.setting === focusAction));
  if (target) target.focus({ preventScroll: true });
}
function setPhase(next, focus) {
  phase = next;
  renderPhone(focus);
}
function startCapture() {
  clearTimeout(timer);
  note = "";
  inserted = false;
  setPhase("starting", "cancel");
  timer = setTimeout(() => setPhase($("scenario").value === "error" ? "error" : "recording",
    $("scenario").value === "error" ? "retry" : "stop"), 520);
}
function stopCapture() {
  clearTimeout(timer);
  setPhase("processing");
  timer = setTimeout(() => {
    if ($("scenario").value === "empty") {
      setPhase("empty", "retry");
      return;
    }
    original = text;
    text += (text && !/\s$/.test(text) ? " " : "") + sample;
    inserted = true;
    note = "Sample dictation inserted.";
    setPhase("idle", "undo-text");
  }, 620);
}
$("phone").onchange = ({ target }) => {
  const key = target.dataset.setting;
  if (!key) return;
  settings[key] = target.type === "checkbox" ? target.checked : target.value;
  renderPhone(key, true);
};
$("phone").onclick = (event) => {
  const control = event.target.closest("[data-action]");
  if (!control) return;
  event.preventDefault();
  const action = control.dataset.action;
  if (action.startsWith("type-") || action.startsWith("suggest-") || ["return", "delete"].includes(action)) {
    if (action === "delete") text = Array.from(text).slice(0, -1).join("");
    else if (action === "return") text += "\n";
    else if (action.startsWith("suggest-")) text += (text && !/\s$/.test(text) ? " " : "") + action.slice(8) + " ";
    else text += action.slice(5);
    inserted = false;
    renderPhone(action);
    return;
  }
  switch (action) {
    case "start": startCapture(); return;
    case "stop": stopCapture(); return;
    case "retry": $("scenario").value = "live"; startCapture(); return;
    case "cancel": cancelCapture(); renderPhone("start"); return;
    case "undo-text":
    case "raw-text":
      if (inserted) text = action === "undo-text" ? original : original + (original && !/\s$/.test(original) ? " " : "") + rawSample;
      note = action === "undo-text" ? "Sample insertion undone." : "Raw sample inserted.";
      inserted = false;
      renderPhone("start"); return;
    case "shift": caps = !caps; break;
    case "symbols": symbols = !symbols; emojiPanel = false; break;
    case "emoji": emojiPanel = !emojiPanel; break;
    case "app-tab": note = "This prototype covers Settings."; break;
    case "check-mic": note = "Simulated microphone check complete."; break;
    case "clear-practice": practice = ""; break;
    case "confirm-calibration": note = "Sample calibration reset."; page = "privacy"; renderPhone("reset-calibration"); return;
    case "app":
    case "keyboard": pickScreen(action); return;
    case "done":
    case "root": page = ""; renderPhone(screen === "keyboard" ? "gear" : "practice"); return;
    default:
      note = "";
      page = action;
      renderPhone(screen === "app" ? (["openai", "anthropic", "groq", "deepgram"].includes(page) ? "providers" : "root") : "done");
      return;
  }
  renderPhone(action);
};
resetDemo();

const evidence = {
  letters: ["Keyboard", "before-letters.png", "after-letters.png"],
  settings: ["Keyboard settings", "before-settings.png", "after-settings.png"],
  app: ["App settings", "before-app.png", "after-app.png"],
  icon: ["App icon", null, "after-icon.png"],
  dark: ["Dark mode", "before-dark.png", "after-dark.png"],
  live: ["Spoken words", "before-live.png", "after-live.png"],
  compact: ["Gear at 320 pt", "before-compact.png", "after-compact.png"],
  wide: ["Wide typing area", null, "after-wide.png"],
  afterstop: ["Text after Done", null, "after-on-stop.png"],
  family: ["Family Settings", null, "after-family.png"],
  themes: ["Six icon appearances", null, "after-themes.png"],
  duo: ["Duo simulator • owner baseline", null, "duo-baseline.png"],
  geardark: ["Dark settings", "before-geardark.png", "after-geardark.png"],
};
const embedded = JSON.parse($("embedded-evidence").textContent);
const offline = document.documentElement.hasAttribute("data-offline");
let compareMode = "compare";
$("evidence-item").innerHTML = Object.entries(evidence).map(([key, [label]]) => `<option value="${key}">${label}</option>`).join("");
function renderEvidence() {
  const [label, before, after] = evidence[$("evidence-item").value];
  const output = $("comparison");
  const mode = before ? compareMode : "after";
  document.querySelectorAll("[data-compare]").forEach(node => {
    node.disabled = !before && node.dataset.compare !== "after";
    node.setAttribute("aria-pressed",String(node.dataset.compare === mode));
  });
  output.dataset.mode = mode;
  output.replaceChildren();
  for (const [stage, file] of [["before", before], ["after", after]]) {
    if (mode !== "compare" && mode !== stage) continue;
    const figure = document.createElement("figure");
    const caption = document.createElement("figcaption");
    caption.textContent = before ? (stage === "before" ? "Before" : "After") + " · " + label : label;
    const fallback = document.createElement("p");
    fallback.textContent = file ? "Capture pending." : "This item has one capture.";
    if (file && (embedded[file] || !offline)) {
      const image = new Image();
      image.alt = `${caption.textContent} simulator capture`;
      image.onerror = () => image.replaceWith(fallback);
      image.src = embedded[file] || "evidence/" + file;
      figure.append(image);
    } else figure.append(fallback);
    figure.append(caption);
    output.append(figure);
  }
}
$("evidence-item").onchange = renderEvidence;
document.querySelectorAll("[data-compare]").forEach((button) => button.onclick = () => {
  compareMode = button.dataset.compare;
  document.querySelectorAll("[data-compare]").forEach((node) => node.setAttribute("aria-pressed", node === button));
  renderEvidence();
});
renderEvidence();

const serverBacked = !offline && location.hostname === "127.0.0.1";
const blank = { revision: 0, entries: {} };
let cached = readLocal(storageKey);
let record = cached?.record || structuredClone(blank);
let unsynced = Boolean(cached?.unsynced);
let conflicting = null;
let history = [];
let current = 0;
let sending = false;

function displaySave(message) { $("save-state").textContent = message; }
function snapshot() {
  return { version, revision: record.revision, entries: record.entries };
}
function cache() { return writeLocal(storageKey, { record, unsynced }); }
function updateChecklist() {
  const count = Object.values(record.entries).filter(({ status }) => ["approved", "adjust", "skipped"].includes(status)).length;
  $("progress").textContent = `${count}/${items.length}`;
  const labels = { approved: "Approved", adjust: "Adjustment", skipped: "Skipped", reopened: "Reopened" };
  $("checklist").innerHTML = items.map(({ id, name }, index) => `<li><button type="button" data-item="${index}"${current === index ? ' aria-current="step"' : ""}>${name}<small>${labels[record.entries[id]?.status] || "Pending"}</small></button></li>`).join("");
  $("undo").disabled = history.length === 0 || sending || !!conflicting;
}
function isDirty() {
  const entry = record.entries[items[current].id];
  return $("notes").value.trim() !== (entry?.note || "") ||
    (current === 0 && $("choice").value !== (entry?.choice || ""));
}
function openItem(index, focus = false) {
  current = index;
  const item = items[current];
  const entry = record.entries[item.id];
  $("item-version").textContent = `${item.id} · ${version}`;
  $("item-title").textContent = item.name;
  $("item-question").textContent = item.ask;
  $("direction-label").hidden = item.id !== "direction";
  $("choice").value = entry?.choice || "";
  $("notes").value = entry?.note || "";
  $("reopen").hidden = !entry || ["reopened", "pending"].includes(entry.status);
  $("notes").setCustomValidity("");
  updateChecklist();
  if (focus) {
    $("item-title").tabIndex = -1;
    $("item-title").focus();
  }
}
$("checklist").onclick = ({ target }) => {
  const button = target.closest("[data-item]");
  if (!button) return;
  if (isDirty() && !confirm("Discard the unsubmitted edits to this item?")) return;
  openItem(Number(button.dataset.item), true);
};
$("inspect").onclick = () => {
  const item = items[current];
  if (item.view === "prototype") {
    pickScreen(item.id === "app" ? "app" : "keyboard");
    if (item.id === "keyboard") {
      page = "gear";
      renderPhone();
    }
  }
  if (item.view === "evidence") {
    $("evidence-item").value = "icon";
    renderEvidence();
  }
  show(item.view, true);
};
function conflictWith(remote) {
  conflicting = remote;
  $("conflict").hidden = false;
  displaySave("This tab’s feedback is pending reconciliation.");
}
async function save() {
  if (sending || conflicting) return;
  unsynced = serverBacked;
  const localOK = cache();
  if (!serverBacked) {
    displaySave(localOK ? "Saved in this browser." : "Browser storage unavailable. Export to keep your feedback.");
    return;
  }
  sending = true;
  displaySave("Saving to this Mac…");
  try {
    const response = await fetch(`/feedback/${version}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", "X-Personal-Flow-Review": "1" },
      body: JSON.stringify(snapshot()),
    });
    if (response.status === 409) {
      conflictWith(await response.json());
      return;
    }
    if (!response.ok) throw new Error("Save failed");
    record = await response.json();
    unsynced = false;
    cache();
    displaySave(`Saved on this Mac · revision ${record.revision}`);
  } catch {
    displaySave(localOK ? "Saved in this browser. Mac readback will retry when available." : "Export to keep the current copy.");
  } finally {
    sending = false;
    updateChecklist();
  }
}
async function readback(showResult = false) {
  if (sending || conflicting) return;
  if (serverBacked) {
    sending = true;
    try {
      const response = await fetch(`/feedback/${version}`, { cache: "no-store" });
      if (!response.ok) throw new Error("Readback failed");
      const remote = await response.json();
      if (unsynced && remote.revision !== record.revision) conflictWith(remote);
      if (!unsynced && !isDirty() && remote.revision !== record.revision) {
        history = [];
        record = remote;
        cache();
        openItem(current);
      }
      if (!conflicting && !unsynced) displaySave(`Read back from this Mac · revision ${remote.revision}`);
      if (showResult) showSnapshot(remote);
    } catch {
      displaySave("Mac readback unavailable. This tab can export its current copy.");
    } finally {
      sending = false;
    }
    if (unsynced && !conflicting) {
      await save();
      if (showResult && !unsynced) showSnapshot(snapshot());
    }
  } else {
    const saved = readLocal(storageKey)?.record;
    if (showResult) showSnapshot({ version, ...(saved ?? blank) });
    displaySave(saved ? "Read back from this browser." : "Feedback stays in this browser until exported.");
  }
}
function showSnapshot(value) {
  $("saved-json").textContent = JSON.stringify(value, null, 2);
  $("saved-json").hidden = false;
}
function editDecision(status) {
  if (sending || conflicting) return;
  const item = items[current];
  const note = $("notes").value.trim();
  const choice = item.id === "direction" ? $("choice").value : "";
  if (status === "approved" && item.id === "direction" && !choice) {
    $("choice").setCustomValidity("Choose a preferred direction before approving.");
    $("choice").reportValidity();
    return;
  }
  if (status === "adjust" && !note) {
    $("notes").setCustomValidity("Describe the adjustment you want.");
    $("notes").reportValidity();
    return;
  }
  history.push({ current, entries: structuredClone(record.entries) });
  record.entries[item.id] = { status, note, choice, updated: new Date().toISOString() };
  openItem(status === "reopened" ? current : Math.min(current + 1, items.length - 1), true);
  save();
}
$("feedback-form").onsubmit = (event) => event.preventDefault();
$("choice").onchange = () => $("choice").setCustomValidity("");
$("notes").oninput = () => $("notes").setCustomValidity("");
$("approve").onclick = () => editDecision("approved");
$("adjust").onclick = () => editDecision("adjust");
$("skip").onclick = () => editDecision("skipped");
$("reopen").onclick = () => editDecision("reopened");
$("undo").onclick = () => {
  if (sending || conflicting || !history.length) return;
  const previous = history.pop();
  record.entries = previous.entries;
  openItem(previous.current, true);
  save();
};
$("use-saved").onclick = () => {
  record = conflicting;
  conflicting = null;
  unsynced = false;
  history = [];
  $("conflict").hidden = true;
  cache();
  openItem(current);
  displaySave(`Loaded Mac revision ${record.revision}.`);
};
$("use-local").onclick = () => {
  record.revision = conflicting.revision;
  conflicting = null;
  $("conflict").hidden = true;
  save();
};
$("readback").onclick = () => readback(true);
$("export").onclick = () => {
  const draft = isDirty() ? { item: items[current].id, note: $("notes").value, choice: current === 0 ? $("choice").value : "" } : undefined;
  const blob = new Blob([JSON.stringify({ ...snapshot(), draft }, null, 2)], { type: "application/json" });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = `personal-flow-feedback-${version}.json`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
};
openItem(0);
show("directions");
readback();
