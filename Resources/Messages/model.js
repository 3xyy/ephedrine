'use strict';
// What the Messages page decides without touching the page: times, folding,
// "later" times, keys and wording. Tested from MessagesPageTests.swift.
var Model = (function () {
  const KINDS = {
    question: ['Asks you', 'wait'], command: ['Command for you', 'wait'], plan: ['Plan to approve', 'wait'], answer: ['Final answer', 'good'],
    report: ['Subagent report', 'agent'], edited: ['Changed files', 'files'], error: ['Stopped with an error', 'bad'], note: ['On the way', ''],
    ran: ['Ran a command', ''], you: ['You', 'you'], stopped: ['You stopped it', ''], recap: ['While you were away', '']
  };
  const kind = (r) => r.kind === 'plan' && r.settled ? r.failed ? ['Plan sent back', ''] : ['Approved plan', 'good'] : KINDS[r.command && r.kind !== 'question' ? 'command' : r.kind] || KINDS.note;

  // Times are passed in as { y, mo, d, h, mi, wd } so tests don't depend on a time zone.
  const parts = (t) => { const d = new Date(t * 1000); return { y: d.getFullYear(), mo: d.getMonth(), d: d.getDate(), h: d.getHours(), mi: d.getMinutes(), wd: d.getDay() }; };
  const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'], MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const dayNumber = (p) => Math.floor(Date.UTC(p.y, p.mo, p.d) / 86400000);
  function clock(p, ampm) {
    const m = String(p.mi).padStart(2, '0');
    return ampm ? (p.h % 12 || 12) + ':' + m + (p.h < 12 ? ' AM' : ' PM') : p.h + ':' + m;
  }
  function when(p, now, ampm) {
    const days = dayNumber(now) - dayNumber(p), c = clock(p, ampm);
    if (days === 0) return c;
    if (days === 1) return 'Yesterday ' + c;
    if (days === -1) return 'Tomorrow ' + c;
    if (days > 1 && days < 7 || days < -1 && days > -7) return DAYS[p.wd] + ' ' + c;
    return MONTHS[p.mo] + ' ' + p.d + (p.y !== now.y ? ', ' + p.y : '') + ' ' + c;
  }

  // Commands in a row, of one session, fold into one line. The page opens a group by its key: the
  // oldest command's, so it stays the same while newer ones join it.
  function fold(rows) {
    const out = [];
    for (const r of rows) {
      const last = out[out.length - 1];
      if (r.kind !== 'ran') out.push({ key: r.id, row: r });
      else if (last && last.steps && last.steps[0].session === r.session) last.steps.push(r);
      else out.push({ key: 'steps-' + r.id, steps: [r] });
    }
    return out;
  }

  /// "45m", "2h", "3 days", "14:30", "8am", "mon", "friday 9:00" -> seconds since 1970, or null.
  function laterTime(text, nowSeconds) {
    const t = text.trim().toLowerCase().replace(/^(in|at|on) /, '');
    const span = /^(\d+(?:[.,]\d+)?) ?(m|min|mins|minutes?|h|hrs?|hours?|d|days?|w|weeks?)$/.exec(t);
    if (span) {
      const s = parseFloat(span[1].replace(',', '.')) * ({ m: 60, h: 3600, d: 86400, w: 604800 })[span[2][0]];
      return s >= 60 && s <= 366 * 86400 ? Math.round(nowSeconds + s) : null;
    }
    const m = /^(?:(today|tomorrow|sun|mon|tue|wed|thu|fri|sat)[a-z]*)?(?: ?(?:at )?(\d{1,2})(?::(\d{2}))? ?(am|pm)?)?$/.exec(t);
    if (!m || (!m[1] && !m[2]) || (!m[1] && !m[3] && !m[4])) return null;
    let h = m[2] ? parseInt(m[2], 10) : 8;
    const mi = m[3] ? parseInt(m[3], 10) : 0;
    if (m[4]) { if (h < 1 || h > 12) return null; h = h % 12 + (m[4] === 'pm' ? 12 : 0); }
    if (h > 23 || mi > 59) return null;
    const now = new Date(nowSeconds * 1000), at = new Date(now);
    at.setHours(h, mi, 0, 0);
    if (m[1] === 'tomorrow') at.setDate(at.getDate() + 1);
    else if (m[1] && m[1] !== 'today') { const wd = DAYS.findIndex((d) => d.toLowerCase() === m[1]); let days = (wd - now.getDay() + 7) % 7; if (days === 0 && at <= now) days = 7; at.setDate(at.getDate() + days); }
    else if (!m[1] && at <= now) at.setDate(at.getDate() + 1);
    return at > now ? Math.round(at.getTime() / 1000) : null;
  }
  function laterChoices(nowSeconds) {
    const now = new Date(nowSeconds * 1000), out = [];
    if (now.getHours() < 18) out.push(['In 3 hours', nowSeconds + 3 * 3600]);
    const morning = (days) => { const d = new Date(now); d.setDate(d.getDate() + days); d.setHours(8, 0, 0, 0); return Math.round(d.getTime() / 1000); };
    if (now.getHours() < 5) out.push(['This morning', morning(0)]);
    out.push(['Tomorrow morning', morning(1)], ['In 3 days', morning(3)], ['Monday', morning((8 - now.getDay()) % 7 || 7)]);
    return out;
  }

  function ago(seconds) {
    const m = Math.floor(seconds / 60), h = Math.floor(m / 60), d = Math.floor(h / 24);
    return m < 1 ? 'Just now' : m < 60 ? m + ' min ago' : h < 24 ? count(h, 'hour') + ' ago' : count(d, 'day') + ' ago';
  }
  /// What Claude called it, or the command's first line.
  const stepName = (r) => r.text || (r.code || '').split('\n').find((l) => l.trim()) || 'A command';
  /// Words and "phrases" to mark in what was found.
  const terms = (q) => { const out = []; q.replace(/[“”]/g, '"').split('"').forEach((p, i) => { const t = p.toLowerCase().trim(); if (t) i % 2 ? out.push(t) : out.push(...t.split(/\s+/)); }); return out.slice(0, 8); };

  const count = (n, one, many) => n + ' ' + (n === 1 ? one : many || one + 's');
  function filesLine(files) {
    const a = files.reduce((n, f) => n + f.added, 0), r = files.reduce((n, f) => n + f.removed, 0);
    return count(files.length, 'file') + ' changed, ' + count(a, 'line') + ' added and ' + r + ' removed.';
  }
  const undoWords = (n, to) => (n === 1 ? 'Message' : n + ' messages') + ({ done: ' marked as read', later: ' put off', back: ' marked as unread', again: ' brought back' })[to];

  // [keys shown, what it does]
  const KEYS = [['J  K', 'Next, previous message'], ['O  Enter', 'Open or fold it'], ['M', 'Mark as read or unread'], ['H', 'Later'], ['X', 'Choose several'], ['Z', 'Undo'],
    ['R', 'Reply'], ['⌘ Enter', 'Send the reply'], ['C', 'Copy the message'], ['G', 'Go to the session'], ['N', 'Next new message'], ['Q', 'What waits for you'], ['F  D', 'Files, changes of this session'], ['L', 'Tick a change off'], ['End', 'Newest'], ['1  2', 'For you, Everything'], ['/  ⌘F', 'Search'], ['Esc', 'Close or clear'], ['?', 'This list']];

  // ── Changes ──

  /// One piece of a change as rows: { t: '' | 'm' | 'p', o: its old line, n: its new one, text, mark: what's different in it }.
  function diffRows(k) {
    const out = []; let o = k.old || 1, n = k.new || 1, run = [];
    const flush = () => { const m = run.filter((r) => r.t === 'm'), p = run.filter((r) => r.t === 'p'); if (m.length && m.length === p.length) m.forEach((a, i) => differs(a, p[i])); run = []; };
    for (const l of k.lines) {
      const text = l.slice(1).replace(/\r$/, ''), c = l[0];
      if (c === '\\') continue;   // "No newline at end of file"
      if (c === '+' || c === '-') { const r = c === '+' ? { t: 'p', n: n++, text } : { t: 'm', o: o++, text }; run.push(r); out.push(r); } else { flush(); out.push({ t: '', o: o++, n: n++, text }); }
    }
    flush();
    return out;
  }
  /// The words that differ between a line and what became of it. Nothing when hardly anything is the same.
  function differs(a, b) {
    const x = a.text, y = b.text, most = Math.min(x.length, y.length), word = (s, i) => i > 0 && i < s.length && /[\w\ud800-\udfff]/.test(s[i]) && /[\w\ud800-\udfff]/.test(s[i - 1]);
    let from = 0, end = 0;
    while (from < most && x[from] === y[from]) from++;
    while (from > 0 && (word(x, from) || word(y, from))) from--;
    while (end < most - from && x[x.length - 1 - end] === y[y.length - 1 - end]) end++;
    while (end > 0 && (word(x, x.length - end) || word(y, y.length - end))) end--;
    const same = x.slice(0, from).trim().length + x.slice(x.length - end).trim().length;
    if (x === y || same < 3 || same * 4 < Math.max(x.trim().length, y.trim().length)) return;
    a.mark = [from, x.length - end]; b.mark = [from, y.length - end];
  }
  /// The same, old on the left, new on the right.
  function sideRows(rows) {
    const out = []; let m = [], p = [];
    const flush = () => { for (let i = 0; i < Math.max(m.length, p.length); i++) out.push([m[i] || null, p[i] || null]); m = []; p = []; };
    for (const r of rows) r.t === 'm' ? (p.length && flush(), m.push(r)) : r.t === 'p' ? p.push(r) : (flush(), out.push([r, r]));
    flush();
    return out;
  }

  // ── Replies ──
  const LABELS = ['Explain this', 'Verify this', 'Looks good', "Don't do this", 'Needs tests', 'Do this'];
  /// What the box says once a reply is on its way. `ok`: it's gone, so the box is emptied.
  /// What Claude asked you to answer with, word for word: Reply “go”. And “Yes” to a last question that is one: Want me to…?
  function expected(text) {
    const out = [], plain = text.replace(/^ *(```|~~~)[^]*?^ *\1 *$/gm, '').replace(/^ *>.*$/gm, '');
    for (const m of plain.matchAll(/\b(?:reply|answer|say|type|tell me|write)\s+(?:back\s+)?(?:with\s+)?(?:just\s+)?\**["“]([^"”\n]{1,40})["”]/gi)) if (!/^[/!]/.test(m[1]) && !out.includes(m[1])) out.push(m[1]);
    const last = plain.trim().split(/\n\s*\n/).pop().trim();
    if (/^(?:do you )?(?:want me to|should i|shall i|ok(?:ay)? to|may i)\b[^?\n]*\?$/i.test(last) && !/\bor\b/i.test(last)) out.unshift('Yes');
    return out.slice(0, 4);
  }
  function sentWords(d) {
    if (d.state === 'taken') return { ok: true, text: 'Sent' };
    if (d.state === 'queued') return { ok: true, text: 'Sent. Claude takes it at its next step.' };
    return { ok: false, text: d.why || "It may not have gone. Look in the session before you send it again." };
  }
  /// A draft as it's kept: the words and what they're about. Anything else is taken as plain words.
  function readDraft(text) {
    try { const d = JSON.parse(text); if (d && typeof d.text === 'string' && Array.isArray(d.quotes)) return { text: d.text, quotes: d.quotes.filter((q) => q && typeof q.words === 'string') }; } catch (e) { /* plain */ }
    return { text: text || '', quotes: [] };
  }
  const writeDraft = (d) => d.text.trim() || d.quotes.length ? JSON.stringify(d) : '';
  /// Whether each question of a card has its answer.
  const answered = (questions, picks) => questions.length > 0 && questions.every((q, i) => { const p = picks[i] || {}, n = (p.chosen || []).length, own = (p.own || '').trim(); return own ? !q.many && !n : q.many ? n > 0 : n === 1; });
  function pickOption(q, p, i) {
    const has = (p.chosen || []).includes(i);
    return { chosen: q.many ? (has ? p.chosen.filter((x) => x !== i) : [...(p.chosen || []), i].sort((a, b) => a - b)) : has ? [] : [i], own: '' };
  }

  return { diffRows, sideRows, LABELS, expected, sentWords, readDraft, writeDraft, answered, pickOption, kind, parts, clock, when, ago, stepName, terms, fold, laterTime, laterChoices, filesLine, count, undoWords, KEYS };
})();
