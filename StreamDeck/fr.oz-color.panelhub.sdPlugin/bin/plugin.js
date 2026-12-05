// Panel Hub Stream Deck plugin. Plain Node 24, no packages: Stream Deck over its WebSocket,
// Panel Hub over newline-delimited JSON on 127.0.0.1:52746 (see Sources/Remote.swift).
const net = require('node:net');

const arg = (name) => process.argv[process.argv.indexOf(name) + 1];
const port = arg('-port'), pluginUUID = arg('-pluginUUID'), registerEvent = arg('-registerEvent');
const KEY = 'fr.oz-color.panelhub.key', NUDGE = 'fr.oz-color.panelhub.nudge';
const DIAL = 'fr.oz-color.panelhub.dial', FUNC = 'fr.oz-color.panelhub.function';

// ---- Stream Deck ----
const sd = new WebSocket(`ws://127.0.0.1:${port}`);
const send = (msg) => { if (sd.readyState === WebSocket.OPEN) sd.send(JSON.stringify(msg)); };
const contexts = new Map(); // context -> { action, settings }

sd.onopen = () => send({ event: registerEvent, uuid: pluginUUID });
sd.onclose = () => process.exit(0);
sd.onmessage = (m) => {
  let e;
  try { e = JSON.parse(m.data); } catch { return; }
  const { event, action, context } = e;
  const payload = e.payload || {};
  switch (event) {
    case 'willAppear':
    case 'didReceiveSettings':
      contexts.set(context, { action, settings: payload.settings || {} });
      refresh(context);
      break;
    case 'willDisappear':
      contexts.delete(context);
      break;
    case 'keyDown': keyDown(context, true); break;
    case 'keyUp': keyDown(context, false); break;
    case 'dialRotate': dialRotate(context, payload.ticks || 0); break;
    case 'dialDown': dialReset(context); break;
    case 'touchTap': dialReset(context); break;
    case 'sendToPlugin': fromInspector(action, context, payload); break;
  }
};

const settingsOf = (ctx) => (contexts.get(ctx) || {}).settings || {};
const alert = (ctx) => send({ event: 'showAlert', context: ctx });

/// Title on the key, or name and value on the dial's touch strip.
function refresh(ctx) {
  const c = contexts.get(ctx);
  if (!c) return;
  const s = c.settings;
  if (c.action === DIAL) {
    feedback(ctx);
  } else if (c.action === NUDGE) {
    const n = Number(s.nudge ?? 1);
    if (s.name) send({ event: 'setTitle', context: ctx, payload: { title: `${short(s.name)}\n${n > 0 ? '+' : ''}${n}%` } });
  } else if (c.action === FUNC) {
    if (s.item) send({ event: 'setTitle', context: ctx, payload: { title: s.item.replace(' preset', '\npreset') } });
  } else if (s.name) {
    send({ event: 'setTitle', context: ctx, payload: { title: short(s.name) } });
  }
}

/// Key titles: the last part of "Page · Label" or "File › Export", wrapped on two lines.
function short(name) {
  const last = String(name).split(/ · | › /).pop();
  if (last.length <= 10) return last;
  let a = '', b = '';
  for (const w of last.split(' ')) {
    if (!b && (a + ' ' + w).trim().length <= 10) a = (a + ' ' + w).trim();
    else b = (b + ' ' + w).trim();
  }
  return b ? `${a}\n${b}` : a;
}

async function keyDown(ctx, down) {
  const c = contexts.get(ctx);
  if (!c) return;
  const s = c.settings;
  let r;
  if (c.action === KEY) {
    if (!s.item) return down && alert(ctx);
    // actions and Resolve buttons get press and release; resets, modes, menus and menu commands only the press
    if (!down && !['action', 'resolve'].includes(s.kind)) return;
    r = await hub({ cmd: 'press', app: s.app, kind: s.kind, item: s.item, name: s.name, down });
  } else if (c.action === NUDGE) {
    if (!down) return;
    if (!s.item) return alert(ctx);
    r = await hub({ cmd: 'press', app: s.app, kind: 'parameter', item: s.item, nudge: Number(s.nudge ?? 1), down: true });
  } else if (c.action === FUNC) {
    if (!down) return;
    r = await hub({ cmd: 'function', item: s.item || 'Next preset' });
    if (r && typeof r.on === 'boolean') send({ event: 'setState', context: ctx, payload: { state: r.on ? 1 : 0 } });
  }
  if (!r || !r.ok) alert(ctx);  // null: Panel Hub isn't running
}

const valueTimers = new Map();
async function dialRotate(ctx, ticks) {
  const s = settingsOf(ctx);
  if (!s.item) return alert(ctx);
  const r = await hub({ cmd: 'turn', app: s.app, kind: s.kind || 'parameter', item: s.item, name: s.name,
                        ticks, sensitivity: Number(s.sensitivity ?? 1) });
  if (!r || !r.ok) return alert(ctx);
  // the app reports the new value a moment later
  clearTimeout(valueTimers.get(ctx));
  valueTimers.set(ctx, setTimeout(() => feedback(ctx), 120));
}

async function dialReset(ctx) {
  const s = settingsOf(ctx);
  if (!s.item) return;
  const r = await hub({ cmd: 'reset', app: s.app, kind: s.kind || 'parameter', item: s.item, name: s.name });
  if (!r || !r.ok) return alert(ctx);
  setTimeout(() => feedback(ctx), 150);
}

async function feedback(ctx) {
  const s = settingsOf(ctx);
  const title = s.name ? String(s.name).split(' · ').pop() : 'Choose a parameter';
  const payload = { title, value: '', indicator: { value: 0, opacity: 0 } };
  if (s.item && (s.kind || 'parameter') === 'parameter') {
    const r = await hub({ cmd: 'value', app: s.app, item: s.item });
    if (r && r.ok && typeof r.value === 'number') {
      payload.value = Math.abs(r.value) >= 100 ? r.value.toFixed(1) : r.value.toFixed(2);
      if (typeof r.min === 'number' && r.max > r.min) {
        payload.indicator = { value: Math.round((r.value - r.min) / (r.max - r.min) * 100), opacity: 1 };
      }
    }
  }
  send({ event: 'setFeedback', context: ctx, payload });
}

/// The property inspector asks for lists; answer with Panel Hub's.
async function fromInspector(action, ctx, p) {
  if (p.event === 'apps') {
    const r = await hub({ cmd: 'apps' });
    send({ event: 'sendToPropertyInspector', action, context: ctx,
           payload: { event: 'apps', ok: !!(r && r.ok), apps: (r && r.apps) || [], connected: (r && r.connected) || [] } });
  } else if (p.event === 'items') {
    const r = await hub({ cmd: 'items', app: p.app, kind: p.kind });
    send({ event: 'sendToPropertyInspector', action, context: ctx,
           payload: { event: 'items', kind: p.kind, app: p.app, ok: !!(r && r.ok), items: (r && r.items) || [], listed: r && r.listed } });
  }
}

// ---- Panel Hub ----
let socket = null, buffer = '', nextID = 1;
const pending = new Map();

function connect() {
  const s = net.connect(52746, '127.0.0.1');
  s.setEncoding('utf8');
  s.on('connect', () => { socket = s; for (const ctx of contexts.keys()) refresh(ctx); });
  s.on('data', (d) => {
    buffer += d;
    let nl;
    while ((nl = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, nl);
      buffer = buffer.slice(nl + 1);
      let r;
      try { r = JSON.parse(line); } catch { continue; }
      const done = pending.get(r.id);
      if (done) { pending.delete(r.id); done(r); }
    }
  });
  s.on('error', () => {});
  s.on('close', () => {
    if (socket === s) socket = null;
    buffer = '';
    for (const done of pending.values()) done(null);
    pending.clear();
    setTimeout(connect, 2000);
  });
}

/// One request to Panel Hub; resolves to its reply, or null if Panel Hub isn't running or doesn't answer.
function hub(req) {
  return new Promise((resolve) => {
    if (!socket) return resolve(null);
    const id = nextID++;
    const timer = setTimeout(() => { pending.delete(id); resolve(null); }, 2000);
    pending.set(id, (r) => { clearTimeout(timer); resolve(r); });
    socket.write(JSON.stringify({ ...req, id }) + '\n');
  });
}

connect();
