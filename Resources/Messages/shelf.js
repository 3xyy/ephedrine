'use strict';
// What a session made and changed, over its messages: Files and Changes.
// Like the reader it never sends a path: a file is a message and a number, or a number in what git said last.
var Shelf = function (page) {
  const { h, act, ask, when, now, diff, put, reader, toast, move } = page, el = document.getElementById('shelf');
  let at = null, tab = null, data = null, problem = null, stamp = null, turn = 0, which = 'changed', side = false, aside = false, git = null, gitTurn = 0, gitAt = 0, slow;
  const open = new Set(), parts = new Map();   // parts: what changed in a file, by its key and when it changed last
  const paper = h('div', { class: 'paper', tabindex: '-1' }, h('div', { class: 'sheetful' })), inner = paper.firstChild;
  el.append(paper);

  const isOpen = () => tab !== null, key = (f) => which + ' ' + f.path, list = () => (which === 'git' ? git?.files : data?.[which]) || [];
  const find = (k) => list().find((f) => key(f) === k);
  const ref = (f) => f.git !== undefined ? { session: at, git: f.git } : { session: at, id: f.id, n: f.n, changed: f.changed };
  // For the reader and for comments a file stands for the message it's from.
  const message = (f) => ({ id: f.git !== undefined ? 'git' : f.id, session: at, kind: 'edited', at: f.at || now(), agent: undefined });

  async function show(session, t, mark) {
    if (at !== session) { at = session; data = git = problem = null; which = 'changed'; open.clear(); parts.clear(); aside = false; gitTurn++; }
    const fresh = tab !== t; tab = t; el.hidden = false; el.setAttribute('aria-label', t === 'files' ? 'Files of this session' : 'Changes of this session');
    page.covered(); draw();
    if (fresh) { paper.scrollTop = 0; el.focus({ preventScroll: true }); }
    if (fresh && t === 'changes' && which === 'git') askGit();
    await fetch(mark);
  }
  function close() { if (!isOpen()) return; tab = null; turn++; el.hidden = true; clearTimeout(slow); page.covered(true); }
  /// The chats moved on: so does this.
  function follow(mark) {
    if (!isOpen() || stamp === null || mark === stamp) return;
    fetch(mark);
    if (tab === 'changes' && which === 'git' && git && !git.waiting && performance.now() > gitAt) askGit(true);
  }
  async function fetch(mark) {
    const mine = ++turn;
    stamp = mark;
    try { const d = await ask('shelf', { session: at }); if (mine !== turn) return; data = d; problem = null; } catch (e) { if (mine !== turn) return; problem = e.message; }
    draw();
    for (const f of list()) if (open.has(key(f))) load(f);
  }
  /// `still`: what it said before stays until the new answer is there.
  async function askGit(still) {
    const mine = ++gitTurn, start = performance.now();
    if (still !== true) git = null;
    gitAt = Infinity; draw(); clearTimeout(slow);
    slow = setTimeout(() => { if (mine === gitTurn && !git) { git = { waiting: true }; draw(); } }, 2500);
    let d;
    try { d = await ask('git', { session: at }); } catch (e) { d = { why: e.message }; }
    if (mine !== gitTurn) return;
    // Not again right away, and the longer it took the longer not.
    clearTimeout(slow); git = d; gitAt = performance.now() + Math.max(5000, 10 * (performance.now() - start)); draw();
  }

  // ── Files ──

  const place = (f) => h('span', { class: 'folder', title: f.path }, f.folder);
  function item(f) {
    return h('div', { class: 'item' }, act('shelfread', [h('b', null, f.name), place(f), h('span', { class: 'extra' }, (f.deleted ? 'Deleted ' : f.created ? 'Written ' : f.wrote ? 'Changed ' : 'Named ') + when(f.at) + (f.who ? ' by ' + f.who : ''))], { 'data-path': f.path, title: 'Read ' + f.path }, 'itemopen'),
      f.said ? h('span', { class: 'there' }, act('show', 'Show in chat', { 'data-session': at, 'data-to': f.said }, 'plain')) : null);
  }
  function link(l) {
    const u = l.url.replace(/^https?:\/\/(www\.)?/i, '').replace(/\/$/, '');
    return h('div', { class: 'item' }, h('a', { class: 'itemopen', href: l.url, target: '_blank', rel: 'noopener noreferrer', title: l.url }, h('b', null, l.title || u), l.title ? h('span', { class: 'folder' }, u) : null, h('span', { class: 'extra' }, when(l.at))),
      h('span', { class: 'there' }, act('copylink', 'Copy', { 'data-url': l.url }, 'plain'), act('show', 'Show in chat', { 'data-session': at, 'data-to': l.said }, 'plain')));
  }
  function files(add) {
    const docs = data.files.filter((f) => !f.aside && !f.picture), pics = data.files.filter((f) => !f.aside && f.picture), rest = data.files.filter((f) => f.aside), day = when(now()).length;
    const part = (name, all, one) => { if (!all.length) return; add('head ' + name, [name, all.length], () => h('div', { class: 'section' }, h('h2', null, name), h('span', null, String(all.length)))); for (const x of all) add(name + ' ' + (x.path || x.url), [x, when(x.at), day], () => one(x)); };
    part('Documents', docs, item); part('Pictures', pics, item); part('Links', data.links, link);
    if (rest.length) {
      add('aside', [rest.length, aside], () => h('p', null, act('shelfaside', (aside ? 'Hide ' : 'Show ') + Model.count(rest.length, 'more file') + ': notes Claude keeps for itself, and temporary ones', { 'aria-expanded': String(aside) })));
      if (aside) for (const x of rest) add('aside ' + x.path, [x, when(x.at)], () => item(x));
    }
    if (!data.files.length && !data.links.length) add('none', [], () => h('p', { class: 'empty' }, 'No files yet. Documents and pictures this session writes or tells you about show up here, and links.'));
  }

  // ── Changes ──

  function changes(add) {
    const tabs = [['changed', 'This session'], ['recent', 'Since your last message'], ['git', 'Not committed']], all = list();
    add('which', [which, side, all.length > 0], () => h('div', { class: 'whiches' }, h('div', { class: 'views', role: 'group', 'aria-label': 'Which changes' }, tabs.map(([k, name]) => act('shelfwhich', name, { 'data-which': k, 'aria-pressed': String(k === which) }, 'view'))),
      all.length ? act('shelfside', 'Side by side', { 'aria-pressed': String(side) }, 'chip') : null));
    if (which === 'git' && (!git || git.waiting)) return add('git', [!!git], () => h('p', { class: 'extra' }, git ? 'Asking git… If macOS asks about a folder, it’s for this.' : 'Asking git…'));
    if (which === 'git' && git.why) return add('git', [git.why], () => h('div', null, h('p', { class: 'why' }, git.why), act('shelfgit', 'Look again')));
    if (!all.length) add('none', [which], () => h('div', { class: 'empty' }, h('p', null, { changed: "This session hasn't changed any files.", recent: 'Nothing changed since your last message.', git: 'Everything is committed.' }[which]), which === 'git' ? act('shelfgit', 'Look again') : null));
    else {
      const sum = (k) => all.reduce((a, f) => a + f[k], 0), seen = all.filter((f) => f.looked).length, some = all.some((f) => open.has(key(f)));
      add('sum', [all.length, sum('added'), sum('removed'), seen, some, which, git?.folder], () => h('div', { class: 'section' }, h('h2', null, Model.count(all.length, 'file')), h('span', null, h('span', { class: 'plus' }, '+' + sum('added')), ' ', h('span', { class: 'minus' }, '−' + sum('removed')), seen ? ', ' + seen + ' looked at' : '', which === 'git' ? ' in ' + git.folder : ''),
        which === 'git' ? act('shelfgit', 'Look again') : null, act('shelfall', some ? 'Fold all' : 'Open all')));
    }
    for (const f of all) add(key(f), [f, open.has(key(f)), side, !!parts.get(partKey(f)), f.at && when(f.at)], () => change(f));
    if (which === 'git' && git.cut) add('cut', [], () => h('p', { class: 'extra' }, "That's a lot: not all of it is shown here."));
  }
  const partKey = (f) => key(f) + ' ' + (f.at || '');
  function change(f) {
    const on = open.has(key(f)), e = h('div', { class: 'change' + (f.looked ? ' looked' : ''), 'data-key': key(f) }, h('div', { class: 'fileline' },
      act('shelfopen', [h('span', { class: 'path' }, f.name), ' ', f.created ? 'new ' : f.deleted ? 'deleted ' : '', f.added || f.removed ? [h('span', { class: 'plus' }, '+' + f.added), ' ', h('span', { class: 'minus' }, '−' + f.removed)] : null, h('span', { class: 'folder' }, f.was ? 'was ' + f.was : f.folder), f.who ? h('span', { class: 'folder' }, 'by ' + f.who) : null], { 'aria-expanded': String(on), title: f.path }, 'changeopen'),
      f.deleted ? null : act('shelfread', 'Read', { 'data-path': f.path, 'aria-label': 'Read ' + f.name }, 'plain'), act('shelflook', [h('span', { class: 'ticked' }, f.looked ? page.icon('check') : null), 'Looked at'], { 'aria-pressed': String(!!f.looked), title: f.looked ? 'Take it back' : 'Tick it off until it changes again' }, 'plain tick')));
    if (!on) return e;
    const p = f.git !== undefined ? [{ hunks: f.hunks }] : parts.get(partKey(f));
    if (!p) e.append(h('p', { class: 'extra' }, 'Reading…'));
    else if (p.error) e.append(h('p', { class: 'extra' }, "Couldn't read the changes: " + p.error));
    else if (!p.some((x) => x.hunks.length)) e.append(h('p', { class: 'extra' }, f.binary ? 'Not a text file, so there are no lines to show.' : f.unread ? 'A new file. Click “Read” to see it.' : f.git !== undefined ? f.was ? 'Only its name changed.' : f.created ? 'A new, empty file.' : 'No line changed, only its settings.' : "What changed isn't in the transcript."));
    else for (const x of p) { if (p.length > 1) e.append(h('p', { class: 'extra' }, when(x.at))); e.append(diff(x.hunks, side)); }
    return e;
  }
  async function load(f) {
    const k = partKey(f), session = at;
    if (f.git !== undefined || parts.has(k) && !parts.get(k).error) return;
    let p;
    try { p = (await ask('parts', { ...ref(f), recent: which === 'recent' })).parts; } catch (e) { p = Object.assign([], { error: e.message }); }
    if (session !== at) return;
    parts.set(k, p); draw();
  }

  function draw() {
    if (!isOpen()) return;
    const nodes = [], add = (k, sig, make) => nodes.push({ key: tab + ' ' + k, sig: JSON.stringify(sig), make });
    if (problem && !data) add('problem', [problem], () => h('p', { class: 'why' }, problem));
    else if (!data) add('wait', [], () => h('p', { class: 'extra' }, 'Reading…'));
    else tab === 'files' ? files(add) : changes(add);
    // What you were on stays what you're on, though its button is a new one.
    const f = document.activeElement, had = inner.contains(f) ? f : null, on = had && [had.dataset.act, had.closest('.change')?.dataset.key, had.dataset.path, had.dataset.which];
    put(inner, nodes);
    if (had && !had.isConnected) ([...inner.querySelectorAll('[data-act="' + on[0] + '"]')].find((b) => b.closest('.change')?.dataset.key === on[1] && b.dataset.path === on[2] && b.dataset.which === on[3]) || el).focus({ preventScroll: true });
  }

  // ── What you do ──

  function toggle(k) { open.has(k) ? open.delete(k) : open.add(k); draw(); const f = find(k); if (f && open.has(k)) load(f); }
  /// Ticked off: it folds, and the next one opens under it.
  async function look(k) {
    const f = find(k), on = !f.looked, all = list();
    const set = (v) => { for (const x of f.git !== undefined ? [f] : [...data.changed, ...data.recent].filter((x) => x.path === f.path)) x.looked = v; };
    set(on);
    if (on) {
      open.delete(k);
      const next = all.slice(all.indexOf(f) + 1).find((x) => !x.looked);
      if (next) { open.add(key(next)); load(next); }
      draw(); into(next || f);
    } else draw();
    try { await ask('looked', { ...ref(f), on }); } catch (e) { set(!on); draw(); toast("That didn't work: " + e.message); }
  }
  const lineOf = (f) => [...inner.querySelectorAll('.change')].find((e) => e.dataset.key === key(f));
  function into(f) {
    const e = lineOf(f), b = e?.querySelector('[data-act=shelfopen]');
    if (!e) return;
    b.focus({ preventScroll: true });
    const d = e.getBoundingClientRect().top - paper.getBoundingClientRect().top;
    if (d < 0 || d > paper.clientHeight - 120) paper.scrollTop += d - 12;
  }
  function step(by) {
    const all = [...inner.querySelectorAll('.itemopen, [data-act=shelfopen]')], i = all.findIndex((b) => b === document.activeElement || b.closest('.change')?.contains(document.activeElement));
    const b = all[i < 0 ? 0 : Math.max(0, Math.min(all.length - 1, i + by))];
    if (b) { b.focus({ preventScroll: true }); b.scrollIntoView({ block: 'nearest' }); }
  }
  /// The keys that mean something here. true: taken.
  function press(k) {
    const here = document.activeElement?.closest?.('.change')?.dataset.key;
    if (k === 'j' || k === 'ArrowDown') step(1); else if (k === 'k' || k === 'ArrowUp') step(-1); else if (k === 'l' && here) look(here); else return false;
    return true;
  }

  const acts = {
    shelfread: (b) => { const f = [...list(), ...(data?.files || [])].find((x) => x.path === b.dataset.path), m = message(f); reader.open(m, f.git ?? f.n, f.git !== undefined ? 'git' : f.changed, f.name); },
    shelfaside: () => { aside = !aside; draw(); }, shelfside: () => { side = !side; draw(); }, shelfgit: askGit, copylink: (b) => page.copy(b.dataset.url, 'Link'),
    shelfwhich: (b) => { which = b.dataset.which; draw(); if (which === 'git' && !git) askGit(); },
    shelfopen: (b) => toggle(b.closest('.change').dataset.key), shelflook: (b) => look(b.closest('.change').dataset.key),
    shelfall: () => { const all = list(), some = all.some((f) => open.has(key(f))); for (const f of all) some ? open.delete(key(f)) : open.add(key(f)); draw(); if (!some) all.forEach(load); }
  };
  /// Where chosen words are, for a comment on them.
  function spot(range) {
    const a = range.startContainer, e = (a.nodeType === 1 ? a : a.parentElement)?.closest?.('.change'), z = range.endContainer, f = e && e.contains(z) && a.parentElement.closest('.diff') ? find(e.dataset.key) : null;
    if (!f) return null;
    return { r: message(f), file: f.folder && !/^[~/]/.test(f.folder) ? f.folder + '/' + f.name : f.folder ? f.path : f.name, ...page.linesOf(range) };
  }
  return { show, close, isOpen, follow, press, acts, spot, tab: () => tab, element: el };
};
