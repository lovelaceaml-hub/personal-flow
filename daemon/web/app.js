/* Personal Flow web UI — vanilla JS, no build step, no dependencies.
 *
 * Feature cap (PLAN.md guardrail): history, settings, vocabulary. The phone recording
 * page is Phase 2 and lives in its own file. Anything beyond that goes back to Anthony
 * before it gets written.
 */
'use strict';

const $ = (sel) => document.querySelector(sel);

async function api(path, options) {
  const response = await fetch(path, options);
  const body = await response.json().catch(() => null);
  if (!response.ok) {
    throw new Error(body && body.error ? body.error.message : `Request failed (${response.status})`);
  }
  return body;
}

let toastTimer = null;
function toast(message) {
  const el = $('#toast');
  el.textContent = message;
  el.classList.remove('hidden');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.add('hidden'), 2600);
}

function escapeHTML(value) {
  return String(value == null ? '' : value).replace(/[&<>"']/g, (ch) => (
    { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]
  ));
}

function whenText(seconds) {
  const then = new Date(seconds * 1000);
  const mins = Math.round((Date.now() - then.getTime()) / 60000);
  if (mins < 1) return 'just now';
  if (mins < 60) return `${mins} min ago`;
  const sameDay = then.toDateString() === new Date().toDateString();
  return sameDay
    ? then.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
    : then.toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}

// -- tabs -------------------------------------------------------------------

document.querySelectorAll('.tab').forEach((tab) => {
  tab.addEventListener('click', () => {
    document.querySelectorAll('.tab').forEach((t) => t.classList.toggle('active', t === tab));
    document.querySelectorAll('.panel').forEach((panel) => {
      panel.classList.toggle('hidden', panel.id !== tab.dataset.tab);
    });
  });
});

// -- history ----------------------------------------------------------------

const SKIP_REASON_TEXT = {
  deadline: 'cleanup missed the deadline — raw text was pasted',
  disabled: 'cleanup off',
  too_short: 'too short to clean up',
  worker_error: 'cleanup failed — raw text was pasted',
};

function variantBlock(kind, label, text) {
  if (!text) return '';
  return `<div class="variant ${kind}"><div class="label">${label}</div><div class="text">${escapeHTML(text)}</div></div>`;
}

/** True while a quick-learn form is open on a card.
 *
 * The history list re-renders from scratch every ten seconds. If that happens while
 * Anthony is halfway through typing a correction, his half-typed words vanish and the
 * form closes with no explanation — the refresh replaced the whole card. So the refresh
 * waits. Nothing is lost by waiting: the only thing it would have added is a dictation he
 * can see the moment he closes the form.
 */
function isEditingHistory() {
  return $('#history-list form.learn:not(.hidden)') !== null;
}

async function loadHistory() {
  const list = $('#history-list');
  try {
    const { items } = await api('/api/history?limit=100');
    if (!items.length) {
      list.innerHTML = '<div class="empty">Nothing dictated yet. Hold Right Command and speak.</div>';
      return;
    }
    list.innerHTML = items.map((item) => {
      const byKind = Object.fromEntries(item.variants.map((v) => [v.kind, v.text]));
      const claude = byKind.claude_repolished;
      const local = byKind.local_polished;
      const raw = byKind.raw;
      const note = item.polish_skipped_reason ? SKIP_REASON_TEXT[item.polish_skipped_reason] : null;
      const total = item.timings && item.timings.total ? `${(item.timings.total / 1000).toFixed(1)}s` : '';

      // Command Mode (Phase 4). A command row IS a dictation row — its `raw` variant is the
      // spoken instruction, not the text — so showing it the ordinary way would label
      // "make this more formal" as the dictation. The order below is the story: what he
      // said, what he had selected, what replaced it.
      const isCommand = item.kind === 'command';
      const selection = byKind.command_selection;
      const rewrite = byKind.command_result;
      const refused = byKind.command_rejected;
      const headline = isCommand
        ? (item.delivered_text || rewrite || selection || '')
        : (item.delivered_text || local || raw || '');
      return `<div class="card${isCommand ? ' command' : ''}" data-id="${item.id}">
        <div class="meta">
          <span>${whenText(item.created_at)}</span>
          <span>${escapeHTML(item.source)}</span>
          ${isCommand ? '<span class="pill">Command Mode</span>' : ''}
          ${total ? `<span>${total}</span>` : ''}
          ${item.error_code ? `<span class="pill bad">${escapeHTML(item.error_code)}</span>` : ''}
          ${note ? `<span>${escapeHTML(note)}</span>` : ''}
        </div>
        ${isCommand ? variantBlock('instruction', 'You said', raw) : ''}
        <div class="text">${escapeHTML(headline)}</div>
        ${isCommand ? variantBlock('selection', 'Your original text', selection) : ''}
        ${isCommand ? variantBlock('refused', 'Refused — never pasted', refused) : ''}
        ${!isCommand ? variantBlock('raw', 'Raw', raw && raw !== item.delivered_text ? raw : '') : ''}
        ${!isCommand ? variantBlock('local', 'Cleaned locally', local && local !== item.delivered_text ? local : '') : ''}
        ${variantBlock('claude', 'Re-polished with Claude', claude)}
        <div class="actions">
          <button data-act="copy">Copy</button>
          ${isCommand && selection ? '<button data-act="copy-original">Copy your original text</button>' : ''}
          ${!isCommand ? '<button data-act="learn">It misheard this</button>' : ''}
          ${!isCommand ? '<button data-act="repolish">Re-polish with Claude</button>' : ''}
          <button data-act="delete" class="danger">Delete</button>
        </div>
        <form class="learn hidden">
          <input name="wrong" placeholder="What it heard" required>
          <span class="arrow">→</span>
          <input name="correct" placeholder="What you meant" required>
          <button type="submit">Save to dictionary</button>
        </form>
      </div>`;
    }).join('');
  } catch (err) {
    list.innerHTML = `<div class="empty">${escapeHTML(err.message)}</div>`;
  }
}

$('#history-list').addEventListener('click', async (event) => {
  const button = event.target.closest('button[data-act]');
  if (!button) return;
  const card = button.closest('.card');
  const id = Number(card.dataset.id);
  const act = button.dataset.act;

  if (act === 'copy') {
    await navigator.clipboard.writeText(card.querySelector('.text').textContent);
    toast('Copied');
    return;
  }
  if (act === 'copy-original') {
    // Command Mode's recovery path from the web side: the text the rewrite replaced.
    const original = card.querySelector('.variant.selection .text');
    if (!original) return;
    await navigator.clipboard.writeText(original.textContent);
    toast('Your original text is on the clipboard');
    return;
  }
  if (act === 'learn') {
    // Dictionary quick-learn. Deliberately one explicit tap: decision log §22 rules out
    // Wispr's silent watching of what he types.
    const form = card.querySelector('form.learn');
    form.classList.toggle('hidden');
    if (!form.classList.contains('hidden')) {
      const selected = String(window.getSelection()).trim();
      form.wrong.value = selected;
      (selected ? form.correct : form.wrong).focus();
    }
    return;
  }
  if (act === 'delete') {
    await api(`/api/history/${id}`, { method: 'DELETE' }).catch((e) => toast(e.message));
    loadHistory();
    return;
  }
  if (act === 'repolish') {
    // The ONLY thing in this product that leaves the Mac, and only on this press.
    button.disabled = true;
    button.textContent = 'Sending to Claude…';
    try {
      await api('/api/repolish', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ history_id: id, engine: 'claude' }),
      });
      toast('Re-polished — added as a new version');
      loadHistory();
    } catch (err) {
      toast(err.message);
      button.disabled = false;
      button.textContent = 'Re-polish with Claude';
    }
  }
});

$('#history-list').addEventListener('submit', async (event) => {
  if (!event.target.matches('form.learn')) return;
  event.preventDefault();
  const form = event.target;
  const id = Number(form.closest('.card').dataset.id);
  try {
    await api('/api/vocabulary/quick-learn', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ history_id: id, wrong: form.wrong.value, correct: form.correct.value }),
    });
    form.reset();
    form.classList.add('hidden');
    toast('Saved — it will get that right next time');
    loadVocabulary();
  } catch (err) {
    toast(err.message);
  }
});

// -- vocabulary -------------------------------------------------------------

async function loadVocabulary() {
  const list = $('#vocab-list');
  try {
    const { items } = await api('/api/vocabulary');
    list.innerHTML = items.length
      ? items.map((item) => `<div class="row" data-id="${item.id}">
          <div class="label"><span>${escapeHTML(item.wrong)} → <strong>${escapeHTML(item.correct)}</strong></span>
          <small>${escapeHTML(item.profile_id)}</small></div>
          <button class="danger" data-act="delete">Remove</button>
        </div>`).join('')
      : '<div class="empty">No corrections yet.</div>';
  } catch (err) {
    list.innerHTML = `<div class="empty">${escapeHTML(err.message)}</div>`;
  }
}

$('#vocab-form').addEventListener('submit', async (event) => {
  event.preventDefault();
  const form = event.target;
  try {
    await api('/api/vocabulary', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ wrong: form.wrong.value, correct: form.correct.value }),
    });
    form.reset();
    toast('Saved');
    loadVocabulary();
  } catch (err) {
    toast(err.message);
  }
});

$('#vocab-list').addEventListener('click', async (event) => {
  if (!event.target.matches('button[data-act="delete"]')) return;
  const id = event.target.closest('.row').dataset.id;
  await api(`/api/vocabulary/${id}`, { method: 'DELETE' }).catch((e) => toast(e.message));
  loadVocabulary();
});

// -- snippets ---------------------------------------------------------------

async function loadSnippets() {
  const list = $('#snippet-list');
  try {
    const { items } = await api('/api/snippets');
    // The trigger and expansion ride along in data attributes rather than being read back
    // out of the rendered text: the label wraps the trigger in curly quotes, and a trigger
    // that happened to start with one would be corrupted the moment he toggled it off.
    list.innerHTML = items.length
      ? items.map((item) => `<div class="row" data-id="${item.id}"
            data-trigger="${escapeHTML(item.trigger_phrase)}" data-expansion="${escapeHTML(item.expansion)}">
          <div class="label"><span>“${escapeHTML(item.trigger_phrase)}”</span>
          <small>${escapeHTML(item.expansion)}</small></div>
          <label class="toggle"><input type="checkbox" data-act="toggle" ${item.enabled ? 'checked' : ''}> on</label>
          <button class="danger" data-act="delete">Remove</button>
        </div>`).join('')
      : '<div class="empty">No snippets yet.</div>';
  } catch (err) {
    list.innerHTML = `<div class="empty">${escapeHTML(err.message)}</div>`;
  }
}

async function saveSnippet(trigger, expansion, enabled) {
  await api('/api/snippets', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ trigger_phrase: trigger, expansion, enabled }),
  });
}

$('#snippet-form').addEventListener('submit', async (event) => {
  event.preventDefault();
  const form = event.target;
  try {
    await saveSnippet(form.trigger_phrase.value, form.expansion.value, true);
    form.reset();
    toast('Saved');
    loadSnippets();
  } catch (err) {
    toast(err.message);
  }
});

$('#snippet-list').addEventListener('click', async (event) => {
  // Clicking the word "on" beside the checkbox targets the <label>, and `closest` walks
  // UP, so it used to find nothing and return early — while the browser had already
  // flipped the checkbox. The row then showed "off" until the next refresh silently
  // snapped it back. Look inside the label too.
  const button = event.target.closest('[data-act]')
    || (event.target.querySelector && event.target.querySelector('[data-act]'));
  if (!button) return;
  const row = button.closest('.row');
  const id = row.dataset.id;
  try {
    if (button.dataset.act === 'delete') {
      await api(`/api/snippets/${id}`, { method: 'DELETE' });
    } else {
      await saveSnippet(row.dataset.trigger, row.dataset.expansion, button.checked);
      toast(button.checked ? 'On' : 'Off');
    }
  } catch (err) {
    toast(err.message);
  }
  loadSnippets();
});

// -- phone pairing ----------------------------------------------------------

let pairCountdown = null;

function renderPairing(state) {
  const serve = state.serve || {};
  const notice = $('#serve-state');
  if (serve.serving) {
    notice.className = 'notice ok';
    notice.innerHTML = `On your iPhone, open <strong>${escapeHTML(serve.url)}</strong>`;
  } else {
    notice.className = 'notice bad';
    notice.textContent = serve.message || 'The phone address is not set up yet.';
  }

  const box = $('#pair-code-box');
  clearInterval(pairCountdown);
  if (state.code) {
    const tickCode = () => {
      const left = Math.max(0, Math.round(state.code.expires_at - Date.now() / 1000));
      if (left <= 0) { clearInterval(pairCountdown); loadPairing(); return; }
      box.innerHTML = `<span class="digits">${escapeHTML(state.code.code)}</span>
        <small>expires in ${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}</small>`;
    };
    tickCode();
    pairCountdown = setInterval(tickCode, 1000);
    box.classList.remove('hidden');
    $('#pair-start').textContent = 'New code';
    $('#pair-cancel').classList.remove('hidden');
  } else {
    box.classList.add('hidden');
    $('#pair-start').textContent = 'Show pairing code';
    $('#pair-cancel').classList.add('hidden');
  }

  $('#device-list').innerHTML = state.devices.length
    ? state.devices.map((device) => `<div class="row" data-id="${device.id}">
        <div class="label"><span>${escapeHTML(device.name)}</span>
        <small>${device.last_seen ? `last used ${whenText(device.last_seen)}` : 'not used yet'}</small></div>
        <button class="danger" data-act="revoke">Unpair</button>
      </div>`).join('')
    : '<div class="empty">No phones paired yet.</div>';
}

async function loadPairing() {
  try {
    renderPairing(await api('/api/pairing'));
  } catch (err) {
    $('#serve-state').textContent = err.message;
  }
}

$('#pair-start').addEventListener('click', async () => {
  try { renderPairing(await api('/api/pairing/code', { method: 'POST' })); }
  catch (err) { toast(err.message); }
});

$('#pair-cancel').addEventListener('click', async () => {
  try { renderPairing(await api('/api/pairing/code', { method: 'DELETE' })); }
  catch (err) { toast(err.message); }
});

$('#device-list').addEventListener('click', async (event) => {
  if (!event.target.matches('[data-act="revoke"]')) return;
  const id = event.target.closest('.row').dataset.id;
  try {
    await api(`/api/devices/${id}`, { method: 'DELETE' });
    toast('Unpaired — that phone stops working immediately');
  } catch (err) {
    toast(err.message);
  }
  loadPairing();
});

// -- settings ---------------------------------------------------------------

const SETTINGS_UI = [
  ['polish_enabled', 'Clean up with AI', 'Runs locally on this Mac.', 'bool'],
  ['polish_deadline_ms', 'Cleanup time limit', 'How long to wait before pasting the raw text instead. Starts when transcription finishes.', 'number'],
  ['history_enabled', 'Keep history', 'Turning this off affects new dictations only.', 'bool'],
  ['history_retention', 'Keep history for', 'Older dictations are deleted automatically.', 'choice', ['7d', '30d', '3m', 'forever']],
  ['asr_primary', 'Speech model', 'Switch to whisper-turbo if you dictate somewhere noisy.', 'choice', ['parakeet-v3', 'whisper-turbo']],
  ['polish_short', 'Cleanup model (short)', '', 'choice', ['qwen-short', 'llama-short']],
  ['polish_long', 'Cleanup model (long)', '', 'choice', ['qwen-long', 'qwen-short']],
  ['polish_tier_threshold_chars', 'Long-text threshold', 'Longer than this uses the bigger cleanup model.', 'number'],
  ['max_audio_seconds', 'Longest recording', 'Seconds.', 'number'],
  ['idle_unload_seconds', 'Unload models after', 'Seconds idle. Frees memory; the next dictation waits for a reload.', 'number'],
  ['failed_audio_ttl_hours', 'Keep failed audio for', 'Hours. Successful recordings are deleted immediately.', 'number'],
];

async function loadSettings() {
  const host = $('#settings-form');
  try {
    const values = await api('/api/settings');
    host.innerHTML = SETTINGS_UI.map(([key, label, help, kind, choices]) => {
      let control;
      if (kind === 'bool') {
        control = `<input type="checkbox" data-key="${key}" ${values[key] ? 'checked' : ''}>`;
      } else if (kind === 'choice') {
        control = `<select data-key="${key}">${choices.map((c) =>
          `<option value="${c}" ${values[key] === c ? 'selected' : ''}>${c}</option>`).join('')}</select>`;
      } else {
        control = `<input type="number" data-key="${key}" value="${escapeHTML(values[key])}">`;
      }
      return `<div class="row"><div class="label"><span>${escapeHTML(label)}</span>
        ${help ? `<small>${escapeHTML(help)}</small>` : ''}</div>${control}</div>`;
    }).join('');
  } catch (err) {
    host.innerHTML = `<div class="empty">${escapeHTML(err.message)}</div>`;
  }
}

$('#settings-form').addEventListener('change', async (event) => {
  const control = event.target.closest('[data-key]');
  if (!control) return;
  const key = control.dataset.key;
  const value = control.type === 'checkbox' ? control.checked
    : control.type === 'number' ? Number(control.value) : control.value;
  try {
    await api('/api/settings', {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ [key]: value }),
    });
    toast('Saved');
  } catch (err) {
    toast(err.message);
    loadSettings();
  }
});

// -- health -----------------------------------------------------------------

async function loadHealth() {
  const pill = $('#health');
  try {
    const health = await api('/api/health');
    const missing = Object.entries(health.models).filter(([, m]) => !m.present).map(([k]) => k);
    const problems = [];
    if (!health.ffmpeg.exists) problems.push('audio decoder missing');
    if (missing.length) problems.push(`models missing: ${missing.join(', ')}`);
    pill.textContent = problems.length ? problems.join(' · ') : 'Ready';
    pill.className = `pill ${problems.length ? 'bad' : 'ok'}`;
    $('#health-json').textContent = JSON.stringify(health, null, 2);
  } catch (err) {
    pill.textContent = 'Background service not running';
    pill.className = 'pill bad';
    $('#health-json').textContent = err.message;
  }
}

function refresh() {
  loadHistory();
  loadVocabulary();
  loadSnippets();
  loadSettings();
  loadPairing();
  loadHealth();
}

refresh();
setInterval(() => {
  if (!isEditingHistory()) loadHistory();
  loadHealth();
}, 10000);
// The pairing panel polls faster while a code is on screen, so "Paired phones" fills in
// the moment the phone claims it and Anthony can see that it worked.
setInterval(() => {
  if (!$('#pair-code-box').classList.contains('hidden')) loadPairing();
}, 3000);
