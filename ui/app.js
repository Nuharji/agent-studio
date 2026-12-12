/* Agent Studio 1.0 — building apps with AI. Everything is organized by project (projects.js: the apps, their
   page with the box for the kinds of work, to-dos, sessions, commands, changes, the new-app wizard); this file holds
   what all projects share: the runs and their conversations, "Needs you", chats, routines, slash commands, the link
   to the other Studio apps, settings, menus and the boot. Same chrome as the other Studio apps (menus from MENUS with
   customizable shortcuts, option bar, panel, status bar, settings dialog) with a sidebar of the projects.
   Rust runs Claude Code (runner.rs / runs.rs) and keeps the runs, their logs and the box; this file keeps the setup
   (config.json: projects, routines, rules, limits), plans the routines and draws everything. */
'use strict';
const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
const STORE = 'agent-studio.v1';
const invoke = window.__TAURI__ ? window.__TAURI__.core.invoke : null;
const listen = window.__TAURI__ ? window.__TAURI__.event.listen : () => {};
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
const uid = () => Math.random().toString(36).slice(2, 10);

/* ================= Texts ================= */
let I18N = {en: {}, de: {}}, lang = 'en';
function t(key, vars) {
  let s = (I18N[lang] && I18N[lang][key]) ?? I18N.en[key] ?? key;
  if (vars) for (const k in vars) s = s.split('{' + k + '}').join(vars[k]);
  return s;
}
const fmtKey = k => lang === 'de' ? k.replace(/Ctrl/g, 'Strg').replace(/Shift/g, 'Umschalt') : k;
async function loadTexts() {
  if (invoke) { I18N = await invoke('texts'); return; }
  const get = l => fetch(`../src-tauri/i18n/${l}.json`).then(r => r.json()).catch(() => ({}));
  I18N = {en: await get('en'), de: await get('de')};
}
/* A text with a number: its own wording for 1 (key + '1'). */
const tn = (key, n, vars = {}) => t(n === 1 && I18N.en[key + '1'] ? key + '1' : key, {n, ...vars});
const locale = () => lang === 'de' ? 'de-DE' : 'en-GB';

/* ================= Times ================= */
const pad = n => String(n).padStart(2, '0');
const dayStart = (d = new Date()) => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
const fmtWhen = ms => {
  const d = new Date(ms), today = dayStart();
  const clock = d.toLocaleTimeString(locale(), {hour: '2-digit', minute: '2-digit'});
  const day = 86400000;
  if (ms >= today && ms < today + day) return t('time.today', {t: clock});
  if (ms >= today + day && ms < today + 2 * day) return t('time.tomorrow', {t: clock});
  if (ms >= today - day && ms < today) return t('time.yesterday', {t: clock});
  return d.toLocaleDateString(locale(), {weekday: 'short', day: 'numeric', month: 'short'}) + ' ' + clock;
};
const fmtDur = ms => {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 60) return t('time.sec', {n: s});
  const m = Math.round(s / 60);
  return m < 60 ? t('time.min', {n: m}) : t('time.hmin', {h: Math.floor(m / 60), m: m % 60});
};
const dayName = (i, style = 'long') => new Date(2024, 0, 1 + i).toLocaleDateString(locale(), {weekday: style});
const lines = s => String(s || '').split('\n').map(x => x.trim()).filter(Boolean);
const list = s => String(s || '').split(/[\n,]/).map(x => x.trim()).filter(Boolean);
const baseName = p => String(p || '').split(/[\\/]/).filter(Boolean).pop() || p;

/* ================= State ================= */
const THEMES = ['dark', 'light', 'github', 'github-dark', 'cli', 'cli-amber', 'cli-cyan', 'cli-magenta', 'cli-white', 'midnight', 'dusk', 'graphite', 'contrast', 'sand', 'rose', 'proton', 'knowunity'];
const LEVELS = ['read', 'edit', 'commit', 'publish'];
const DEF = {keys: {}, autoHide: false, lang: 'auto', theme: 'dark', dock: true, mode: 'coding', view: 'home', project: '', ptab: 'overview', histFilter: 'all'};
let settings = {...DEF}, booted = false;
/* The model decides which AI does a run: Claude (Claude Code) or ChatGPT (OpenAI's Codex CLI, see codex.rs). */
const MODEL_OPTS = ['', 'opus', 'sonnet', 'haiku', 'chatgpt', 'gpt-6.1-sol', 'gpt-6.1-terra', 'gpt-6-luna', 'gpt-6-astra'];
const isCodex = m => m === 'chatgpt' || String(m || '').startsWith('gpt-');
const newCfg = () => ({version: 2, projects: [], routines: [], todoFiles: [],
  todo: {dirs: [], level: 'edit', commands: '', web: false, noDelete: true, maxMinutes: 30, prompt: ''},
  chat: {dirs: [], level: 'read', web: true, auto: false, noDelete: true, maxMinutes: 30, model: ''},
  link: {accept: true, level: 'edit', web: true},
  rules: '', dailyMinutes: 0, claude: '', codex: '', model: '', ticked: [], doneNotes: true});
let cfg = newCfg();
let data = {runs: [], inbox: [], running: []};
let sel = null;          // {type: 'run' | 'routine' | 'todo' | 'list', id}
let claude = {path: null, version: '', status: null, checked: false};
const todos = {};        // path → {items, stamp, error}
const bootAt = Date.now();
const effectiveLang = () => settings.lang === 'auto' ? ((navigator.language || 'en').toLowerCase().startsWith('de') ? 'de' : 'en') : settings.lang;
function saveSettings() { try { localStorage.setItem(STORE, JSON.stringify({settings, cfg: invoke ? undefined : cfg})); } catch (e) {} }
let cfgT = 0;
function saveCfg() {
  clearTimeout(cfgT);
  cfgT = setTimeout(() => {
    if (invoke) invoke('config_save', {content: JSON.stringify(cfg, null, 1), claude: cfg.claude || '', codex: cfg.codex || ''}).catch(e => toast(t('toast.saveFail', {e})));
    else saveSettings();
  }, 300);
}
const runOf = id => data.runs.find(r => r.id === id);
const isRunning = id => data.running.includes(id);
const routineOf = id => cfg.routines.find(r => r.id === id);
const routineRunning = id => data.runs.some(r => r.spec.routineId === id && isRunning(r.id));
const needItems = () => data.inbox.filter(i => i.kind === 'question' || i.kind === 'approval');
/* Minutes Claude worked today (all runs). */
const usedToday = () => data.runs.filter(r => r.started >= dayStart()).reduce((n, r) => n + ((r.ended || Date.now()) - r.started), 0) / 60000;
const overLimit = () => +cfg.dailyMinutes > 0 && usedToday() >= +cfg.dailyMinutes;
/* The run that goes on from this one (an answer, an approval, a message). */
/* What a run's status is now: a question / approval that was answered goes on in the next run. */
const stOf = r => isRunning(r.id) ? 'running' : r.status === 'needsYou' && nextOf(r.id) ? 'answered' : r.status;
const nextOf = id => data.runs.find(r => r.spec.continues === id);
const firstOf = r => { let x = r; for (let i = 0; i < 50 && x && x.spec.continues && runOf(x.spec.continues); i++) x = runOf(x.spec.continues); return x; };
const lastOf = r => { let x = r; for (let i = 0; i < 500 && nextOf(x.id); i++) x = nextOf(x.id); return x; };
/* The runs of a conversation up to `r`, the first one first. */
const chainOf = r => { const out = []; for (let x = r; x && out.length < 500; x = x.spec.continues && runOf(x.spec.continues)) out.unshift(x); return out; };
const isChat = r => !!(r && firstOf(r).spec.chat);

/* ================= Runs ================= */
function specFrom(o, extra = {}) {
  return {title: o.name || o.title || '', prompt: o.prompt || '', dirs: (o.dirs || []).filter(Boolean), level: LEVELS.includes(o.level) ? o.level : 'read',
    commands: list(o.commands), web: !!o.web, connectors: !!o.connectors, noDelete: o.noDelete !== false, planOnly: !!o.planOnly, auto: !!o.auto, maxMinutes: Math.max(0, +o.maxMinutes || 0),
    model: o.model || cfg.model || '', rules: [...lines(cfg.rules), ...lines(o.rules)], lang, routineId: o.id || null, ...extra};
}
async function startRun(spec, {show = true, manual = true} = {}) {
  if (!invoke) { toast(t('ui.appOnly')); return null; }
  if (manual && overLimit() && !await ask(t('limit.title'), t('limit.ask', {n: cfg.dailyMinutes}), t('limit.anyway'))) return null;
  try {
    const id = await invoke('run_start', {spec});
    await refresh();
    if (show) showRun(id);
    return id;
  } catch (e) { toast(String(e)); return null; }
}
async function startRoutine(r, manual = true) {
  const rp = r.project && projectOf(r.project);
  if (rp) r.dirs = projDirs(rp);
  if (!(r.dirs || []).length) { toast(t('rt.noDirs')); sel = {type: 'routine', id: r.id}; setView('routines'); return; }
  if (!String(r.prompt || '').trim()) { toast(t('rt.noPrompt')); sel = {type: 'routine', id: r.id}; setView('routines'); return; }
  r.lastRun = Date.now(); saveCfg();
  const id = await startRun(specFrom(r, rp ? {project: rp.id, ...projectCtx(rp), work: 'routine'} : {}), {show: manual, manual});
  if (id && !manual) toast(t('rt.started', {name: r.name}));
}
async function stopRun(id) { if (invoke) { await invoke('run_stop', {id}); toast(t('run.stopping')); } }
async function stopAll() {
  if (!invoke) return;
  const n = await invoke('run_stop_all');
  toast(n ? tn('run.stoppedAll', n) : t('run.noneRunning'));
}
let refreshT = 0;
async function refresh() {
  if (!invoke) return;
  data = await invoke('runs_get').catch(() => data);
  await afterRuns();
  if (booted) renderAll();
}
const refreshSoon = () => { clearTimeout(refreshT); refreshT = setTimeout(refresh, 120); };
/* After a run changed something, the project's git state is read again (shortly after, once for several events). */
let infoT = 0;
const infoSoon = () => { clearTimeout(infoT); infoT = setTimeout(() => { const p = curProject(); if (p) loadInfo(p, true).then(() => { delete diffs[p.id]; renderSide(); if (!typing() && !full) renderView(); }); }, 1500); };
/* After the runs changed: tick finished to-do items, the badge, "done" notes when they are not wanted. */
async function afterRuns() {
  for (const r of data.runs) {
    const td = r.spec.todo;
    if (!td || r.status !== 'done' || cfg.ticked.includes(r.id)) continue;
    const f = listOf(td.path);
    if (!f || !f.tick) continue;
    cfg.ticked = [r.id, ...cfg.ticked].slice(0, 500);
    const ok = await invoke('todo_tick', {path: td.path, line: td.line, text: td.text}).catch(() => false);
    if (ok) { await loadTodo(td.path); ownChange(td.path); toast(t('todo.ticked', {text: td.text})); }
    saveCfg();
  }
  if (!cfg.doneNotes) {
    const ids = data.inbox.filter(i => i.kind === 'done').map(i => i.id);
    if (ids.length) { await invoke('inbox_dismiss', {ids}); data.inbox = data.inbox.filter(i => !ids.includes(i.id)); }
  }
  const n = needItems().length;
  invoke('set_badge', {n}).catch(() => {});
  document.title = n ? `Agent Studio (${n})` : 'Agent Studio';
}

/* ================= To-do lists ================= */
async function loadTodo(path) {
  todos[path] = invoke ? await invoke('todo_read', {path}).catch(e => ({items: [], stamp: 0, error: String(e)})) : {items: [], stamp: 0, error: t('ui.appOnly')};
}
const todoKey = (path, text) => path + '\u0000' + text;
/* New items typed in the app: the text being typed per list, and where it goes (the last section used, else the one
   with the first open item). */
const addDraft = {};
/* A list shows only its last DONE_SHOWN ticked items; `doneAll` holds the lists opened in full (for this session). */
const DONE_SHOWN = 10, doneAll = {};
function itemsShown(items, all) {
  const done = items.filter(i => i.done);
  if (all || done.length <= DONE_SHOWN) return {items, hidden: 0};
  const cut = done[done.length - DONE_SHOWN];
  return {items: items.filter(i => !i.done || i.line >= cut.line), hidden: done.length - DONE_SHOWN};
}
function addSection(path) {
  const d = todos[path] || {}, secs = d.sections || [], f = listOf(path);
  if (f && f.addSection !== undefined && (f.addSection === '' || secs.includes(f.addSection))) return f.addSection;
  const it = (d.items || []).find(i => !i.done) || (d.items || [])[0];
  return it ? it.section : secs[0] || '';
}
let adding = false;
async function addItem(path, go) {
  if (adding) return;
  const el = $(`[data-add-text="${CSS.escape(path)}"]`), sec = $(`[data-add-sect="${CSS.escape(path)}"]`);
  const text = (el ? el.value : '').replace(/\s+/g, ' ').trim();
  if (!text) { el && el.focus(); return; }
  const section = sec ? sec.value : addSection(path);
  let line;
  adding = true;
  try { line = await invoke('todo_add', {path, section, text}); } catch (err) { return toast(String(err)); } finally { adding = false; }
  const f = listOf(path); if (f) { f.addSection = section; saveCfg(); }
  delete addDraft[path];
  await loadTodo(path);
  renderView();
  const box = $(`[data-add-text="${CSS.escape(path)}"]`); if (box) box.focus();
  toast(t('todo.added', {text}));
  if (go) { const it = todos[path].items.find(i => i.line === line && i.text === text); if (it) doItem(path, it); }
}
/* The newest run for an item of a list. */
function runForItem(path, text) {
  return data.runs.find(r => r.spec.todo && r.spec.todo.path === path && r.spec.todo.text === text);
}
/* A to-do list belongs to a project (its `todo`): Claude works on an item with the project's folders and rights. */
const listOf = path => (cfg.projects || []).find(p => p.todo === path);
async function doItem(path, it) {
  const p = listOf(path); if (!p) return toast(t('todo.noProject'));
  const where = it.section ? t('todo.inSection', {s: it.section}) : '';
  const rid = await startRun(projectSpec(p, {title: it.text, said: it.text, prompt: t('todo.prompt', {path, where, text: it.text}), todo: {path, line: it.line, text: it.text}}), {show: false});
  if (rid) openFull(rid);
}
async function doList(path) {
  const p = listOf(path); if (!p) return toast(t('todo.noProject'));
  const rid = await startRun(projectSpec(p, {title: t('todo.allTitle', {name: p.name}), said: t('todo.allTitle', {name: p.name}), prompt: t('todo.promptAll', {path})}), {show: false});
  if (rid) openFull(rid);
}
/* Links a to-do list to the project shown (or to a new project in the list's folder). */
async function linkTodo() {
  if (!invoke) return toast(t('ui.appOnly'));
  const paths = await invoke('pick_files', {filterName: 'Markdown', exts: ['md', 'markdown', 'txt']});
  if (!paths.length) return;
  let p = curProject();
  if (!p) p = projectByDir(dirOf(paths[0])) || await addProject(dirOf(paths[0]));
  if (!p) return;
  p.todo = paths[0]; saveCfg(); await loadTodo(p.todo);
  openProject(p.id, 'tasks');
  toast(tn('todo.linked', todos[p.todo].items.filter(i => !i.done).length));
}
/* Changes of the lists: re-read them, and start routines that wait for a change (after a minute of quiet). */
const seen = {};         // path → stamp seen
const ownStamp = {};     // path → true while the change is ours (a tick)
function ownChange(path) { ownStamp[path] = true; }
async function watchTodos() {
  if (!invoke) return;
  const paths = [...new Set([...cfg.projects.map(p => p.todo).filter(Boolean), ...cfg.routines.filter(r => r.schedule && r.schedule.kind === 'todo' && r.todoFile).map(r => r.todoFile)])];
  if (!paths.length) return;
  const stamps = await invoke('todo_stamps', {paths}).catch(() => []);
  let redraw = false;
  paths.forEach((p, i) => {
    const s = stamps[i];
    if (seen[p] === undefined) { seen[p] = s; return; }
    if (s === seen[p]) return;
    seen[p] = s; redraw = true;
    if (ownStamp[p]) { delete ownStamp[p]; for (const r of cfg.routines) if (r.todoFile === p) r.todoStamp = s; return; }
    for (const r of cfg.routines) if (r.todoFile === p && r.schedule && r.schedule.kind === 'todo') r.todoChanged = Date.now();
  });
  if (redraw) { await Promise.all(cfg.projects.filter(p => p.todo).map(p => loadTodo(p.todo))); if ((settings.view === 'project' || settings.view === 'home') && !typing()) renderView(); }
}

/* ================= Planning the routines ================= */
const SCHEDULES = ['manual', 'daily', 'weekdays', 'weekly', 'start', 'todo'];
const atTime = (d, hm) => { const [h, m] = String(hm || '07:00').split(':').map(Number); return new Date(d.getFullYear(), d.getMonth(), d.getDate(), h || 0, m || 0).getTime(); };
/* The newest time the routine should have run (≤ now), or null. */
function lastSlot(r, now = new Date()) {
  const s = r.schedule || {};
  if (!['daily', 'weekdays', 'weekly'].includes(s.kind)) return null;
  for (let i = 0; i < 8; i++) {
    const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() - i), wd = (d.getDay() + 6) % 7;
    if (s.kind === 'weekdays' && wd > 4) continue;
    if (s.kind === 'weekly' && wd !== (+s.day || 0)) continue;
    const at = atTime(d, s.time);
    if (at <= now.getTime()) return at;
  }
  return null;
}
function nextSlot(r, now = new Date()) {
  const s = r.schedule || {};
  if (!['daily', 'weekdays', 'weekly'].includes(s.kind)) return null;
  for (let i = 0; i < 9; i++) {
    const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + i), wd = (d.getDay() + 6) % 7;
    if (s.kind === 'weekdays' && wd > 4) continue;
    if (s.kind === 'weekly' && wd !== (+s.day || 0)) continue;
    const at = atTime(d, s.time);
    if (at > now.getTime()) return at;
  }
  return null;
}
const startedNow = new Set();
let limitNoted = false;
async function planTick() {
  if (!invoke || !booted) return;
  for (const r of cfg.routines) {
    if (!r.enabled || routineRunning(r.id)) continue;
    const s = r.schedule || {};
    let due = false;
    if (s.kind === 'start') due = !startedNow.has(r.id) && Date.now() - bootAt > 15000;
    else if (s.kind === 'todo') due = r.todoChanged && Date.now() - r.todoChanged > 60000;
    else {
      // Missed slots (computer off, app closed) are caught up once when the app runs again.
      const slot = lastSlot(r);
      due = slot && (r.lastRun || 0) < slot && (r.created || 0) < slot;
    }
    if (!due) continue;
    if (overLimit()) { if (!limitNoted) { limitNoted = true; toast(t('limit.reached')); updateStatus(); } continue; }
    startedNow.add(r.id);
    if (s.kind === 'todo') { r.todoChanged = 0; r.todoStamp = seen[r.todoFile]; }
    await startRoutine(r, false);
  }
}

/* ================= Routines: templates ================= */
const TEMPLATES = ['todo', 'bugs', 'builds', 'review', 'week', 'deps', 'empty'];
function fromTemplate(k) {
  const p = curProject() || cfg.projects[0], todoPath = (p && p.todo) || 'TODO.md';
  const base = {id: uid(), created: Date.now(), name: t(`tpl.${k}`), prompt: t(`tpl.${k}.prompt`, {todo: todoPath}), dirs: [], level: 'read', commands: '',
    web: false, noDelete: true, planOnly: false, maxMinutes: 30, model: '', rules: '', enabled: true, schedule: {kind: 'manual', time: '07:00', day: 0}};
  const over = {
    todo: {level: 'commit', schedule: {kind: 'daily', time: '07:00', day: 0}, maxMinutes: 60},
    bugs: {schedule: {kind: 'daily', time: '18:00', day: 0}},
    builds: {schedule: {kind: 'start', time: '07:00', day: 0}, maxMinutes: 10},
    week: {schedule: {kind: 'weekly', time: '16:00', day: 4}},
    review: {schedule: {kind: 'weekdays', time: '17:30', day: 0}},
    deps: {web: true, schedule: {kind: 'weekly', time: '08:00', day: 0}},
    empty: {prompt: '', name: t('rt.newName')}
  }[k] || {};
  const r = {...base, ...over};
  if (p) { r.project = p.id; r.dirs = projDirs(p); }
  return r;
}
function newRoutine() {
  modal(t('rt.newTitle'), `<p class="hint">${esc(t('rt.newHint'))}</p><div class="tpl-grid">${TEMPLATES.map(k =>
    `<button data-tpl="${k}"><b>${esc(t('tpl.' + k))}</b><span>${esc(t('tpl.' + k + '.desc'))}</span></button>`).join('')}</div>`);
}
$('#modalBody').addEventListener('click', e => {
  const b = e.target.closest('[data-tpl]');
  if (!b) return;
  const r = fromTemplate(b.dataset.tpl);
  if (r.schedule.kind === 'todo' || b.dataset.tpl === 'todo') r.todoFile = ((r.project && projectOf(r.project)) || {}).todo || '';
  cfg.routines.push(r); saveCfg(); closeModal();
  sel = {type: 'routine', id: r.id}; setView('routines');
});

/* ================= Views ================= */
const VIEWS = ['home', 'project', 'inbox', 'chats', 'routines', 'history'];
function setView(v) { settings.view = v; full = null; leaveNormal(); saveSettings(); renderAll(); }
/* Anything of the projects, runs and chats belongs to the tab "Coding": going there leaves "Normal" (pavi.js). */
function leaveNormal() { if (settings.mode === 'normal') { settings.mode = 'coding'; applyMode(); } }
function renderAll() {
  renderView(); renderDetails(); updateStatus(); syncTools(); renderSide(); $('#dock').classList.toggle('hidden', !settings.dock || !!full);
  const a = document.activeElement;   // the menu of slash commands stays open while the run is redrawn
  if (slash && a && a.dataset.chatIn && a.value.startsWith('/')) slashMenu(a);
}
function renderView() {
  const box = $('#view');
  const keep = box.scrollTop, a = document.activeElement, typingIn = a && box.contains(a) && a.dataset.addText;
  const chatting = a && box.contains(a) && (a.dataset.chatIn || (a.dataset.newChat !== undefined ? '\u0000new' : '') || (a.dataset.workIn ? '\u0000work' : ''));
  const atEnd = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
  const caret = typingIn || chatting ? [a.selectionStart, a.selectionEnd] : null;
  if (settings.mode === 'normal') {   // the tab "Normal": Pavi (pavi.js)
    const fid = a && box.contains(a) && a.id, fc = fid && a.selectionStart != null ? [a.selectionStart, a.selectionEnd] : null;
    box.classList.toggle('full', false); box.innerHTML = viewPavi(); box.scrollTop = keep; paviAfterRender(fid, fc);
    return;
  }
  if (full && !runOf(full)) full = null;
  box.classList.toggle('full', !!full);
  box.innerHTML = full ? viewFull(runOf(full)) : ({home: viewHome, project: viewProject, inbox: viewInbox, routines: viewRoutines, history: viewHistory, chats: viewChats}[settings.view] || viewHome)();
  box.scrollTop = keep;
  if (full && atEnd && isChat(runOf(full))) box.scrollTop = box.scrollHeight;   // a chat follows its newest message
  if (full) fillSteps();
  if (full) loadLog(runOf(full));
  // A new to-do being typed stays focused when the lists are redrawn (e.g. because the file changed).
  const el = typingIn && box.querySelector(`[data-add-text="${CSS.escape(typingIn)}"]`);
  if (el) { el.focus({preventScroll: true}); el.setSelectionRange(...caret); }
  // The same for the chat box of the full view; it also keeps the height it has grown to.
  const c = box.querySelector('[data-grow]');
  if (c) { growChat(c); if (chatting && chatting === (c.dataset.chatIn || (c.dataset.newChat !== undefined ? '\u0000new' : '') || (c.dataset.workIn ? '\u0000work' : ''))) { c.focus({preventScroll: true}); c.setSelectionRange(...caret); } }
}
const statusBadge = st => `<span class="badge ${({running: 'blue', done: 'ok', needsYou: 'warn', failed: 'red', timeout: 'red'})[st] || ''}">${esc(t('st.' + st))}</span>`;
const levelBadge = l => `<span class="badge${l === 'publish' ? ' warn' : ''}">${esc(t('lv.' + l))}</span>`;
function emptyBig(title, text, btns = '') {
  return `<div class="empty-big"><div class="big-tile">Ag</div><h2>${esc(title)}</h2><p>${esc(text)}</p>${btns ? `<div class="it-actions">${btns}</div>` : ''}</div>`;
}
function signInHint() {
  if (!invoke) return '';
  if (isCodex(cfg.model)) {
    if (!codexInfo.checked || (codexInfo.path && codexInfo.loggedIn)) return '';
    const [head, text] = codexInfo.path ? ['gpt.signIn', 'gpt.signInHint'] : ['gpt.notFound', 'gpt.notFoundHint'];
    return `<div class="pcard ${codexInfo.path ? 'approval' : 'problem'}"><div class="it-head"><b>${esc(t(head))}</b></div><div class="it-text">${esc(t(text))}</div>
    <div class="it-actions"><button class="btn-sm primary" data-go="chatgpt">${esc(t('cl.open'))}</button></div></div>`;
  }
  if (!claude.checked) return '';
  if (!claude.path) return `<div class="pcard problem"><div class="it-head"><b>${esc(t('cl.notFound'))}</b></div><div class="it-text">${esc(t('cl.notFoundHint'))}</div>
    <div class="it-actions"><button class="btn-sm primary" data-go="claude">${esc(t('cl.open'))}</button></div></div>`;
  if (claude.status && claude.status.loggedIn === false) return `<div class="pcard approval"><div class="it-head"><b>${esc(t('cl.signIn'))}</b></div><div class="it-text">${esc(t('cl.signInHint'))}</div>
    <div class="it-actions"><button class="btn-sm primary" data-go="login">${esc(t('cl.login'))}</button></div></div>`;
  return '';
}
function viewInbox() {
  const running = data.runs.filter(r => isRunning(r.id));
  const notes = data.inbox.filter(i => i.kind === 'done' || i.kind === 'problem');
  let h = `<div class="view-title"><h1>${esc(t('v.inbox'))}</h1><span class="sub">${esc(needItems().length ? tn('inbox.count', needItems().length) : t('inbox.none'))}</span><span class="flex"></span>
    ${notes.length ? `<button class="btn-sm" data-act="dismissDone">${esc(t('a.dismissDone'))}</button>` : ''}</div>`;
  h += signInHint();
  if (running.length) {
    h += `<div class="group-h">${esc(t('inbox.running'))}</div>`;
    h += running.map(r => `<div class="pcard running${sel && sel.id === r.id ? ' sel' : ''}" data-run="${esc(r.id)}"><div class="it-head"><span class="dot running"></span><b>${esc(r.spec.title)}</b>
      <span class="meta">${esc(t('run.since', {d: fmtDur(Date.now() - r.started)}))}</span><span class="flex"></span><button class="btn-sm" data-stop="${esc(r.id)}">${esc(t('run.stop'))}</button></div>
      <div class="it-text short meta">${esc(r.last || t('run.starting'))}</div></div>`).join('');
  }
  const order = ['approval', 'question', 'problem', 'done'];
  const items = [...data.inbox].sort((a, b) => order.indexOf(a.kind) - order.indexOf(b.kind) || b.created - a.created);
  if (!items.length && !running.length) return h + emptyBig(t('inbox.emptyTitle'), t('inbox.empty'),
    `<button class="btn-sm primary" data-act="newChat">${esc(t('a.newChat'))}</button><button class="btn-sm" data-act="newTask">${esc(t('a.newTask'))}</button><button class="btn-sm" data-act="viewHome">${esc(t('a.viewHome'))}</button><button class="btn-sm" data-act="newRoutine">${esc(t('a.newRoutine'))}</button>`);
  if (items.length && running.length) h += `<div class="group-h">${esc(t('inbox.forYou'))}</div>`;
  return h + items.map(itemCard).join('');
}
function itemCard(it, inFull) {
  const r = runOf(it.runId), when = fmtWhen(it.created);
  const head = `<div class="it-head"><b>${esc(t('kind.' + it.kind))}</b><span class="meta">${esc(it.title || '')} · ${esc(when)}</span><span class="flex"></span>
    ${r && !inFull ? `<button class="btn-sm" data-open-run="${esc(r.id)}">${esc(t('inbox.open'))}</button><button class="btn-sm" data-full="${esc(r.id)}" title="${esc(tip('openFull'))}"><span class="ico">&#10530;</span></button>` : ''}</div>`;
  const text = `<div class="it-text${it.kind === 'done' ? ' short' : ''}">${esc(it.text)}</div>`;
  let body = '';
  if (it.kind === 'approval') {
    body = (it.denials || []).length ? `<ul class="denials">${it.denials.map(d => `<li>${esc(d.what || d.rule)}</li>`).join('')}</ul>` : '';
    body += `<div class="it-actions"><button class="btn-sm primary" data-approve="${esc(it.id)}">${esc(t('inbox.approve'))}</button>
      <button class="btn-sm" data-reject="${esc(it.id)}">${esc(t('inbox.reject'))}</button>
      <input class="field-in" data-note="${esc(it.id)}" placeholder="${esc(t('inbox.notePh'))}"></div>`;
  } else if (it.kind === 'question') {
    body = `<div class="it-actions">${(it.options || []).map((o, i) => `<button class="btn-sm${i ? '' : ' primary'}" data-option="${esc(it.id)}" data-val="${esc(o)}">${esc(o)}</button>`).join('')}
      <input class="field-in" data-note="${esc(it.id)}" placeholder="${esc(t('inbox.answerPh'))}"><button class="btn-sm${(it.options || []).length ? '' : ' primary'}" data-answer="${esc(it.id)}">${esc(t('inbox.answer'))}</button>
      <button class="btn-sm" data-dismiss="${esc(it.id)}">${esc(t('inbox.dismiss'))}</button></div>`;
  } else {
    const files = r ? r.repos.reduce((n, x) => n + x.files.length, 0) : 0;
    body = `<div class="it-actions">${it.kind === 'problem' && r ? `<button class="btn-sm primary" data-again="${esc(r.id)}">${esc(t('run.again'))}</button>` : ''}
      <button class="btn-sm${it.kind === 'done' ? ' primary' : ''}" data-dismiss="${esc(it.id)}">${esc(t('inbox.seen'))}</button>
      ${files ? `<span class="meta">${esc(tn('run.filesN', files))}</span>` : ''}
      <input class="field-in" data-note="${esc(it.id)}" placeholder="${esc(t('inbox.morePh'))}"><button class="btn-sm" data-answer="${esc(it.id)}">${esc(t('inbox.send'))}</button></div>`;
  }
  return `<div class="pcard ${esc(it.kind)}">${head}${text}${body}</div>`;
}
function scheduleText(r) {
  const s = r.schedule || {};
  if (s.kind === 'daily') return t('sch.dailyAt', {t: s.time});
  if (s.kind === 'weekdays') return t('sch.weekdaysAt', {t: s.time});
  if (s.kind === 'weekly') return t('sch.weeklyAt', {d: dayName(+s.day || 0), t: s.time});
  if (s.kind === 'todo') return t('sch.todoOf', {f: baseName(r.todoFile || '?')});
  return t('sch.' + (s.kind || 'manual'));
}
function viewRoutines() {
  let h = `<div class="view-title"><h1>${esc(t('v.routines'))}</h1><span class="sub">${esc(t('rt.sub'))}</span><span class="flex"></span>
    <button class="btn-sm primary" data-act="newRoutine">${esc(t('a.newRoutine'))}</button></div>`;
  if (!cfg.routines.length) return h + emptyBig(t('rt.emptyTitle'), t('rt.empty'), `<button class="btn-sm primary" data-act="newRoutine">${esc(t('a.newRoutine'))}</button>`);
  return h + cfg.routines.map(r => {
    const last = data.runs.find(x => x.spec.routineId === r.id), next = r.enabled ? nextSlot(r) : null, run = routineRunning(r.id);
    return `<div class="pcard${sel && sel.type === 'routine' && sel.id === r.id ? ' sel' : ''}" data-routine="${esc(r.id)}">
      <div class="it-head"><label class="switch" style="margin:0" title="${esc(t('rt.enabled'))}"><input type="checkbox" data-enable="${esc(r.id)}"${r.enabled ? ' checked' : ''}><span></span></label>
        <b>${esc(r.name || t('rt.newName'))}</b>${levelBadge(r.level)}${r.planOnly ? `<span class="badge">${esc(t('rt.planOnly'))}</span>` : r.auto ? `<span class="badge blue">${esc(t('ed.autoShort'))}</span>` : ''}<span class="flex"></span>
        ${run ? `<button class="btn-sm" data-stop-routine="${esc(r.id)}">${esc(t('run.stop'))}</button>` : `<button class="btn-sm primary" data-start="${esc(r.id)}">${esc(t('rt.start'))}</button>`}</div>
      <div class="meta">${esc(scheduleText(r))}${next ? ' · ' + esc(t('rt.next', {w: fmtWhen(next)})) : ''} · ${esc(r.project && projectOf(r.project) ? projectOf(r.project).name : (r.dirs || []).map(baseName).join(', ') || t('rt.noDirsShort'))}</div>
      ${last ? `<div class="meta" style="margin-top:4px">${statusBadge(stOf(last))} ${esc(t('rt.last', {w: fmtWhen(last.started)}))}</div>` : ''}</div>`;
  }).join('');
}
function viewHistory() {
  const f = settings.histFilter;
  const runs = data.runs.filter(r => f === 'all' || (f === 'problems' ? ['failed', 'timeout'].includes(r.status) : f === 'needsYou' ? r.status === 'needsYou' : f === 'changes' ? r.repos.some(x => x.files.length || x.commits.length) : true));
  let h = `<div class="view-title"><h1>${esc(t('v.history'))}</h1><span class="sub">${esc(t('hist.sub', {n: data.runs.length, m: Math.round(usedToday())}))}</span><span class="flex"></span>
    <div class="seg small">${['all', 'changes', 'needsYou', 'problems'].map(k => `<button class="${f === k ? 'active' : ''}" data-hist="${k}">${esc(t('hist.' + k))}</button>`).join('')}</div>
    <button class="btn-sm" data-act="clearHistory"${data.runs.length ? '' : ' disabled'}>${esc(t('a.clearHistory'))}</button></div>`;
  if (!runs.length) return h + `<div class="empty-s">${esc(t('hist.empty'))}</div>`;
  let day = null;
  h += '<div class="pcard">';
  for (const r of runs) {
    const d = new Date(r.started).toDateString();
    if (d !== day) { day = d; h += `<div class="group-h">${esc(new Date(r.started).toLocaleDateString(locale(), {weekday: 'long', day: 'numeric', month: 'long'}))}</div>`; }
    const st = stOf(r), files = r.repos.reduce((n, x) => n + x.files.length, 0), commits = r.repos.reduce((n, x) => n + x.commits.length, 0);
    h += `<div class="row${sel && sel.id === r.id ? ' sel' : ''}" data-run="${esc(r.id)}"><span class="dot ${esc(st)}"></span>
      <span class="meta" style="width:44px">${esc(new Date(r.started).toLocaleTimeString(locale(), {hour: '2-digit', minute: '2-digit'}))}</span>
      <span class="grow">${r.spec.continues ? '↳ ' : ''}${r.spec.project && projectOf(r.spec.project) ? `<span class="badge" style="color:${esc(projectOf(r.spec.project).color)}">${esc(projectOf(r.spec.project).name)}</span> ` : r.spec.origin ? `<span class="badge">${esc(r.spec.origin.app)}</span> ` : r.spec.chat ? `<span class="badge">${esc(t('chat.badge'))}</span> ` : ''}${esc(r.spec.title)}</span>
      ${commits ? `<span class="meta">${esc(tn('run.commitsN', commits))}</span>` : files ? `<span class="meta">${esc(tn('run.filesN', files))}</span>` : ''}
      <span class="meta">${esc(fmtDur((r.ended || Date.now()) - r.started))}</span>${statusBadge(st)}</div>`;
  }
  return h + '</div>';
}

/* ================= Chats ================= */
/* Normal chats outside of the to-dos, like in the Claude desktop app: a question to Claude without a task around it.
   A chat needs no folder (Claude then works in a folder of its own in the app's data folder) and goes on in the same
   conversation; its answers stay in the chat instead of coming to "Needs you" (only approvals and problems do). */
let newChatDraft = '';
function viewChats() {
  const c = cfg.chat, chats = data.runs.filter(r => r.spec.chat && !r.spec.continues).map(f => ({f, l: lastOf(f)})).sort((a, b) => b.l.started - a.l.started);
  const lvSel = `<select class="composer-sel" data-chat-set="level" title="${esc(t('ed.level'))}">${LEVELS.map(l => `<option value="${l}"${c.level === l ? ' selected' : ''}>${esc(t('lv.' + l + '.short'))}</option>`).join('')}</select>`;
  const mdSel = `<select class="composer-sel" data-chat-set="model" title="${esc(t('cl.model'))}">${MODEL_OPTS.map(m => `<option value="${m}"${(c.model || '') === m ? ' selected' : ''}>${esc(m ? t('model.' + m) : t('model.default'))}</option>`).join('')}</select>`;
  const dir = (c.dirs || [])[0];
  let h = `<div class="view-title"><h1>${esc(t('v.chats'))}</h1><span class="sub">${esc(t('chat.sub'))}</span></div>`;
  h += signInHint();
  h += `<div class="chat-start"><h2>${esc(t('chat.hello'))}</h2>
    <div class="composer"><textarea id="newChatIn" rows="1" data-new-chat data-grow placeholder="${esc(t('chat.ph'))}">${esc(newChatDraft)}</textarea>
      <div class="composer-bar">
        <span class="composer-chip${dir ? ' on' : ''}"><button data-chat-dir title="${esc(dir || t('chat.dirTip'))}">&#128193; ${esc(dir ? baseName(dir) : t('chat.noDir'))}</button>${dir ? `<button class="x" data-chat-dir-off title="${esc(t('chat.dirOff'))}">&#10005;</button>` : ''}</span>
        ${lvSel}<span class="composer-chip${c.web ? ' on' : ''}"><button data-chat-web title="${esc(t('ed.web'))}">&#127760; ${esc(t('chat.web'))}</button></span>${mdSel}
        <span class="flex"></span><button class="composer-btn" data-new-chat-go title="${esc(t('det.send'))} (Enter)"${newChatDraft.trim() ? '' : ' disabled'}>&uarr;</button></div></div>
    <div class="composer-foot">${esc(t(dir ? 'chat.footDir' : 'chat.foot', {d: dir ? baseName(dir) : ''}))}${isCodex(c.model || cfg.model) ? '<br>' + esc(t('gpt.rights')) : ''}</div></div>`;
  if (!chats.length) return h + `<div class="empty-s">${esc(t('chat.empty'))}</div>`;
  h += `<div class="group-h">${esc(t('chat.recent'))}</div><div class="pcard">`;
  for (const {f, l} of chats) {
    const st = stOf(l), n = chainOf(l).length;
    h += `<div class="row${sel && sel.type === 'run' && chainOf(l).some(x => x.id === sel.id) ? ' sel' : ''}" data-chat-open="${esc(l.id)}"><span class="dot ${esc(st)}"></span>
      <span class="grow" title="${esc(f.spec.said || f.spec.prompt)}">${f.spec.origin ? `<span class="badge">${esc(f.spec.origin.app)}</span> ` : ''}${esc(f.spec.title)}</span>
      <span class="meta">${esc(tn('chat.msgs', n))}</span><span class="meta" style="min-width:110px;text-align:right">${esc(fmtWhen(l.started))}</span>
      ${st === 'done' ? '' : statusBadge(st)}</div>`;
  }
  return h + '</div>';
}
async function startChat() {
  const el = $('#newChatIn'), text = (el ? el.value : newChatDraft).trim();
  if (!text) { el && el.focus(); return; }
  const title = text.split('\n')[0].replace(/\s+/g, ' ').slice(0, 70);
  const id = await startRun(specFrom({...cfg.chat, id: null, name: '', title}, {prompt: text, said: text, chat: true}), {show: false});
  if (!id) return;
  newChatDraft = '';
  openFull(id);
}
/* ================= Other Studio apps ================= */
/* Tasks the other Studio apps send ("Send to Agent Studio"; Rust: link.rs, agentlink.rs) start as chats: the answer
   and the files Claude made go back to the app, questions and approvals come to "Needs you" like any other. Their
   rights: reading, or changing files in the file's folder when the app asks for it and Settings allow it; never commit,
   push or delete. */
const dirOf = p => String(p).replace(/[\\/][^\\/]*$/, '') || p;
function taskPrompt(x) {
  let p = t('link.p.head', {app: x.app}) + '\n' + x.task.trim();
  if (x.files.length) p += '\n\n' + t('link.p.files') + '\n' + x.files.map(f => '- ' + f).join('\n');
  if (x.selection) p += '\n\n' + t('link.p.sel') + '\n```\n' + x.selection + '\n```';
  if (x.content) p += '\n\n' + t('link.p.content') + '\n```\n' + x.content + '\n```';
  p += '\n\n' + t('link.p.out', {app: x.app});
  if (x.format) p += '\n' + t('link.p.format', {f: x.format});
  return p;
}
function taskSpec(x) {
  const dirs = [];
  for (const d of [...x.files.map(dirOf), x.dir].filter(Boolean)) if (!dirs.includes(d)) dirs.push(d);
  const level = cfg.link.level === 'edit' && x.level === 'edit' && dirs.length ? 'edit' : 'read';
  const title = x.title || x.task.split('\n')[0].slice(0, 60);
  const said = x.task.trim() + (x.files.length ? '\n' + x.files.map(f => '📄 ' + baseName(f)).join('\n') : '');
  return specFrom({...cfg.chat, id: null, name: '', title: `${x.app}: ${title}`, dirs, level, web: !!(x.web && cfg.link.web), connectors: false, auto: false, noDelete: true, commands: ''},
    {prompt: taskPrompt(x), said, chat: true, origin: {app: x.app, task: x.id, title, created: x.created || Date.now()}});
}
let taking = false;
async function takeTasks() {
  if (!invoke || !booted || taking) return;
  taking = true;
  try {
    for (const x of await invoke('link_take').catch(() => [])) {
      if (!cfg.link.accept) { invoke('link_decline', {task: x, why: t('link.off')}); continue; }
      if (overLimit()) { invoke('link_decline', {task: x, why: t('link.limit', {n: cfg.dailyMinutes})}); continue; }
      const id = await startRun(taskSpec(x), {show: false, manual: false});
      if (id) toast(t('link.started', {app: x.app, title: x.title || ''}));
      else invoke('link_decline', {task: x, why: t('link.failed')});
    }
  } finally { taking = false; }
}

/* A little Markdown for Claude's answers: code blocks, `code`, **bold**, headings. */
function md(text) {
  const inline = p => esc(p).replace(/^#{1,6} +(.+)$/gm, '<b class="md-h">$1</b>').replace(/\*\*([^*\n]+)\*\*/g, '<b>$1</b>').replace(/`([^`\n]+)`/g, '<code>$1</code>');
  return String(text || '').split(/```[^\n]*\n?([\s\S]*?)```/).map((p, i) => i % 2 ? `<pre class="md-code">${esc(p.replace(/\n$/, ''))}</pre>` : inline(p)).join('');
}
/* A chat in full view: the conversation as messages, the chat box below. */
function viewChat(r) {
  const p = runParts(r), notes = data.inbox.filter(i => i.runId === r.id && i.kind !== 'done');
  const changed = r.repos.some(x => x.files.length || x.commits.length);
  const acts = `${p.st === 'running' ? `<button class="btn-sm" data-stop="${esc(r.id)}" style="color:var(--danger)">${esc(t('run.stop'))}</button>` : ''}
    ${changed ? `<button class="btn-sm" data-diff="${esc(r.id)}">${esc(t('run.diff'))}</button>` : ''}`;
  let h = '';
  chainOf(r).forEach((x, i, all) => {
    const prev = all[i - 1];
    if (prev && !x.spec.resume && prev.sessionId) h += `<div class="msg-sep">${esc(t('chat.fresh'))}</div>`;
    h += `<div class="msg me"><div class="bubble">${esc(x.spec.said || x.spec.prompt)}</div></div>`;
    const st = stOf(x), meta = [fmtWhen(x.started), x.spec.model ? t('model.' + x.spec.model) : '', x.ended ? fmtDur(x.ended - x.started) : ''].filter(Boolean).join(' · ');
    let a = '';
    if (st === 'running') a = `<div class="log live" id="runLog"><div class="info ph">…</div></div><div class="thinking"><i></i>${esc(t('chat.thinking'))}</div>`;
    else {
      if (x.summary) a += `<div class="answer">${md(x.summary)}</div>`;
      if (x.needs && !notes.length) a += `<div class="it-text" style="color:var(--warn)">${esc(x.needs.text)}</div>`;
      if (x.error) a += `<div class="it-text" style="color:var(--danger)">${esc(x.error)}</div>`;
      else if (!x.summary && !x.needs) a += `<div class="meta">${esc(t('st.' + st))}</div>`;
      a += `<details class="steps" data-steps="${esc(x.id)}"${openSteps.has(x.id) ? ' open' : ''}><summary>${esc(t('chat.steps'))}</summary><div class="log"></div></details>`;
    }
    h += `<div class="msg claude"><div class="msg-meta">${isCodex(x.spec.model) ? 'ChatGPT' : 'Claude'} · ${esc(meta)}${st !== 'running' && st !== 'done' ? ' · ' + statusBadge(st) : ''}</div>${a}</div>`;
  });
  return `<div class="full-run chat-run"><div class="view-title"><button class="btn-sm" data-full-close title="${esc(t('full.back'))} (Esc)">&larr; ${esc(t('full.back'))}</button>
      <h1>${esc(firstOf(r).spec.title)}</h1><span class="meta">${esc(r.spec.dirs.map(baseName).join(', '))}</span><span class="flex"></span>${acts}</div>
    <div class="chat-msgs">${h}${notes.map(i => itemCard(i, true)).join('')}</div>${composer(r, p.st)}</div>`;
}
/* The steps of an answer (its log), loaded when they are opened. */
const openSteps = new Set(), stepsCache = {};
async function fillSteps() {
  for (const d of $$('details[data-steps][open]')) {
    const id = d.dataset.steps, box = d.querySelector('.log');
    if (!stepsCache[id]) stepsCache[id] = invoke ? await invoke('run_log', {id}).catch(() => []) : [];
    if (box && d.isConnected) box.innerHTML = stepsCache[id].map(logLine).join('') || `<div class="info">${esc(t('det.noLog'))}</div>`;
  }
}
$('#view').addEventListener('toggle', e => {
  const d = e.target; if (!d.dataset || !d.dataset.steps) return;
  if (d.open) { openSteps.add(d.dataset.steps); fillSteps(); } else openSteps.delete(d.dataset.steps);
}, true);

/* ================= Details panel ================= */
let logFor = null;
function renderDetails() {
  const box = $('#details');
  if (full) { box.innerHTML = ''; return; }   // the run is shown in the main area
  logFor = null;
  if (sel && sel.type === 'run' && runOf(sel.id)) return runDetails(box, runOf(sel.id));
  if (sel && sel.type === 'routine' && routineOf(sel.id)) return routineEditor(box, routineOf(sel.id));
  const p = curProject();
  if (p) {
    const i = info[p.id] || {};
    box.innerHTML = `<div class="it-head">${tile(p)}<b>${esc(p.name)}</b></div>
      <div class="kv"><span>${esc(t('det.rights'))}</span><b>${esc(t('lv.' + p.level))}${p.auto ? ' · ' + esc(t('ed.autoShort')) : ''}</b></div>
      <div class="kv"><span>${esc(t('p.allowed'))}</span><b title="${esc(p.commands || '')}">${esc(p.commands || '—')}</b></div>
      <div class="kv"><span>${esc(t('ed.web'))}</span><b>${esc(t(p.web ? 'ui.yes' : 'ui.no'))}</b></div>
      <div class="kv"><span>${esc(t('ed.connectorsShort'))}</span><b>${esc(t(p.connectors ? 'ui.yes' : 'ui.no'))}</b></div>
      ${i.git ? `<div class="kv"><span>${esc(t('p.remote'))}</span><b title="${esc(i.git.remote)}">${esc(i.git.remote.replace(/^https:\/\/github.com\//, '') || '—')}</b></div>` : ''}
      <p><button class="btn-sm" data-ptab="setup">${esc(t('p.editRights'))}</button></p>
      <div class="group-h">${esc(t('det.levels'))}</div>${LEVELS.map(l => `<div class="kv"><span>${esc(t('lv.' + l))}</span></div><div class="meta" style="margin:-2px 0 6px">${esc(t('lv.' + l + '.hint'))}</div>`).join('')}`;
    return;
  }
  box.innerHTML = `<div class="empty-s">${esc(t('det.none'))}</div>
    <div class="group-h">${esc(t('det.levels'))}</div>${LEVELS.map(l => `<div class="kv"><span>${esc(t('lv.' + l))}</span></div><div class="meta" style="margin:-2px 0 6px">${esc(t('lv.' + l + '.hint'))}</div>`).join('')}`;
}
/* The parts of a run's details: in the panel one below the other, in the full view (openFull) in two columns. */
function runParts(r) {
  const st = stOf(r);
  const commits = r.repos.flatMap(x => x.commits), files = r.repos.flatMap(x => x.files.map(f => ({dir: x.dir, f})));
  const canUndo = !r.undone && commits.length && !r.repos.some(x => x.pushed);
  const prev = r.spec.continues && runOf(r.spec.continues), next = nextOf(r.id);
  const p = {st};
  p.info = `<div class="kv"><span>${esc(t('det.started'))}</span><b>${esc(fmtWhen(r.started))}</b></div>
    <div class="kv"><span>${esc(t('det.duration'))}</span><b>${esc(fmtDur((r.ended || Date.now()) - r.started))}</b></div>
    <div class="kv"><span>${esc(t('det.rights'))}</span><b>${esc(t('lv.' + r.spec.level))}${r.spec.planOnly ? ' · ' + esc(t('rt.planOnly')) : r.spec.auto ? ' · ' + esc(t('ed.autoShort')) : ''}</b></div>
    <div class="kv"><span>${esc(t('det.dirs'))}</span><b title="${esc(r.spec.dirs.join('\n'))}">${esc(r.spec.dirs.map(baseName).join(', '))}</b></div>
    ${prev ? `<div class="kv"><span>${esc(t('det.continues'))}</span><b><a href="#" data-open-run="${esc(prev.id)}">${esc(fmtWhen(prev.started))}</a></b></div>` : ''}
    ${next ? `<div class="kv"><span>${esc(t('det.continued'))}</span><b><a href="#" data-open-run="${esc(next.id)}">${esc(fmtWhen(next.started))}</a></b></div>` : ''}`;
  p.actions = `${st === 'running' ? `<button class="btn-sm" data-stop="${esc(r.id)}" style="color:var(--danger)">${esc(t('run.stop'))}</button>` : `<button class="btn-sm" data-again="${esc(r.id)}">${esc(t('run.again'))}</button>`}
      ${r.repos.length ? `<button class="btn-sm" data-diff="${esc(r.id)}">${esc(t('run.diff'))}</button>` : ''}
      ${canUndo ? `<button class="btn-sm" data-undo="${esc(r.id)}">${esc(t('run.undo'))}</button>` : ''}`;
  p.result = (r.error ? `<div class="group-h" style="color:var(--danger)">${esc(t('det.problem'))}</div><div class="it-text">${esc(r.error)}</div>` : '')
    + (r.summary ? `<div class="group-h">${esc(t('det.summary'))}</div><div class="it-text">${esc(r.summary)}</div>` : '');
  p.needs = r.needs ? `<div class="group-h" style="color:var(--warn)">${esc(t('kind.' + (r.needs.kind === 'approval' ? 'approval' : 'question')))}</div><div class="it-text">${esc(r.needs.text)}</div>` : '';
  p.changes = (r.denials.length ? `<div class="group-h" style="color:var(--warn)">${esc(t('det.denied'))}</div><ul class="denials">${r.denials.map(d => `<li>${esc(d.what || d.rule)}</li>`).join('')}</ul>` : '')
    + (commits.length ? `<div class="group-h">${esc(t('det.commits'))}${r.undone ? ' · ' + esc(t('run.undone')) : ''}${r.repos.some(x => x.pushed) ? ' · ' + esc(t('run.pushed')) : ''}</div><ul class="files">${commits.map(c => `<li>${esc(c)}</li>`).join('')}</ul>` : '')
    + (files.length ? `<div class="group-h">${esc(tn('det.files', files.length))}</div><ul class="files">${files.slice(0, 80).map(x => `<li data-reveal="${esc(x.dir + '/' + x.f)}" title="${esc(x.dir)}">${esc(x.f)}</li>`).join('')}</ul>` : '');
  p.log = `<div class="group-h">${esc(t('det.log'))}</div><div class="log" id="runLog"><div class="info ph">…</div></div>`;
  p.chat = r.sessionId || st !== 'running' ? `<div class="group-h">${esc(t('det.chat'))}</div><div class="chat">${modeChips(r.id)}<textarea id="chatIn" data-chat-in="${esc(r.id)}" placeholder="${esc(t('det.chatPh'))}">${esc(chatDraft[r.id] || '')}</textarea>
    <div class="d-actions" style="margin:0"><button class="btn-sm primary" data-chat="${esc(r.id)}"${st === 'running' ? ' disabled' : ''}>${esc(t('det.send'))}</button><span class="meta">${esc(t('det.chatHint'))}</span></div></div>` : '';
  return p;
}
const chatDraft = {};    // run id → message being typed (survives redraws)
function runDetails(box, r) {
  const p = runParts(r);
  box.innerHTML = `<div class="it-head"><b title="${esc(r.spec.title)}">${esc(r.spec.title)}</b>${statusBadge(p.st)}<span class="flex"></span>
    <button class="btn-sm" data-full="${esc(r.id)}" title="${esc(tip('openFull'))}"><span class="ico">&#10530;</span>${esc(t('full.open'))}</button></div>
    ${p.info}<div class="d-actions">${p.actions}</div>${p.result}${p.needs}${p.changes}${p.log}${p.chat}`;
  loadLog(r);
}
function loadLog(r) {
  logFor = r.id;
  if (invoke) invoke('run_log', {id: r.id}).then(ls => { if (logFor === r.id && $('#runLog')) { $('#runLog').innerHTML = ls.map(logLine).join('') || `<div class="info ph">${esc(t('det.noLog'))}</div>`; scrollLog(true); } });
}
/* A task in full view: the whole window instead of the panel (Alt+Enter, double-click, "Full view"). */
let full = null;         // run id shown in full view
function openFull(id) {
  if (!runOf(id)) return;
  if (isChat(runOf(id))) id = lastOf(runOf(id)).id;   // a chat opens at its newest message
  full = id; sel = {type: 'run', id}; leaveNormal(); renderAll();
  $('#view').scrollTop = isChat(runOf(id)) ? $('#view').scrollHeight : 0;
  const c = $('#chatIn'); if (c) c.focus({preventScroll: true});
}
function closeFull() { full = null; renderAll(); }
function showRun(id) { sel = {type: 'run', id}; if (full) full = id; leaveNormal(); renderAll(); }
function viewFull(r) {
  if (isChat(r)) return viewChat(r);
  const p = runParts(r), notes = data.inbox.filter(i => i.runId === r.id);
  return `<div class="full-run"><div class="view-title"><button class="btn-sm" data-full-close title="${esc(t('full.back'))} (Esc)">&larr; ${esc(t('full.back'))}</button>
      <h1>${esc(r.spec.title)}</h1>${statusBadge(p.st)}<span class="flex"></span>${p.actions}</div>
    ${notes.map(i => itemCard(i, true)).join('')}
    <div class="full-grid"><div class="full-main">${p.result}${notes.length ? '' : p.needs}${p.log}</div>
      <aside class="pcard full-side">${p.info}${p.changes}</aside></div>${composer(r, p.st)}</div>`;
}
/* The chat box of the full view, like in the Claude desktop app: pinned to the bottom, grows with the text,
   Enter sends (Shift+Enter: new line), the round button stops the run while Claude is working. */
function composer(r, st) {
  const running = st === 'running';
  return `<div class="composer-wrap"><div class="composer${running ? ' busy' : ''}">${modeChips(r.id)}
      <textarea id="chatIn" rows="1" data-chat-in="${esc(r.id)}" data-grow placeholder="${esc(t(running ? 'full.chatBusy' : isChat(r) ? 'chat.replyPh' : 'full.chatPh'))}">${esc(chatDraft[r.id] || '')}</textarea>
      <div class="composer-bar"><span class="composer-tag" title="${esc(t('det.chatHint'))}">${esc(t('lv.' + r.spec.level))}${r.spec.auto ? ' · ' + esc(t('ed.autoShort')) : ''}${r.spec.model ? ' · ' + esc(t('model.' + r.spec.model)) : ''}</span><span class="flex"></span><button class="composer-slash" data-slash-open="${esc(r.id)}" title="${esc(t('sl.menu'))} (/)">/</button>
        ${running ? `<button class="composer-btn stop" data-stop="${esc(r.id)}" title="${esc(t('run.stop'))}"><i></i></button>`
          : `<button class="composer-btn" data-chat="${esc(r.id)}" title="${esc(t('det.send'))} (Enter)"${chatDraft[r.id] && chatDraft[r.id].trim() ? '' : ' disabled'}>&uarr;</button>`}</div></div>
    <div class="composer-foot">${esc(t('full.chatFoot'))}</div></div>`;
}
const growChat = el => { el.style.height = 'auto'; el.style.height = Math.min(el.scrollHeight, Math.round(innerHeight * 0.4)) + 'px'; };

/* ================= Slash commands ================= */
/* Like in the Claude desktop app: "/" in the chat box opens a list of commands. Agent Studio does the built-in ones
   itself; the person's own commands and skills (~/.claude/commands, ~/.claude/skills and the same in the run's
   folders, and the plugins turned on) are expanded to their text (slash_expand) — runs start without Claude Code's
   own setup. Claude Code's own commands that work without a window (/init, /review …) go to it as they are. */
const BUILTIN = [
  {name: 'clear', alias: ['new', 'reset'], hint: 'sl.hintText'},
  {name: 'model', hint: 'sl.hintModel'},
  {name: 'plan', hint: 'sl.hintText'},
  {name: 'compact', hint: 'sl.hintCompact'},
  {name: 'cost', alias: ['usage']},
  {name: 'diff'},
  {name: 'stop'},
  {name: 'full'},
  {name: 'help'},
  // Like in Claude Code, done by Agent Studio (runs have no window of their own).
  {name: 'effort', hint: 'sl.hintEffort'},
  {name: 'output-style', hint: 'sl.hintStyle'},
  {name: 'add-dir', hint: 'sl.hintDir'},
  {name: 'status'},
  {name: 'permissions', alias: ['allowed-tools']},
  {name: 'agents'},
  {name: 'skills'},
  {name: 'plugin', alias: ['plugins']},
  {name: 'export', alias: ['save']},
  {name: 'copy'},
  {name: 'memory'},
  {name: 'rewind', alias: ['undo', 'checkpoint']},
  {name: 'resume', alias: ['continue']},
  {name: 'todos'},
  {name: 'config', alias: ['settings']},
  {name: 'login'},
  {name: 'logout'},
  {name: 'doctor'},
  {name: 'release-notes'},
  {name: 'reload-plugins'},
  // Claude Code's own commands that work without a window: sent to it as they are.
  {name: 'init', pass: true},
  {name: 'code-review', alias: ['review'], pass: true, hint: 'sl.hintText'},
  {name: 'security-review', pass: true},
  {name: 'simplify', pass: true, hint: 'sl.hintText'},
  {name: 'context', pass: true, session: true},
  {name: 'recap', pass: true, session: true},
  {name: 'mcp', pass: true},
];
const EFFORTS = ['auto', 'low', 'medium', 'high', 'xhigh', 'max'];
const STYLES = ['default', 'Explanatory', 'Learning'];
const MODELS = ['default', ...MODEL_OPTS.slice(1)];
const chatMode = {};     // run id → {fresh, model, plan}: what the next message changes (/clear, /model, /plan)
const slashCache = {};   // folders → {at, list}
async function ownCommands(r) {
  const key = r.spec.dirs.join('\n'), c = slashCache[key];
  if (c && Date.now() - c.at < 15000) return c.list;
  const list = invoke ? await invoke('slash_list', {dirs: r.spec.dirs}).catch(() => []) : [];
  slashCache[key] = {at: Date.now(), list};
  return list;
}
const ownTag = c => t(c.kind === 'skill' ? 'sl.skill' : 'sl.own') + (c.source === 'project' ? ' · ' + t('sl.project') : c.source === 'plugin' ? ' · ' + t('sl.pluginTag') : '');
const builtinOf = n => BUILTIN.find(b => b.name === n || (b.alias || []).includes(n));
const modelName = m => m ? t('model.' + m) : t('model.default');
function modeChips(id) {
  const m = chatMode[id]; if (!m) return '';
  const chip = (k, text) => `<span class="mode-chip">${esc(text)}<button data-mode-off="${esc(id)}|${k}" title="${esc(t('sl.off'))}">&#10005;</button></span>`;
  const out = [m.fresh && chip('fresh', t('sl.chipFresh')), m.model !== undefined && chip('model', modelName(m.model)), m.plan && chip('plan', t('sl.chipPlan')),
    m.effort !== undefined && chip('effort', t('sl.chipEffort', {e: m.effort || 'auto'})), m.outputStyle !== undefined && chip('outputStyle', m.outputStyle || 'default'),
    m.addDirs && chip('addDirs', '+ ' + m.addDirs.map(baseName).join(', '))].filter(Boolean);
  return out.length ? `<div class="mode-chips">${out.join('')}</div>` : '';
}
/* The entries the menu shows for what is typed: commands while the first word is typed, models after "/model ". */
async function slashEntries(r, text) {
  const em = /^\/effort\s+(\S*)$/i.exec(text);
  if (em) return EFFORTS.filter(e => e.startsWith(em[1].toLowerCase())).map(e => ({name: 'effort ' + e, desc: t('sl.effort.' + e), fill: '/effort ' + e, run: true}));
  const om = /^\/output-style\s+(\S*)$/i.exec(text);
  if (om) return STYLES.filter(s => s.toLowerCase().startsWith(om[1].toLowerCase())).map(s => ({name: 'output-style ' + s, desc: t('sl.style.' + s), fill: '/output-style ' + s, run: true}));
  const mm = /^\/model\s+(\S*)$/i.exec(text);
  if (mm) return MODELS.filter(m => m.startsWith(mm[1].toLowerCase())).map(m => ({name: 'model ' + m, desc: modelName(m), fill: '/model ' + m, run: true}));
  const m = /^\/(\S*)$/.exec(text); if (!m) return [];
  const q = m[1].toLowerCase();
  const all = [...BUILTIN.map(b => ({name: b.name, desc: t('sl.' + b.name), hint: b.hint ? t(b.hint) : '', tag: '', alias: b.alias || []})),
    ...(await ownCommands(r)).map(c => ({name: c.name, desc: c.description, hint: c.hint, tag: ownTag(c)}))];
  const hit = e => [e.name, ...(e.alias || [])].some(n => n.toLowerCase().startsWith(q));
  return [...all.filter(hit), ...all.filter(e => !hit(e) && (e.name.toLowerCase().includes(q) || String(e.desc).toLowerCase().includes(q)))].slice(0, 80)
    .map(e => ({...e, fill: '/' + e.name + ' '}));
}
let slash = null;        // {id, items, at}: the open menu
async function slashMenu(el) {
  const id = el.dataset.chatIn, r = runOf(id);
  const box = el.closest('.composer, .chat');
  const close = () => { slash = null; $$('.slash-menu').forEach(x => x.remove()); };
  if (!r || !box) return close();
  const text = el.value.slice(0, el.selectionEnd);
  const items = text === el.value ? await slashEntries(r, text) : [];
  if (el.value.slice(0, el.selectionEnd) !== text || document.activeElement !== el) return;   // typed on meanwhile
  if (!items.length) return close();
  const at = slash && slash.id === id ? Math.min(slash.at, items.length - 1) : 0;
  slash = {id, items, at};
  let m = box.querySelector('.slash-menu');
  if (!m) { m = document.createElement('div'); m.className = 'slash-menu'; m.setAttribute('role', 'listbox'); box.prepend(m); }
  m.innerHTML = items.map((e, i) => `<div class="sl-item${i === at ? ' on' : ''}" data-sl="${i}" role="option"><b>/${esc(e.name)}</b>${e.hint ? `<span class="sl-hint">${esc(e.hint)}</span>` : ''}<span class="sl-desc">${esc(e.desc)}</span>${e.tag ? `<span class="sl-tag">${esc(e.tag)}</span>` : ''}</div>`).join('');
  const on = m.querySelector('.on'); if (on) on.scrollIntoView({block: 'nearest'});
}
function slashPick(el, i) {
  const e = slash && slash.items[i]; if (!e) return;
  el.value = e.fill; chatChanged(el);
  el.setSelectionRange(el.value.length, el.value.length);
  if (e.run) { slashClose(); sendChat(el.dataset.chatIn); } else slashMenu(el);
}
const slashClose = () => { slash = null; $$('.slash-menu').forEach(x => x.remove()); };
/* The conversation's cost so far: this run and the ones it continues. */
function chainCost(r) { let n = 0, x = r; for (let i = 0; i < 200 && x; i++) { n += x.cost || 0; x = x.spec.continues && runOf(x.spec.continues); } return n; }
function slashHelp(r) {
  ownCommands(r).then(own => {
    const row = (n, h, d, tag) => `<tr><td><b>/${esc(n)}</b>${h ? ` <span class="sl-hint">${esc(h)}</span>` : ''}</td><td>${esc(d)}${tag ? ` <span class="sl-tag">${esc(tag)}</span>` : ''}</td></tr>`;
    modal(t('sl.helpTitle'), `<p class="meta">${esc(t('sl.helpIntro'))}</p><table class="sl-table">${BUILTIN.map(b => row(b.name + (b.alias ? ', /' + b.alias.join(', /') : ''), b.hint ? t(b.hint) : '', t('sl.' + b.name))).join('')}
      ${own.map(c => row(c.name, c.hint, c.description, ownTag(c))).join('')}</table>
      ${own.length ? '' : `<p class="meta">${esc(t('sl.noOwn'))}</p>`}`);
  });
}
/* /status, /permissions, /agents, /skills, /plugin, /export: what Claude Code shows in its window, here in a dialog. */
function slashStatus(r) {
  const s = lastOf(r).spec, m = chatMode[r.id] || {};
  const kv = (k, v) => `<div class="kv"><span>${esc(k)}</span><b>${esc(v)}</b></div>`;
  modal(t('sl.statusTitle'), kv(t('cl.model'), modelName(m.model !== undefined ? m.model : s.model)) + kv(t('sl.effortLabel'), (m.effort !== undefined ? m.effort : s.effort) || 'auto')
    + kv(t('sl.styleLabel'), (m.outputStyle !== undefined ? m.outputStyle : s.outputStyle) || 'default') + kv(t('ed.level'), t('lv.' + s.level) + (s.auto ? ' · ' + t('ed.autoShort') : '') + (s.planOnly ? ' · ' + t('sl.chipPlan') : ''))
    + kv(t('ed.web'), t(s.web ? 'ui.yes' : 'ui.no')) + kv(t('ed.connectorsShort'), t(s.connectors ? 'ui.yes' : 'ui.no')) + kv(t('ed.noDelete'), t(s.noDelete ? 'ui.yes' : 'ui.no'))
    + kv(t('ed.dirs'), [...s.dirs, ...(m.addDirs || [])].join(', ')) + kv(t('sl.session'), lastOf(r).sessionId || '—') + kv(t('sl.costLabel'), '$' + chainCost(r).toFixed(2)));
}
async function slashRules(r) {
  const x = await invoke('run_rules', {spec: lastOf(r).spec}).catch(() => ({allow: [], deny: []}));
  const ul = l => l.length ? `<ul class="files">${l.map(v => `<li><code>${esc(v)}</code></li>`).join('')}</ul>` : `<p class="meta">—</p>`;
  modal(t('sl.rulesTitle'), `<p class="meta">${esc(t('sl.rulesIntro'))}</p><div class="group-h">${esc(t('sl.allowed'))}</div>${ul(x.allow)}<div class="group-h">${esc(t('sl.refused'))}</div>${ul(x.deny)}`);
}
const listModal = (title, items, empty) => modal(title, items.length ? `<table class="sl-table">${items.map(c => `<tr><td><b>${esc(c.name)}</b></td><td>${esc(c.description || '')}${c.tag ? ` <span class="sl-tag">${esc(c.tag)}</span>` : ''}</td></tr>`).join('')}</table>` : `<p class="meta">${esc(empty)}</p>`);
const srcTag = s => s === 'project' ? t('sl.project') : s === 'plugin' ? t('sl.pluginTag') : '';
async function slashAgents(r) {
  const l = await invoke('agents_list', {dirs: r.spec.dirs}).catch(() => []);
  listModal(t('sl.agentsTitle'), l.map(c => ({...c, tag: srcTag(c.source)})), t('sl.noAgents'));
}
async function slashList(r, kind) {
  const l = (await ownCommands(r)).filter(c => c.kind === kind).map(c => ({...c, name: '/' + c.name, tag: srcTag(c.source)}));
  listModal(t('sl.skillsTitle'), l, t('sl.noOwn'));
}
async function slashPlugins(r) {
  const l = await invoke('plugins_list', {dirs: r.spec.dirs}).catch(() => []);
  listModal(t('sl.pluginsTitle'), l.map(p => ({name: p.name, description: p.id + ' — ' + p.path})), t('sl.noPlugins'));
  if (l.length && !lastOf(r).spec.connectors) toast(t('sl.pluginsOff'));
}
async function slashExport(r, name) {
  const md = chainOf(lastOf(r)).map(x => `## ${t('sl.you')}\n\n${(x.spec.said || x.spec.prompt || '').trim()}\n\n## ${x.spec.model && isCodex(x.spec.model) ? 'ChatGPT' : 'Claude'}\n\n${(x.summary || '').trim()}\n`).join('\n');
  const title = (firstOf(r).spec.title || 'chat').replace(/[\\/:*?"<>|]+/g, ' ').trim().slice(0, 60) || 'chat';
  const p = await invoke('save_text', {name: (name || title).replace(/\.md$/i, '') + '.md', content: `# ${firstOf(r).spec.title || ''}\n\n${md}`}).catch(err => { toast(String(err)); return null; });
  if (p) toast(t('sl.exported', {p}));
}
/* Sends what is in the chat box of run `id`: a slash command, or a message (with what /clear, /model, /plan set). */
async function sendChat(id) {
  const el = $(`[data-chat-in="${CSS.escape(id)}"]`), r = runOf(id);
  if (!el || !r) return;
  const text = el.value.trim();
  if (!text) { el.focus(); return; }
  const done = () => { el.value = ''; chatChanged(el); delete chatDraft[id]; slashClose(); };
  const mode = chatMode[id] || {};
  let prompt = text, opts = {fresh: !!mode.fresh, model: mode.model === undefined ? null : mode.model, plan: !!mode.plan,
    effort: mode.effort === undefined ? null : mode.effort, outputStyle: mode.outputStyle === undefined ? null : mode.outputStyle, addDirs: mode.addDirs || []};
  const m = /^\/(\S+)(?:\s+([\s\S]*))?$/.exec(text);
  if (m && !text.startsWith('//')) {
    const name = m[1].toLowerCase(), args = (m[2] || '').trim(), b = builtinOf(name);
    const set = (k, v, msg) => { chatMode[id] = {...mode, [k]: v}; done(); toast(msg); renderAll(); };
    if (b) switch (b.name) {
      case 'clear': if (!args) return set('fresh', true, t('sl.freshSet')); prompt = args; opts.fresh = true; break;
      case 'plan': if (!args) return set('plan', true, t('sl.planSet')); prompt = args; opts.plan = true; break;
      case 'model': {
        const want = args.toLowerCase().replace(/^standard$/, 'default');
        if (!args) { el.value = '/model '; chatChanged(el); return slashMenu(el); }
        if (!MODELS.includes(want)) return toast(t('sl.badModel', {m: args, list: MODELS.join(', ')}));
        return set('model', want === 'default' ? '' : want, t('sl.modelSet', {m: modelName(want === 'default' ? '' : want)}));
      }
      case 'compact':
        if (isCodex(r.spec.model)) return toast(t('sl.noCompact'));
        if (!r.sessionId) return toast(t('sl.noSession'));
        prompt = '/compact' + (args ? ' ' + args : ''); opts = {fresh: false, model: null, plan: false}; break;
      case 'cost': done(); return toast(t('sl.costIs', {c: '$' + chainCost(r).toFixed(2)}));
      case 'diff': done(); return r.repos.length ? showDiff(id) : toast(t('run.noDiff'));
      case 'stop': done(); return isRunning(id) ? stopRun(id) : toast(t('run.noneRunning'));
      case 'full': done(); return full ? closeFull() : openFull(id);
      case 'help': done(); return slashHelp(r);
      case 'effort': {
        if (!args) { el.value = '/effort '; chatChanged(el); return slashMenu(el); }
        const e = args.toLowerCase();
        if (!EFFORTS.includes(e)) return toast(t('sl.badEffort', {e: args, list: EFFORTS.join(', ')}));
        if (isCodex(r.spec.model)) return toast(t('sl.claudeOnly'));
        return set('effort', e === 'auto' ? '' : e, t('sl.effortSet', {e}));
      }
      case 'output-style': {
        if (!args) { el.value = '/output-style '; chatChanged(el); return slashMenu(el); }
        if (isCodex(r.spec.model)) return toast(t('sl.claudeOnly'));
        const s = STYLES.find(x => x.toLowerCase() === args.toLowerCase()) || args;
        return set('outputStyle', s === 'default' ? '' : s, t('sl.styleSet', {s}));
      }
      case 'add-dir': {
        const dir = args || (invoke ? await invoke('pick_folder') : null);
        if (!dir) return;
        chatMode[id] = {...mode, addDirs: [...new Set([...(mode.addDirs || []), dir])]}; done(); toast(t('sl.dirSet', {d: dir})); return renderAll();
      }
      case 'status': done(); return slashStatus(r);
      case 'permissions': done(); return slashRules(r);
      case 'agents': done(); return slashAgents(r);
      case 'skills': done(); return slashList(r, 'skill');
      case 'plugin': done(); return slashPlugins(r);
      case 'export': done(); return slashExport(r, args);
      case 'copy': {
        const last = lastOf(r), text2 = (last.summary || '').trim();
        if (!text2) return toast(t('sl.nothingToCopy'));
        done(); return invoke('clipboard_write', {text: text2}).then(() => toast(t('sl.copied'))).catch(err => toast(String(err)));
      }
      case 'memory': {
        done();
        const f = (r.spec.dirs[0] || '') + '/CLAUDE.md';
        return invoke('read_text', {path: f}).then(() => invoke('open_path', {path: f})).catch(() => toast(t('sl.noMemory')));
      }
      case 'rewind': {
        done();
        const u = chainOf(lastOf(r)).reverse().find(x => !x.undone && x.repos.some(y => y.commits.length) && !x.repos.some(y => y.pushed));
        if (!u) return toast(t('sl.nothingToRewind'));
        if (!await ask(t('run.undoTitle'), t('run.undoAsk'), t('run.undo'))) return;
        try { const n = await invoke('run_undo', {id: u.id}); toast(tn('run.undoneN', n)); await refresh(); } catch (err) { toast(t('run.undoFail', {e: err})); }
        return;
      }
      case 'resume': done(); return setView(isChat(r) ? 'chats' : 'history');
      case 'todos': done(); return r.spec.project && projectOf(r.spec.project) ? openProject(r.spec.project, 'tasks') : toast(t('sl.noProject'));
      case 'config': done(); return openSettings();
      case 'login': done(); openSettings('claude'); return login();
      case 'logout': done(); toast(t('sl.logoutHint')); return openSettings('claude');
      case 'doctor': done(); return openSettings('claude');
      case 'release-notes': done(); return invoke('open_url', {url: 'https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md'}).catch(err => toast(String(err)));
      case 'reload-plugins': done(); return toast(t('sl.reloadNote'));
      default:
        if (!b.pass) break;
        if (isCodex(r.spec.model)) return toast(t('sl.claudeOnly'));
        if (b.session && !r.sessionId) return toast(t('sl.noSession'));
        prompt = '/' + b.name + (args ? ' ' + args : ''); opts = {...opts, fresh: b.session ? false : opts.fresh};
    } else {
      const c = (await ownCommands(r)).find(x => x.name.toLowerCase() === name);
      if (!c) return toast(t('sl.unknown', {name: m[1]}));
      try { prompt = await invoke('slash_expand', {path: c.path, kind: c.kind, name: c.name, args, lang}); } catch (err) { return toast(String(err)); }
    }
  }
  if (isRunning(id)) return toast(t('sl.busy'));
  if (text.startsWith('//')) prompt = text.slice(1);
  opts.said = text.startsWith('//') ? text.slice(1) : text;
  try {
    const nid = await invoke('run_message', {id, text: prompt, opts});
    done(); delete chatMode[id];
    await refresh(); showRun(nid);
  } catch (err) { toast(String(err)); }
}
const logLine = l => `<div class="${esc(l.kind)}"><time>${esc(new Date(l.t).toLocaleTimeString(locale()))}</time>${esc(l.text)}</div>`;
function scrollLog(force) { const el = $('#runLog'); if (el && (force || el.scrollHeight - el.scrollTop - el.clientHeight < 60)) el.scrollTop = el.scrollHeight; }
function dirsField(dirs, key) {
  return `<div class="chips">${dirs.map((d, i) => `<span class="fchip" title="${esc(d)}"><span>&lrm;${esc(d)}&lrm;</span><button class="x" data-dir-del="${key}|${i}">&#10005;</button></span>`).join('')}
    <button class="btn-sm" data-dir-add="${key}">${esc(t('ed.addDir'))}</button></div>`;
}
function rightsFields(o, key, noDirs) {
  return `${noDirs ? '' : `<div class="ed-field"><label>${esc(t('ed.dirs'))}</label>${dirsField(o.dirs || [], key)}<div class="hint">${esc(t('ed.dirsHint'))}</div></div>`}
    <div class="ed-field"><label>${esc(t('ed.level'))}</label><div class="lvl">${LEVELS.map((l, i) => `<button class="${o.level === l ? 'on l' + i : ''}" data-level="${key}|${l}">${esc(t('lv.' + l + '.short'))}</button>`).join('')}</div>
      <div class="hint">${esc(t('lv.' + o.level + '.hint'))}</div></div>
    <label class="switch"><input type="checkbox" data-sw="${key}|auto"${o.auto ? ' checked' : ''}><span></span>${esc(t('ed.auto'))}</label>
    <div class="hint" style="margin:-4px 0 10px;color:var(--dim);font-size:11.5px;line-height:1.5">${esc(t(o.auto ? 'ed.autoOn' : 'ed.autoHint'))}</div>
    ${!o.auto && LEVELS.indexOf(o.level) >= 1 ? `<div class="ed-field"><label>${esc(t('ed.commands'))}</label><input class="field-in" data-f="${key}|commands" value="${esc(o.commands || '')}" placeholder="cargo test, npm run build"><div class="hint">${esc(t('ed.commandsHint'))}</div></div>` : ''}
    <label class="switch"><input type="checkbox" data-sw="${key}|web"${o.web ? ' checked' : ''}><span></span>${esc(t('ed.web'))}</label>
    <label class="switch"><input type="checkbox" data-sw="${key}|connectors"${o.connectors ? ' checked' : ''}><span></span>${esc(t('ed.connectors'))}</label>
    <div class="hint" style="margin:-4px 0 10px;color:var(--dim);font-size:11.5px;line-height:1.5">${esc(t('ed.connectorsHint'))}</div>
    <label class="switch"><input type="checkbox" data-sw="${key}|noDelete"${o.noDelete !== false ? ' checked' : ''}><span></span>${esc(t('ed.noDelete'))}</label>
    <label class="switch"><input type="checkbox" data-sw="${key}|planOnly"${o.planOnly ? ' checked' : ''}><span></span>${esc(t('ed.planOnly'))}</label>
    <div class="ed-field"><label>${esc(t('ed.limit'))}</label><div class="two"><input type="number" min="0" max="600" step="5" data-f="${key}|maxMinutes" value="${esc(o.maxMinutes || 0)}">
      <select data-f="${key}|model">${MODEL_OPTS.map(m => `<option value="${m}"${(o.model || '') === m ? ' selected' : ''}>${esc(m ? t('model.' + m) : t('model.default'))}</option>`).join('')}</select></div>
      <div class="hint">${esc(t('ed.limitHint'))}</div></div>${isCodex(o.model || cfg.model) ? `<div class="hint">${esc(t('gpt.rights'))}</div>` : ''}`;
}
function routineEditor(box, r) {
  const s = r.schedule || (r.schedule = {kind: 'manual', time: '07:00', day: 0});
  const key = 'r:' + r.id;
  const rp = r.project && projectOf(r.project);
  box.innerHTML = `<div class="ed-field"><label>${esc(t('ed.name'))}</label><input class="field-in" data-f="${key}|name" value="${esc(r.name)}"></div>
    <div class="ed-field"><label>${esc(t('rt.project'))}</label><select data-f="${key}|project"><option value="">${esc(t('rt.noProject'))}</option>${cfg.projects.map(p => `<option value="${esc(p.id)}"${r.project === p.id ? ' selected' : ''}>${esc(p.name)}</option>`).join('')}</select>
      <div class="hint">${esc(t(rp ? 'rt.projectHint' : 'rt.noProjectHint'))}</div></div>
    <div class="ed-field"><label>${esc(t('ed.prompt'))}</label><textarea data-f="${key}|prompt" placeholder="${esc(t('ed.promptPh'))}">${esc(r.prompt)}</textarea></div>
    <div class="ed-field"><label>${esc(t('ed.when'))}</label><select data-sched="kind">${SCHEDULES.map(k => `<option value="${k}"${s.kind === k ? ' selected' : ''}>${esc(t('sch.' + k))}</option>`).join('')}</select>
      ${['daily', 'weekdays', 'weekly'].includes(s.kind) ? `<div class="two" style="margin-top:6px">${s.kind === 'weekly' ? `<select data-sched="day">${[0, 1, 2, 3, 4, 5, 6].map(d => `<option value="${d}"${+s.day === d ? ' selected' : ''}>${esc(dayName(d))}</option>`).join('')}</select>` : '<span></span>'}
        <input type="time" data-sched="time" value="${esc(s.time || '07:00')}"></div>` : ''}
      ${s.kind === 'todo' ? `<select data-f="${key}|todoFile" style="margin-top:6px"><option value="">${esc(t('ed.pickTodo'))}</option>${cfg.projects.filter(p => p.todo).map(p => `<option value="${esc(p.todo)}"${r.todoFile === p.todo ? ' selected' : ''}>${esc(p.name)} · ${esc(baseName(p.todo))}</option>`).join('')}</select>` : ''}
      <div class="hint">${esc(t('sch.' + s.kind + '.hint'))}</div></div>
    ${rightsFields(r, key, !!rp)}
    <div class="ed-field"><label>${esc(t('ed.rules'))}</label><textarea class="small" data-f="${key}|rules" placeholder="${esc(t('ed.rulesPh'))}">${esc(r.rules || '')}</textarea></div>
    <div class="d-actions"><button class="btn-sm primary" data-start="${esc(r.id)}"${routineRunning(r.id) ? ' disabled' : ''}>${esc(t('rt.start'))}</button>
      <button class="btn-sm" data-dup="${esc(r.id)}">${esc(t('rt.dup'))}</button><button class="btn-sm" data-del-routine="${esc(r.id)}" style="color:var(--danger)">${esc(t('rt.del'))}</button></div>`;
}
function target(key) { return key === 'task' ? lastTask : key.startsWith('p:') ? projectOf(key.slice(2)) : routineOf(key.slice(2)); }
/* The fields of a routine (panel) and of a project's setup (main area): data-f, data-sw, data-level, folders. */
function fieldInput(e) {
  const d = e.target.dataset;
  if (d.f) {
    const [key, f] = d.f.split('|'), o = target(key);
    if (!o || key === 'task') return;
    o[f] = f === 'maxMinutes' ? Math.max(0, +e.target.value || 0) : e.target.value;
    saveCfg();
    if (f === 'name' || f === 'todoFile' || f === 'short') { if (key.startsWith('p:')) renderSide(); else renderView(); }
  }
}
$('#details').addEventListener('input', fieldInput);
$('#details').addEventListener('change', e => {
  const d = e.target.dataset;
  if (d.sw) { const [key, f] = d.sw.split('|'), o = target(key); if (o) { o[f] = e.target.checked; saveCfg(); renderAll(); } }
  if (d.sched && sel && sel.type === 'routine') {
    const r = routineOf(sel.id);
    r.schedule[d.sched] = d.sched === 'day' ? +e.target.value : e.target.value;
    if (d.sched === 'kind' && e.target.value === 'todo' && !r.todoFile) r.todoFile = ((r.project && projectOf(r.project)) || cfg.projects.find(p => p.todo) || {}).todo || '';
    if (d.sched === 'kind' || d.sched === 'time' || d.sched === 'day') r.created = Math.max(r.created || 0, Date.now() - 1);   // a new time counts from now on
    saveCfg(); renderAll();
  }
  if (d.f && e.target.tagName === 'SELECT') {
    const [key, f] = d.f.split('|'), r = key.startsWith('r:') && routineOf(key.slice(2));
    if (r && f === 'project') { const p = projectOf(r.project); if (p) r.dirs = projDirs(p); if (r.schedule && r.schedule.kind === 'todo' && p && p.todo) r.todoFile = p.todo; saveCfg(); }
    renderAll();
  }
});
/* A level, a folder added or taken away — for routines and projects. Projects keep their other folders in extraDirs. */
async function fieldClick(d) {
  if (d.level) { const [key, l] = d.level.split('|'); target(key).level = l; saveCfg(); renderAll(); return true; }
  const dirsKey = key => key.startsWith('p:') ? 'extraDirs' : 'dirs';
  if (d.dirAdd) {
    if (!invoke) { toast(t('ui.appOnly')); return true; }
    const p = await invoke('pick_folder');
    if (p) { const o = target(d.dirAdd), k = dirsKey(d.dirAdd); o[k] = [...new Set([...(o[k] || []), p])]; saveCfg(); renderAll(); }
    return true;
  }
  if (d.dirDel) { const [key, i] = d.dirDel.split('|'); target(key)[dirsKey(key)].splice(+i, 1); saveCfg(); renderAll(); return true; }
  return false;
}
$('#details').addEventListener('click', async e => {
  const b = e.target.closest('button,[data-reveal],a');
  if (!b) return;
  const d = b.dataset;
  if (await fieldClick(d)) return;
  if (d.ptab) { settings.ptab = d.ptab; saveSettings(); renderAll(); return; }
  if (d.dup) { const r = routineOf(d.dup), c = {...JSON.parse(JSON.stringify(r)), id: uid(), name: r.name + ' ' + t('rt.copy'), created: Date.now(), lastRun: 0}; cfg.routines.push(c); saveCfg(); sel = {type: 'routine', id: c.id}; renderAll(); return; }
  if (d.delRoutine) {
    const r = routineOf(d.delRoutine);
    if (!await ask(t('rt.delTitle'), t('rt.delAsk', {name: r.name}), t('rt.del'))) return;
    cfg.routines = cfg.routines.filter(x => x.id !== r.id); sel = null; saveCfg(); renderAll(); return;
  }
  common(b, e);
});
/* Buttons that exist in the views and in the panel. */
async function common(b, e) {
  const d = b.dataset;
  if (d.openRun) { e && e.preventDefault(); showRun(d.openRun); return true; }
  if (d.full) { openFull(d.full); return true; }
  if (d.chat) { sendChat(d.chat); return true; }
  if (d.slashOpen) { const el = $(`[data-chat-in="${CSS.escape(d.slashOpen)}"]`); if (el && el.value.trim() && !el.value.startsWith('/')) slashHelp(runOf(d.slashOpen));   // keeps what is typed
    else if (el) { if (!el.value) { el.value = '/'; chatChanged(el); } el.focus(); el.setSelectionRange(el.value.length, el.value.length); slashMenu(el); } return true; }
  if (d.modeOff) { const [id, k] = d.modeOff.split('|'); if (chatMode[id]) { delete chatMode[id][k]; if (!Object.keys(chatMode[id]).length) delete chatMode[id]; } renderAll(); return true; }
  if (d.stop) { stopRun(d.stop); return true; }
  if (d.start) { const r = routineOf(d.start); if (r) startRoutine(r, true); return true; }
  if (d.again) { const r = runOf(d.again), f = firstOf(r); startRun({...f.spec, resume: null, continues: null, allowOnce: []}); return true; }
  if (d.diff) { showDiff(d.diff); return true; }
  if (d.undo) {
    if (!await ask(t('run.undoTitle'), t('run.undoAsk'), t('run.undo'))) return true;
    try { const n = await invoke('run_undo', {id: d.undo}); toast(tn('run.undoneN', n)); await refresh(); } catch (err) { toast(t('run.undoFail', {e: err})); }
    return true;
  }
  if (d.reveal) { if (invoke) invoke('reveal', {path: d.reveal}).catch(err => toast(String(err))); return true; }
  return false;
}
async function showDiff(id) {
  const text = invoke ? await invoke('run_diff', {id}) : '';
  modal(t('run.diff'), '');
  $('.modal').classList.add('wide');
  const html = (text || t('run.noDiff')).split('\n').map(l => {
    const c = l.startsWith('### ') ? 'f' : l.startsWith('+++') || l.startsWith('---') || l.startsWith('diff ') ? 'h' : l.startsWith('@@') ? 'h' : l.startsWith('+') ? 'a' : l.startsWith('-') ? 'r' : '';
    return c ? `<span class="${c}">${esc(l)}</span>` : esc(l);
  }).join('\n');
  $('#modalBody').innerHTML = `<pre class="diff">${html}</pre>`;
}

/* ================= View clicks ================= */
$('#view').addEventListener('click', async e => {
  const b = e.target.closest('button,[data-run],[data-routine],[data-reveal],[data-chat-open],[data-proj],a');
  if (!b) return;
  const d = b.dataset;
  if ((b.tagName === 'BUTTON' || b.tagName === 'A' || d.reveal) && await common(b, e)) return;
  if (await fieldClick(d)) return;
  if (await projectClick(b, e)) return;
  if (d.fullClose !== undefined) return closeFull();
  if (d.chatOpen) return openFull(d.chatOpen);
  if (d.newChatGo !== undefined) return startChat();
  if (d.chatWeb !== undefined) { cfg.chat.web = !cfg.chat.web; saveCfg(); return renderView(); }
  if (d.chatDirOff !== undefined) { cfg.chat.dirs = []; saveCfg(); return renderView(); }
  if (d.chatDir !== undefined) {
    if (!invoke) return toast(t('ui.appOnly'));
    const p = await invoke('pick_folder'); if (p) { cfg.chat.dirs = [p]; saveCfg(); renderView(); }
    return;
  }
  const note = id => { const el = $(`[data-note="${id}"]`); return el ? el.value : ''; };
  const answer = async (id, text, approve) => {
    try {
      const run = await invoke('inbox_answer', {id, text, approve: approve ?? null});
      await refresh();
      if (run) { showRun(run); toast(t('inbox.going')); }
    } catch (err) { toast(String(err)); }
  };
  if (d.approve) return answer(d.approve, note(d.approve), true);
  if (d.reject) return answer(d.reject, note(d.reject), false);
  if (d.option) return answer(d.option, d.val + (note(d.option) ? '\n' + note(d.option) : ''));
  if (d.answer) { const v = note(d.answer).trim(); if (!v) { const el = $(`[data-note="${d.answer}"]`); el && el.focus(); return; } return answer(d.answer, v); }
  if (d.dismiss) { await invoke('inbox_dismiss', {ids: [d.dismiss]}); return refresh(); }
  if (d.go === 'claude') return openSettings('claude');
  if (d.go === 'chatgpt') return openSettings('chatgpt');
  if (d.go === 'login') { openSettings('claude'); return login(); }
  if (d.hist) { settings.histFilter = d.hist; saveSettings(); return renderView(); }
  if (d.stopRoutine) { const r = data.runs.find(x => x.spec.routineId === d.stopRoutine && isRunning(x.id)); if (r) stopRun(r.id); return; }
  if (d.doitem) { const it = (todos[d.doitem].items || []).find(i => i.line === +d.line); if (it) doItem(d.doitem, it); return; }
  if (d.doall) return doList(d.doall);
  if (d.doneAll) { doneAll[d.doneAll] = !doneAll[d.doneAll]; return renderView(); }
  if (d.add) return addItem(d.add, false);
  if (d.addGo) return addItem(d.addGo, true);
  if (d.run) { sel = {type: 'run', id: d.run}; return renderAll(); }
  if (d.routine) { sel = {type: 'routine', id: d.routine}; return renderAll(); }
});
$('#view').addEventListener('change', e => {
  const d = e.target.dataset;
  if (d.ptick) { const p = projectOf(d.ptick); if (p) { p.tick = e.target.checked; saveCfg(); } }
  if (d.sw) { const [key, f] = d.sw.split('|'), o = target(key); if (o) { o[f] = e.target.checked; saveCfg(); renderAll(); } }
  if (d.f && e.target.tagName === 'SELECT') { fieldInput(e); renderAll(); }
  if (d.chatSet) { cfg.chat[d.chatSet] = e.target.value; saveCfg(); renderView(); }
  if (d.addSect !== undefined) { const f = listOf(d.addSect); if (f) { f.addSection = e.target.value; saveCfg(); } }
  if (d.enable) { const r = routineOf(d.enable); r.enabled = e.target.checked; if (r.enabled) r.created = Math.max(r.created || 0, Date.now() - 1); saveCfg(); renderAll(); }
});
$('#view').addEventListener('input', e => {
  if (e.target.dataset.f && e.target.tagName !== 'SELECT') fieldInput(e);
  if (e.target.dataset.workIn) { const id = e.target.dataset.workIn; (pDraft[id] || (pDraft[id] = {work: 'feature'})).text = e.target.value; growChat(e.target); const b = $(`[data-work-go="${CSS.escape(id)}"]`); if (b) b.disabled = !e.target.value.trim(); }
  const p = e.target.dataset.addText; if (p !== undefined) addDraft[p] = e.target.value;
  if (e.target.dataset.newChat !== undefined) { newChatDraft = e.target.value; growChat(e.target); const b = $('[data-new-chat-go]'); if (b) b.disabled = !newChatDraft.trim(); }
});
$('#side').addEventListener('click', e => { const b = e.target.closest('[data-proj]'); if (b) openProject(b.dataset.proj); });
$('#view').addEventListener('dblclick', e => {
  const b = e.target.closest('[data-run]');
  if (b && !e.target.closest('button,input,select,textarea,a')) openFull(b.dataset.run);
});
// The message to Claude being typed stays when the run's details are redrawn (panel and full view).
function chatChanged(el) {
  const id = el.dataset.chatIn;
  chatDraft[id] = el.value;
  if (el.dataset.grow !== undefined) { growChat(el); const b = $(`[data-chat="${CSS.escape(id)}"]`); if (b) b.disabled = !el.value.trim(); }
}
document.addEventListener('input', e => {
  if (!(e.target.dataset && e.target.dataset.chatIn)) return;
  chatChanged(e.target);
  if (e.target.value.startsWith('/')) slashMenu(e.target); else if (slash) slashClose();
});
document.addEventListener('focusout', e => { if (slash && e.target.dataset && e.target.dataset.chatIn) setTimeout(() => { const a = document.activeElement; if (!a || !a.dataset.chatIn) slashClose(); }, 0); });
// A click on an entry of the menu (mousedown: the chat box keeps the focus).
document.addEventListener('mousedown', e => {
  const it = e.target.closest('.sl-item'); if (!it) return;
  e.preventDefault();
  const el = it.closest('.composer, .chat').querySelector('[data-chat-in]');
  if (el) slashPick(el, +it.dataset.sl);
});
// Enter sends in the chat box of the full view (Shift+Enter: new line), Ctrl+Enter in the panel. While the menu of
// slash commands is open: ↑/↓ choose, Tab or Enter take the command, Esc closes the menu.
document.addEventListener('keydown', e => {
  const id = e.target.dataset && e.target.dataset.chatIn;
  if (!id || e.isComposing) return;
  if (slash && slash.id === id && $('.slash-menu')) {
    const n = slash.items.length, move = d => { e.preventDefault(); e.stopPropagation(); slash.at = (slash.at + d + n) % n; slashMenu(e.target); };
    if (e.key === 'ArrowDown') return move(1);
    if (e.key === 'ArrowUp') return move(-1);
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); return slashClose(); }
    const it = slash.items[slash.at], typed = e.target.value.trim();
    if (e.key === 'Tab' || (e.key === 'Enter' && !e.shiftKey)) {
      e.preventDefault(); e.stopPropagation();
      return e.key === 'Enter' && (!it || it.fill.trim() === typed) ? sendChat(id) : slashPick(e.target, slash.at);
    }
  }
  if (e.key !== 'Enter') return;
  const big = e.target.dataset.grow !== undefined;
  if (big ? e.shiftKey : !(e.ctrlKey || e.metaKey)) return;
  e.preventDefault(); e.stopPropagation();
  sendChat(id);
}, true);
$('#view').addEventListener('keydown', e => {
  if (e.target.dataset && e.target.dataset.newChat !== undefined && e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); e.stopPropagation(); return startChat(); }
  if (e.target.dataset && e.target.dataset.workIn && e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); e.stopPropagation(); return startWork(e.target.dataset.workIn); }
  if (e.target.id === 'cmdNew' && e.key === 'Enter') { e.preventDefault(); const b = $('[data-cmd-once]'); if (b) b.click(); return; }
  const p = e.target.dataset && e.target.dataset.addText;
  if (p && e.key === 'Enter' && !e.isComposing) { e.preventDefault(); e.stopPropagation(); return addItem(p, e.metaKey || e.ctrlKey); }
  if (p && e.key === 'Escape' && e.target.value) { e.stopPropagation(); e.target.value = ''; delete addDraft[p]; return; }
  const n = e.target.dataset && e.target.dataset.note;
  if (n && e.key === 'Enter') { const b = $(`[data-answer="${n}"]`) || $(`[data-approve="${n}"]`); if (b) b.click(); }
});

/* ================= New task ================= */
let lastTask = null;
function newTask() {
  const cp = curProject();
  if (cp && !full) { settings.ptab = 'overview'; renderView(); const el = $('#workIn'); if (el) el.focus(); return; }
  const o = lastTask || {title: '', prompt: '', dirs: cp ? projDirs(cp) : [], level: 'edit', commands: '', web: false, noDelete: true, planOnly: false, maxMinutes: 30, model: ''};
  lastTask = o;
  modal(t('task.title'), `<div class="task-form"><div class="ed-field"><label>${esc(t('task.what'))}</label><textarea id="taskPrompt" placeholder="${esc(t('task.whatPh'))}">${esc(o.prompt)}</textarea></div>
    <div id="taskRights"></div></div>`);
  const draw = () => { $('#taskRights').innerHTML = rightsFields(o, 'task'); };
  draw();
  $('#modalFoot').hidden = false;
  $('#modalFoot').innerHTML = `<span class="flex"></span><button class="btn-sm" id="taskSave">${esc(t('task.asRoutine'))}</button><button class="btn-sm primary" id="taskGo">${esc(t('task.go'))}</button>`;
  const form = $('#modalBody');
  form.oninput = e => {
    if (e.target.id === 'taskPrompt') o.prompt = e.target.value;
    const f = e.target.dataset.f; if (f) { const k = f.split('|')[1]; o[k] = k === 'maxMinutes' ? Math.max(0, +e.target.value || 0) : e.target.value; }
  };
  form.onchange = e => { const s = e.target.dataset.sw; if (s) { o[s.split('|')[1]] = e.target.checked; if (s.endsWith('|auto')) draw(); } };
  form.onclick = async e => {
    const b = e.target.closest('button'); if (!b) return;
    const d = b.dataset;
    if (d.level) { o.level = d.level.split('|')[1]; draw(); }
    if (d.dirAdd) { if (!invoke) return toast(t('ui.appOnly')); const p = await invoke('pick_folder'); if (p) { o.dirs = [...new Set([...o.dirs, p])]; draw(); } }
    if (d.dirDel) { o.dirs.splice(+d.dirDel.split('|')[1], 1); draw(); }
  };
  const valid = () => {
    if (!o.prompt.trim()) { toast(t('rt.noPrompt')); $('#taskPrompt').focus(); return false; }
    if (!o.dirs.length) { toast(t('rt.noDirs')); return false; }
    return true;
  };
  $('#taskGo').onclick = async () => {
    if (!valid()) return;
    const title = o.prompt.trim().split('\n')[0].slice(0, 70);
    closeModal();
    if (await startRun(specFrom({...o, title}))) lastTask = null;
  };
  $('#taskSave').onclick = () => {
    if (!valid()) return;
    const r = {...fromTemplate('empty'), ...JSON.parse(JSON.stringify(o)), id: uid(), name: o.prompt.trim().split('\n')[0].slice(0, 50), created: Date.now(), enabled: true, schedule: {kind: 'manual', time: '07:00', day: 0}};
    cfg.routines.push(r); saveCfg(); lastTask = null; closeModal();
    sel = {type: 'routine', id: r.id}; setView('routines');
  };
  setTimeout(() => $('#taskPrompt').focus(), 0);
}

/* ================= Status bar, title ================= */
function updateStatus() {
  const run = data.running.length, need = needItems().length;
  const s = $('#stRun');
  s.className = 'st-run' + (run ? ' busy' : need ? ' need' : '');
  s.textContent = run ? t('stat.running', {n: run}) : need ? tn('stat.need', need) : t('stat.idle');
  const used = Math.round(usedToday());
  $('#stUsage').textContent = +cfg.dailyMinutes > 0 ? t('stat.usageOf', {n: used, m: cfg.dailyMinutes}) : t('stat.usage', {n: used});
  if (overLimit()) $('#stUsage').textContent += ' · ' + t('stat.limit');
  const nexts = cfg.routines.filter(r => r.enabled).map(r => ({r, at: nextSlot(r)})).filter(x => x.at).sort((a, b) => a.at - b.at);
  $('#stNext').textContent = nexts.length ? t('stat.next', {name: nexts[0].r.name, w: fmtWhen(nexts[0].at)}) : '';
  const st = claude.status;
  $('#stClaude').textContent = !invoke ? t('ui.browser') : !claude.checked ? '' : !claude.path ? t('cl.notFound')
    : st && st.loggedIn ? t('cl.ok', {who: st.email || st.account || st.orgName || 'Claude'}) : t('cl.signIn');
  const stop = $('#stopAll'); if (stop) stop.disabled = !run;
  const c = $('#toolInboxCount'); if (c) { c.textContent = need; c.hidden = !need; }
  const cp = curProject(), ci = cp && info[cp.id];
  $('#ctxBar').innerHTML = cp ? `${tile(cp)}<b class="ctx-name">${esc(cp.name)}</b>${ci && ci.git ? `<span>⎇ ${esc(ci.git.branch)}</span>` : ''}${run ? '<span>· ' + esc(t('ctx.running', {n: run})) + '</span>' : ''}` : run ? esc(t('ctx.running', {n: run})) : '';
}
function syncTools() { syncDisabled(); }

/* ================= Claude Code: where, sign-in ================= */
async function checkClaude() {
  if (!invoke) return;
  claude = {...await invoke('claude_status', {own: cfg.claude || ''}).catch(() => ({path: null, version: '', status: null})), checked: true};
  if (booted) { updateStatus(); if (settings.view === 'inbox') renderView(); if (settingsOpen) renderSettings(); }
}
let codexInfo = {path: null, version: '', loggedIn: false, how: '', checked: false};
async function checkCodex() {
  if (!invoke) return;
  codexInfo = {...await invoke('codex_status', {own: cfg.codex || ''}).catch(() => ({path: null, version: '', loggedIn: false, how: ''})), checked: true};
  if (booted) { if (settings.view === 'inbox' || settings.view === 'chats') renderView(); if (settingsOpen) renderSettings(); }
}
/* Pavi's AI (Settings → Pavi): Claude or ChatGPT, for the Pavi app and Pavi in the other Studio apps (pavilink.rs). */
let paviAI = {engine: '', claudeModel: '', chatgptModel: '', loaded: false};
async function loadPaviAI() {
  if (!invoke) return;
  paviAI = {...await invoke('pavi_ai_get').catch(() => ({})), loaded: true};
  if (settingsOpen && prefsSection === 'pavi') renderSettings();
}
function savePaviAI() {
  invoke('pavi_ai_set', {engine: paviAI.engine || 'claude', claudeModel: paviAI.claudeModel || '', chatgptModel: paviAI.chatgptModel || ''})
    .then(v => { paviAI = {...v, loaded: true}; toast(t('pset.saved')); }).catch(e => toast(String(e)));
}
let loginOut = '', loginBusy = false;
async function login(cmd = 'login_start', own = cfg.claude) {
  if (!invoke) return;
  loginOut = ''; loginBusy = true; if (settingsOpen) renderSettings();
  try { await invoke(cmd, {own: own || ''}); } catch (e) { loginBusy = false; loginOut = String(e); if (settingsOpen) renderSettings(); }
}
listen('login-output', e => {
  loginOut += e.payload + '\n';
  const el = $('#loginOut'); if (el) { el.textContent = loginOut; el.scrollTop = el.scrollHeight; } else if (settingsOpen) renderSettings();
  // The sign-in page — opened by Claude Code itself; the link stays here in case no browser opened.
});
listen('login-done', e => { loginBusy = false; toast(e.payload ? t('cl.loginOk') : t('cl.loginFail')); checkClaude(); checkCodex(); if (settingsOpen) renderSettings(); });

/* ================= Menus, toolbars ================= */
/* A command of the project shown, by its kind (build, test, run): Agent Studio runs it itself. */
function projCmd(kind) {
  const p = curProject(); if (!p) return toast(t('p.pickFirst'));
  const c = allCmds(p, info[p.id] || {}).find(x => x.kind === kind);
  if (!c) { toast(t('cmd.none', {k: t('cmd.' + kind)})); return openProject(p.id, 'commands'); }
  runJob(p, c.cmd);
}
const A = {
  newTask, newRoutine, linkTodo, stopAll, newApp, addProject: () => addProject(),
  runBuild: () => projCmd('build'), runTest: () => projCmd('test'), runApp: () => projCmd('run'),
  projOverview: () => { const p = curProject(); if (p) openProject(p.id, 'overview'); }, projTasks: () => { const p = curProject(); if (p) openProject(p.id, 'tasks'); },
  projCommands: () => { const p = curProject(); if (p) openProject(p.id, 'commands'); }, projChanges: () => { const p = curProject(); if (p) openProject(p.id, 'changes'); },
  projSetup: () => { const p = curProject(); if (p) openProject(p.id, 'setup'); },
  projReview: () => { const p = curProject(); if (p) changeWork(p, 'review'); },
  newChat: () => {
    if (full) full = null;
    if (settings.view !== 'chats') setView('chats'); else renderAll();
    const el = $('#newChatIn'); if (el) { el.focus(); $('#view').scrollTop = 0; }
  },
  openFull: () => { if (full) closeFull(); else if (sel && sel.type === 'run') openFull(sel.id); },
  newTodo: () => {
    const p = curProject() || cfg.projects.find(x => x.todo);
    if (!p) return toast(t('p.pickFirst'));
    openProject(p.id, 'tasks');
    const el = $('[data-add-text]'); if (el) { el.focus(); el.scrollIntoView({block: 'nearest'}); }
  },
  runSel: () => { if (sel && sel.type === 'routine') startRoutine(routineOf(sel.id)); else if (sel && sel.type === 'run' && runOf(sel.id)) startRun({...firstOf(runOf(sel.id)).spec, resume: null, continues: null, allowOnce: []}); },
  dismissDone: async () => { const ids = data.inbox.filter(i => i.kind === 'done' || i.kind === 'problem').map(i => i.id); if (ids.length) { await invoke('inbox_dismiss', {ids}); refresh(); } },
  clearHistory: async () => { if (await ask(t('a.clearHistory'), t('hist.clearAsk'), t('a.clearHistory'))) { await invoke('runs_clear'); sel = null; refresh(); } },
  refreshUsage: () => loadUsage(true).then(() => renderView()),
  modeNormal: () => setMode('normal'), modeCoding: () => setMode('coding'),
  viewHome: () => setView('home'), mascotPoke: () => { const m = $('.mascot-card .mascot'); if (m) { m.classList.remove('hop'); void m.getBoundingClientRect(); m.classList.add('hop'); } }, viewInbox: () => setView('inbox'), viewRoutines: () => setView('routines'), viewHistory: () => setView('history'), viewChats: () => setView('chats'),
  togglePanels: () => { settings.dock = !settings.dock; applySettings(); },
  toggleAutoHide: () => { settings.autoHide = !settings.autoHide; applySettings(); },
  settings: () => openSettings(), claudeSettings: () => openSettings('claude'), controlSettings: () => openSettings('control'),
  langAuto: () => setLang('auto'), langEn: () => setLang('en'), langDe: () => setLang('de'),
  themeDark: () => setTheme('dark'), themeLight: () => setTheme('light'), themeGithub: () => setTheme('github'), themeGithubDark: () => setTheme('github-dark'), themeCli: () => setTheme('cli'), themeCliAmber: () => setTheme('cli-amber'), themeCliCyan: () => setTheme('cli-cyan'), themeCliMagenta: () => setTheme('cli-magenta'), themeCliWhite: () => setTheme('cli-white'), themeMidnight: () => setTheme('midnight'), themeDusk: () => setTheme('dusk'), themeGraphite: () => setTheme('graphite'), themeContrast: () => setTheme('contrast'), themeSand: () => setTheme('sand'), themeRose: () => setTheme('rose'), themeProton: () => setTheme('proton'), themeKnowunity: () => setTheme('knowunity'),
  shortcuts: () => {
    let h = '';
    MENUS.forEach(([m, items]) => {
      const rows = items.filter(it => Array.isArray(it) && it[1]);
      if (rows.length) h += `<h4>${esc(t('menu.' + m))}</h4><table>` + rows.map(it => `<tr><td>${esc(t('a.' + it[0]))}</td><td><kbd>${esc(fmtKey(it[1]))}</kbd></td></tr>`).join('') + '</table>';
    });
    modal(t('a.shortcuts'), h);
  },
  about: async () => {
    const v = invoke ? await window.__TAURI__.app.getVersion().catch(() => '') : '';
    modal(t('a.about'), `${v ? `<p><b>${esc(t('about.version', {v}))}</b></p>` : ''}<p>${esc(t('about.p1'))}</p><p>${esc(t('about.p2'))}</p><p>${esc(t('about.p3'))}</p>`);
  }
};
// Menu items: [action, shortcut, checked(), fixed]; '-' is a separator, '#key' a section label (as in every Studio app).
const MENUS = [
  ['agent', [['newApp', 'Ctrl+Shift+A'], ['addProject', 'Ctrl+O'], '-', ['newTask', 'Ctrl+N'], ['newChat', 'Ctrl+K'], ['newRoutine', 'Ctrl+Shift+N'], ['newTodo', 'Ctrl+T'], ['linkTodo', 'Ctrl+L'], '-', ['runSel', 'Ctrl+R'], ['stopAll', 'Ctrl+.'], '-', ['dismissDone'], ['clearHistory']]],
  ['project', [['runBuild', 'Ctrl+B'], ['runTest', 'Ctrl+Shift+T'], ['runApp', 'Ctrl+Shift+R'], '-', ['projReview'], '-', ['projOverview', 'Ctrl+1'], ['projTasks', 'Ctrl+2'], ['projCommands', 'Ctrl+3'], ['projChanges', 'Ctrl+4'], ['projSetup', 'Ctrl+5']]],
  ['view', [['modeNormal', 'Ctrl+Shift+1', () => settings.mode === 'normal'], ['modeCoding', 'Ctrl+Shift+2', () => settings.mode !== 'normal'], '-', ['viewHome', 'Alt+1', () => settings.view === 'home'], ['viewInbox', 'Alt+2', () => settings.view === 'inbox'], ['viewChats', 'Alt+3', () => settings.view === 'chats'],
    ['viewRoutines', 'Alt+4', () => settings.view === 'routines'], ['viewHistory', 'Alt+5', () => settings.view === 'history'], '-', ['openFull', 'Alt+Enter', () => !!full], ['togglePanels', 'Ctrl+\\', () => settings.dock], ['toggleAutoHide', null, () => settings.autoHide]]],
  ['settings', [['settings', 'Ctrl+,'], ['claudeSettings'], ['controlSettings'], '-', '#menu.language',
    ['langAuto', null, () => settings.lang === 'auto'], ['langEn', null, () => settings.lang === 'en'], ['langDe', null, () => settings.lang === 'de'],
    '-', '#menu.theme',
    ['themeDark', null, () => settings.theme === 'dark'], ['themeLight', null, () => settings.theme === 'light'],
    ['themeGithub', null, () => settings.theme === 'github'], ['themeGithubDark', null, () => settings.theme === 'github-dark'], ['themeCli', null, () => settings.theme === 'cli'], ['themeCliAmber', null, () => settings.theme === 'cli-amber'], ['themeCliCyan', null, () => settings.theme === 'cli-cyan'], ['themeCliMagenta', null, () => settings.theme === 'cli-magenta'], ['themeCliWhite', null, () => settings.theme === 'cli-white'], ['themeMidnight', null, () => settings.theme === 'midnight'], ['themeDusk', null, () => settings.theme === 'dusk'], ['themeGraphite', null, () => settings.theme === 'graphite'], ['themeContrast', null, () => settings.theme === 'contrast'], ['themeSand', null, () => settings.theme === 'sand'], ['themeRose', null, () => settings.theme === 'rose'], ['themeProton', null, () => settings.theme === 'proton'], ['themeKnowunity', null, () => settings.theme === 'knowunity']]],
  ['help', [['shortcuts', 'F1'], '-', ['about']]]
];
const allowed = act => (act !== 'stopAll' || data.running.length > 0) && (act !== 'openFull' || !!full || !!(sel && sel.type === 'run' && runOf(sel.id))) && (act !== 'runSel' || !!(sel && (sel.type === 'routine' || sel.type === 'run')))
  && (act !== 'dismissDone' || data.inbox.some(i => i.kind === 'done' || i.kind === 'problem')) && (act !== 'clearHistory' || data.runs.length > 0)
  && (!/^(runBuild|runTest|runApp|proj[A-Z])/.test(act) || !!curProject());
function run(act) { if (A[act] && allowed(act)) A[act](); }
function syncDisabled() { $$('[data-act]').forEach(b => b.disabled = !allowed(b.dataset.act)); }
const KEYMAP = {};
function buildKeymap() {
  for (const k in KEYMAP) delete KEYMAP[k];
  MENUS.forEach(([, items]) => items.forEach(it => { if (Array.isArray(it) && !it[3]) [it[1], ...(it[4] || [])].forEach(k => { if (k) KEYMAP[k] = it[0]; }); }));
}
let menuOpen = null;
function openMenu(m, items) {
  closeMenus();
  const dd = m.querySelector('.dropdown'); dd.innerHTML = '';
  items.forEach(it => {
    if (it === '-') return dd.append(document.createElement('hr'));
    if (typeof it === 'string') return dd.append(Object.assign(document.createElement('div'), {className: 'dd-label', textContent: t(it.slice(1))}));
    const [act, key, check] = it, b = document.createElement('button');
    b.innerHTML = `<span class="chk">${check && check() ? '&#10003;' : ''}</span><span>${esc(t('a.' + act))}</span><kbd>${esc(key ? fmtKey(key) : '')}</kbd>`;
    b.disabled = !allowed(act);
    b.onmousedown = e => e.preventDefault();
    b.onclick = () => { closeMenus(); run(act); };
    dd.append(b);
  });
  m.classList.add('open'); menuOpen = m;
}
function closeMenus() { $$('.menu.open').forEach(x => x.classList.remove('open')); menuOpen = null; }
function buildMenubar() {
  const nav = $('#menus'); nav.innerHTML = ''; menuOpen = null;
  MENUS.forEach(([name, items]) => {
    const m = document.createElement('div'), b = document.createElement('button'), dd = document.createElement('div');
    m.className = 'menu'; dd.className = 'dropdown'; b.textContent = t('menu.' + name);
    b.onmousedown = e => e.preventDefault();
    b.onclick = () => menuOpen === m ? closeMenus() : openMenu(m, items);
    b.onmouseenter = () => { if (menuOpen && menuOpen !== m) openMenu(m, items); };
    m.append(b, dd); nav.append(m);
  });
}
document.addEventListener('mousedown', e => { if (menuOpen && !e.target.closest('.menu')) closeMenus(); });
const keyOf = act => { for (const [, items] of MENUS) for (const it of items) if (Array.isArray(it) && it[0] === act && it[1]) return it[1]; return ''; };
const tip = act => t('a.' + act) + (keyOf(act) ? ` (${fmtKey(keyOf(act))})` : '');

const SV = p => `<svg viewBox="0 0 24 24">${p}</svg>`;
const ICONS = {
  home: SV('<path d="M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z"/>'),
  spark: SV('<path d="M12 3v4M12 17v4M3 12h4M17 12h4M5.6 5.6l2.8 2.8M15.6 15.6l2.8 2.8M5.6 18.4l2.8-2.8M15.6 8.4l2.8-2.8"/>'),
  folder: SV('<path d="M3 6.5a2 2 0 0 1 2-2h4l2 2.5h8a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'),
  build: SV('<path d="M14.7 6.3a4 4 0 0 0-5.4 5.4L3 18l3 3 6.3-6.3a4 4 0 0 0 5.4-5.4l-2.5 2.5-2.5-.5-.5-2.5z"/>'),
  test: SV('<path d="M9 3h6M10 3v6l-5 9a2 2 0 0 0 1.8 3h10.4a2 2 0 0 0 1.8-3l-5-9V3"/><path d="M7.5 15h9"/>'),
  inbox: SV('<path d="M22 12h-6l-2 3h-4l-2-3H2"/><path d="M5.5 5h13l3.5 7v6a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-6z"/>'),
  todos: SV('<path d="m4 7 2 2 4-4M4 17l2 2 4-4M13 7h8M13 17h8"/>'),
  routines: SV('<path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5M12 7v5l3 2"/>'),
  history: SV('<path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/>'),
  chats: SV('<path d="M21 12a8 8 0 0 1-11.6 7.1L4 20.5l1.4-4.6A8 8 0 1 1 21 12z"/>'),
  chat: SV('<path d="M21 12a8 8 0 0 1-11.6 7.1L4 20.5l1.4-4.6A8 8 0 1 1 21 12z"/><path d="M12 8.5v7M8.5 12h7"/>'),
  task: SV('<path d="M12 5v14M5 12h14"/>'),
  routine: SV('<rect x="3" y="4" width="18" height="17" rx="2"/><path d="M3 9h18M8 2v4M16 2v4M12 12v5M9.5 14.5h5"/>'),
  link: SV('<path d="M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7"/><path d="M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7"/>'),
  play: SV('<path d="M7 4v16l13-8z"/>'),
  panel: SV('<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M15 3v18"/>'),
  help: SV('<circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .9-1 1.6V14M12 17.5v.01"/>'),
  gear: SV('<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>')
};
function makeBtn(act, html, cls = '') {
  const b = document.createElement('button');
  b.className = 'ibtn' + (cls ? ' ' + cls : ''); b.innerHTML = html; b.title = tip(act); b.dataset.act = act;
  return b;
}
function buildToolbars() {
  const fill = (id, list) => { const box = $(id); box.innerHTML = ''; list.forEach(([a, i]) => box.append(makeBtn(a, i))); };
  fill('#fileBtns', [['newApp', ICONS.spark], ['addProject', ICONS.folder], ['newTask', ICONS.task], ['newChat', ICONS.chat], ['newRoutine', ICONS.routine]]);
  fill('#projBtns', [['runBuild', ICONS.build], ['runTest', ICONS.test], ['runApp', ICONS.play]]);
  fill('#viewBtns', [['togglePanels', ICONS.panel], ['settings', ICONS.gear], ['shortcuts', ICONS.help]]);
  const stop = Object.assign(document.createElement('button'), {className: 'stop-btn', id: 'stopAll', textContent: t('ui.stopAll'), title: tip('stopAll')});
  stop.dataset.act = 'stopAll';
  $('#viewBtns').prepend(stop);
  renderSide();
  $$('[data-act="togglePanels"]').forEach(b => b.classList.toggle('active', settings.dock));
  syncDisabled();
}
document.addEventListener('mousedown', e => { if (e.target.closest('.ibtn,.cta')) e.preventDefault(); });
document.addEventListener('click', e => { const b = e.target.closest('[data-act]'); if (b && !b.disabled) run(b.dataset.act); });

/* ================= Modal, settings ================= */
let toastT;
function toast(msg) { const n = $('#toast'); n.textContent = msg; n.classList.add('show'); clearTimeout(toastT); toastT = setTimeout(() => n.classList.remove('show'), 3200); }
async function ask(title, message, ok) {
  if (invoke) return invoke('confirm', {title, message, okLabel: ok, cancelLabel: t('ui.cancel')}).catch(() => false);
  return window.confirm(message);
}
let settingsOpen = false, prefsSection = 'general';
function modal(title, html) {
  $('.modal').classList.remove('wide'); $('#modalFoot').hidden = true; $('#modalFoot').innerHTML = ''; settingsOpen = false;
  const b = $('#modalBody'); b.oninput = b.onchange = b.onclick = null;
  $('#modalTitle').textContent = title; b.innerHTML = html; $('#modal').classList.add('show');
}
function closeModal() { $('#modal').classList.remove('show'); settingsOpen = false; }
$('#modalClose').onclick = closeModal;
$('#modal').onmousedown = e => { if (e.target.id === 'modal') closeModal(); };
function openSettings(section) {
  modal(t('menu.settings'), '');
  if (section) prefsSection = section;
  $('.modal').classList.add('wide');
  settingsOpen = true; renderSettings();
  if (section === 'claude' || !claude.checked) checkClaude();
  if (section === 'chatgpt' || !codexInfo.checked) checkCodex();
  if (!paviAI.loaded) loadPaviAI();
}
function renderSettings() {
  const opt = (v, label, c) => `<option value="${v}"${String(v) === String(c) ? ' selected' : ''}>${esc(label)}</option>`;
  const sw = (name, label, on) => `<label class="switch"><input type="checkbox" data-set="${name}"${on ? ' checked' : ''}><span></span>${esc(label)}</label>`;
  const mock = th => `<div class="tc-mock" data-theme="${th}"><div class="tc-bar"><i></i><i></i><i></i><b></b></div>
    <div class="tc-body" style="grid-template-columns:14px 1fr 38px"><div class="tc-rail"></div>
    <div class="tc-pv" style="padding:10px 12px"><div class="tc-paper" style="border-radius:3px;border-bottom:var(--paper-border)"><i></i><i style="width:70%"></i><i style="width:50%"></i></div></div><div class="tc-dock"></div></div></div>`;
  const st = claude.status || {};
  const used = Math.round(usedToday());
  const body = {
    general: `<h3>${esc(t('set.language'))}</h3><p class="hint">${esc(t('set.languageHint'))}</p>
      <select class="wide-sel" data-set="lang">${opt('auto', t('a.langAuto'), settings.lang)}${opt('en', 'English', settings.lang)}${opt('de', 'Deutsch', settings.lang)}</select>
      <h3>${esc(t('set.layout'))}</h3>${sw('dock', t('set.panels'), settings.dock)}${sw('autoHide', t('set.autoHide'), settings.autoHide)}
      <h3>${esc(t('set.notes'))}</h3>${sw('doneNotes', t('set.doneNotes'), cfg.doneNotes)}<p class="hint">${esc(t('set.doneNotesHint'))}</p>
      <h3>${esc(t('masc.name'))}</h3>${sw('mascot', t('masc.show'), cfg.mascot !== false)}<p class="hint">${esc(t('masc.hint'))}</p>`,
    claude: `<h3>${esc(t('cl.program'))}</h3><p class="hint">${esc(t('cl.programHint'))}</p>
      ${!invoke ? `<p class="hint">${esc(t('ui.appOnly'))}</p>` : `
      <p>${claude.checked ? (claude.path ? `<b>${esc(t('cl.found'))}</b> ${esc(claude.version)}<br><span class="meta">${esc(claude.path)}</span>` : `<b style="color:var(--danger)">${esc(t('cl.notFound'))}</b><br><span class="meta">${esc(t('cl.notFoundHint'))}</span>`) : esc(t('cl.checking'))}</p>
      <div class="ed-field" style="max-width:560px"><label>${esc(t('cl.own'))}</label><input class="field-in" data-set="claude" value="${esc(cfg.claude || '')}" placeholder="${esc(t('cl.auto'))}" style="width:100%"></div>
      <p><button class="btn-sm" data-cl="pick">${esc(t('cl.pick'))}</button> <button class="btn-sm" data-cl="check">${esc(t('cl.check'))}</button></p>
      <h3>${esc(t('cl.account'))}</h3>
      ${claude.path ? (st.loggedIn ? `<p>${esc(t('cl.ok', {who: st.email || st.account || st.orgName || 'Claude'}))}${st.authMethod ? `<br><span class="meta">${esc(st.authMethod)}${st.subscriptionType ? ' · ' + esc(st.subscriptionType) : ''}</span>` : ''}</p>`
        : `<p class="hint">${esc(t('cl.signInHint'))}</p><p><button class="btn-sm primary" data-cl="login"${loginBusy ? ' disabled' : ''}>${esc(loginBusy ? t('cl.loginBusy') : t('cl.login'))}</button></p>`) : ''}
      ${loginOut || loginBusy ? `<div class="login-out" id="loginOut">${esc(loginOut || '…')}</div>
        ${loginBusy ? `<div class="ed-field" style="max-width:560px;margin-top:8px"><label>${esc(t('cl.code'))}</label><div style="display:flex;gap:6px"><input class="field-in" id="loginCode" style="flex:1" autocomplete="off"><button class="btn-sm" data-cl="code">${esc(t('cl.sendCode'))}</button></div></div>` : ''}` : ''}
      <p class="hint">${esc(t('cl.privacy'))}</p>
      <h3>${esc(t('cl.model'))}</h3><select class="wide-sel" data-set="model">${MODEL_OPTS.map(m => opt(m, m ? t('model.' + m) : t('model.default'), cfg.model || '')).join('')}</select>`}`,
    chatgpt: `<h3>${esc(t('gpt.program'))}</h3><p class="hint">${esc(t('gpt.hint'))}</p>
      ${!invoke ? `<p class="hint">${esc(t('ui.appOnly'))}</p>` : `
      <p>${codexInfo.checked ? (codexInfo.path ? `<b>${esc(t('cl.found'))}</b> ${esc(codexInfo.version)}<br><span class="meta">${esc(codexInfo.path)}</span>` : `<b style="color:var(--danger)">${esc(t('gpt.notFound'))}</b><br><span class="meta">${esc(t('gpt.notFoundHint'))}</span>`) : esc(t('cl.checking'))}</p>
      <div class="ed-field" style="max-width:560px"><label>${esc(t('cl.own'))}</label><input class="field-in" data-set="codex" value="${esc(cfg.codex || '')}" placeholder="${esc(t('cl.auto'))}" style="width:100%"></div>
      <p><button class="btn-sm" data-cl="pickCodex">${esc(t('cl.pick'))}</button> <button class="btn-sm" data-cl="checkCodex">${esc(t('cl.check'))}</button></p>
      <h3>${esc(t('cl.account'))}</h3>
      ${codexInfo.path ? (codexInfo.loggedIn ? `<p>${esc(t('gpt.ok', {how: codexInfo.how}))}</p>`
        : `<p class="hint">${esc(t('gpt.signInHint'))}</p><p><button class="btn-sm primary" data-cl="loginCodex"${loginBusy ? ' disabled' : ''}>${esc(loginBusy ? t('cl.loginBusy') : t('cl.login'))}</button></p>`) : ''}
      ${loginOut || loginBusy ? `<div class="login-out" id="loginOut">${esc(loginOut || '…')}</div>` : ''}
      <p class="hint">${esc(t('gpt.privacy'))}</p><p class="hint">${esc(t('gpt.rights'))}</p>`}`,
    pavi: `<h3>${esc(t('pset.engine'))}</h3><p class="hint">${esc(t('pset.hint'))}</p>
      ${!invoke ? `<p class="hint">${esc(t('ui.appOnly'))}</p>` : `
      <select class="wide-sel" data-set="paviEngine">${opt('claude', t('pset.claude'), paviAI.engine === 'chatgpt' ? '' : 'claude')}${opt('chatgpt', t('pset.chatgpt'), paviAI.engine === 'chatgpt' ? 'chatgpt' : '')}</select>
      ${paviAI.engine === 'chatgpt' && codexInfo.checked && !(codexInfo.path && codexInfo.loggedIn) ? `<p class="hint" style="color:var(--danger)">${esc(t(codexInfo.path ? 'pset.gptSignIn' : 'pset.gptMissing'))} <button class="btn-sm" data-sec="chatgpt">${esc(t('set.chatgpt'))}</button></p>` : ''}
      <h3>${esc(t('cl.model'))}</h3>
      <div class="ed-field" style="max-width:420px"><label>${esc(t('pset.claudeModel'))}</label><select class="wide-sel" data-set="paviClaudeModel">${MODEL_OPTS.filter(m => !isCodex(m)).map(m => opt(m, m ? t('model.' + m) : t('model.default'), paviAI.claudeModel || '')).join('')}</select></div>
      <div class="ed-field" style="max-width:420px"><label>${esc(t('pset.chatgptModel'))}</label><select class="wide-sel" data-set="paviChatgptModel">${MODEL_OPTS.filter(isCodex).map(m => opt(m === 'chatgpt' ? '' : m, t('model.' + m), paviAI.chatgptModel || '')).join('')}</select></div>
      <h3>${esc(t('pset.apps'))}</h3><p class="hint">${esc(t('pset.appsHint'))}</p>
      <p class="hint">${esc(t(paviAI.engine === 'chatgpt' ? 'gpt.privacy' : 'cl.privacy'))}</p>`}`,
    control: `<h3>${esc(t('ctl.rules'))}</h3><p class="hint">${esc(t('ctl.rulesHint'))}</p>
      <div class="ed-field" style="max-width:620px"><textarea data-set="rules" style="height:140px" placeholder="${esc(t('ctl.rulesPh'))}">${esc(cfg.rules || '')}</textarea></div>
      <h3>${esc(t('ctl.limit'))}</h3><p class="hint">${esc(t('ctl.limitHint'))}</p>
      <select class="wide-sel" data-set="dailyMinutes">${[0, 30, 60, 120, 180, 300, 480].map(n => opt(n, n ? t('ctl.limitN', {n}) : t('ctl.limit0'), cfg.dailyMinutes || 0)).join('')}</select>
      <p class="hint">${esc(t('stat.usage', {n: used}))}</p>${+cfg.dailyMinutes > 0 ? `<div class="usage"><i style="width:${Math.min(100, used / cfg.dailyMinutes * 100)}%"></i></div>` : ''}
      <h3>${esc(t('ctl.safety'))}</h3><p class="hint">${esc(t('ctl.safetyHint'))}</p>
      <h3>${esc(t('link.title'))}</h3><p class="hint">${esc(t('link.hint'))}</p>
      ${sw('linkAccept', t('link.accept'), cfg.link.accept)}${sw('linkWeb', t('link.web'), cfg.link.web)}
      <div class="ed-field" style="max-width:420px"><label>${esc(t('link.level'))}</label><select class="wide-sel" data-set="linkLevel">${opt('read', t('lv.read'), cfg.link.level)}${opt('edit', t('link.levelEdit'), cfg.link.level)}</select></div>`,
    appearance: (window.Shared ? Shared.scopePicker() : '') + `<h3>${esc(t('set.theme'))}</h3><div class="theme-grid">` + THEMES.map(th =>
      `<button class="theme-card${settings.theme === th ? ' active' : ''}" data-theme-pick="${th}">${mock(th)}
       <div class="theme-name">${esc(t('theme.' + th))}<span>${settings.theme === th ? '&#10003;' : ''}</span></div></button>`).join('') + '</div>' + (window.Shared ? Shared.layoutHeading() : ''),
    keys: '<div id="keysBox"></div>'
  };
  const sections = ['general', 'claude', 'chatgpt', 'pavi', 'control', 'appearance', 'keys'];
  $('#modalBody').innerHTML = `<div class="prefs"><nav>${sections.map(s => `<button data-sec="${s}" class="${s === prefsSection ? 'active' : ''}">${esc(t('set.' + s))}</button>`).join('')}</nav>
    <section>${body[prefsSection]}</section></div>`;
  if (prefsSection === 'keys') Shortcuts.editor($('#keysBox'), {MENUS, keys: settings.keys || {}, t, fmtKey, comboOf, label: a => t('a.' + a),
    onChange: keys => { settings.keys = keys; applySettings(); }});
  const lo = $('#loginOut'); if (lo) lo.scrollTop = lo.scrollHeight;
  const b = $('#modalBody');
  b.onclick = async e => {
    const el = e.target.closest('button'); if (!el) return;
    if (el.dataset.sec) { prefsSection = el.dataset.sec; renderSettings(); return; }
    if (el.dataset.themePick) { setTheme(el.dataset.themePick); renderSettings(); return; }
    const c = el.dataset.cl;
    if (c === 'check') checkClaude();
    if (c === 'checkCodex') checkCodex();
    if (c === 'loginCodex') login('codex_login', cfg.codex);
    if (c === 'pickCodex') { const p = await invoke('pick_file', {filterName: 'Codex', exts: []}); if (p) { cfg.codex = p; saveCfg(); checkCodex(); renderSettings(); } }
    if (c === 'login') login();
    if (c === 'pick') { const p = await invoke('pick_file', {filterName: 'Claude Code', exts: []}); if (p) { cfg.claude = p; saveCfg(); checkClaude(); renderSettings(); } }
    if (c === 'code') { const v = $('#loginCode').value; if (v.trim()) invoke('login_input', {text: v}).then(() => { $('#loginCode').value = ''; }).catch(err => toast(String(err))); }
  };
  b.onchange = e => {
    const k = e.target.dataset.set; if (!k) return;
    if (k === 'lang') { setLang(e.target.value); renderSettings(); return; }
    if (k === 'dock' || k === 'autoHide') { settings[k] = e.target.checked; applySettings(); return; }
    if (k === 'mascot') { cfg.mascot = e.target.checked; saveCfg(); renderAll(); return; }
    if (k === 'doneNotes') { cfg.doneNotes = e.target.checked; saveCfg(); refresh(); return; }
    if (k === 'linkAccept' || k === 'linkWeb') { cfg.link[k === 'linkAccept' ? 'accept' : 'web'] = e.target.checked; saveCfg(); return; }
    if (k === 'linkLevel') { cfg.link.level = e.target.value; saveCfg(); return; }
    if (k === 'dailyMinutes') { cfg.dailyMinutes = +e.target.value; limitNoted = false; saveCfg(); updateStatus(); renderSettings(); return; }
    if (k === 'model') { cfg.model = e.target.value; saveCfg(); return; }
    if (k === 'paviEngine') { paviAI.engine = e.target.value; savePaviAI(); renderSettings(); return; }
    if (k === 'paviClaudeModel') { paviAI.claudeModel = e.target.value; savePaviAI(); return; }
    if (k === 'paviChatgptModel') { paviAI.chatgptModel = e.target.value; savePaviAI(); return; }
    if (k === 'claude') { cfg.claude = e.target.value.trim(); saveCfg(); checkClaude(); }
    if (k === 'codex') { cfg.codex = e.target.value.trim(); saveCfg(); checkCodex(); }
  };
  b.oninput = e => { if (e.target.dataset.set === 'rules') { cfg.rules = e.target.value; saveCfg(); } };
}
function setLang(l) { settings.lang = l; applySettings(); }
function setTheme(th) { settings.theme = th; applySettings(); }
function applyLanguage() {
  document.documentElement.lang = lang;
  $$('[data-i18n]').forEach(n => n.textContent = t(n.dataset.i18n));
  buildMenubar(); buildToolbars();
  if (booted) renderAll();
}
let appliedKeys = null;
function applySettings() {
  if (window.AutoHide) AutoHide.set(settings.autoHide);
  if (!THEMES.includes(settings.theme)) settings.theme = 'dark';
  if (!VIEWS.includes(settings.view)) settings.view = 'inbox';
  if (window.Shared) Shared.push({theme: settings.theme, lang: settings.lang});
  document.documentElement.dataset.theme = settings.theme;
  if (JSON.stringify(settings.keys || {}) !== appliedKeys) { appliedKeys = JSON.stringify(settings.keys || {}); Shortcuts.apply(MENUS, settings.keys || {}); buildKeymap(); buildToolbars(); }
  const nl = effectiveLang();
  if (nl !== lang) { lang = nl; applyLanguage(); }
  $('#dock').classList.toggle('hidden', !settings.dock);
  if (settings.mode !== 'normal') settings.mode = 'coding';
  applyMode();
  $$('[data-act="togglePanels"]').forEach(b => b.classList.toggle('active', settings.dock));
  $$('#dockTabs button').forEach(b => b.classList.add('active'));
  if (booted) renderAll();
  saveSettings();
}

/* ================= Keyboard ================= */
function comboOf(e) {
  let k = e.key;
  if (/^Digit\d$/.test(e.code)) k = e.code.slice(5);
  else if (e.code === 'Comma') k = ',';
  else if (e.code === 'Period') k = '.';
  else if (e.code === 'Backslash' || e.code === 'IntlBackslash') k = '\\';
  else if (k.length === 1) k = k.toUpperCase();
  return (e.ctrlKey || e.metaKey ? 'Ctrl+' : '') + (e.shiftKey ? 'Shift+' : '') + (e.altKey ? 'Alt+' : '') + k;
}
const typing = () => { const a = document.activeElement; return a && (a.tagName === 'INPUT' || a.tagName === 'TEXTAREA' || a.tagName === 'SELECT' || a.isContentEditable); };
window.addEventListener('keydown', e => {
  if (window.Shortcuts && Shortcuts.recording) return;
  if (e.key === 'Escape') {
    if ($('#modal').classList.contains('show')) closeModal();
    else if (menuOpen) closeMenus();
    else if (full) { if (typing()) document.activeElement.blur(); else closeFull(); }
    else if (sel) { sel = null; renderAll(); }
    return;
  }
  if (e.ctrlKey && e.altKey) return;
  const combo = comboOf(e);
  if (typing() && ['Ctrl+Z', 'Ctrl+Y', 'Ctrl+Shift+Z', 'Delete', 'Backspace', 'Ctrl+A'].includes(combo)) return;
  if ($('#modal').classList.contains('show')) return;
  const act = KEYMAP[combo];
  if (act) { e.preventDefault(); e.stopPropagation(); run(act); return; }
  const kp = projectByKey(combo);   // a project's own shortcut (its Setup)
  if (kp) { e.preventDefault(); e.stopPropagation(); openProject(kp.id); }
}, true);

/* Native right-click menus (native.js) */
{
  const item = act => ({id: act, label: t('a.' + act), accel: keyOf(act) || null, enabled: allowed(act)});
  Native.setProvider(e => {
    if (settings.mode === 'normal') return null;   // Pavi (pavi.js) has no project tools
    if (e.target.closest('#side') || (e.target.closest('#view') && !e.target.closest('input,textarea'))) return curProject()
      ? [item('newTask'), item('runBuild'), item('runTest'), item('runApp'), null, item('projReview'), item('newChat'), null, item('stopAll')]
      : [item('newApp'), item('addProject'), null, item('newChat'), item('newTask'), item('newRoutine'), null, item('stopAll')];
    return null;
  });
  Native.setHandler(id => run(id));
}

/* Test hook (like Plan Studio's __pl). */
window.__ag = {migrate, openProject, info, jobs, projectSpec, addProject, get cfg() { return cfg; }, get data() { return data; }, get sel() { return sel; }, set sel(v) { sel = v; renderAll(); }, A, run, setView, specFrom, lastSlot, nextSlot, planTick, refresh, taskSpec, takeTasks};

/* ================= Boot ================= */
(async function boot() {
  await loadTexts();
  let saved = null;
  try { saved = JSON.parse(localStorage.getItem(STORE)); } catch (e) {}
  if (saved && saved.settings) settings = {...DEF, ...saved.settings};
  // Theme and language shared by all Studio apps (shared.js); the shared values win over this app's own.
  if (window.Shared) await Shared.init({app: 'ag', apply: sh => {
    if (sh.theme) settings.theme = sh.theme;
    if (sh.lang) settings.lang = sh.lang;
    if (booted) applySettings();
  }});
  lang = effectiveLang();
  applyLanguage();
  try {
    const text = invoke ? await invoke('config_load') : saved && saved.cfg ? JSON.stringify(saved.cfg) : null;
    const c = text ? JSON.parse(text) : null;
    cfg = migrate({...newCfg(), ...(c || {})});
    cfg.todo = {...newCfg().todo, ...(cfg.todo || {})};
    cfg.chat = {...newCfg().chat, ...(cfg.chat || {})};
    cfg.link = {...newCfg().link, ...(cfg.link || {})};
    if (invoke) invoke('config_save', {content: JSON.stringify(cfg, null, 1), claude: cfg.claude || '', codex: cfg.codex || ''}).catch(() => {});
  } catch (e) { cfg = newCfg(); toast(t('toast.loadFail', {e})); }
  await loadAllInfo();
  await refresh();
  booted = true;
  applySettings();
  renderAll();
  checkClaude();
  checkCodex();
  if (invoke) {
    listen('runs-changed', () => { refreshSoon(); infoSoon(); });
    listen('job-output', jobOutput);
    listen('job-done', jobDone);
    listen('link-task', takeTasks);
    takeTasks();
    listen('run-log', e => {
      const {id, line} = e.payload;
      const r = runOf(id); if (r && (line.kind === 'tool' || line.kind === 'text')) r.last = line.text.slice(0, 200);
      if (logFor === id) {
        const el = $('#runLog'), v = $('#view'), atEnd = v.scrollHeight - v.scrollTop - v.clientHeight < 120;
        if (el) { el.querySelectorAll('.ph').forEach(x => x.remove()); el.insertAdjacentHTML('beforeend', logLine(line)); scrollLog(); }
        if (el && full && atEnd && isChat(runOf(full))) v.scrollTop = v.scrollHeight;
      }
      if (settings.view === 'inbox' && !typing()) { const c = $(`[data-run="${CSS.escape(id)}"] .it-text`); if (c && r) c.textContent = r.last; }
    });
  }
  setInterval(watchTodos, 4000);
  // The git state of the projects changes outside too (a commit in the terminal): read it again now and then.
  setInterval(() => { if (!typing() && booted) loadAllInfo().then(() => { renderSide(); if (settings.view === 'home' || (settings.view === 'project' && settings.ptab === 'overview')) renderView(); }); }, 30000);
  setInterval(planTick, 30000);
  setTimeout(planTick, 16000);
  // Durations and "in 5 min" go on.
  setInterval(() => { if (!typing() && booted) { updateStatus(); if (data.running.length && (settings.view === 'inbox' || full)) renderView(); } }, 30000);
})();
