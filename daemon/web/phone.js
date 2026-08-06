/* Personal Flow — iPhone recording page. Vanilla JS, no build step, no dependencies.
 *
 * The shape of it:
 *   token in localStorage -> every API call sends X-Device-Token
 *   no token, or a rejected one -> the pairing screen
 *   record -> MediaRecorder -> POST /api/dictate -> show the text -> Copy
 *
 * Deliberate choices worth keeping:
 * - `polish_deadline_ms=0` (wait for the polish). The Mac's 2.5s valve exists because a
 *   cursor is blinking in an app; here Anthony is looking at a phone screen and would
 *   rather have the finished text than a fast rough one.
 * - The microphone is released after every recording, so iOS drops its recording
 *   indicator. Re-acquiring costs a moment; leaving the mic open would be worse.
 * - A failed upload NEVER shows text. Contract rule: non-200 or unparseable body means an
 *   error state, never a paste.
 */
'use strict';

const $ = (sel) => document.querySelector(sel);
const TOKEN_KEY = 'personal-flow-token';
const DEFAULT_MAX_SECONDS = 240;

let token = localStorage.getItem(TOKEN_KEY) || '';
let maxSeconds = DEFAULT_MAX_SECONDS;
let recorder = null;
let chunks = [];
let stream = null;
let startedAt = 0;
let tick = null;
let lastHistoryId = null;
let busy = false;
// The recording waiting to be sent (or re-sent after a failure), with the request id it
// must keep across retries. Cleared only once the Mac has actually accepted it.
let pending = null;

// -- plumbing ---------------------------------------------------------------

function headers(extra) {
  const base = token ? { 'X-Device-Token': token } : {};
  return Object.assign(base, extra || {});
}

async function api(path, options) {
  const opts = Object.assign({}, options);
  opts.headers = headers(opts.headers);
  const response = await fetch(path, opts);
  let body = null;
  try { body = await response.json(); } catch (_) { body = null; }
  if (response.status === 401) {
    // The Mac revoked this phone, or the pairing never completed. Say so plainly and
    // send him back to the pairing screen rather than failing every later action.
    forgetToken();
    throw new Error('This phone is not paired any more. Pair it again from the Mac.');
  }
  if (!response.ok) {
    throw new Error((body && body.error && body.error.message) || `Something went wrong (${response.status}).`);
  }
  if (body === null) throw new Error("The Mac's reply couldn't be read.");
  return body;
}

let toastTimer = null;
function toast(message) {
  const el = $('#toast');
  el.textContent = message;
  el.classList.remove('hidden');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.add('hidden'), 2400);
}

function escapeHTML(value) {
  return String(value == null ? '' : value).replace(/[&<>"']/g, (ch) => (
    { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]
  ));
}

function show(screen) {
  $('#screen-pair').classList.toggle('hidden', screen !== 'pair');
  $('#screen-flow').classList.toggle('hidden', screen !== 'flow');
}

function setStatus(text, kind) {
  const el = $('#status');
  el.textContent = text;
  el.className = `status ${kind || ''}`;
}

function showError(message) {
  // #error lives inside the dictation screen. If a 401 has just swapped us to the pairing
  // screen, writing there would file the explanation into a hidden element and he would
  // see the pairing form appear for no stated reason. Toast is outside both screens.
  if ($('#screen-flow').classList.contains('hidden')) {
    toast(message);
    return;
  }
  const el = $('#error');
  el.textContent = message;
  el.classList.remove('hidden');
}

function clearError() {
  $('#error').classList.add('hidden');
}

// -- pairing ----------------------------------------------------------------

function forgetToken() {
  token = '';
  localStorage.removeItem(TOKEN_KEY);
  show('pair');
}

async function start() {
  // One probe answers both questions: is this phone paired, and is the Mac even up.
  // On the Mac itself (loopback, no tailscale proxy) this succeeds with no token, which
  // is how the page can be tested here without pairing anything.
  try {
    const health = await api('/api/health');
    maxSeconds = Number(health.settings && health.settings.max_audio_seconds) || DEFAULT_MAX_SECONDS;
    show('flow');
    setStatus('Ready');
    loadRecent();
  } catch (err) {
    if (!token) { show('pair'); return; }
    show('flow');
    setStatus("Can't reach the Mac", 'bad');
    showError(err.message);
  }
}

$('#pair-form').addEventListener('submit', async (event) => {
  event.preventDefault();
  const error = $('#pair-error');
  error.classList.add('hidden');
  const code = $('#pair-code').value.trim();
  const name = $('#pair-name').value.trim();
  try {
    const response = await fetch('/api/pairing/claim', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ code, device_name: name }),
    });
    const body = await response.json().catch(() => null);
    if (!response.ok) {
      throw new Error((body && body.error && body.error.message) || 'That code did not work.');
    }
    token = body.token;
    localStorage.setItem(TOKEN_KEY, token);
    $('#pair-code').value = '';
    toast('Paired');
    start();
  } catch (err) {
    error.textContent = err.message;
    error.classList.remove('hidden');
  }
});

$('#unpair').addEventListener('click', () => {
  forgetToken();
  toast('Unpaired');
});

$('#menu-button').addEventListener('click', () => {
  $('#menu').classList.toggle('hidden');
});

// -- recording --------------------------------------------------------------

function pickMimeType() {
  // iOS Safari records AAC in an MP4 container; everything else here does Opus in WebM.
  // The daemon decodes both through the bundled ffmpeg, and the filename extension is
  // what tells it which is which.
  const candidates = [
    ['audio/mp4', 'm4a'],
    ['audio/webm;codecs=opus', 'webm'],
    ['audio/webm', 'webm'],
    ['audio/ogg;codecs=opus', 'ogg'],
  ];
  for (const [type, extension] of candidates) {
    if (window.MediaRecorder && MediaRecorder.isTypeSupported(type)) return { type, extension };
  }
  return { type: '', extension: 'm4a' };
}

async function beginRecording() {
  clearError();
  hideRetry();
  $('#result').classList.add('hidden');
  document.body.classList.remove('has-result');
  if (!navigator.mediaDevices || !window.MediaRecorder) {
    showError('This browser cannot record audio. Open this page in Safari.');
    return;
  }

  // `busy` from the very first line, not just during the upload. Asking for the microphone
  // blocks on Safari's permission sheet, and a second tap while that sheet is up used to
  // re-enter here and overwrite `stream` — orphaning the first one, which then stayed live
  // for the life of the page with the orange recording dot still on.
  busy = true;
  try {
    releaseMicrophone();  // never acquire a second stream while one is open
    stream = await navigator.mediaDevices.getUserMedia({
      audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true },
    });

    const { type, extension } = pickMimeType();
    chunks = [];
    recorder = new MediaRecorder(stream, type ? { mimeType: type } : undefined);
    recorder.extension = extension;
    recorder.ondataavailable = (event) => { if (event.data && event.data.size) chunks.push(event.data); };
    recorder.onstop = () => upload(recorder.extension);
    recorder.start();
  } catch (err) {
    // Includes a refused microphone AND anything MediaRecorder throws on the way up. Both
    // must leave the microphone closed and the button usable again.
    releaseMicrophone();
    recorder = null;
    showError(err && err.name === 'NotAllowedError'
      ? 'Microphone access is off for this page. Allow it in Safari settings and try again.'
      : 'This phone could not start recording. Close the page and open it again.');
    setStatus('Ready');
    return;
  } finally {
    busy = false;
  }

  startedAt = Date.now();
  document.body.classList.add('recording');
  $('#record').setAttribute('aria-label', 'Stop recording');
  $('#record-hint').textContent = 'Tap again when you finish.';
  setStatus('Listening', 'live');
  tick = setInterval(updateTimer, 200);
}

// Stop a couple of seconds short of the server's cap. The recorded file decodes marginally
// longer than the wall-clock timer says, and going over comes back `audio_too_long` — a
// rejection for a dictation he actually finished.
const LIMIT_MARGIN_S = 2;

function updateTimer() {
  const seconds = (Date.now() - startedAt) / 1000;
  const shown = Math.floor(seconds);
  $('#timer').textContent = `${Math.floor(shown / 60)}:${String(shown % 60).padStart(2, '0')}`;
  if (seconds >= Math.max(5, maxSeconds - LIMIT_MARGIN_S)) {
    toast(`Stopped at the ${Math.round(maxSeconds / 60)}-minute limit.`);
    endRecording();
  }
}

function releaseMicrophone() {
  if (stream) stream.getTracks().forEach((track) => track.stop());
  stream = null;
}

function endRecording() {
  clearInterval(tick);
  tick = null;
  document.body.classList.remove('recording');
  $('#record').setAttribute('aria-label', 'Start recording');
  $('#record-hint').textContent = 'Tap to start. Tap again to stop.';
  if (recorder && recorder.state !== 'inactive') recorder.stop();  // fires upload()
  else releaseMicrophone();
}

$('#record').addEventListener('click', () => {
  if (busy) return;
  if (recorder && recorder.state === 'recording') endRecording();
  else beginRecording();
});

// -- upload -----------------------------------------------------------------

function uuid() {
  if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (ch) => {
    const rand = crypto.getRandomValues(new Uint8Array(1))[0] % 16;
    const value = ch === 'x' ? rand : (rand & 0x3) | 0x8;
    return value.toString(16);
  });
}

async function upload(extension) {
  releaseMicrophone();
  const blob = new Blob(chunks, { type: chunks[0] ? chunks[0].type : 'audio/mp4' });
  chunks = [];
  if (!blob.size) {
    showError('Nothing was recorded. Try again, and check that the microphone is allowed.');
    setStatus('Ready');
    return;
  }
  // Hold on to the recording and its request id. The Mac app writes its audio to disk
  // before it POSTs so a dictation is never lost; a web page cannot do that, but it can at
  // least refuse to throw the recording away the moment the upload fails. Retrying reuses
  // the SAME request id, which /api/dictate treats as idempotent for identical audio — so
  // a retry after a partial success returns the original result instead of duplicating it.
  pending = { blob, extension, requestId: uuid() };
  await send();
}

/** How long the phone waits before giving up on the Mac.
 *
 * The phone asks the daemon to wait for the polish (`polish_deadline_ms=0`), so a slow
 * answer is normal — but "normal" has to end somewhere. Without this the fetch could hang
 * forever behind a wedged daemon with the button disabled and no way forward but a reload,
 * which used to mean losing the recording. The contract calls this case `busy_timeout`.
 */
function uploadTimeoutMs() {
  return (maxSeconds + 120) * 1000;
}

async function send() {
  if (!pending) return;
  busy = true;
  clearError();
  hideRetry();
  setStatus('Transcribing', 'live');
  $('#timer').textContent = '';
  document.body.classList.add('working');

  const form = new FormData();
  form.append('audio', pending.blob, `dictation.${pending.extension}`);
  form.append('request_id', pending.requestId);
  form.append('source', 'web');
  // 0 = wait for the polish. See the note at the top of this file.
  form.append('polish_deadline_ms', '0');

  try {
    const options = { method: 'POST', body: form };
    if (window.AbortSignal && AbortSignal.timeout) options.signal = AbortSignal.timeout(uploadTimeoutMs());
    const body = await api('/api/dictate', options);
    pending = null;
    showResult(body);
    loadRecent();
  } catch (err) {
    const timedOut = err && (err.name === 'TimeoutError' || err.name === 'AbortError');
    showError(timedOut ? 'The Mac did not answer in time. Your recording is still here.' : err.message);
    // The recording is still in memory, so offer it rather than making him say it again.
    showRetry();
    setStatus('Ready');
  } finally {
    busy = false;
    document.body.classList.remove('working');
  }
}

function showRetry() {
  if (pending) $('#retry').classList.remove('hidden');
}

function hideRetry() {
  $('#retry').classList.add('hidden');
}

$('#retry').addEventListener('click', () => { if (!busy) send(); });

const SKIP_REASON_TEXT = {
  deadline: 'cleanup ran out of time — this is the raw text',
  disabled: 'cleanup is off',
  too_short: 'too short to clean up',
  worker_error: 'cleanup failed — this is the raw text',
};

function showResult(body) {
  lastHistoryId = body.history_id;
  setStatus('Done', 'ok');
  $('#result-text').textContent = body.text;
  const note = body.polished ? 'cleaned up on the Mac' : (SKIP_REASON_TEXT[body.polish_skipped_reason] || 'raw text');
  const seconds = body.timings_ms && body.timings_ms.total ? ` · ${(body.timings_ms.total / 1000).toFixed(1)}s` : '';
  $('#result-meta').textContent = note + seconds;
  $('#result').classList.remove('hidden');
  $('#fix-form').classList.add('hidden');
  document.body.classList.add('has-result');
  $('#result').scrollIntoView({ behavior: 'smooth', block: 'start' });
  copyText(body.text, { silent: true });
}

// -- copy -------------------------------------------------------------------

async function copyText(text, options) {
  const silent = options && options.silent;
  try {
    await navigator.clipboard.writeText(text);
    if (!silent) toast('Copied');
    return true;
  } catch (err) {
    // Safari only allows the clipboard from inside a gesture, so the automatic copy after
    // a dictation often fails. That is fine — the Copy button is a gesture. Never claim a
    // copy that did not happen.
    if (!silent) toast('Press and hold the text to copy it.');
    return false;
  }
}

$('#copy').addEventListener('click', () => copyText($('#result-text').textContent));

// -- quick-learn ------------------------------------------------------------

$('#fix').addEventListener('click', () => {
  const form = $('#fix-form');
  form.classList.toggle('hidden');
  if (!form.classList.contains('hidden')) {
    const selected = String(window.getSelection ? window.getSelection() : '').trim();
    $('#fix-wrong').value = selected;
    ($('#fix-wrong').value ? $('#fix-correct') : $('#fix-wrong')).focus();
  }
});

$('#fix-form').addEventListener('submit', async (event) => {
  event.preventDefault();
  try {
    await api('/api/vocabulary/quick-learn', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        history_id: lastHistoryId,
        wrong: $('#fix-wrong').value,
        correct: $('#fix-correct').value,
      }),
    });
    $('#fix-form').reset();
    $('#fix-form').classList.add('hidden');
    toast('Saved — it will get that right next time');
  } catch (err) {
    toast(err.message);
  }
});

// -- recent -----------------------------------------------------------------

async function loadRecent() {
  const host = $('#recent');
  try {
    const { items } = await api('/api/history?limit=8');
    host.innerHTML = items.length
      ? items.map((item) => `<div class="row"><div class="snippet">${
          escapeHTML(item.delivered_text || '')
        }</div><button data-act="copy">Copy</button></div>`).join('')
      : '<div class="empty">Nothing yet.</div>';
  } catch (err) {
    host.innerHTML = `<div class="empty">${escapeHTML(err.message)}</div>`;
  }
}

$('#recent').addEventListener('click', (event) => {
  if (!event.target.matches('button[data-act="copy"]')) return;
  copyText(event.target.closest('.row').querySelector('.snippet').textContent);
});

start();
