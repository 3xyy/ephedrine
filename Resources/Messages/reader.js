'use strict';
// A file over the messages: a document drawn like a message, other text by its lines, a picture as one.
// The page never sends a path. It says which message and which of its files, and Ephedrine looks it up.
// What's in a file is untrusted text: only markdown.js makes HTML of it.
var Reader = function (page) {
  const { h, act, tool, ask, when, now, diff } = page, el = document.getElementById('reader');
  let at = null, turn = 0, picture = null, slow;   // at: { r, n, changed, d }

  const isOpen = () => !el.hidden, what = () => at.changed === 'git' ? { session: at.r.session, git: at.n } : { session: at.r.session, id: at.r.id, n: at.n, changed: at.changed };
  function forget() { clearTimeout(slow); if (picture) URL.revokeObjectURL(picture); picture = null; }

  /// r: the message, n: which of its files, changed: of those it changed, not of those it names; 'git': of what git said. `name` is shown until it's there.
  async function open(r, n, changed, name) {
    const mine = ++turn;
    forget(); at = { r, n, changed: changed === 'git' ? changed : !!changed, d: null };
    draw({ name }, h('p', { class: 'extra' }, 'Reading…')); page.shown(true); el.focus({ preventScroll: true });
    slow = setTimeout(() => { if (mine === turn) draw({ name }, h('p', { class: 'extra' }, 'Reading… If macOS asks about a folder, it’s for this file.')); }, 2500);
    let d;
    try { d = await ask('file', what()); } catch (e) { d = { name, why: e.message, lost: true }; }
    if (mine !== turn) return;
    clearTimeout(slow); at.d = d;
    draw(d, ...content(d));
    const line = d.line && el.querySelector('[data-n="' + d.line + '"]');
    if (line) { line.classList.add('here'); line.parentElement.classList.add('laid'); line.scrollIntoView({ block: 'center' }); }
  }
  function close() { if (!isOpen()) return; turn++; forget(); const was = at; at = null; el.replaceChildren(); page.shown(false, was); }

  function draw(d, ...body) {
    el.hidden = false; el.setAttribute('aria-label', d.name || 'File');
    const more = d.changed ? 'Changed ' + Model.ago(now() - d.changed).toLowerCase() + ' in ' + d.folder : d.folder;
    el.replaceChildren(h('div', { class: 'title' }, h('h2', { title: d.path }, d.name || 'File'), h('span', { class: 'folder', title: d.path }, more),
      d.canOpen ? act('openfile', 'Open', { title: 'Open it in its own app' }, 'plain') : null, d.path && !d.lost ? [d.gone ? null : act('showfile', 'Show in Finder', null, 'plain'), act('copypath', 'Copy path', null, 'plain')] : null,
      tool('closefile', 'close', 'Close the file', { title: 'Close (Esc)' })), h('div', { class: 'paper', tabindex: '-1' }, h('div', { class: 'sheetful' }, body)));
  }

  function content(d) {
    const out = [];
    if (d.since) out.push(h('details', { class: 'since' }, h('summary', null, 'What changed since you opened it, ' + when(d.before)), d.since.map((c) => [h('p', { class: 'extra' }, when(c.at)), diff(c.hunks)])));
    if (d.why) out.push(h('p', { class: 'why' }, d.why));
    if (d.wrote) out.push(h('p', { class: 'extra' }, 'This is how Claude wrote it, ' + when(d.wrote.at) + '.' + (d.wrote.later.length ? ' It was changed after that, see below.' : '')));
    const text = d.wrote ? d.wrote.text : d.text;
    if (d.picture) {
      const bytes = Uint8Array.from(atob(d.picture), (c) => c.charCodeAt(0));
      picture = URL.createObjectURL(new Blob([bytes], { type: d.type }));
      const img = h('img', { src: picture, alt: d.name }); img.onerror = () => img.replaceWith(h('p', { class: 'why' }, "This picture can't be shown here."));
      out.push(img);
    } else if (text !== undefined) out.push(!text.trim() ? h('p', { class: 'extra' }, 'The file is empty.') : /\.(md|markdown|mdx)$/i.test(d.name) ? marked(text) : lines(text));
    if (d.cut) out.push(h('p', { class: 'extra' }, 'Only the first part is shown here.' + (d.canOpen ? ' “Open” shows all of it.' : '')));
    if (d.wrote) for (const c of d.wrote.later) out.push(h('p', { class: 'extra' }, 'Changed ' + when(c.at)), diff(c.hunks));
    return out;
  }
  function marked(text) { const e = h('div', { class: 'body' }); e.innerHTML = Markdown.parse(text.replace(/^---\n[^]*?\n---\n/, (m) => '```yaml\n' + m.slice(4, -4) + '```\n')).html; return e; }
  /// In blocks of 200 lines, so that what's out of view costs nothing.
  function lines(text) {
    const all = text.replace(/\n$/, '').split('\n'), e = h('div', { class: 'lines', style: null });
    for (let i = 0; i < all.length; i += 200) e.append(h('div', { class: 'chunk' }, all.slice(i, i + 200).map((l, k) => h('div', { 'data-n': i + k + 1 }, l.replace(/\r$/, '') || ' '))));
    e.classList.add(all.length > 999 ? 'wide' : 'slim');
    return e;
  }

  /// What a comment on chosen words says about where they are, or null when they aren't in here.
  function spot(range) {
    if (!isOpen() || !at.d || !el.querySelector('.paper').contains(range.commonAncestorContainer)) return null;
    return { r: at.r, file: at.d.from || at.d.name, ...page.linesOf(range) };
  }

  return { open, close, isOpen, spot, what, path: () => at?.d?.path, element: el };
};
