/* The tab "Normal": Pavi, the everyday assistant with hand gestures and voice (pavi/ in this repository, macOS only).
   Pavi runs beside Agent Studio as its own helper app (it needs its own rights for camera, microphone and accessibility
   and stays in the menu bar and the notch when this window is closed); Rust (pavi.rs) talks to it through a local
   socket. This file draws the tab: ask Pavi (by text or voice), what Pavi hears and answers, the switches, timers,
   routines, memory and the last questions. The tab "Coding" is the rest of Agent Studio. Loaded after app.js. */
'use strict';
const pv = {info: null, st: null, memory: [], history: [], routines: [], draft: '', memDraft: '', build: null, launching: false,
  autoTried: false, lastLists: 0, error: ''};

const paviCall = (cmd, args = {}) => invoke ? invoke('pavi_call', {req: {cmd, ...args}}) : Promise.reject(t('ui.appOnly'));
const isNormal = () => settings.mode === 'normal';

async function paviInfo() {
  if (!invoke) { pv.info = {supported: false}; return; }
  pv.info = await invoke('pavi_info').catch(() => ({supported: false}));
}
async function paviLists() {
  pv.lastLists = Date.now();
  const [m, h, r] = await Promise.all([paviCall('memory'), paviCall('history', {limit: 12}), paviCall('routines')].map(p => p.catch(() => null)));
  if (m) pv.memory = m.facts || [];
  if (h) pv.history = h.entries || [];
  if (r) pv.routines = (r.routines || []).filter(x => x.enabled);
}
/* Every second while the tab is shown: what Pavi does now. The lists every 10 s and after an answer. */
async function paviTick() {
  if (!booted || !isNormal() || document.hidden) return;
  if (!pv.info) await paviInfo();
  const was = pv.st;
  try {
    pv.st = await paviCall('status');
    pv.error = '';
    // Once: if the Pavi that answers is not Agent Studio's (an old app of its own), pavi_launch swaps it for ours.
    if (!pv.autoTried && pv.info.app && !pv.launching) { pv.autoTried = true; paviLaunch(); }
    if (!pv.info.connected) { await paviInfo(); await paviLists(); renderView(); return; }
  } catch (e) {
    pv.st = null;
    if (was || pv.info.connected) { await paviInfo(); renderView(); }
    // Start Pavi by itself the first time the tab is opened (when it can be steered).
    if (!pv.autoTried && pv.info.app && !pv.launching) { pv.autoTried = true; paviLaunch(); }
    return;
  }
  const doneNow = !!was && was.state !== pv.st.state && (pv.st.state === 'waiting' || pv.st.state === 'off');
  let changed = false;
  if (doneNow || Date.now() - pv.lastLists > 10000) {
    const before = JSON.stringify([pv.memory, pv.history, pv.routines]);
    await paviLists();
    changed = before !== JSON.stringify([pv.memory, pv.history, pv.routines]);
  }
  paviPaint(doneNow || changed);
}
async function paviLaunch() {
  pv.launching = true; pv.error = ''; renderView();
  try { await invoke('pavi_launch'); } catch (e) { pv.error = String(e); }
  pv.launching = false;
  await paviInfo();
  if (pv.info.connected) { pv.st = await paviCall('status').catch(() => null); await paviLists(); }
  renderView();
}
async function paviBuild() {
  pv.build = {lines: [], busy: true, ok: null}; renderView();
  try { await invoke('pavi_build'); } catch (e) { pv.build = {lines: [String(e)], busy: false, ok: false}; renderView(); }
}
listen('pavi-build-output', e => {
  if (!pv.build) return;
  pv.build.lines.push(e.payload);
  const el = $('#pvBuildOut'); if (el) { el.textContent = pv.build.lines.join('\n'); el.scrollTop = el.scrollHeight; }
});
listen('pavi-build-done', async e => {
  if (!pv.build) return;
  pv.build.busy = false; pv.build.ok = !!e.payload;
  toast(e.payload ? t('pv.buildOk') : t('pv.buildFail'));
  await paviInfo();
  if (e.payload) { pv.autoTried = true; await paviLaunch(); } else renderView();
});

/* ---------- Drawing ---------- */
const PV_ORB = st => `<div class="pv-orb ${esc(st ? st.state : 'off')}"><i></i><i></i><i></i></div>`;
function viewPavi() {
  const i = pv.info;
  if (!i) { paviInfo().then(() => { if (isNormal()) renderView(); }); return `<div class="pv"><p class="hint">${esc(t('pv.checking'))}</p></div>`; }
  if (!i.supported) return pvEmpty(t('pv.macOnly'), t('pv.macOnlyHint'));
  const old = pvStandalone(i);
  return (pv.st ? pvMain(pv.st) : pvOffline(i)).replace('<div class="pv">', '<div class="pv">' + old);
}
/* Pavi is part of Agent Studio: a Pavi app of its own from before (~/Applications) is offered for the Trash. */
function pvStandalone(i) {
  if (!i.standalone) return '';
  return `<div class="pv-card pv-old"><p>${esc(t('pv.standalone', {path: i.standalone}))}</p>
    <div class="it-actions"><button class="btn-sm primary" data-pv="retire">${esc(t('pv.retire'))}</button></div></div>`;
}
async function paviRetire() {
  pv.error = '';
  try { await invoke('pavi_retire_standalone'); toast(t('pv.retired')); } catch (e) { pv.error = String(e); toast(pv.error); }
  await paviInfo();
  if (!pv.error) { pv.autoTried = true; await paviLaunch(); } else renderView();
}
function pvEmpty(title, text, btns = '', extra = '') {
  return `<div class="pv"><div class="pv-empty">${PV_ORB(null)}<h2>${esc(title)}</h2><p>${esc(text)}</p>${btns ? `<div class="it-actions">${btns}</div>` : ''}${extra}</div></div>`;
}
function pvBuildBox() {
  if (!pv.build) return '';
  return `<pre class="console pv-build" id="pvBuildOut">${esc(pv.build.lines.join('\n') || '…')}</pre>`;
}
function pvOffline(i) {
  const build = i.source ? `<button class="btn-sm${i.app ? '' : ' primary'}" data-pv="build"${pv.build && pv.build.busy ? ' disabled' : ''}>${esc(pv.build && pv.build.busy ? t('pv.building') : i.app ? t('pv.rebuild') : t('pv.build'))}</button>` : '';
  const err = pv.error ? `<p class="pv-err">${esc(pv.error)}</p>` : '';
  if (i.app) return pvEmpty(pv.launching ? t('pv.starting') : t('pv.notRunning'), t('pv.notRunningHint'),
    `<button class="btn-sm primary" data-pv="launch"${pv.launching ? ' disabled' : ''}>${esc(t('pv.start'))}</button>${build}`, err + pvBuildBox());
  if (i.outdated) return pvEmpty(t('pv.outdated'), i.source ? t('pv.outdatedHint') : t('pv.outdatedNoSrc'), build, err + pvBuildBox());
  return pvEmpty(t('pv.missing'), i.source ? t('pv.missingHint') : t('pv.missingNoSrc'), build, err + pvBuildBox());
}
function pvMain(st) {
  const hello = st.name ? t('pv.hello', {name: st.name}) : t('pv.helloAnon');
  const busy = st.state !== 'waiting' && st.state !== 'off';
  return `<div class="pv">
  <div class="pv-head">${PV_ORB(st)}<div class="pv-hgroup"><h1>${esc(hello)}</h1><div class="pv-state" id="pvState">${esc(st.stateLabel)}</div></div>
    <span class="flex"></span><span class="meta">Pavi ${esc(st.version)}</span>
    <button class="btn-sm" data-pv="open" data-what="settings">${esc(t('pv.settings'))}</button></div>
  <div class="pv-ask">
    <textarea id="pvAsk" rows="2" placeholder="${esc(t('pv.askPh'))}">${esc(pv.draft)}</textarea>
    <div class="pv-ask-btns">
      <button class="btn-sm primary" data-pv="ask">${esc(t('pv.ask'))}</button>
      <button class="btn-sm" data-pv="talk" title="⌃⌥ Space">${esc(t('pv.talk'))}</button>
      <button class="btn-sm" data-pv="stop" id="pvStop"${busy ? '' : ' disabled'}>${esc(t('pv.stop'))}</button>
      <button class="btn-sm" data-pv="newConversation">${esc(t('pv.newConv'))}</button>
    </div>
  </div>
  <div class="pv-live" id="pvLive">${pvLive(st)}</div>
  <div class="pv-grid">
    <div class="pv-card"><h3>${esc(t('pv.control'))}</h3><div id="pvSwitches">${pvSwitches(st)}</div>
      <div class="it-actions"><button class="btn-sm" data-pv="open" data-what="calibration">${esc(st.calibrated ? t('pv.recalibrate') : t('pv.calibrate'))}</button></div></div>
    <div class="pv-card"><h3>${esc(t('pv.timers'))}</h3><div id="pvTimers">${pvTimers(st)}</div>
      <div class="it-actions">${[5, 10, 25].map(m => `<button class="btn-sm" data-pv-say="${esc(t('pv.timerSay', {n: m}))}">${esc(t('pv.timerN', {n: m}))}</button>`).join('')}</div></div>
    <div class="pv-card"><h3>${esc(t('pv.routines'))}</h3>${pv.routines.length ? `<div class="it-actions">${pv.routines.map(r =>
      `<button class="btn-sm" data-pv-routine="${esc(r.name)}" title="${esc(r.triggers)}">${esc(r.name)}</button>`).join('')}</div>` : `<p class="hint">${esc(t('pv.noRoutines'))}</p>`}
      <p class="hint">${esc(t('pv.routinesHint'))}</p></div>
    <div class="pv-card"><h3>${esc(t('pv.memory'))}</h3>
      ${pv.memory.length ? `<ul class="pv-list">${pv.memory.map(f => `<li><span>${esc(f.text)}</span><button class="ibtn" data-pv-forget="${esc(f.id)}" title="${esc(t('pv.forget'))}">&#10005;</button></li>`).join('')}</ul>` : `<p class="hint">${esc(t('pv.noMemory'))}</p>`}
      <div class="pv-row"><input class="field-in" id="pvMem" placeholder="${esc(t('pv.memPh'))}" value="${esc(pv.memDraft)}"><button class="btn-sm" data-pv="remember">${esc(t('pv.remember'))}</button></div></div>
    <div class="pv-card pv-wide"><h3>${esc(t('pv.history'))}<span class="flex"></span><button class="btn-sm" data-pv="open" data-what="history">${esc(t('pv.allHistory'))}</button></h3>
      ${pv.history.length ? pv.history.map(e => `<div class="pv-qa"><div class="pv-q"><b>${esc(e.question)}</b><span class="meta">${esc(fmtWhen(Date.parse(e.date)))}</span>
        <button class="btn-sm" data-pv-again="${esc(e.question)}">${esc(t('pv.again'))}</button></div><div class="pv-a">${esc(e.answer)}</div></div>`).join('') : `<p class="hint">${esc(t('pv.noHistory'))}</p>`}</div>
  </div>
  <p class="hint pv-foot">${esc(t('pv.foot'))}</p>
</div>`;
}
function pvLive(st) {
  const bits = [];
  if (st.error) bits.push(`<div class="pv-err">${esc(st.error)}</div>`);
  if (st.transcript) bits.push(`<div class="pv-bubble me"><span>${esc(t('pv.you'))}</span>${esc(st.transcript)}</div>`);
  if (st.response) bits.push(`<div class="pv-bubble pavi"><span>Pavi</span>${esc(st.response)}</div>`);
  if (st.activity) bits.push(`<div class="meta">${esc(st.activity)}</div>`);
  return bits.join('') || `<p class="hint">${esc(t('pv.liveEmpty'))}</p>`;
}
function pvSwitches(st) {
  const sw = (key, label, on, note = '') => `<label class="switch"><input type="checkbox" data-pv-set="${key}"${on ? ' checked' : ''}><span></span>${esc(label)}${note ? ` <em class="pv-note">${esc(note)}</em>` : ''}</label>`;
  const p = st.permissions || {};
  const missing = [['camera', 'pv.pCamera'], ['microphone', 'pv.pMic'], ['speech', 'pv.pSpeech'], ['accessibility', 'pv.pAx']].filter(([k]) => !p[k]).map(([, k]) => t(k));
  return sw('gestures', t('pv.gestures'), st.gestures, st.pose ? '✋ ' + st.pose : '')
    + (st.gestureError ? `<div class="pv-err">${esc(st.gestureError)}</div>` : '')
    + sw('voice', t('pv.wake'), st.voice) + sw('hud', t('pv.hud'), st.hud) + sw('island', t('pv.island'), st.island) + sw('preview', t('pv.preview'), st.preview)
    + (missing.length ? `<div class="pv-err">${esc(t('pv.missingRights', {list: missing.join(', ')}))}</div>` : '');
}
function pvTimers(st) {
  const ts = st.timers || [];
  if (!ts.length) return `<p class="hint">${esc(t('pv.noTimers'))}</p>`;
  const clock = s => `${Math.floor(s / 3600) ? Math.floor(s / 3600) + ':' : ''}${pad(Math.floor(s / 60) % 60)}:${pad(s % 60)}`;
  return `<ul class="pv-list">${ts.map(x => `<li><span>⏱ ${esc(x.label)}</span><b class="pv-clock">${x.alarm ? esc(new Date(x.end).toLocaleTimeString(locale(), {hour: '2-digit', minute: '2-digit'})) : clock(x.remaining)}</b>
    ${x.paused ? `<span class="meta">${esc(t('pv.paused'))}</span>` : ''}${x.alarm ? '' : `<button class="btn-sm" data-pv-timer="${esc(x.id)}" data-action="pause">${esc(x.paused ? t('pv.resume') : t('pv.pause'))}</button>`}
    <button class="ibtn" data-pv-timer="${esc(x.id)}" data-action="cancel" title="${esc(t('pv.cancel'))}">&#10005;</button></li>`).join('')}</ul>`;
}
/* Only the live parts — the boxes being typed in stay as they are. */
function paviPaint(whole) {
  if (!isNormal()) return;
  if (whole || !$('.pv-head')) { renderView(); return; }
  const st = pv.st;
  const orb = $('.pv-head .pv-orb'); if (orb) orb.className = 'pv-orb ' + st.state;
  const s = $('#pvState'); if (s) s.textContent = st.stateLabel;
  const live = $('#pvLive'); if (live) live.innerHTML = pvLive(st);
  const sw = $('#pvSwitches'); if (sw && !sw.contains(document.activeElement)) sw.innerHTML = pvSwitches(st);
  const tm = $('#pvTimers'); if (tm) tm.innerHTML = pvTimers(st);
  const stop = $('#pvStop'); if (stop) stop.disabled = st.state === 'waiting' || st.state === 'off';
}
/* After the view was drawn again: the question being typed keeps its focus. */
function paviAfterRender(focusId, caret) {
  const el = focusId && document.getElementById(focusId);
  if (el) { el.focus({preventScroll: true}); if (caret) el.setSelectionRange(...caret); }
}

/* ---------- Actions ---------- */
async function pvDo(cmd, args = {}, okMsg) {
  try {
    const r = await paviCall(cmd, args);
    if (r && r.ok === false) { toast(r.error === 'busy' ? t('pv.busy') : r.error || t('pv.failed')); return false; }
    if (okMsg) toast(okMsg);
    pv.st = await paviCall('status').catch(() => pv.st);
    paviPaint(false);
    return true;
  } catch (e) { toast(String(e)); return false; }
}
async function pvAsk(text) {
  text = String(text || '').trim();
  if (!text) return;
  if (await pvDo('ask', {text})) { pv.draft = ''; const el = $('#pvAsk'); if (el) el.value = ''; }
}
$('#view').addEventListener('click', async e => {
  if (!isNormal()) return;
  const b = e.target.closest('[data-pv],[data-pv-say],[data-pv-routine],[data-pv-forget],[data-pv-again],[data-pv-timer]');
  if (!b || b.disabled) return;
  const d = b.dataset;
  if (d.pvSay) return pvAsk(d.pvSay);
  if (d.pvAgain) return pvAsk(d.pvAgain);
  if (d.pvRoutine) return pvDo('routine', {name: d.pvRoutine});
  if (d.pvForget) { await pvDo('memoryRemove', {id: d.pvForget}); await paviLists(); return renderView(); }
  if (d.pvTimer) return pvDo('timer', {id: d.pvTimer, action: d.action});
  switch (d.pv) {
    case 'ask': return pvAsk($('#pvAsk') && $('#pvAsk').value);
    case 'talk': case 'stop': case 'newConversation': return pvDo(d.pv, {}, d.pv === 'newConversation' ? t('pv.newConvOk') : '');
    case 'open': return pvDo('open', {what: d.what});
    case 'launch': return paviLaunch();
    case 'build': return paviBuild();
    case 'retire': return paviRetire();
    case 'remember': {
      const el = $('#pvMem'), text = el ? el.value.trim() : '';
      if (!text) return;
      pv.memDraft = '';
      await pvDo('memoryAdd', {text}); await paviLists(); return renderView();
    }
  }
});
$('#view').addEventListener('change', e => {
  const c = e.target.closest('[data-pv-set]');
  if (c && isNormal()) pvDo('set', {key: c.dataset.pvSet, on: c.checked});
});
$('#view').addEventListener('input', e => {
  if (e.target.id === 'pvAsk') pv.draft = e.target.value;
  if (e.target.id === 'pvMem') pv.memDraft = e.target.value;
});
$('#view').addEventListener('keydown', e => {
  if (e.target.id === 'pvAsk' && e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); pvAsk(e.target.value); }
  if (e.target.id === 'pvMem' && e.key === 'Enter') { e.preventDefault(); $('[data-pv="remember"]').click(); }
});

/* ---------- The two tabs ---------- */
function setMode(m) {
  if (m !== 'normal' && m !== 'coding') return;
  if (settings.mode === m) return;
  settings.mode = m; full = null;
  if (m === 'normal') { pv.info = null; pv.autoTried = false; }
  saveSettings(); applyMode(); renderAll();
  if (m === 'normal') paviTick();
}
function applyMode() {
  const m = isNormal() ? 'normal' : 'coding';
  document.body.classList.toggle('mode-normal', m === 'normal');
  $$('#modeSw button').forEach(b => b.classList.toggle('on', b.dataset.mode === m));
}
$('#modeSw').addEventListener('click', e => { const b = e.target.closest('[data-mode]'); if (b) setMode(b.dataset.mode); });
setInterval(paviTick, 1000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) paviTick(); });
