/* Pavi in every Studio app (the same file in every app; Rust: pavilink.rs). The app asks Pavi itself — Claude Code or
   ChatGPT (Codex), whichever is set in Agent Studio → Settings → Pavi — without Agent Studio having to be installed.
   Pavi here is made for just the app's task (`role`), may only read the files named and changes nothing; the app
   takes over the answer.
   PaviLink.init({app, role, lang()})                       — once, e.g. {app: 'Markdown Studio', role: 'Texte gegenlesen, …'}
   PaviLink.ask({task, files, dir, web}) → Promise<{ok, text, engine, stopped}>
   PaviLink.status() → Promise<{engine, wish, claude, claudeSignedIn, codex, codexSignedIn}>  (engine "" = no AI there)
   PaviLink.stop(id)
   PaviLink.dialog({title, text, files, dir, presets: [{label, task}], actions: [{label, run(answer)}]})
                                                            — "Ask Pavi": a task, the answer, and what to do with it */
(() => {
  'use strict';
  const tauri = window.__TAURI__;
  const invoke = tauri ? tauri.core.invoke : null;
  const T = {
    en: {title: 'Ask Pavi', taskPh: 'What should Pavi do?', go: 'Ask', stop: 'Stop', close: 'Close', copy: 'Copy', copied: 'Copied',
      thinking: 'Pavi is thinking …', noAI: 'Pavi needs Claude Code or ChatGPT (Codex) on this computer — set it up in Agent Studio → Settings → Pavi.',
      noApp: 'Only in the app (not in the browser).', web: 'May use the internet', failed: 'Did not work', via: 'answered by {e}', own: 'Own question'},
    de: {title: 'Pavi fragen', taskPh: 'Was soll Pavi tun?', go: 'Fragen', stop: 'Stopp', close: 'Schließen', copy: 'Kopieren', copied: 'Kopiert',
      thinking: 'Pavi denkt nach …', noAI: 'Pavi braucht Claude Code oder ChatGPT (Codex) auf diesem Computer — einrichten in Agent Studio → Einstellungen → Pavi.',
      noApp: 'Nur in der App (nicht im Browser).', web: 'Darf ins Internet', failed: 'Hat nicht geklappt', via: 'beantwortet von {e}', own: 'Eigene Frage'}
  };
  let o = {app: '', role: '', lang: () => 'en'};
  const waiting = new Map(); // id → resolve
  let listening = false, n = 0;
  const t = (k, v) => { let s = (T[o.lang() === 'de' ? 'de' : 'en'])[k] || k; for (const x in v || {}) s = s.split('{' + x + '}').join(v[x]); return s; };
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
  const engineName = e => e === 'chatgpt' ? 'ChatGPT' : 'Claude';

  async function listen() {
    if (listening || !tauri) return;
    listening = true;
    await tauri.event.listen('pavi-done', ev => {
      const r = ev.payload || {};
      const done = waiting.get(r.id);
      if (done) { waiting.delete(r.id); done(r); }
    });
  }

  function init(opts) { o = {...o, ...opts}; listen(); }

  async function ask({task, files = [], dir = '', web = false}) {
    if (!invoke) return {ok: false, text: t('noApp')};
    await listen();
    const id = `pavi-${Date.now().toString(36)}-${++n}`;
    const answer = new Promise(res => waiting.set(id, res));
    try {
      await invoke('pavi_ai_ask', {ask: {id, app: o.app, role: o.role, task, files, dir, lang: o.lang() === 'de' ? 'de' : 'en', web}});
    } catch (e) {
      waiting.delete(id);
      return {id, ok: false, text: String(e)};
    }
    const r = await answer;
    return {...r, id};
  }

  const status = () => invoke ? invoke('pavi_ai_status') : Promise.resolve({engine: ''});
  const stop = id => invoke && invoke('pavi_ai_stop', {id});

  const css = `
.pl-ov{position:fixed;inset:0;background:var(--overlay,rgba(0,0,0,.45));display:flex;align-items:center;justify-content:center;z-index:9000}
.pl-dlg{background:var(--modal-bg,var(--panel,#222));color:var(--text,#eee);border:1px solid var(--border,#444);border-radius:var(--radius,10px);box-shadow:var(--shadow,0 10px 40px rgba(0,0,0,.4));width:min(600px,92vw);max-height:88vh;overflow:auto;padding:18px 20px;font-family:var(--font-ui,system-ui);font-size:13px}
.pl-dlg h2{margin:0 0 10px;font-size:16px}
.pl-chips{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px}
.pl-chips button,.pl-foot button{background:var(--btn-bg,transparent);color:inherit;border:1px solid var(--border,#444);border-radius:999px;padding:4px 10px;cursor:pointer;font:inherit}
.pl-chips button.on{border-color:var(--accent,#4c8dff);color:var(--accent,#4c8dff)}
.pl-dlg textarea{width:100%;box-sizing:border-box;min-height:70px;background:var(--input-bg,rgba(255,255,255,.05));color:inherit;border:1px solid var(--border,#444);border-radius:8px;padding:8px;font:inherit;resize:vertical}
.pl-ans{white-space:pre-wrap;margin-top:12px;padding:10px;border-radius:8px;background:var(--input-bg,rgba(255,255,255,.05));max-height:45vh;overflow:auto;user-select:text}
.pl-ans.err{color:var(--danger,#e66)}
.pl-meta{color:var(--dim,#999);font-size:11px;margin-top:4px}
.pl-foot{display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;margin-top:12px;align-items:center}
.pl-foot label{margin-right:auto;display:flex;gap:6px;align-items:center;color:var(--dim,#999)}
.pl-foot button.primary{background:var(--accent,#4c8dff);border-color:var(--accent,#4c8dff);color:#fff}`;

  function dialog({title, text = '', files = [], dir = '', presets = [], actions = []} = {}) {
    if (!document.getElementById('pl-css')) { const st = document.createElement('style'); st.id = 'pl-css'; st.textContent = css; document.head.append(st); }
    const ov = document.createElement('div');
    ov.className = 'pl-ov';
    let busy = null, answer = null;
    const render = () => {
      ov.innerHTML = `<div class="pl-dlg" role="dialog"><h2>${esc(title || t('title'))}</h2>
        ${presets.length ? `<div class="pl-chips">${presets.map((p, i) => `<button data-p="${i}">${esc(p.label)}</button>`).join('')}</div>` : ''}
        <textarea placeholder="${esc(t('taskPh'))}"></textarea>
        ${busy ? `<div class="pl-ans">${esc(t('thinking'))}</div>` : ''}
        ${answer ? `<div class="pl-ans${answer.ok ? '' : ' err'}">${esc(answer.ok ? answer.text : (answer.text || t('failed')))}</div>
          ${answer.engine ? `<div class="pl-meta">${esc(t('via', {e: engineName(answer.engine)}))}</div>` : ''}` : ''}
        <div class="pl-foot"><label><input type="checkbox" class="pl-web">${esc(t('web'))}</label>
          ${answer && answer.ok ? actions.map((a, i) => `<button data-a="${i}">${esc(a.label)}</button>`).join('') + `<button data-c="copy">${esc(t('copy'))}</button>` : ''}
          ${busy ? `<button data-c="stop">${esc(t('stop'))}</button>` : `<button class="primary" data-c="go">${esc(t('go'))}</button>`}
          <button data-c="close">${esc(t('close'))}</button></div></div>`;
    };
    let task = '', web = false;
    render();
    const sync = () => { const ta = ov.querySelector('textarea'); ta.value = task; ov.querySelector('.pl-web').checked = web; ta.focus(); };
    const go = async () => {
      if (!task.trim() || busy) return;
      const full = text ? `${task}\n\n---\n${text}` : task;
      busy = true; answer = null; render(); sync();
      const p = ask({task: full, files, dir, web});
      busy = p;
      const r = await p;
      busy = null;
      if (!r.stopped) answer = r;
      if (ov.isConnected) { render(); sync(); }
    };
    ov.addEventListener('input', e => { if (e.target.tagName === 'TEXTAREA') task = e.target.value; if (e.target.classList.contains('pl-web')) web = e.target.checked; });
    ov.addEventListener('change', e => { if (e.target.classList.contains('pl-web')) web = e.target.checked; });
    ov.addEventListener('keydown', e => {
      if (e.key === 'Escape') { ov.remove(); }
      if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); go(); }
    });
    ov.addEventListener('mousedown', e => { if (e.target === ov) ov.remove(); });
    ov.addEventListener('click', e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.p) { task = presets[+b.dataset.p].task; go(); return; }
      if (b.dataset.a && answer) { actions[+b.dataset.a].run(answer.text); ov.remove(); return; }
      const c = b.dataset.c;
      if (c === 'go') go();
      if (c === 'close') ov.remove();
      if (c === 'copy' && answer) { navigator.clipboard.writeText(answer.text).then(() => { b.textContent = t('copied'); }); }
      if (c === 'stop') { for (const [id] of waiting) stop(id); }
    });
    document.body.append(ov);
    sync();
    status().then(s => {
      if (s && !s.engine && ov.isConnected && !answer) { answer = {ok: false, text: t('noAI')}; render(); sync(); }
    }).catch(() => {});
    return ov;
  }

  window.PaviLink = {init, ask, status, stop, dialog};
})();
