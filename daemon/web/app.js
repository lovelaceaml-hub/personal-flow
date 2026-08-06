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
      return `<div class="card" data-id="${item.id}">
        <div class="meta">
          <span>${whenText(item.created_at)}</span>
          <span>${escapeHTML(item.source)}</span>
          ${total ? `<span>${total}</span>` : ''}
          ${item.error_code ? `<span class="pill bad">${escapeHTML(item.error_code)}</span>` : ''}
          ${note ? `<span>${escapeHTML(note)}</span>` : ''}
        </div>
        <div class="text">${escapeHTML(item.delivered_text || local || raw || '')}</div>
        ${variantBlock('raw', 'Raw', raw && raw !== item.delivered_text ? raw : '')}
        ${variantBlock('local', 'Cleaned locally', local && local !== item.delivered_text ? local : '')}
        ${variantBlock('claude', 'Re-polished with Claude', claude)}
        <div class="actions">
          <button data-act="copy">Copy</button>
          <button data-act="repolish">Re-polish with Claude</button>
          <button data-act="delete" class="danger">Delete</button>
        </div>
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
  loadSettings();
  loadHealth();
}

refresh();
setInterval(() => { loadHistory(); loadHealth(); }, 10000);
