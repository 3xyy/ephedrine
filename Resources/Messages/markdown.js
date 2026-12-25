'use strict';
// Markdown to HTML for the Messages page. A message is untrusted text: every
// character goes through esc(), only the tags written here come out, links
// open http, https and mailto only, and pictures from the web aren't loaded.
// Tested from Tests/EphedrineCoreTests/MessagesPageTests.swift.
var Markdown = (function () {
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
  const SHELL = ['bash', 'sh', 'zsh', 'shell'];

  // ── Lines ──

  // Code blocks first, by the same rules as shellBlocks() in MessageBoard.swift: the app
  // and the page have to mean the same command.
  function lines(text) {
    const out = [];
    let open = null, body = [];
    for (const raw of text.split('\n')) {
      const line = raw.endsWith('\r') ? raw.slice(0, -1) : raw;
      const trimmed = line.replace(/^ +/, ''), indent = line.length - trimmed.length, mark = trimmed[0] || ' ';
      let run = 0;
      while (run < trimmed.length && trimmed[run] === mark) run++;
      if (open) {
        if (mark === open.mark && run >= open.run && /^[ \t]*$/.test(trimmed.slice(run)) && indent < open.indent + 4) { out.push({ code: body.join('\n'), lang: open.lang, indent: open.indent, closed: true }); open = null; }
        else { body.push(line.slice(Math.min(indent, open.indent))); }
      } else if ((mark === '`' || mark === '~') && run >= 3 && !(mark === '`' && trimmed.slice(run).includes('`'))) {
        open = { mark, run, indent, lang: /^[ \t]*([^ \t{]*)/.exec(trimmed.slice(run))[1].toLowerCase() };
        body = [];
      } else { out.push(line); }
    }
    if (open) out.push({ code: body.join('\n'), lang: open.lang, indent: open.indent, closed: false });
    return out;
  }
  const isShell = (l) => typeof l === 'object' && l.closed && SHELL.includes(l.lang) && /[^ \t\n]/.test(l.code);
  const shell = (text) => lines(text).filter(isShell).map((l) => l.code);

  // ── Inside a line ──

  const PUNCT = /[!-/:-@[-`{-~]/;
  function safeLink(u) { return /^(https?:\/\/|mailto:)[^\s"<>\\]+$/i.test(u) ? u : null; }
  const link = (u, inner, title) => '<a href="' + esc(u) + '" target="_blank" rel="noopener noreferrer"' + (title ? ' title="' + esc(title) + '"' : '') + '>' + inner + '</a>';

  // text -> { html, plain }
  function inline(s, depth) {
    depth = depth || 0;
    let html = '', plain = '', i = 0;
    const put = (t) => { html += esc(t); plain += t; };
    const none = {};   // marks that have no end after here, so a text full of stars stays quick
    const word = (c) => !!c && /[\p{L}\p{N}_]/u.test(c);
    while (i < s.length) {
      const c = s[i];
      if (c === '\\' && i + 1 < s.length) {
        if (s[i + 1] === '\n') { html += '<br>'; plain += '\n'; i += 2; continue; }
        if (PUNCT.test(s[i + 1])) { put(s[i + 1]); i += 2; continue; }
      }
      if (c === '\n') { html += '<br>'; plain += '\n'; i++; continue; }
      if (c === '`') {
        let n = 1; while (s[i + n] === '`') n++;
        let j = none['`' + n] ? -1 : i + n;
        while (j !== -1) {
          j = s.indexOf('`'.repeat(n), j);
          if (j === -1) break;
          let m = n; while (s[j + m] === '`') m++;
          if (m === n) break;
          j += m;
        }
        if (j === -1) { none['`' + n] = true; put('`'.repeat(n)); i += n; continue; }
        let code = s.slice(i + n, j).replace(/\n/g, ' ');
        if (code.length > 2 && code[0] === ' ' && code.endsWith(' ') && code.trim()) code = code.slice(1, -1);
        html += '<code>' + esc(code) + '</code>'; plain += code; i = j + n; continue;
      }
      if (c === '<') {
        const br = /^<br\s*\/?>/i.exec(s.slice(i, i + 8));
        if (br) { html += '<br>'; plain += '\n'; i += br[0].length; continue; }
        const m = /^<((?:https?:\/\/|mailto:)[^\s<>]+)>/i.exec(s.slice(i, i + 2100));
        if (m && safeLink(m[1])) { html += link(m[1], esc(m[1])); plain += m[1]; i += m[0].length; continue; }
      }
      if (c === '[' || (c === '!' && s[i + 1] === '[')) {
        const at = i + (c === '!' ? 2 : 1), foot = c === '[' && /^\[\^([^\]\s]{1,40})\]/.exec(s.slice(i, i + 50));
        if (foot) { html += '<sup>' + esc(foot[1]) + '</sup>'; plain += '[' + foot[1] + ']'; i += foot[0].length; continue; }
        const l = depth < 8 && !none[']('] ? readLink(s, at) : null;
        if (l) {
          const inner = inline(l.text, depth + 1), to = safeLink(l.to);
          if (c === '!') { const name = 'Picture: ' + (inner.plain || l.to); html += to ? link(to, esc(name), l.title) : '<span class="path" title="' + esc(l.to) + '">' + esc(name) + '</span>'; plain += name; }
          else { html += to ? link(to, inner.html, l.title) : '<span class="path" title="' + esc(l.to) + '">' + inner.html + '</span>'; plain += inner.plain; }
          i = l.end; continue;
        }
        if (s.indexOf('](', at) === -1) none[']('] = true;
      }
      if (c === 'h' && !word(s[i - 1])) {
        const m = /^https?:\/\/[^\s<>"`]+/i.exec(s.slice(i, i + 2100));
        if (m) {
          let u = m[0].replace(/[.,;:!?'*_~\u2019\u201d]+$/, '');
          while (u.endsWith(')') && u.split(')').length > u.split('(').length) u = u.slice(0, -1).replace(/[.,;:!?'*_~]+$/, '');
          if (u.length > 8 && safeLink(u)) { html += link(u, esc(u)); plain += u; i += u.length; continue; }
        }
      }
      if ((c === '*' || c === '_' || c === '~') && depth < 8) {
        let n = 1; while (s[i + n] === c) n++;
        const after = s[i + n], opens = after && !/\s/.test(after) && !(c === '_' && word(s[i - 1]));
        const size = c === '~' ? (n === 2 ? 2 : 0) : Math.min(n, 3);
        if (opens && size && n <= 3 && !none[c + size]) {
          const end = closing(s, i + n, c, size);
          if (end > 0) {
            const inner = inline(s.slice(i + n, end), depth + 1);
            const tag = c === '~' ? ['<s>', '</s>'] : size === 1 ? ['<em>', '</em>'] : size === 2 ? ['<strong>', '</strong>'] : ['<strong><em>', '</em></strong>'];
            html += tag[0] + inner.html + tag[1]; plain += inner.plain; i = end + size; continue;
          }
          none[c + size] = true;
        }
        put(c.repeat(n)); i += n; continue;
      }
      let j = i + 1;
      while (j < s.length && !/[\\\n`<[!*_~h]/.test(s[j])) j++;
      put(s.slice(i, j)); i = j;
    }
    return { html, plain };
  }

  function closing(s, from, c, size) {
    let i = from;
    while (i < s.length) {
      if (s[i] === '\\') { i += 2; continue; }
      if (s[i] === '`') {   // not inside code
        let n = 1; while (s[i + n] === '`') n++;
        const j = s.indexOf('`'.repeat(n), i + n);
        i = j === -1 ? i + n : j + n; continue;
      }
      if (s[i] === c) {
        let n = 1; while (s[i + n] === c) n++;
        const next = s[i + n];
        if (i > from && !/\s/.test(s[i - 1]) && (n === size || (n === 3 && size < 3)) && !(c === '_' && next && /[\p{L}\p{N}]/u.test(next))) return i;
        i += n; continue;
      }
      if (s[i] === '\n' && s[i + 1] === '\n') return -1;
      i++;
    }
    return -1;
  }

  function readLink(s, at) {
    let deep = 0, i = at;
    const stop = Math.min(s.length, at + 2000);
    for (; i < stop; i++) {
      if (s[i] === '\\') { i++; continue; }
      if (s[i] === '[') deep++;
      if (s[i] === ']') { if (!deep) break; deep--; }
    }
    if (s[i] !== ']' || s[i + 1] !== '(') return null;
    const m = /^\(\s*(?:<([^<>\n]*)>|((?:[^\s()\\]|\\.|\((?:[^\s()\\]|\\.)*\))*))(?:\s+(?:"([^"\n]*)"|'([^'\n]*)'))?\s*\)/.exec(s.slice(i + 1, i + 3000));
    return m ? { text: s.slice(at, i), to: m[1] !== undefined ? m[1] : m[2], title: m[3] || m[4] || '', end: i + 1 + m[0].length } : null;
  }

  // ── Blocks ──

  const MARK = /^( *)([-*+]|\d{1,9}[.)])( +|$)/;
  const RULE = /^ {0,3}([-*_])( *\1){2,} *$/;
  const HEAD = /^ {0,3}(#{1,6})(?: +(.*?))?(?: +#+)? *$/;
  const TABLE = /^ *\|? *:?-+:? *(\| *:?-+:? *)*\|? *$/;
  const NOTES = { NOTE: 'Note', TIP: 'Tip', IMPORTANT: 'Important', WARNING: 'Warning', CAUTION: 'Caution' };
  const blank = (l) => typeof l === 'string' && !l.trim();
  const indentOf = (l) => typeof l === 'object' ? l.indent : l.length - l.replace(/^ +/, '').length;
  const dedent = (l, n) => typeof l === 'object' ? { ...l, indent: Math.max(0, l.indent - n) } : l.slice(Math.min(n, indentOf(l)));
  const starts = (l) => typeof l === 'object' || HEAD.test(l) || RULE.test(l) || /^ {0,3}>/.test(l) || MARK.test(l);

  function cells(l) {
    const out = [''];
    let code = false, t = l.trim();
    if (t.startsWith('|')) t = t.slice(1);
    if (t.endsWith('|') && !t.endsWith('\\|')) t = t.slice(0, -1);
    for (let i = 0; i < t.length; i++) {
      if (t[i] === '\\' && t[i + 1] === '|') { out[out.length - 1] += '|'; i++; continue; }
      if (t[i] === '`') code = !code && t.indexOf('`', i + 1) !== -1;
      if (t[i] === '|' && !code) out.push(''); else out[out.length - 1] += t[i];
    }
    return out.map((c) => c.trim());
  }

  // html, and `parts`: the plain text of everything a comment can be on, by its data-b
  function parse(text) {
    const parts = [], commands = [];
    const part = (plain) => { parts.push(plain); return ' data-b="' + (parts.length - 1) + '"'; };
    const code = (l) => {
      const run = isShell(l) ? commands.push(l.code) - 1 : -1;
      return '<div class="code"' + part(l.code) + (run >= 0 ? ' data-run="' + run + '"' : '') + '><div class="lang">' + esc(l.lang || 'text') + '<button type="button" data-act="copycode">Copy</button></div><pre>' + esc(l.code) + '</pre></div>';
    };
    function blocks(ls, deep) {
      let out = '', i = 0;
      while (i < ls.length) {
        const l = ls[i];
        if (typeof l === 'object') { out += code(l); i++; continue; }
        if (!l.trim()) { i++; continue; }
        if (RULE.test(l)) { out += '<hr>'; i++; continue; }
        const h = HEAD.exec(l);
        if (h) { const t = inline(h[2] || ''); out += '<h' + h[1].length + part(t.plain) + '>' + t.html + '</h' + h[1].length + '>'; i++; continue; }
        if (/^ {0,3}>/.test(l) && deep < 12) {
          const inner = [];
          while (i < ls.length && typeof ls[i] === 'string' && /^ {0,3}>/.test(ls[i])) inner.push(ls[i++].replace(/^ {0,3}> ?/, ''));
          const n = /^\[!(\w+)\]\s*$/.exec(inner[0] || ''), kind = n && NOTES[n[1].toUpperCase()];
          out += kind ? '<div class="callout ' + kind.toLowerCase() + '"><b>' + kind + '</b>' + blocks(inner.slice(1), deep + 1) + '</div>' : '<blockquote>' + blocks(inner, deep + 1) + '</blockquote>';
          continue;
        }
        if (MARK.test(l) && deep < 12) { const r = list(ls, i, deep); out += r.html; i = r.next; continue; }
        if (l.includes('|') && typeof ls[i + 1] === 'string' && ls[i + 1].includes('-') && TABLE.test(ls[i + 1])) {
          const head = cells(l), rule = cells(ls[i + 1]);
          if (head.length === rule.length && (head.length > 1 || l.trim().startsWith('|'))) {
            const side = rule.map((c) => c.endsWith(':') ? (c.startsWith(':') ? ' class="mid"' : ' class="right"') : '');
            const row = (cs, tag) => { const ts = head.map((_, n) => inline(cs[n] || '')); return '<tr' + part(ts.map((t) => t.plain).join(' | ')) + '>' + ts.map((t, n) => '<' + tag + side[n] + '>' + t.html + '</' + tag + '>').join('') + '</tr>'; };
            out += '<div class="table"><button type="button" data-act="copytable">Copy</button><table><thead>' + row(head, 'th') + '</thead><tbody>';
            i += 2;
            while (i < ls.length && typeof ls[i] === 'string' && ls[i].includes('|') && ls[i].trim()) out += row(cells(ls[i++]), 'td');
            out += '</tbody></table></div>';
            continue;
          }
        }
        const para = [l];
        i++;
        while (i < ls.length && !blank(ls[i]) && !starts(ls[i])) para.push(ls[i++]);
        const foot = /^\[\^([^\]\s]{1,40})\]: */.exec(para[0]);
        if (foot) para[0] = para[0].slice(foot[0].length);
        const t = inline(para.map((p) => p.trim()).join('\n'));
        out += '<p' + part(t.plain) + (foot ? ' class="foot"><sup>' + esc(foot[1]) + '</sup> ' : '>') + t.html + '</p>';
      }
      return out;
    }
    function list(ls, i, deep) {
      const first = MARK.exec(ls[i]), base = first[1].length, numbered = /\d/.test(first[2]);
      let html = numbered ? '<ol' + (parseInt(first[2], 10) !== 1 ? ' start="' + parseInt(first[2], 10) + '"' : '') + '>' : '<ul>';
      while (i < ls.length) {
        const m = typeof ls[i] === 'string' && MARK.exec(ls[i]);
        if (!m || m[1].length < base || m[1].length > base + 3 || /\d/.test(m[2]) !== numbered || RULE.test(ls[i])) break;
        const inner = m[1].length + m[2].length + (m[3].length > 4 ? 1 : Math.max(1, m[3].length)), body = [ls[i].slice(m[0].length)];
        i++;
        while (i < ls.length) {
          const l = ls[i];
          if (blank(l)) {   // a blank line belongs to the item when what follows does
            let j = i; while (j < ls.length && blank(ls[j])) j++;
            if (j < ls.length && indentOf(ls[j]) >= Math.min(inner, base + 2)) { body.push(''); i = j; continue; }
            break;
          }
          if (indentOf(l) >= Math.min(inner, base + 2) || (typeof l === 'object' && indentOf(l) > base)) { body.push(dedent(l, inner)); i++; continue; }
          if (typeof l === 'string' && !starts(l) && !blank(ls[i - 1])) { body.push(l.trim()); i++; continue; }
          break;
        }
        const task = /^\[([ xX])\] +/.exec(typeof body[0] === 'string' ? body[0] : '');
        if (task) body[0] = body[0].slice(task[0].length);
        html += '<li' + (task ? ' class="task"><span class="box' + (task[1] === ' ' ? '' : ' on') + '" role="img" aria-label="' + (task[1] === ' ' ? 'Not done' : 'Done') + '"></span>' : '>') + blocks(body, deep + 1) + '</li>';
        let j = i; while (j < ls.length && blank(ls[j])) j++;
        const more = j < ls.length && typeof ls[j] === 'string' && MARK.exec(ls[j]);
        if (more && more[1].length >= base && more[1].length <= base + 3 && /\d/.test(more[2]) === numbered) i = j;
      }
      return { html: html + (numbered ? '</ol>' : '</ul>'), next: i };
    }
    const html = blocks(lines(text), 0);
    return { html, parts, commands };
  }

  /// One line without marks, for a folded message.
  function snippet(text, max) {
    const t = parse(text).parts.filter((p) => p.trim()).join(' ').replace(/\s+/g, ' ').trim();
    if (t.length <= max) return t;
    const cut = t.slice(0, max), at = cut.lastIndexOf(' ');
    return (at > max * 0.6 ? cut.slice(0, at) : cut) + '…';
  }

  return { esc, shell, inline: (s) => inline(s), parse, snippet };
})();
