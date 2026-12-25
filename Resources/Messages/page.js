'use strict';
// The Messages page: asks Ephedrine what there is, draws it, and sends back what you do.
// What it decides without the page is in model.js. A message is untrusted text: only
// markdown.js makes HTML of it, everything else is set as text.
(function () {
  const $ = (id) => document.getElementById(id), main = $('main'), list = $('list'), pins = $('pins');
  document.documentElement.classList.toggle('app', location.protocol === 'ephedrine-messages:');
  const ampm = Intl.DateTimeFormat([], { hour: 'numeric' }).resolvedOptions().hour12;
  const now = () => Date.now() / 1000, when = (t) => Model.when(Model.parts(t), Model.parts(now()), ampm);
  const s = {
    want: 'you', kept: new Set(), then: null,   // want: the view you chose; kept: read since you came to it; then: the card you're on next, once this one is gone
    view: 'you', session: null, find: '', limit: 60, rows: [], pinned: [], sessions: [], more: false, loading: true, days: 14, stamp: null, key: '',
    at: null, open: new Set(), shut: new Set(), picked: new Set(), steps: new Map(), diffs: new Map(), older: false, fresh: null, seen: new Set(), unread: new Set(), undo: null, jump: null, entered: true,
    drafts: new Map(), saved: new Map(), saves: 0, to: null, picks: new Map(),   // saved: the drafts as Ephedrine has them
    pin: null, folded: false, reading: null, running: [], runs: new Map(), quick: new Map()     // pin: the open one of the pinned; runs: what became of a Run here; reading: whether they're folded while a file is open
  };
  // The conversation itself, where what you've seen on the way there is one line.
  const inOrder = () => s.view === 'all' && !s.find;
  /// Not read yet. A command counts as new until it's run, so whether you've read its message is said apart.
  const unread = (r) => r.shelf === 'new' ? !!r.isNew : r.shelf === 'waiting' && !!r.commands && !r.seen;
  /// What you've read here goes: you've been away, or go somewhere else.
  const letGo = () => { s.kept.clear(); s.stamp = null; };

  function h(tag, props, ...kids) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(props || {})) if (v !== null && v !== undefined && v !== false) k === 'class' ? e.className = v : e.setAttribute(k, v === true ? '' : v);
    for (const k of kids.flat(Infinity)) if (k !== null && k !== undefined && k !== false) e.append(k);
    return e;
  }
  const act = (name, label, props, cls) => h('button', { type: 'button', 'data-act': name, class: cls || 'link', ...props }, label);
  // Drawn, all in one stroke.
  const ICONS = { close: 'M4 4l8 8M12 4l-8 8', copy: 'M6 6h7v7H6zM10 6V3H3v7h3', more: 'M3.5 8h.01M8 8h.01M12.5 8h.01', down: 'M8 3v10M4 9l4 4 4-4', fold: 'M4 10l4-4 4 4', unfold: 'M4 6l4 4 4-4', check: 'M3 8.5l3.5 3.5L13 5' };
  function icon(name) {
    const e = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    for (const [k, v] of Object.entries({ viewBox: '0 0 16 16', width: 16, height: 16, 'aria-hidden': 'true', class: 'icon ' + name })) e.setAttribute(k, v);
    p.setAttribute('d', ICONS[name]); e.append(p);
    return e;
  }
  const tool = (name, pic, label, props) => act(name, icon(pic), { 'aria-label': label, title: label, ...props }, 'tool');

  // ── Asking ──

  // In the browser every question carries a key. The link's code gets it, once, and leaves the address.
  let key = null;
  const inApp = location.protocol === 'ephedrine-messages:';
  async function getKey() {
    const code = location.hash.slice(1);
    if (code) {
      history.replaceState(null, '', '/');
      const r = await fetch('/api/enter', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ code }) });
      if (r.ok) sessionStorage.setItem('key', (await r.json()).key);
    }
    key = sessionStorage.getItem('key');
  }
  // How long you haven't touched the page: a forgotten tab mustn't keep everything ready.
  let acted = Date.now();
  const idle = () => Math.round((Date.now() - acted) / 1000);
  for (const e of ['pointermove', 'pointerdown', 'wheel', 'keydown', 'focus']) window.addEventListener(e, () => { const was = idle(); acted = Date.now(); if (was > 600) { letGo(); load(); } }, { capture: true, passive: true });
  async function ask(path, body) {
    const r = await fetch('/api/' + path, { method: 'POST', headers: { 'content-type': 'application/json', ...(key ? { 'x-ephedrine': key } : {}) }, body: JSON.stringify({ ...body, idle: idle() }) });
    if (r.status === 401) { sessionStorage.removeItem('key'); key = null; throw Object.assign(new Error('This link was used already. Open the page again from the Messages window or from Settings.'), { out: true }); }
    const d = await r.json();
    if (!r.ok) throw new Error(d.error || 'No answer');
    if (d.problem) notice('problem', d.problem); else if (path !== 'go') notice('problem', null);
    return d;
  }
  const notices = new Map();
  function notice(key, text) {
    if (notices.get(key) === text || (!text && !notices.has(key))) return;
    text ? notices.set(key, text) : notices.delete(key);
    $('notice').replaceChildren(...[...notices.values()].map((t) => h('p', null, t)));
  }

  let asked = 0, failed = 0;
  const question = () => JSON.stringify([s.view, s.session, s.find, s.limit]);
  /// What's drawn is what was asked for last, not still the list from before.
  const answered = () => s.key === question();
  async function load() {
    const key = question(), mine = ++asked, saves = s.saves, kept = s.kept.size;
    try {
      const d = await ask('list', { view: s.view, session: s.session, find: s.find, limit: s.limit, keep: [...s.kept], stamp: key === s.key ? s.stamp : null });
      failed = 0; notice('lost', null);
      if (mine !== asked) return;   // a newer question is on its way
      if (kept < s.kept.size) return load();   // read in the meantime: this answer may be without it
      if (d.same) { if (s.entered) draw(); return; }
      Object.assign(s, { key, stamp: d.stamp, rows: d.rows, sessions: d.sessions, more: d.more, loading: d.loading, days: d.days, pinned: d.pinned, running: d.running });
      ended();
      // A draft changed in the other page, unless you're changing it here too.
      if (saves === s.saves) for (const id of new Set([...Object.keys(d.drafts || {}), ...s.saved.keys()])) {
        const t = d.drafts[id] || '', had = s.saved.get(id) || '';
        if (t !== had && Model.writeDraft(draftOf(id)) === had) s.drafts.set(id, Model.readDraft(t));
        s.saved.set(id, t);
      }
      if (s.session && !d.loading && !d.sessions.some((x) => x.id === s.session)) { s.session = null; s.view = s.want; return load(); }
      draw();
    } catch (e) { if (e.out) { s.loading = false; s.sessions = []; s.rows = []; draw(); notice('lost', e.message); } else if (++failed > 1) notice('lost', inApp ? "Ephedrine isn't answering. Trying again…" : "Ephedrine isn't answering. If it was started again, open this page from its Messages window or Settings."); }
  }
  async function follow() { if (!inApp && !key) try { await getKey(); } catch (e) { /* said below */ } await load(); setTimeout(follow, document.hidden || idle() > 600 ? 6000 : 1500); }

  /// A session with nothing new opens as the chat it is: "For you" would be empty there.
  const viewOf = (id) => s.want === 'you' && id && !sessionOf(id)?.newOnes ? 'all' : s.want;
  function go(change) {
    if ('session' in change && !change.view) change.view = viewOf(change.session);
    Object.assign(s, { find: s.find, limit: 60, at: null, fresh: null, entered: true, known: null, then: null }, change);
    letGo();
    s.open.clear(); s.shut.clear(); s.picked.clear(); s.unread.clear(); notice('jump', null); reader.close(); shelf.close();
    if ('session' in change || 'view' in change) s.to = null;
    $('find').value = s.find;
    return load();
  }

  // ── Drawing ──

  const caches = new WeakMap();   // per part of the page: key -> { sig, el }
  function put(parent, nodes) {
    if (!caches.has(parent)) caches.set(parent, new Map());
    const fresh = [], live = new Set(), made = caches.get(parent);
    const els = nodes.map((n) => {
      live.add(n.key);
      const m = made.get(n.key);
      if (m && m.sig === n.sig) return m.el;
      const el = n.make();
      made.set(n.key, { sig: n.sig, el }); fresh.push(el);
      return el;
    });
    for (const k of made.keys()) if (!live.has(k)) made.delete(k);
    els.forEach((el, i) => { if (parent.childNodes[i] !== el) parent.insertBefore(el, parent.childNodes[i] || null); });
    while (parent.childNodes.length > els.length) parent.lastChild.remove();
    return fresh;
  }
  /// The same, and what you were on or typing in there stays as it was.
  function paint(parent, nodes) {
    const f = document.activeElement, had = f && parent !== f && parent.contains(f) ? f : null, id = had && idOf(had);
    const own = had && had.dataset.own !== undefined && !had.disabled ? [had.selectionStart, had.selectionEnd] : null;
    const fresh = put(parent, nodes);
    if (!had || (parent.contains(had) && document.activeElement === had)) return fresh;
    const card = id && parent.querySelector('[data-id="' + CSS.escape(id) + '"], [data-pin="' + CSS.escape(id) + '"]');
    const same = card && (own ? card.querySelector('[data-own="' + had.dataset.own + '"]') : had.dataset.act && card.querySelector('[data-act=' + had.dataset.act + ']' + (had.dataset.o ? '[data-q="' + had.dataset.q + '"][data-o="' + had.dataset.o + '"]' : '')));
    (same || card || main).focus({ preventScroll: true });
    if (own && same) same.setSelectionRange(...own);
    return fresh;
  }

  function draw() {
    for (const [id, on] of [['view-you', s.view === 'you'], ['view-all', s.view === 'all']]) $(id).setAttribute('aria-pressed', String(on && !s.find));
    settle();
    const bottom = below() < 40, unseen = bottom ? unseenHere() : null;   // before the parts around it change their height
    drawSessions(); drawBar(); drawPins(); dock();
    const nodes = content();
    // The place is held by the card at the top, not by a number of pixels.
    const top = main.getBoundingClientRect().top;
    const anchors = [...list.querySelectorAll('[data-id], .steps')].filter((e) => { const r = e.getBoundingClientRect(); return r.top >= top || r.bottom > top + PEEK; }).slice(0, 40).map((e) => [e.dataset.id ? '[data-id="' + CSS.escape(e.dataset.id) + '"]' : '[data-key="' + CSS.escape(e.dataset.key) + '"]', e.getBoundingClientRect().top]);
    const fresh = paint(list, nodes);
    // Long ones are cut, never one with a command in it.
    const long = fresh.flatMap((e) => [...(e.matches('[data-long]') ? [e] : e.querySelectorAll('[data-long]'))]).map((e) => e.querySelector('.body')).filter((b) => b && b.scrollHeight > 460);
    for (const b of long) { b.classList.add('short'); b.after(act('open', 'Show all of it')); }
    const came = s.known && s.rows.find((r) => unread(r) && !s.known.has(r.id));
    s.known = new Set(s.rows.map((r) => r.id));
    if (s.entered) enter();
    // At the bottom you stay there, but what's new comes into view from its first line on.
    else if (bottom) toBottom(unseen || came?.id);
    else for (const [which, y] of anchors) { const e = list.querySelector(which); if (e) { shift(e.getBoundingClientRect().top - y); break; } }
    if (s.then && !s.rows.some((r) => r.id === s.at)) { s.at = s.then; s.then = null; }
    mark(); light(); drawDown(); holdPlace(); shelf.follow(s.stamp);
    const n = s.sessions.reduce((a, x) => a + x.waiting + x.newOnes, 0);
    document.title = (n ? '(' + n + ') ' : '') + 'Messages';
  }
  const below = () => main.scrollHeight - main.scrollTop - main.clientHeight;
  const idOf = (e) => { const c = e.closest('[data-id], [data-pin]'); return c && (c.dataset.id || c.dataset.pin); };
  /// The way down, once the newest is out of sight.
  function drawDown() {
    const far = below() > 160, edge = main.getBoundingClientRect().bottom, n = far ? s.rows.filter((r) => unread(r) && (byId(r.id)?.getBoundingClientRect().top || 0) > edge).length : 0;
    $('down').hidden = !far;
    if (far && $('down').dataset.n !== String(n)) { $('down').dataset.n = n; $('down').replaceChildren(icon('down'), n ? n + ' new' : 'Newest'); }
  }
  // The strip above and the box below grow and shrink: at the bottom you stay at the bottom.
  // Further up, what stands at the top stays there, also when the text runs differently.
  // Only here: the browser's own way of doing it is off (style.css).
  // A card of which only the last lines still show isn't what you're reading.
  const PEEK = 40;
  let stick = true, place = null, held = null, size = '';
  const sizeNow = () => main.clientWidth + ' ' + main.clientHeight;
  /// Only when there's something to put right: setting it, even to the same, would stop a smooth way down.
  const shift = (d) => { if (Math.abs(d) >= .5) main.scrollTop += d; };
  /// Nothing you haven't read is pushed out at the top, however much follows it.
  function unseenHere() {
    const top = main.getBoundingClientRect().top - 1, seen = (e) => !e || e.getBoundingClientRect().top < top, line = list.querySelector('.divider');
    const first = s.rows.find((r) => unread(r) && !s.unread.has(r.id) && !seen(byId(r.id)))?.id;
    return first && first === s.fresh && !seen(line) ? 'line' : first;
  }
  function toBottom(unseen) {
    main.scrollTop = main.scrollHeight;
    const e = unseen === 'line' ? list.querySelector('.divider') : unseen && byId(unseen), y = e ? e.getBoundingClientRect().top - main.getBoundingClientRect().top : 0;
    if (y < 0) main.scrollTop += y - 12;
  }
  for (const e of ['wheel', 'mousedown', 'keydown']) main.addEventListener(e, () => { if (s.loading && !s.jump) s.entered = false; }, { passive: true });
  /// What to keep where it is, for the size the list has right now.
  function holdPlace() {
    stick = below() < 40; held = stick ? unseenHere() : null; place = null; size = sizeNow();
    const m = main.getBoundingClientRect();
    for (let d = PEEK; d < 160 && !place; d += 13) { const e = document.elementFromPoint(m.left + m.width / 2, m.top + d)?.closest('#list > *'); if (e) place = [e, e.getBoundingClientRect().top - m.top]; }
  }
  /// Another size: put it back there. The browser says "scroll" before it says "size", so whoever comes first does it.
  function settle() {
    if (s.entered || size === sizeNow()) return;
    if (stick) toBottom(held);
    else if (place?.[0].isConnected) shift(place[0].getBoundingClientRect().top - main.getBoundingClientRect().top - place[1]);
    holdPlace();
  }
  main.addEventListener('scroll', () => { settle(); holdPlace(); drawDown(); }, { passive: true });
  new ResizeObserver(() => { settle(); drawDown(); wholeOnly(); }).observe(main);
  $('down').onclick = () => { main.scrollTo({ top: main.scrollHeight, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' }); };
  const byId = (id) => list.querySelector('[data-id="' + CSS.escape(id) + '"]');

  /// Just come to this view: at the first new one, the one asked for, or the newest.
  function enter() {
    if (!answered() || s.loading && !s.rows.length) return;
    if (s.jump) {
      // In a folded line or among folded commands: opened first.
      const g = Model.fold(s.rows).find((x) => x.steps?.some((r) => r.id === s.jump)), shut = g ? g.key : byId(s.jump)?.classList.contains('fold') ? s.jump : null;
      if (shut && !s.open.has(shut)) { s.open.add(shut); draw(); return; }
      const e = byId(s.jump);
      if (!e && s.loading) return;
      if (!e && s.more && s.limit < 5000) { s.limit = Math.min(5000, s.limit * 4); load(); return; }
      if (e) { s.at = s.jump; main.scrollTop += e.getBoundingClientRect().top - main.getBoundingClientRect().top - 40; }
      else notice('jump', "That message isn't there any more.");
      s.jump = null; s.entered = false; return;
    }
    const line = list.querySelector('.divider');
    main.scrollTop = line && !s.find ? main.scrollTop + line.getBoundingClientRect().top - main.getBoundingClientRect().top - 12 : main.scrollHeight;
    s.entered = s.loading;   // more is coming in, above and below: the place is looked for again, unless you move
  }

  /// The card you're on and those you chose.
  function mark() {
    for (const e of list.querySelectorAll('article')) { e.classList.toggle('at', e.dataset.id === s.at); e.classList.toggle('chosen', s.picked.has(e.dataset.id)); }
    const n = s.picked.size, p = $('picked');
    p.hidden = !n;
    if (n) p.replaceChildren(h('span', null, n + ' chosen'), act('read', 'Mark as read'), act('later', 'Later'), act('unpick', 'Clear'));
  }

  function drawSessions() {
    for (const x of s.sessions) x.newOnes = Math.max(0, x.new - x.waiting);
    const total = s.sessions.reduce((a, x) => a + x.waiting + x.newOnes, 0), t = now();
    const row = (id, name, line, n, cls, waits) => h('button', { type: 'button', class: 'session ' + cls, 'data-act': 'session', 'data-session': id || '', 'aria-pressed': String((s.session || '') === (id || '')) },
      h('span', { class: 'who' }, h('b', null, name), h('i', null, line)), n ? h('span', { class: 'count' + (waits ? ' waits' : ''), 'aria-label': n + (waits ? ' for you, some waiting' : ' new') }, String(n)) : null);
    // What you've started to write is easily forgotten, except where the box shows it.
    const at = target(), draft = (x) => { const d = x.id !== at && s.drafts.get(x.id); return d ? (d.text.trim() || d.quotes.map((q) => q.note || q.words).join(' ')) : ''; };
    const line = (x) => x.state === 'needs' ? 'Waiting for you' : draft(x) ? [h('span', { class: 'draft' }, 'Draft'), ' ' + Markdown.snippet(draft(x), 80)] : x.state === 'working' ? x.doing || 'Working' : Model.ago(t - x.at);
    const old = s.sessions.filter((x) => t - x.at > 3 * 86400 && !x.waiting && !x.newOnes && x.state === 'idle' && x.id !== s.session && !draft(x)), shown = s.older ? [] : old, off = s.pinned.filter((r) => r.shelf === 'later');
    const f = $('sessions').contains(document.activeElement) ? document.activeElement.dataset : null;
    $('sessions').replaceChildren(row(null, 'All sessions', s.loading ? 'Reading…' : Model.count(s.sessions.length, 'session'), total, '', s.sessions.some((x) => x.waiting)),
      ...s.sessions.filter((x) => !shown.includes(x)).map((x) => row(x.id, x.name, line(x), x.waiting + x.newOnes, x.state, x.waiting)),
      shown.length ? act('older', shown.length + ' older', null, 'more') : act('further', 'Further back than ' + Model.count(s.days, 'day'), null, 'more'),
      off.length ? act('putoff', Model.count(off.length, 'message') + ' put off', null, 'more') : '');
    if (f) [...$('sessions').querySelectorAll('[data-act=' + f.act + ']')].find((b) => b.dataset.session === f.session)?.focus({ preventScroll: true });
  }

  const day = () => { const p = Model.parts(now()); return p.y + '-' + p.mo + '-' + p.d; };

  /// The oldest on top, the newest at the bottom, whatever you look at.
  function content() {
    const out = [], today = day(), x = s.session && sessionOf(s.session);
    const add = (key, sig, make) => out.push({ key, sig: JSON.stringify(sig), make });
    const sig = (r) => [r, s.open.has(r.id), diffsOf(r), today, s.find, !!s.session, !!s.steps.get(r.id), canGo(r.session), canType(r.session), pickSig(r.id), runSig(r), planSig(r)];
    const cards = (rows) => {
      for (const g of Model.fold(rows)) {
        if (g.steps) add(g.key, [g.steps, s.open.has(g.key), g.steps.map((r) => [s.open.has(r.id), !!s.steps.get(r.id)]), today, !!s.session], () => steps(g));
        else add(g.key, [sig(g.row), folds(g.row)], () => folds(g.row) ? folded(g.row) : card(g.row));
      }
    };
    if (s.find) {
      add('found', [s.rows.length, s.more, s.session], () => h('div', { class: 'section found' }, h('h2', null, s.rows.length ? (s.more ? 'The newest ' : '') + Model.count(s.rows.length, 'message') : 'No message matches that'),
        h('span', null, x ? 'in ' + x.name : ''), x && act('findall', 'Search all sessions')));
      for (const r of s.rows) add(r.id, sig(r), () => r.kind === 'ran' ? steps({ key: r.id, steps: [r], found: true }) : card(r));
      return out;
    }
    if (s.more) add('earlier', [s.limit], () => h('p', { class: 'empty' }, act('earlier', 'Show earlier messages')));
    // The line stays where it was when you came, whatever you've read since.
    // It moves on when something comes while you're away and nothing else was unread.
    const first = s.rows.find((r) => unread(r) && !s.unread.has(r.id))?.id;
    if (!s.loading && answered() && (!s.fresh || (first && !s.hadNew && !document.hasFocus()))) s.fresh = first || 'none';
    s.hadNew = !!first;
    const i = s.rows.findIndex((r) => r.id === s.fresh), forYou = s.view === 'you', some = s.rows.some(unread);
    let last = '';
    const part = (rows) => {
      let run = [];
      for (const r of rows) {
        const d = when(r.back || r.at).replace(/ ?\d+:\d\d.*$/, '') || 'Today';
        if (d !== last) { cards(run); run = []; if (!forYou) add('day-' + d, [d], () => h('p', { class: 'day' }, d)); last = d; }
        run.push(r);
      }
      cards(run);
    };
    part(i < 0 ? s.rows : s.rows.slice(0, i));
    if (i >= 0) {
      add('divider', [some, forYou && !i], () => h('div', { class: 'divider' + (forYou && !i ? ' first' : ''), role: 'separator' }, h('span', null, 'New'), some && act('allread', 'Mark all as read')));
      part(s.rows.slice(i));
    }
    const wait = s.rows.length > 0 || s.pinned.some((r) => r.shelf === 'waiting'), none = !s.sessions.length;
    if (!s.rows.length && (s.loading || none || !forYou)) add('empty', [s.loading, none], () => h('p', { class: 'empty' }, s.loading ? 'Reading your chats…' : inApp || key ? "Nothing here yet. What Claude tells you, asks you or wants you to run shows up here." : 'Closed.'));
    else if (forYou && !some) add('caught', [wait, !!x], () => h('div', { class: 'caught' }, h('p', null, icon('check'), x ? 'Nothing new in this session.' : wait ? 'Nothing else is new.' : "You're all caught up."), act('whole', x ? 'Show the whole chat' : 'Show earlier messages', null, 'plain')));
    return out;
  }

  // ── Pinned: what waits for you, from every session, whatever you scroll or look at ──

  // Once a card is gone, the next one opens in its place: a click meant for the first one mustn't send anything there.
  // So a button that sends counts once it has been where it is, saying what it says, for a moment.
  const SENDS = ['run', 'quick', 'planyes', 'answer'];
  let arrangement = '', arrangedAt = -1000;
  function arranged() {
    const top = pins.getBoundingClientRect().top - pins.scrollTop;
    const now = JSON.stringify([Math.round(top + pins.scrollTop), [...pins.querySelectorAll('[data-act]')].filter((b) => SENDS.includes(b.dataset.act)).map((b) => { const r = b.getBoundingClientRect(); return [idOf(b), b.textContent, Math.round(r.left), Math.round(r.top - top)]; })]);
    if (now !== arrangement) { arrangement = now; arrangedAt = performance.now(); }
  }
  // And the second click of two isn't meant for the line that has just moved up.
  const tooSoon = (b, ev) => ev.detail > 1 && b.dataset.act === 'read' && pins.contains(b) || SENDS.includes(b.dataset.act) && ev.detail > 0 && (ev.detail > 1 || pins.contains(b) && performance.now() - arrangedAt < 600);   // 0: from the keyboard

  function drawPins() {
    const here = (r) => r.session === s.session, all = s.pinned.filter((r) => r.shelf === 'waiting'), rows = [...all.filter(here), ...all.filter((r) => !here(r))];
    pins.hidden = !rows.length;
    if (!rows.length) { put(pins, []); arranged(); return; }
    const folded = s.reading ?? s.folded, open = folded ? null : rows.some((r) => r.id === s.pin) ? s.pin : s.pin === 'none' || rows[0].commands || (s.session && !here(rows[0])) ? null : rows[0].id, nodes = [];   // a command is a line with its button; in a session, another one's stay a line each
    nodes.push({ key: 'title', sig: JSON.stringify([rows.length, folded]), make: () => h('div', { class: 'pintitle' }, h('h2', null, 'Waiting for you'), h('span', { class: 'count waits' }, String(rows.length)),
      tool('foldpins', folded ? 'unfold' : 'fold', folded ? 'Show what waits for you' : 'Fold it', { 'aria-expanded': String(!folded) })) });
    if (!folded) for (const r of rows) nodes.push({ key: r.id, sig: JSON.stringify([r, r.id === open, day(), canGo(r.session), canType(r.session), pickSig(r.id), runSig(r), planSig(r), here(r)]), make: () => pinned(r, r.id === open) });
    paint(pins, nodes);
    wholeOnly(); arranged();
  }
  /// Nothing is run that you can't read: a line that's cut off opens first.
  const cutOff = (pin) => { const w = pin && !pin.classList.contains('open') && pin.querySelector('.what'); return !!w && (w.scrollWidth > w.clientWidth || w.scrollHeight > w.clientHeight + 1); };
  function wholeOnly() { for (const b of pins.querySelectorAll('.pin:not(.open) [data-act=run]')) b.textContent = cutOff(b.closest('.pin')) ? 'Open' : 'Run'; }
  function pinned(r, open) {
    const [label, tone] = Model.kind(r), only = r.commands?.length === 1 && !r.commands[0].why && canType(r.session) ? r.commands[0] : null;
    const line = r.kind === 'question' ? r.questions[0]?.text : r.kind === 'plan' ? Markdown.snippet(r.text, 160) : r.commands[0].run + (r.commands.length > 1 ? ' and ' + Model.count(r.commands.length - 1, 'more', 'more') : '');
    const e = h('article', { class: 'pin' + (open ? ' open' : ''), tabindex: -1, 'data-pin': r.id, 'aria-label': label + ', ' + r.name },
      h('div', { class: 'pinline' }, act('pin', [h('span', { class: 'kind ' + tone }, label), h('span', { class: 'from' }, r.name), h('span', { class: 'what' + (r.commands ? ' mono' : '') }, open ? '' : line)], { 'aria-expanded': String(open) }, 'pinopen'),
        open ? h('time', null, when(r.at)) : h('span', { class: 'end' }, h('time', null, when(r.at)), h('span', { class: 'acts' }, tool('read', 'check', 'Mark as read'))), !open && only ? runButton(r, only, true) : null,
        open ? h('span', { class: 'acts' }, act('show', 'Show in chat', { 'data-session': r.session, 'data-to': r.id }, 'plain'), act('later', 'Later', null, 'plain'), act('read', 'Mark as read', null, 'plain')) : null));
    if (!open) return e;
    if (r.kind === 'question') e.append(...questions(r));
    else if (r.kind === 'plan') { const b = h('div', { class: 'body' }); b.innerHTML = Markdown.parse(r.text).html; e.append(b, ...decide(r)); }
    else e.append(askedFor(r));
    return e;
  }
  /// Of a message with commands, only what's said about them.
  function askedFor(r) {
    const all = h('div', { class: 'body' }), out = h('div', { class: 'body' }); all.innerHTML = Markdown.parse(r.text).html;
    withCommands(all, r, true);
    const taken = new Set();
    for (const c of all.querySelectorAll('.command')) {
      const block = c.closest('li, p') || c, before = block === c && c.previousElementSibling?.tagName === 'P' ? c.previousElementSibling : null;
      if (taken.has(block)) continue;
      taken.add(block);
      if (before && !taken.has(before)) { taken.add(before); out.append(before); }
      out.append(block.tagName === 'LI' ? h('div', { class: 'step1' }, [...block.childNodes]) : block);
    }
    return out;
  }

  // ── Commands you can run from here ──

  const runKey = (r, c) => r.id + ' ' + c.run;
  const started = (r, c) => s.running.find((x) => x.id === r.id && x.run === c.run);
  const runSig = (r) => (r.commands || []).map((c) => [s.runs.get(runKey(r, c)), started(r, c)]);
  /// What waits has its bright button at the top (`pinned`); in the list the same is a quiet one.
  function runButton(r, c, pinned) {
    const mine = s.runs.get(runKey(r, c)), on = started(r, c);
    if (on || mine === 'typing') return h('span', { class: 'busy' }, on ? on.queued ? 'Runs when Claude is done' : 'Running…' : 'Starting…');
    return act('run', c.finished ? 'Run again' : 'Run', { 'data-run': c.run, title: 'Runs it in the session. Claude sees the output.' }, c.finished || !pinned ? 'plain' : 'main');
  }
  function command(r, c, pinned) {
    const mine = s.runs.get(runKey(r, c)), can = canType(r.session) && !c.why;
    const note = mine && mine !== 'typing' ? mine : c.why || (canType(r.session) ? '' : canGo(r.session) ? 'Ephedrine can only run it in cmux. Copy it and paste it into the session.' : '');
    return h('div', { class: 'command' }, h('pre', null, c.run), h('div', { class: 'runs' }, can ? runButton(r, c, pinned) : null, c.hidden ? null : act('copyrun', 'Copy', { 'data-run': c.run }, can || !pinned ? 'plain' : 'main'),
      c.ran && c.finished && !started(r, c) ? h('span', { class: 'ran' }, icon('check'), 'Ran ' + when(c.ran)) : null, note ? h('span', { class: 'extra', role: 'status' }, note) : null),
    c.finished && !started(r, c) ? printed(c) : null);
  }
  const printed = (c) => c.output ? h('pre', { class: 'out' }, c.output + (c.cut ? '\n… (the rest is in the session)' : '')) : h('pre', { class: 'out extra' }, 'It printed nothing');
  /// Every command in a message gets its buttons, where it stands. Which ones there are is the app's word, not the page's.
  function withCommands(body, r, pinned) {
    const left = [...(r.commands || [])];
    for (const e of [...body.querySelectorAll('.code pre, code')]) {
      const i = left.findIndex((c) => c.shown === e.textContent);
      if (i >= 0) (e.closest('.code') || e).replaceWith(command(r, left.splice(i, 1)[0], pinned));
    }
    for (const c of left) body.append(command(r, c, pinned));
  }
  /// The files a message names become something to click.
  function withFiles(body, r) {
    const apart = 'pre, a, button, .command', free = (e) => !e.closest(apart);
    (r.named || []).forEach((f, n) => {
      const link = (kid) => h('a', { role: 'button', tabindex: 0, class: 'named', 'data-act': 'look', 'data-n': n, title: 'Read ' + f.path }, kid);
      for (const e of [...body.querySelectorAll('code, .path[title]')]) if (free(e) && (e.title || e.textContent) === f.shown) { const a = link(); e.replaceWith(a); a.append(e); }
      const walk = document.createTreeWalker(body, NodeFilter.SHOW_TEXT), hits = [];
      while (walk.nextNode()) { const t = walk.currentNode; if (t.data.includes(f.shown) && free(t.parentElement) && !t.parentElement.closest('code, .path')) hits.push(t); }
      for (let t of hits) for (let i = t.data.indexOf(f.shown); i >= 0; i = t.data.indexOf(f.shown, i)) {
        if (/[\w/~.-]$/.test(t.data.slice(0, i)) || /^(?:[\w/-]|\.\w)/.test(t.data.slice(i + f.shown.length))) { i += f.shown.length; continue; }   // a part of something longer
        const own = t.splitText(i), rest = own.splitText(f.shown.length), a = link();
        own.replaceWith(a); a.append(own); t = rest; i = 0;
      }
    });
  }
  const reader = Reader({ h, act, tool, ask, when, now, diff, linesOf,
    shown(on, was) {
      $('reader').hidden = !on; covered();
      if (on) from = document.activeElement === document.body ? null : document.activeElement; else (from?.isConnected && !from.closest('[inert]') ? from : shelf.isOpen() ? shelf.element : byId(was.r.id) || main).focus({ preventScroll: true });
    } });
  let from = null;   // what had the keys when you opened a file: a button that's clicked doesn't get them in WebKit
  const shelf = Shelf({ h, act, icon, ask, when, now, diff, linesOf, put, reader, toast, copy, covered(gone) { covered(); drawBar(); if (gone) main.focus({ preventScroll: true }); } });
  /// Something lies over the messages: they don't take keys, and what waits is one line meanwhile.
  function covered() {
    const on = !$('reader').hidden || shelf.isOpen();
    main.inert = on; shelf.element.inert = !$('reader').hidden; $('words').hidden = true;
    if (on !== (s.reading !== null)) { s.reading = on ? true : null; draw(); }
  }
  function tab(name) { if (!s.session) return toast('Choose a session first'); reader.close(); name ? shelf.show(s.session, name, s.stamp) : shelf.close(); }
  function look(b) { const r = row(cardOf(b)), changed = b.dataset.changed !== undefined, n = +b.dataset.n, f = (changed ? r.files : r.named)[n]; reader.open(r, n, changed, f.path.split('/').pop()); }
  async function fileDo(how) { try { const d = await ask(how, reader.what()); if (d.problem) { notice('problem', null); toast(d.problem); } } catch (e) { toast("That didn't work: " + e.message); } }

  async function run(b) {
    if (cutOff(b.closest('.pin'))) { s.pin = cardOf(b); draw(); pins.querySelector('.pin.open [data-act=run]')?.focus(); return; }
    const id = cardOf(b), r = row(id), c = r?.commands?.find((x) => x.run === b.dataset.run);
    if (!c || s.runs.get(runKey(r, c)) === 'typing' || started(r, c)) return;
    const k = runKey(r, c), key = newKey();
    s.runs.set(k, 'typing'); draw();
    const go = () => ask('run', { session: r.session, id, run: c.run, key });
    let d;
    // No answer: asked once more with the same key, which never runs it twice.
    try { d = await go().catch(go); } catch (e) { d = { state: 'unsure', why: 'It may not have run (' + e.message + '). Look in the session.' }; }
    if (d.state === 'taken' || d.state === 'queued') s.runs.delete(k); else s.runs.set(k, d.why || 'It may not have run. Look in the session.');
    await load(); draw();
  }
  /// Says so when a command from here has ended: its card may be out of sight by then.
  let were = [];
  function ended() {
    for (const w of were) if (!s.running.some((x) => x.id === w.id && x.run === w.run)) toast('It ran. Claude has the output.', () => { s.jump = w.id; go({ view: 'all', session: w.session, find: '' }); }, 'Show');
    were = s.running;
  }

  const sessionOf = (id) => s.sessions.find((x) => x.id === id), canGo = (id) => !!sessionOf(id)?.canGo, canType = (id) => !!sessionOf(id)?.canType;
  const pickSig = (id) => { const p = s.picks.get(id); return p ? [p.a.map((x) => x.chosen), p.says, p.busy] : 0; };   // not your own words: a redraw while you type would be felt
  const diffsOf = (r) => (r.files || []).map((f) => !!s.diffs.get(r.id + ' ' + f.path) && s.open.has(r.id + ' ' + f.path));
  /// In a session, what you've seen on the way there is one line.
  function folds(r) {
    if (s.open.has(r.id) || s.find) return false;
    if (r.shelf === 'waiting' && (r.kind === 'question' || r.kind === 'plan')) return true;   // it's pinned, whole
    if (!inOrder()) return false;
    if (s.shut.has(r.id)) return true;
    if (!['note', 'recap', 'report', 'edited'].includes(r.kind) || r.command || r.isNew) return false;
    return s.rows.indexOf(r) < s.rows.length - 20;
  }

  const reportsOf = (x) => (x.agents || []).filter((a) => !a.working && a.report);
  /// The session you're in, always in view.
  function drawBar() {
    const x = s.session && sessionOf(s.session), bar = $('bar');
    bar.hidden = !x;
    if (!x) return;
    const acts = x.canGo ? act('go', 'Go to session', { 'data-session': x.id }, 'plain') : x.resume ? act('resume', 'Closed. Copy the command that opens it again', { 'data-session': x.id }, 'plain') : null;
    const agents = (x.agents || []).filter((a) => a.working), some = agents.slice(0, 4), told = reportsOf(x).length;
    const sig = JSON.stringify([x.name, x.folder, x.state, x.doing, x.canGo, x.resume, x.unreadable, agents.length, some, told, shelf.tab()]);
    if (bar.dataset.sig === sig) return;
    bar.dataset.sig = sig;
    bar.replaceChildren(h('div', { class: 'row' }, h('h2', null, x.name), h('span', { class: 'now' }, x.state === 'needs' ? 'Waiting for you' : x.state === 'working' ? x.doing || 'Working' : ''), h('span', { class: 'folder' }, x.folder), told ? act('reports', Model.count(told, 'report'), { 'aria-haspopup': 'true', title: 'What its subagents reported' }, 'plain') : null,
      h('div', { class: 'views', role: 'group', 'aria-label': 'What to show of this session' }, [[null, 'Messages'], ['files', 'Files'], ['changes', 'Changes']].map(([t, name]) => act('tab', name, { 'data-tab': t || '', 'aria-pressed': String(shelf.tab() === t) }, 'view'))), acts),
      ...(agents.length ? [h('ul', null, some.map((a) => h('li', null, h('b', null, a.name), ' ', a.doing || 'working')), agents.length > 4 ? h('li', null, 'and ' + (agents.length - 4) + ' more') : null)] : []),
      ...(x.unreadable ? [h('p', null, Model.count(x.unreadable, 'line') + " of this chat couldn't be read, so something may be missing here.")] : []));
  }

  function head(r) {
    const [label, tone] = Model.kind(r), here = s.session === r.session && !s.find, place = here ? '' : r.name, mine = r.kind === 'you', way = r.shelf === 'way';
    return h('div', { class: 'top' }, r.isNew && !r.seen ? h('span', { class: 'dot', role: 'img', 'aria-label': 'New' }) : null, h('span', { class: 'kind ' + (tone !== 'wait' || r.shelf === 'waiting' ? tone : '') }, mine && r.code ? 'You ran' : label), r.who ? h('span', null, r.who) : null,
      place ? act('show', place, { 'data-session': r.session, 'data-to': r.id, title: 'Show it in its session' }, 'place') : null,
      h('time', { title: new Date(r.at * 1000).toLocaleString() }, r.until ? 'Comes back ' + when(r.until) : when(r.at)),
      h('span', { class: 'acts' }, canReply(r) ? act('reply', 'Reply', null, 'plain') : null, way ? null : r.shelf === 'later' ? act('unread', 'Bring it back', null, 'plain') : r.isNew || r.shelf === 'waiting' ? act('read', 'Mark as read', null, 'plain') : null,
        tool('copy', 'copy', 'Copy the message'), tool('menu', 'more', 'More', { 'aria-haspopup': 'true' })));
  }

  function card(r) {
    const quiet = r.shelf === 'way', open = s.open.has(r.id) || r.command || r.kind === 'question' || s.find;
    const e = h('article', { class: [r.shelf, quiet ? 'quiet' : '', r.kind === 'you' ? 'you' : ''].join(' ').trim(), tabindex: -1, 'data-id': r.id, 'aria-label': Model.kind(r)[0] + ', ' + r.name, 'data-long': !open }, head(r));
    const body = h('div', { class: 'body' });
    if (r.kind === 'you' && r.code) body.append(h('div', { class: 'command' }, h('pre', null, r.code), r.settled ? printed(r) : null));
    else if (r.kind === 'you') body.append(h('p', { class: 'typed' }, r.text));
    else if (r.kind === 'edited') body.append(h('p', null, Model.filesLine(r.files || [])), ...(r.files || []).map((f) => file(r, f)));
    else if (r.kind !== 'question') { body.innerHTML = Markdown.parse(r.text).html; withCommands(body, r); withFiles(body, r); }
    if (body.childNodes.length) e.append(body);
    if (r.kind === 'question') e.append(...questions(r));
    if (r.pictures) e.append(h('p', { class: 'extra' }, Model.count(r.pictures, 'picture')));
    if (r.kind === 'plan' && r.shelf === 'waiting') e.append(...decide(r));
    if (s.open.has(r.id) && r.kind !== 'question' && !r.command) e.append(act('open', 'Show less'));
    const words = !canType(r.session) ? [] : r.stopped ? ['Continue'] : r.last && sessionOf(r.session)?.state !== 'working' ? Model.expected(r.text) : [], busy = s.quick.get(r.id);
    if (words.length) e.append(h('div', { class: 'quick' }, words.map((w) => act('quick', busy === w ? 'Sending…' : w, { 'data-words': w, disabled: !!busy, title: 'Sends “' + w + '” to the session' }, 'chip'))));
    return e;
  }
  const inSession = (r, what) => canGo(r.session) ? act('go', what, { 'data-session': r.session }, 'main') : h('p', { class: 'extra' }, 'Its session is closed.');

  // ── A plan: yes in Claude Code's own words, or back with your comments ──

  const plans = new Map();   // by its message: what the session offers for it, once that's been looked up
  const undecided = (r) => r?.kind === 'plan' && r.shelf === 'waiting' && r.mark && canType(r.session);
  /// Looked up before a card is drawn: what it got from this is part of whether it's drawn again.
  const planSig = (r) => { if (!undecided(r)) return 0; const p = lookPlan(r); return [p.options, p.why, p.says, p.busy]; };
  function lookPlan(r) { const had = plans.get(r.id); return had?.mark === r.mark && (had.asking || had.options || had.why) ? had : askPlan(r); }
  function askPlan(r) {
    const had = plans.get(r.id), p = { mark: r.mark, asking: true, says: had?.says, why: had?.mark === r.mark ? had.why : '', tries: (had?.tries || 0) + 1 };
    plans.set(r.id, p);
    ask('planlook', { session: r.session, id: r.id }).then((d) => { p.options = d.options; p.why = d.why; }, (e) => { p.why = e.message; }).finally(() => {
      p.asking = false;
      if (plans.get(r.id) !== p) return;
      // The chat can know of a plan a moment before the session shows it.
      const again = () => { const x = row(r.id); if (plans.get(r.id) !== p || !undecided(x)) return; if (document.hidden) setTimeout(again, 15000); else { askPlan(x); draw(); } };
      if (!p.options) setTimeout(again, p.tries < 4 ? 1500 : 15000);
      draw();
    });
    return p;
  }
  /// The plan a reply to this session would answer.
  const planOf = (session) => { const r = s.pinned.find((x) => x.session === session && undecided(x)); return r && lookPlan(r).options ? r : null; };
  function decide(r) {
    const there = inSession(r, 'Decide in the session');
    if (!undecided(r)) return [there];
    const p = lookPlan(r);
    if (!p.options) return p.why ? [there, h('p', { class: 'extra', role: 'status' }, p.why)] : [h('p', { class: 'extra', role: 'status' }, 'Asking the session what it offers…')];
    return [h('div', { class: 'quick decide' }, p.options.map((o, n) => act('planyes', p.busy === o ? 'Sending…' : o, { 'data-yes': o, disabled: !!p.busy }, n ? 'chip' : 'main')), act('planback', 'Send it back…', { disabled: !!p.busy, title: 'With what should change' }, 'plain')),
      ...(p.says ? [h('p', { class: 'extra', role: 'status' }, p.says)] : [])];
  }
  async function planYes(id, yes) {
    const r = row(id), p = plans.get(id);
    if (!r || !p?.options || p.busy) return;
    if (p.yes !== yes) { p.yes = yes; p.key = newKey(); }
    p.busy = yes; p.says = ''; draw();
    try {
      const d = await ask('plan', { session: r.session, id, mark: p.mark, yes, key: p.key });
      p.yes = null;
      if (d.state === 'taken') toast('Approved'); else { p.says = d.why || 'It may not have gone. Look in the session.'; p.options = null; }   // asked again: it may offer something else now
    } catch (e) { p.says = 'It may not have gone (' + e.message + '). Click again, and it still goes only once.'; }
    p.busy = null; draw();
    return load();
  }
  function questions(r) {
    if (r.shelf !== 'done' && !r.settled && canType(r.session) && r.questions.every((q) => q.answer === undefined && q.options.length)) return askCard(r);
    return [...r.questions.map((q) => {
      const answers = q.answer === undefined ? [] : q.many ? q.answer.split(', ') : [q.answer], own = q.answer !== undefined && !q.options.some((o) => answers.includes(o.label));
      return h('div', { class: 'ask' }, h('p', null, q.text, ' ', q.many ? h('small', null, 'Several can be chosen') : null),
        q.options.map((o) => h('div', { class: 'option' + (answers.includes(o.label) ? ' taken' : '') }, h('b', null, o.label), ' ', h('span', null, o.why))), own ? h('div', { class: 'option taken' }, q.answer) : null);
    }), ...(r.shelf === 'waiting' ? [inSession(r, 'Answer in the session')] : [])];
  }

  /// A question you can answer here.
  function askCard(r) {
    const p = picksOf(r), one = r.questions.length === 1;
    return [...r.questions.map((q, i) => h('div', { class: 'ask' }, h('p', null, q.text, ' ', q.many ? h('small', null, 'Several can be chosen') : null),
      q.options.map((o, k) => h('button', { type: 'button', class: 'option', 'data-act': 'pick', 'data-q': i, 'data-o': k, 'aria-pressed': String(p.a[i].chosen.includes(k)), disabled: p.busy }, h('b', null, o.label), ' ', h('span', null, o.why))),
      q.many ? null : h('input', { type: 'text', 'data-own': i, value: p.a[i].own, placeholder: 'Or in your own words…', 'aria-label': 'Your own answer to: ' + q.text, autocomplete: 'off', disabled: p.busy }))),
    h('div', null, act('answer', p.busy ? 'Answering…' : one ? 'Send answer' : 'Send answers', { disabled: p.busy || !Model.answered(r.questions, p.a) }, 'main'), p.says ? h('span', { class: 'extra', role: 'status' }, p.says) : null)];
  }
  function picksOf(r) {
    if (!s.picks.has(r.id)) s.picks.set(r.id, { a: r.questions.map(() => ({ chosen: [], own: '' })), says: '', busy: false });
    return s.picks.get(r.id);
  }

  const folded = (r) => h('article', { class: 'fold quiet', tabindex: -1, 'data-id': r.id }, h('button', { type: 'button', class: 'foldline', 'data-act': 'open' }, h('span', { class: 'kind ' + Model.kind(r)[1] }, Model.kind(r)[0]),
    r.isNew ? h('span', { class: 'dot', role: 'img', 'aria-label': 'New' }) : null, h('span', { class: 'what' }, r.kind === 'edited' ? Model.filesLine(r.files || []) : r.kind === 'question' ? r.questions[0]?.text : Markdown.snippet(r.text, 160)), h('span', null, Model.clock(Model.parts(r.at), ampm))));

  const code = (lang, text, more) => h('div', { class: 'code' }, h('div', { class: 'lang' }, lang, act('copycode', 'Copy')), h('pre', null, text), more);
  function steps(g) {
    const open = g.found || s.open.has(g.key), bad = g.steps.filter((r) => r.failed).length, newest = g.steps.reduce((a, b) => b.at > a.at ? b : a);
    const e = h('div', { class: 'steps', 'data-key': g.key });
    if (!g.found) e.append(h('button', { type: 'button', 'data-act': 'group', 'data-key': g.key, 'aria-expanded': String(open) }, (s.session ? '' : newest.name + ': ran ') + (s.session ? 'Ran ' : '') + Model.count(g.steps.length, 'command') + (bad ? ', ' + bad + ' failed' : '') + ': ' + Model.stepName(newest)));
    if (open) for (const r of g.steps) {
      const on = s.open.has(r.id), d = s.steps.get(r.id);
      const x = h('article', { class: 'step quiet', tabindex: -1, 'data-id': r.id }, h('button', { type: 'button', 'data-act': 'step', 'aria-expanded': String(on), title: r.code || '' }, Model.stepName(r), r.failed ? h('span', { class: 'fail' }, ' failed') : null, r.background ? ' (in the background)' : null,
        g.found ? h('span', { class: 'extra' }, ' ' + r.name + ', ' + when(r.at)) : null));
      if (r.found && !on) x.append(h('p', { class: 'mono extra' }, r.found));
      if (on) x.append(d ? d.error ? h('p', { class: 'extra' }, d.error) : code('bash', d.code || r.code || '', d.output ? h('pre', { class: 'out' }, d.output + (d.cut ? '\n… (the rest is only in the transcript)' : '')) : h('pre', { class: 'out extra' }, 'No output')) : h('p', { class: 'extra' }, 'Reading…'),
        g.found && act('show', 'Show it in the session', { 'data-session': r.session, 'data-to': r.id }));
      e.append(x);
    }
    return e;
  }

  function file(r, f) {
    const key = r.id + ' ' + f.path, on = s.open.has(key), d = s.diffs.get(key), name = f.path.split('/').pop();
    const e = h('div', { class: 'file' }, h('div', { class: 'fileline' }, h('button', { type: 'button', 'data-act': 'file', 'data-path': f.path, 'aria-expanded': String(on), title: f.path }, h('span', { class: 'path' }, name), ' ', f.created ? 'new ' : f.deleted ? 'deleted ' : '',
      h('span', { class: 'plus' }, '+' + f.added), ' ', h('span', { class: 'minus' }, '−' + f.removed)), act('look', 'Read', { 'data-n': r.files.indexOf(f), 'data-changed': '', 'aria-label': 'Read ' + name }, 'plain')));
    if (on) e.append(!d ? h('p', { class: 'extra' }, 'Reading…') : !d.length ? h('p', { class: 'extra' }, "What changed isn't in the transcript.") : diff(d));
    return e;
  }
  /// Lines with their numbers; what's new in a line stands out. The signs aren't in the text, so what you choose is the code itself.
  function diff(hunks, side) {
    const line = (r) => !r ? h('div', { class: 'none' }) : h(r.t === 'p' ? 'ins' : r.t === 'm' ? 'del' : 'div', { class: 'l', 'data-n': r.t === 'm' ? null : r.n, 'data-show': r.t === 'm' || r.left ? r.o : r.n }, r.mark ? [r.text.slice(0, r.mark[0]), h('mark', null, r.text.slice(...r.mark)), r.text.slice(r.mark[1])] : r.text || ' ');
    const rows = (k) => { const all = Model.diffRows(k); return side ? Model.sideRows(all).map(([a, b]) => h('div', { class: 'pair' }, line(a && a === b ? { ...a, left: true } : a), line(b))) : all.map(line); };
    return h('div', { class: 'code' }, h('div', { class: 'diff mono' + (side ? ' side' : '') }, hunks.map((k, n) => [n ? h('div', { class: 'gap' }, '…') : null, rows(k), k.more ? h('div', { class: 'gap' }, '… and ' + Model.count(k.more, 'more line')) : null])));
  }
  /// Which lines chosen words are on. Up to the start of a line is without that line; a line that's gone has no number now.
  function linesOf(range) {
    const n = (x) => { const e = (x.nodeType === 1 ? x : x.parentElement).closest('[data-n]'); return e ? +e.dataset.n : null; }, line = n(range.startContainer), to = n(range.endContainer);
    return line ? { line, to: to && to > line && range.endOffset === 0 ? to - 1 : Math.max(to || line, line) } : {};
  }

  /// Marks what was searched for, where the browser can.
  function light() {
    if (!window.Highlight || !CSS.highlights) return;
    CSS.highlights.delete('found');
    const terms = Model.terms(s.find);
    if (!terms.length) return;
    const ranges = [], walk = document.createTreeWalker(list, NodeFilter.SHOW_TEXT);
    while (walk.nextNode() && ranges.length < 2000) {
      const n = walk.currentNode, t = n.data.toLowerCase();
      if (n.parentElement.closest('.section, .acts')) continue;
      for (const w of terms) for (let i = t.indexOf(w); i >= 0 && t.length === n.data.length; i = t.indexOf(w, i + w.length)) { const g = new Range(); g.setStart(n, i); g.setEnd(n, i + w.length); ranges.push(g); }
    }
    CSS.highlights.set('found', new Highlight(...ranges));
  }

  // ── Doing ──

  const row = (id) => s.rows.find((r) => r.id === id) || s.pinned.find((r) => r.id === id), cardOf = (e) => idOf(e);
  const begun = new Set();   // those whose first lines you've had in front of you
  const chosen = () => s.picked.size ? [...s.picked] : s.at ? [s.at] : [];
  async function move(ids, to, until) {
    const can = ids.filter((id) => { const r = row(id); return r && r.shelf !== 'way' && !(to === 'done' && r.shelf === 'done' && !r.isNew); });
    if (!can.length) return;
    const off = can.every((id) => row(id).shelf === 'later');
    // Marked as unread by hand it stays so while you're here.
    for (const id of can) { to === 'back' ? s.unread.add(id) : s.unread.delete(id); s.seen.delete(id); begun.delete(id); }
    s.then = s.view === 'you' && to !== 'back' && can.includes(s.at) ? after(can) : null;
    s.picked.clear();
    try {
      const d = await ask('move', { ids: can, to, until });
      s.undo = d.was; toast(Model.undoWords(can.length, off ? 'again' : to), true);
    } catch (e) { toast("That didn't work: " + e.message); }
    return load();
  }
  /// The card that's next once these are gone, or the one before.
  function after(ids) {
    const all = [...list.querySelectorAll('article')].map((e) => e.dataset.id), i = all.indexOf(s.at), left = (id) => !ids.includes(id);
    return all.slice(i + 1).find(left) || all.slice(0, Math.max(0, i)).reverse().find(left) || null;
  }
  /// The commands among them stay pinned: they're read, not done.
  async function readAll() {
    const all = s.rows.filter(unread), ids = all.filter((r) => r.shelf === 'waiting').map((r) => r.id), rest = all.filter((r) => r.shelf === 'new').map((r) => r.id);
    letGo();
    if (ids.length) try { await ask('seen', { ids }); } catch (e) { return toast("That didn't work: " + e.message); }
    return rest.length ? move(rest, 'done') : load();
  }
  async function undo() {
    if (!s.undo) return;
    const was = s.undo; s.undo = null; $('toast').hidden = true;
    try { await ask('restore', { was }); } catch (e) { s.undo = was; toast("That didn't work: " + e.message); }
    return load();
  }
  let gone;
  function toast(text, canUndo, label) {
    const t = $('toast'); clearTimeout(gone);
    const b = canUndo && act('undo', label || 'Undo');
    if (typeof canUndo === 'function') { b.dataset.act = ''; b.onclick = () => { t.hidden = true; canUndo(); }; }
    t.replaceChildren(h('span', null, text), b || ''); t.hidden = false;
    gone = setTimeout(() => { t.hidden = true; }, 7000);
  }
  async function copy(text, what) {
    try { const d = await ask('copy', { text }); toast(d.problem || (what || 'Message') + ' copied'); } catch (e) { toast("Couldn't copy: " + e.message); }
  }
  async function toSession(id) {
    try { const d = await ask('go', { session: id }); if (d.problem) { notice('problem', null); toast(d.problem); } } catch (e) { toast("Couldn't go there: " + e.message); }
  }
  const words = (r) => r.kind === 'ran' ? r.code || r.text : [r.text, ...(r.questions || []).map((q) => [q.text, ...q.options.map((o) => '- ' + o.label + (o.why ? ': ' + o.why : ''))].join('\n')), ...(r.files || []).map((f) => f.path + ' +' + f.added + ' -' + f.removed)].filter(Boolean).join('\n\n');
  function flip(key) { s.open.has(key) ? s.open.delete(key) : s.open.add(key); }

  async function openStep(id) {
    flip(id); draw();
    const r = row(id);
    if (!s.open.has(id) || s.steps.get(id)?.code) return;
    try { s.steps.set(id, await ask('step', { session: r.session, id })); } catch (e) { s.steps.set(id, { error: e.message }); }
    draw();
  }
  async function openFile(id, path) {
    const key = id + ' ' + path, r = row(id), f = r.files.find((x) => x.path === path);
    flip(key); draw();
    if (!s.open.has(key) || s.diffs.has(key)) return;
    try { s.diffs.set(key, (await ask('changes', { session: r.session, agent: r.agent, path, lines: f.lines })).hunks); } catch (e) { toast("Couldn't read the changes: " + e.message); }
    draw();
  }
  function openCard(id) {
    const r = row(id);
    if (!r) return;
    if (r.kind === 'ran') return openStep(id);
    const e = byId(id), folded = e?.classList.contains('fold');
    if (folded) { s.open.add(id); s.shut.delete(id); } else if (s.open.has(id)) { s.open.delete(id); if (inOrder()) s.shut.add(id); } else s.open.add(id);
    draw();
  }

  // ── Replying ──

  const SAID = ['note', 'answer', 'report', 'error', 'plan', 'edited'];
  const canReply = (r) => SAID.includes(r.kind) && !!(canGo(r.session) || canType(r.session));
  const newKey = () => Array.from(crypto.getRandomValues(new Uint8Array(12)), (b) => b.toString(16).padStart(2, '0')).join('');
  const draftOf = (id) => { if (!s.drafts.has(id)) s.drafts.set(id, { text: '', quotes: [] }); return s.drafts.get(id); };
  const box = $('reply'), says = new Map();   // per session: what became of the last send
  let docked = null, saving, sendingTo = null;
  const target = () => s.to || (s.session && !s.find && sessionOf(s.session)?.canType && !s.shutDock ? s.session : null);

  /// The box below: for the session you're in, or the one of the message you reply to.
  function dock() {
    const id = target(), x = id && sessionOf(id), d = id && x ? draftOf(id) : null;
    $('dock').hidden = !d;
    const other = docked !== (d ? id : null);
    if (!d) { docked = null; if (other) drawSessions(); return; }
    if (other || box.value !== d.text) { box.value = d.text; docked = id; grow(); }
    if (other) drawSessions();   // a draft is in the list, or in the box
    const plan = planOf(id);
    $('dock-to').replaceChildren('To ', h('b', null, x.name), plan ? ': the plan goes back with this' : x.state === 'working' ? ', which is working' : x.state === 'needs' ? ', which is waiting for you' : '');
    box.placeholder = plan ? 'What should change in the plan…' : d.quotes.length ? 'Your reply…' : 'Reply to ' + x.name + '…';
    const list = d.quotes.map((q, i) => h('li', null, q.file ? h('span', { class: 'path', title: q.file }, q.file.split('/').pop() + (q.line ? ':' + q.line : '')) : null, h('q', null, Markdown.snippet(q.words, 160)), h('b', null, q.note || ''), tool('unquote', 'close', 'Take this out', { 'data-n': i })));
    if ($('dock-quotes').dataset.sig !== JSON.stringify([id, d.quotes])) { $('dock-quotes').replaceChildren(...list); $('dock-quotes').dataset.sig = JSON.stringify([id, d.quotes]); }
    const busy = sendingTo === id, w = says.get(id);
    box.disabled = busy;
    $('dock-send').textContent = busy ? 'Sending…' : plan ? 'Send back' : x.canType ? 'Send' : 'Copy and go there';
    $('dock-send').disabled = busy || !(d.text.trim() || d.quotes.some((q) => q.note));
    $('dock-drop').hidden = busy || !(d.text || d.quotes.length);
    $('dock-says').textContent = busy ? '' : w ? w.text : x.canType ? '' : 'Ephedrine can only type into cmux. It copies your reply, and you paste it there.';
    $('dock-says').className = w && !w.ok ? 'bad' : ''; $('dock-says').hidden = !$('dock-says').textContent;
  }
  function grow() { box.style.height = 'auto'; box.style.height = Math.min(box.scrollHeight + 2, innerHeight * 0.4) + 'px'; }
  function saveDraft(id, soon) {
    clearTimeout(saving);
    const go = async () => { saving = null; const text = Model.writeDraft(draftOf(id)); s.saves++; try { await ask('draft', { id, text }); s.saved.set(id, text); s.saves++; } catch (e) { says.set(id, { ok: false, text: "This isn't saved yet: " + e.message }); dock(); } };
    if (soon) saving = setTimeout(go, 500); else return go();
  }
  box.addEventListener('input', () => { const id = target(); if (!id) return; draftOf(id).text = box.value; says.delete(id); grow(); dock(); saveDraft(id, true); });
  function reply(r, quote) {
    if (!r) { if (s.session) { s.shutDock = false; dock(); box.focus(); } return; }
    if (!canReply(r)) return toast(r.kind === 'question' ? 'Answer this one on its card.' : 'You can reply to what Claude said, while its session is open.');
    const d = draftOf(r.session), q = quote || { words: r.kind === 'edited' ? Model.filesLine(r.files || []) : r.text, chosen: false };
    if (!d.quotes.some((x) => x.id === r.id && x.words === q.words && x.note === q.note && x.file === q.file && x.line === q.line)) d.quotes.push({ id: r.id, time: when(r.at), who: r.agent ? r.who || 'subagent' : undefined, plan: r.kind === 'plan' || undefined, ...q });
    s.to = r.session; s.shutDock = false; says.delete(r.session); saveDraft(r.session, true); dock();
    if (!quote) box.focus();
  }
  const sends = new Map();   // the same words again are the same send, until something is known of it
  async function sendReply() {
    const id = target(), x = id && sessionOf(id);
    if (!x || sendingTo || $('dock-send').disabled) return;
    const d = draftOf(id), plan = planOf(id), body = { session: id, text: d.text, quotes: d.quotes, ...(plan ? { plan: plan.id, mark: plans.get(plan.id).mark } : {}) }, sig = JSON.stringify(body);
    if (!x.canType) {
      try { const r = await ask('reply', { ...body, copy: true }); await copy(r.text, 'Your reply is'); if (x.canGo) await toSession(id); } catch (e) { toast("That didn't work: " + e.message); }
      return;
    }
    if (sends.get(id)?.sig !== sig) sends.set(id, { sig, key: newKey() });
    clearTimeout(saving); saving = null;
    sendingTo = id; says.delete(id); s.saves++; dock();
    let w;
    try { w = Model.sentWords(await ask('reply', { ...body, key: sends.get(id).key })); sends.delete(id); } catch (e) { w = { ok: false, text: 'It may not have gone (' + e.message + '). Send again, and it still goes only once.' }; }
    sendingTo = null; says.set(id, w); s.saves++;
    if (w.ok) { s.drafts.set(id, { text: '', quotes: [] }); s.saved.set(id, ''); box.value = ''; grow(); setTimeout(() => { if (says.get(id) === w) { says.delete(id); dock(); } }, 6000); } else saveDraft(id);
    dock();
    if (target() === id) box.focus();
    return load();
  }
  $('dock').addEventListener('submit', (ev) => { ev.preventDefault(); sendReply(); });
  $('dock-close').onclick = () => { s.to = null; s.shutDock = true; dock(); main.focus(); };
  $('dock-drop').onclick = () => {
    const id = target(), was = draftOf(id);
    s.drafts.set(id, { text: '', quotes: [] }); box.value = ''; says.delete(id); grow(); dock(); saveDraft(id);
    toast('Thrown away', () => { s.drafts.set(id, was); saveDraft(id); dock(); });
  };

  async function sendAnswer(id) {
    const r = row(id), p = r && picksOf(r);
    if (!r || p.busy || !Model.answered(r.questions, p.a)) return;
    p.busy = true; p.says = ''; p.key = p.key || newKey(); draw();
    try {
      const d = await ask('answer', { session: r.session, id, answers: p.a, key: p.key });
      if (d.state === 'taken') { s.picks.delete(id); toast('Answered'); } else { p.says = d.why || 'It may not have gone. Look in the session.'; }
      p.key = null;
    } catch (e) { p.says = 'It may not have gone (' + e.message + ').'; }
    p.busy = false; draw();
    return load();
  }
  $('right').addEventListener('input', (ev) => {
    const n = ev.target.dataset?.own;
    if (n === undefined) return;
    const r = row(cardOf(ev.target)), p = picksOf(r), had = p.a[n].chosen.length;
    p.a[n] = { chosen: [], own: ev.target.value }; p.key = null;
    if (had) return draw();
    for (const b of document.querySelectorAll('#right [data-act=answer]')) if (cardOf(b) === r.id) b.disabled = !Model.answered(r.questions, p.a);
    for (const i of document.querySelectorAll('#right [data-own="' + n + '"]')) if (i !== ev.target && cardOf(i) === r.id) i.value = ev.target.value;   // the same card, pinned and in its place
  });

  // Words chosen in a message: a comment on them.
  let picked = null;
  document.addEventListener('selectionchange', () => { const g = getSelection(); if (!g.rangeCount || g.isCollapsed) { picked = null; $('words').hidden = true; } });
  function offerWords() {
    const g = getSelection(), text = g.isCollapsed ? '' : g.toString().trim();
    const from = g.anchorNode?.parentElement?.closest('#list article .body, #pins .pin .body'), to = g.focusNode?.parentElement?.closest('article .body');
    const there = text && (reader.isOpen() ? reader.spot(g.getRangeAt(0)) : shelf.isOpen() ? shelf.spot(g.getRangeAt(0)) : null);
    if (!text || !there && (!from || from !== to || reader.isOpen() || shelf.isOpen()) || !$('over').hidden) { $('words').hidden = true; return; }
    const r = there ? there.r : row(idOf(from));
    if (!r || !there && !canReply(r)) return;
    picked = { ...there, r, text };
    const at = g.getRangeAt(0).getBoundingClientRect(), w = $('words');
    w.replaceChildren(canReply(r) ? act('comment', 'Comment', null, '') : '', act('copywords', 'Copy', null, '')); w.hidden = false;
    w.style.left = Math.max(8, Math.min(at.left, innerWidth - w.offsetWidth - 8)) + 'px';
    w.style.top = (at.top - w.offsetHeight - 6 > 50 ? at.top - w.offsetHeight - 6 : Math.min(at.bottom + 6, innerHeight - 40)) + 'px';
  }
  // A click on a line's number chooses the line.
  document.addEventListener('mousedown', (ev) => {
    const l = ev.target.closest?.('.diff .l, .lines [data-n]');
    if (!l || ev.button || ev.clientX - l.getBoundingClientRect().left > parseFloat(getComputedStyle(l).paddingLeft) - 4) return;
    ev.preventDefault(); const r = new Range(); r.selectNodeContents(l); getSelection().removeAllRanges(); getSelection().addRange(r);
  });
  for (const e of [main, pins, reader.element, shelf.element]) {
    e.addEventListener('mouseup', () => setTimeout(offerWords, 0));
    e.addEventListener('keyup', (ev) => { if (ev.shiftKey) offerWords(); });
    e.addEventListener('scroll', () => { $('words').hidden = true; }, { passive: true, capture: true });
  }
  function comment() {
    if (!picked) return;
    const { r, text, file, line, to } = picked, at = $('words').getBoundingClientRect(), note = h('textarea', { rows: 3, 'aria-label': 'Your comment', placeholder: 'What about it…' });
    $('words').hidden = true;
    const add = (words) => { if (!words.trim()) return; close(); getSelection().removeAllRanges(); reply(r, { words: text, chosen: true, note: words.trim(), file, line, to }); };
    note.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); add(note.value); } });
    const b = h('button', { type: 'button', class: 'main' }, 'Add'); b.onclick = () => add(note.value);
    const sheet = over(false, note, h('div', { class: 'labels' }, Model.LABELS.map((l) => { const x = h('button', { type: 'button' }, l); x.onclick = () => add([l, note.value.trim()].filter(Boolean).join('. ')); return x; })), b), size = sheet.getBoundingClientRect();
    sheet.style.left = Math.max(8, Math.min(at.left, innerWidth - size.width - 8)) + 'px'; sheet.style.top = Math.max(8, Math.min(at.top, innerHeight - size.height - 8)) + 'px';
    note.focus();
  }

  /// One click for what Claude asked you to answer with.
  async function quick(id, words) {
    const r = row(id);
    if (!r || s.quick.has(id)) return;
    s.quick.set(id, words); draw();
    let w;
    const key = newKey(), go = () => ask('reply', { session: r.session, text: words, quotes: [], key });
    try { w = Model.sentWords(await go().catch(go)); } catch (e) { w = { ok: false, text: 'It may not have gone (' + e.message + ').' }; }
    s.quick.delete(id); toast(w.ok ? 'Sent “' + words + '”' : w.text);
    await load(); draw();
  }
  const item = (label, k, f) => { const x = h('button', { type: 'button', class: 'choice' }, label, h('kbd', null, k)); x.onclick = () => { close(); f(); }; return x; };
  /// `at`: the pointer, for a click with the right button.
  function menu(b, at) {
    const id = cardOf(b), r = row(id), way = r.shelf === 'way';
    const more = at ? [canReply(r) ? item('Reply', 'R', () => reply(r)) : null, words(r) ? item('Copy', 'C', () => copy(words(r))) : null] : [];
    const sheet = over(false, ...more, way ? null : r.isNew || r.shelf === 'waiting' ? item('Mark as read', 'M', () => move([id], 'done')) : item('Mark as unread', 'M', () => move([id], 'back')), way ? null : item('Later…', 'H', () => later([id], b)),
      s.session === r.session && !s.find && s.view === 'all' ? null : item('Show it in its session', '', () => ACTS.show({ dataset: { session: r.session, to: id } })), canGo(r.session) ? item('Go to session', 'G', () => toSession(r.session)) : null, way ? null : item('Choose several', 'X', () => pick(id)));
    under(sheet, b, at);
  }
  document.addEventListener('contextmenu', (ev) => {
    const c = ev.target.closest?.('#list article[data-id], #pins .pin'), r = c && row(idOf(c));
    // Links, fields and chosen words have the system's own menu.
    if (!r || ev.target.closest('a, input, textarea') || !getSelection().isCollapsed) return;
    ev.preventDefault(); menu(c, { x: ev.clientX, y: ev.clientY });
  });
  function putoff(b) {
    const rows = s.pinned.filter((r) => r.shelf === 'later');
    under(over(false, h('h2', null, 'Put off'), rows.map((r) => { const x = h('button', { type: 'button', class: 'choice' }, h('span', { class: 'what' }, r.name + ': ' + (r.kind === 'question' ? r.questions[0]?.text : Markdown.snippet(r.text, 60))), h('span', null, when(r.until))); x.title = 'Bring it back now'; x.onclick = async () => { close(); s.jump = r.id; s.entered = true; await move([r.id], 'back'); }; return x; }), h('p', null, 'A click brings one back now.')), b);
  }

  const ACTS = {
    ...shelf.acts, tab: (b) => tab(b.dataset.tab || null),
    look, openfile: () => fileDo('openfile'), showfile: () => fileDo('showfile'), copypath: () => copy(reader.path(), 'Path'), closefile: () => reader.close(),
    run, quick: (b) => quick(cardOf(b), b.dataset.words), menu, putoff, copyrun: (b) => copy(b.dataset.run, 'Command'),
    pin: (b) => { const id = cardOf(b), open = b.getAttribute('aria-expanded') === 'true'; s.pin = open ? 'none' : id; draw(); }, foldpins: () => { if (s.reading !== null) s.reading = !s.reading; else s.folded = !s.folded; draw(); },
    read: (b) => move(cardOf(b) ? [cardOf(b)] : chosen(), 'done'), unread: (b) => move([cardOf(b)], 'back'), allread: readAll, whole: () => s.session ? go({ view: 'all' }) : $('view-all').click(),
    reports: (b) => { const x = sessionOf(s.session); under(over(false, h('h2', null, 'Reports'), reportsOf(x).map((a) => item(a.name, '', () => ACTS.show({ dataset: { session: x.id, to: a.report } })))), b); },
    reply: (b) => reply(row(cardOf(b))), unquote: (b) => { const id = target(); draftOf(id).quotes.splice(+b.dataset.n, 1); saveDraft(id, true); dock(); box.focus(); },
    comment, copywords: () => { if (picked) copy(picked.text, 'Words'); $('words').hidden = true; },
    pick: (b) => { const r = row(cardOf(b)), p = picksOf(r), i = +b.dataset.q; p.a[i] = Model.pickOption(r.questions[i], p.a[i], +b.dataset.o); p.says = ''; p.key = null; draw(); },
    answer: (b) => sendAnswer(cardOf(b)), planyes: (b) => planYes(cardOf(b), b.dataset.yes), planback: (b) => { s.to = row(cardOf(b)).session; s.shutDock = false; dock(); box.focus(); },
    session: (b) => go({ session: b.dataset.session || null, find: '' }),
    older: () => { s.older = true; draw(); },
    further: async (b) => { b.textContent = 'Reading…'; try { await ask('older'); s.older = true; await load(); } catch (e) { toast("That didn't work: " + e.message); draw(); } },
    earlier: () => { s.limit = Math.min(5000, s.limit * 3); load(); },
    findall: () => { s.session = null; s.view = s.want; load(); },
    later: (b) => later(cardOf(b) ? [cardOf(b)] : chosen(), b),
    unpick: () => { s.picked.clear(); mark(); },
    undo, copy: (b) => copy(words(row(cardOf(b)))),
    copycode: (b) => copy(b.closest('.code').querySelector('pre').textContent, 'Code'),
    copytable: (b) => copy([...b.closest('.table').querySelectorAll('tr')].map((r) => [...r.cells].map((c) => c.textContent).join('\t')).join('\n'), 'Table'),
    go: (b) => toSession(b.dataset.session),
    resume: (b) => copy(s.sessions.find((x) => x.id === b.dataset.session).resume, 'Command'),
    show: (b) => { s.jump = b.dataset.to; go({ view: 'all', session: b.dataset.session, find: '' }); },
    open: (b) => openCard(cardOf(b)), group: (b) => { flip(b.dataset.key); draw(); }, step: (b) => openStep(cardOf(b)), file: (b) => openFile(cardOf(b), b.dataset.path)
  };
  document.addEventListener('click', (ev) => {
    const b = ev.target.closest('[data-act]');
    if (b && ACTS[b.dataset.act]) { if (!tooSoon(b, ev)) ACTS[b.dataset.act](b); return; }
    const id = ev.target.closest('article')?.dataset.id;
    if (id && !ev.target.closest('a')) { if (ev.metaKey) pick(id); else { s.at = id; mark(); } }
  });
  function pick(id) { if (!row(id) || row(id).shelf === 'way') return; s.picked.has(id) ? s.picked.delete(id) : s.picked.add(id); s.at = id; mark(); }
  const choose = (view) => { s.want = view; return go({ view, find: '' }); };
  $('view-you').onclick = () => choose('you');
  $('view-all').onclick = () => choose('all');
  $('more').onclick = () => under(over(false, inApp ? item('Open in browser', '', inBrowser) : null, item('Keyboard shortcuts', '?', help)), $('more'));
  const inBrowser = async () => { try { const d = await ask('browser'); toast(d.problem || 'Opened in your browser'); } catch (e) { toast("That didn't work: " + e.message); } };
  let typing;
  $('find').addEventListener('input', () => { clearTimeout(typing); typing = setTimeout(() => { s.find = $('find').value.trim(); s.limit = 60; if (s.find) { reader.close(); shelf.close(); $('find').focus(); } s.entered = true; load(); }, 180); });

  // ── Over the page ──

  let returnTo = null;
  function over(shade, ...kids) {
    returnTo = document.activeElement;
    const sheet = h('div', { class: 'sheet', role: 'dialog', 'aria-modal': 'true' }, kids);
    $('over').className = shade ? 'shade' : ''; $('over').replaceChildren(sheet); $('over').hidden = false;
    return sheet;
  }
  function close() { $('over').hidden = true; $('over').replaceChildren(); (returnTo && document.contains(returnTo) ? returnTo : main).focus({ preventScroll: true }); }
  $('over').addEventListener('mousedown', (ev) => { if (ev.target === $('over')) close(); });

  function under(sheet, from, at) {
    const box = sheet.getBoundingClientRect(), r = from.getBoundingClientRect();
    sheet.style.left = Math.max(8, Math.min(at ? at.x : r.right - box.width, innerWidth - box.width - 8)) + 'px';
    sheet.style.top = Math.max(8, Math.min(at ? at.y : r.bottom + 5, innerHeight - box.height - 8)) + 'px';
    sheet.querySelector('button').focus();
  }
  function later(ids, from) {
    if (!ids.length) return;
    const pickTime = (t) => { close(); move(ids, 'later', t); };
    const input = h('input', { type: 'text', 'aria-label': 'Another time', placeholder: '45m, 2h, tomorrow 9:00, fri…', autocomplete: 'off', spellcheck: 'false' }), says = h('p', { role: 'status' }, 'Or type any time.');
    const time = () => Model.laterTime(input.value, now());
    input.addEventListener('input', () => { const t = time(); says.textContent = !input.value.trim() ? 'Or type any time.' : t ? 'Comes back ' + when(t) : 'Like 45m, 2h, 3 days, 14:30 or fri 9:00.'; });
    input.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' && time()) pickTime(time()); });
    const sheet = over(false, Model.laterChoices(now()).map(([name, t]) => { const b = h('button', { type: 'button', class: 'choice' }, name, h('span', null, when(t))); b.onclick = () => pickTime(t); return b; }), input, says);
    under(sheet, from?.isConnected ? from : byId(ids[0]) || main);
  }
  function help() { over(true, h('h2', null, 'Keyboard'), h('dl', null, Model.KEYS.map(([k, what]) => [h('dt', null, k), h('dd', null, what)]))).setAttribute('tabindex', '-1'); $('over').firstChild.focus(); }

  // ── Keys ──

  function step(by, match) {
    const all = [...list.querySelectorAll('article')].filter((e) => !match || match(row(e.dataset.id) || {})), i = all.findIndex((e) => e.dataset.id === s.at);
    if (!all.length) return;
    let e;
    if (i >= 0) e = all[match ? (i + by + all.length) % all.length : Math.max(0, Math.min(all.length - 1, i + by))];
    else { const top = main.getBoundingClientRect().top; e = match ? all[0] : all.find((x) => x.getBoundingClientRect().top >= top - 4) || all[all.length - 1]; }
    s.at = e.dataset.id; mark();
    const r = e.getBoundingClientRect(), m = main.getBoundingClientRect();
    if (r.top < m.top + 10 || r.height > m.height - 40) main.scrollTop += r.top - m.top - 14; else if (r.bottom > m.bottom - 10) main.scrollTop += r.bottom - m.bottom + 14;
    e.focus({ preventScroll: true });
  }
  /// The next one that waits, opened, ready for the keyboard.
  function nextPin() {
    const all = [...pins.querySelectorAll('[data-pin]')].map((e) => e.dataset.pin), open = pins.querySelector('.pin.open')?.dataset.pin, on = pins.contains(document.activeElement);
    if (!s.pinned.some((r) => r.shelf === 'waiting')) return toast('Nothing waits for you');
    s.folded = false; if (s.reading) s.reading = false; if (all.length) s.pin = on && open ? all[(all.indexOf(open) + 1) % all.length] : open || all[0];
    draw(); (pins.querySelector('.pin.open .option, .pin.open .main') || pins.querySelector('.pin.open'))?.focus();
  }
  const KEYS = {
    j: () => step(1), k: () => step(-1), ArrowDown: () => step(1), ArrowUp: () => step(-1), o: () => s.at && openCard(s.at), Enter: () => s.at && openCard(s.at),
    m: () => { const ids = chosen(); move(ids, ids.some((id) => row(id)?.isNew || row(id)?.shelf === 'waiting') ? 'done' : 'back'); }, e: () => move(chosen(), 'done'), h: () => later(chosen()), u: () => move(chosen(), 'back'), x: () => s.at && pick(s.at), z: undo, c: () => row(s.at) && copy(words(row(s.at))),
    r: () => reply(row(s.at)), g: () => { const id = row(s.at)?.session || s.session; if (id) toSession(id); }, n: () => step(1, unread), q: nextPin, End: () => { main.scrollTop = main.scrollHeight; }, Home: () => { main.scrollTop = 0; },
    1: () => choose('you'), 2: () => choose('all'), f: () => tab('files'), d: () => tab('changes'), '/': () => $('find').focus(), '?': help
  };
  document.addEventListener('keydown', (ev) => {
    if ((ev.metaKey || ev.ctrlKey) && ev.key.toLowerCase() === 'f') { ev.preventDefault(); if (!$('over').hidden) close(); reader.close(); shelf.close(); $('find').focus(); $('find').select(); return; }
    if (!$('over').hidden) {
      const all = [...$('over').querySelectorAll('button, input, textarea')], i = all.indexOf(document.activeElement);
      if (ev.key === 'Escape' || (ev.key === '?' && !all.length)) { ev.preventDefault(); close(); }
      else if (all.length && (ev.key === 'Tab' || document.activeElement.tagName !== 'TEXTAREA' && (ev.key === 'ArrowDown' || ev.key === 'ArrowUp'))) { ev.preventDefault(); all[(i + (ev.key === 'ArrowUp' || ev.shiftKey ? -1 : 1) + all.length) % all.length].focus(); }
      return;
    }
    if (ev.target === $('find')) {
      if (ev.key === 'Escape') { ev.preventDefault(); clearTimeout(typing); if ($('find').value) { $('find').value = ''; s.find = ''; s.entered = true; load(); } main.focus(); }
      else if (ev.key === 'Enter' || ev.key === 'ArrowDown') { ev.preventDefault(); step(1); }
      return;
    }
    if (ev.target === box) {
      if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey) && !ev.isComposing) { ev.preventDefault(); sendReply(); } else if (ev.key === 'Escape') { ev.preventDefault(); main.focus(); }
      return;
    }
    if (ev.target.dataset?.own !== undefined) {
      const id = cardOf(ev.target);
      if (ev.key === 'Enter' && !ev.isComposing) { ev.preventDefault(); sendAnswer(id); } else if (ev.key === 'Escape') { ev.preventDefault(); ev.target.blur(); byId(id)?.focus({ preventScroll: true }); }
      return;
    }
    if (ev.metaKey || ev.ctrlKey || ev.altKey || ev.isComposing) return;
    // A name to click is a link that acts like a button.
    if ((ev.key === 'Enter' || ev.key === ' ') && ev.target.matches?.('a[role=button]')) { ev.preventDefault(); ev.target.click(); return; }
    if (reader.isOpen()) { if (ev.key === 'Escape') { ev.preventDefault(); reader.close(); } return; }
    if (shelf.isOpen()) {
      if (ev.key === 'Escape') { ev.preventDefault(); shelf.close(); return; }
      if (shelf.press(ev.key.length > 1 ? ev.key : ev.key.toLowerCase())) { ev.preventDefault(); return; }
      if (!'fdqgz12/?'.includes(ev.key.toLowerCase())) return;
    }
    if (ev.key === 'Escape') { if (s.picked.size) { s.picked.clear(); mark(); } else if (s.find) go({ find: '' }); else if (s.session) go({ session: null }); return; }
    // Enter and the arrows do what they do on a button.
    if (ev.key === 'Enter' && ev.target.closest('button, a')) return;
    const f = KEYS[ev.key] || KEYS[ev.key.toLowerCase()];
    if (f) { ev.preventDefault(); f(); }
  });

  // ── Read: its first lines in view, on top, in the front window, for a second, and then its end ──
  // Not when you haven't touched the page for a minute: you may have left it open and gone.

  const since = new Map();
  setInterval(async () => {
    if (document.hidden || !document.hasFocus() || idle() > 60 || !$('over').hidden || reader.isOpen() || shelf.isOpen()) { since.clear(); return; }
    const m = main.getBoundingClientRect(), t = performance.now(), ids = [];
    for (const r of s.rows) {
      if (!unread(r) || s.seen.has(r.id) || s.unread.has(r.id)) continue;
      const e = byId(r.id), b = e?.getBoundingClientRect();
      if (!begun.has(r.id)) {
        if (!b || b.top < m.top - 1 || b.top + Math.min(96, b.height) > m.bottom + 1) { since.delete(r.id); continue; }
        if (!since.has(r.id)) since.set(r.id, t);
        if (t - since.get(r.id) < 1000) continue;
        begun.add(r.id); since.delete(r.id);
      }
      // Cut off, its end isn't the message's: that one is read once it's open.
      if (b && b.bottom > m.top && b.bottom <= m.bottom + 1 && !e.querySelector('.short')) ids.push(r.id);
    }
    if (!ids.length) return;
    for (const id of ids) { s.seen.add(id); s.kept.add(id); }
    try { await ask('seen', { ids }); } catch (e) { for (const id of ids) s.seen.delete(id); }
  }, 250);

  // `show`: what the app calls when a notification is clicked. The rest is for the tests.
  window.messagesPage = { state: s, load, idle, show: (session, message) => go({ view: 'all', session, jump: message, find: '' }) };
  follow();
})();
