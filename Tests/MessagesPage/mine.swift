import Foundation

/// Draws every one of your own chats, whole, and prints counts, never text: is each message there, and each of its words?
@MainActor func mine() async {
    MessagesAPI.shared.controller = c
    await wait("the page", "window.messagesPage")
    _ = await js("window.bad = []; window.addEventListener('error', (e) => bad.push(e.message)); window.addEventListener('unhandledrejection', (e) => bad.push(String(e.reason)))")
    await wait("your chats", "messagesPage.state.sessions.length && !messagesPage.state.loading", 40)
    let ids = await js("return messagesPage.state.sessions.map(s => s.id)") as? [String] ?? []
    var rows = 0, slowest = 0.0, most = 0
    for (n, id) in ids.enumerated() {
        let got = try? await w.web!.callAsyncJavaScript("""
        const s = messagesPage.state, t = performance.now();
        Object.assign(s, { view: 'all', session: id, find: '', limit: 5000, at: null, fresh: null, entered: true }); s.open.clear();
        const drawn = async (ok) => { for (let i = 0; i < 20; i++) { await messagesPage.load(); if (ok()) return; } };   // the page asks by itself too, and the newest question wins
        await drawn(() => JSON.parse(s.key)[1] === id);
        const took = performance.now() - t;
        for (const b of document.querySelectorAll('[data-act=group][aria-expanded=false]')) s.open.add(b.dataset.key);
        for (const r of s.rows) if (r.kind !== 'ran') s.open.add(r.id);
        await drawn(() => { s.stamp = null; return !document.querySelector('[data-act=group][aria-expanded=false], article.fold'); });
        const cards = new Map([...document.querySelectorAll('#list article')].map((e) => [e.dataset.id, e])), words = (t) => t.toLowerCase().match(/[\\p{L}\\p{N}]+/gu) || [];
        let lost = 0, short = {};
        for (const r of s.rows) {
            const e = cards.get(r.id);
            if (!e) { lost++; continue; }
            if (r.kind === 'ran' || r.kind === 'edited') continue;
            const there = new Set(words(e.textContent + ' ' + [...e.querySelectorAll('[href], [title], [data-lang]')].map((x) => (x.getAttribute('href') || '') + ' ' + (x.title || '')).join(' ') + ' ' + [...e.querySelectorAll('ol')].map((o) => [...o.children].map((_, i) => o.start + i).join(' ')).join(' ')));   // the browser draws a list's numbers itself
            const all = there.size ? [...there].join(' ') : '', gone = words(r.text.replace(/<br *\\/?>/gi, ' ')).filter((w) => !there.has(w) && !all.includes(w));
            if (gone.length) short[r.kind] = (short[r.kind] || 0) + 1, (window.gone = window.gone || []).push([s.sessions.findIndex((x) => x.id === id), r.id, gone.length, r.text.length, [...new Set(gone)].slice(0, 6).join(' ').slice(0, 80)]);
        }
        return { rows: s.rows.length, cards: cards.size, lost, short: Object.entries(short).map((x) => x.join(' ')).join(', '), took, session: s.session === id, more: s.more };
        """, arguments: ["id": id], contentWorld: .page) as? [String: Any]
        guard let got, got["session"] as? Bool == true else { print("FAIL: chat", n + 1, "can't be drawn"); fails += 1; continue }
        let r = got["rows"] as? Int ?? 0, took = got["took"] as? Double ?? 0, short = got["short"] as? String ?? ""
        rows += r; if took > slowest { slowest = took; most = r }
        if got["lost"] as? Int != 0 || got["cards"] as? Int != r || !short.isEmpty { print("FAIL: chat", n + 1, "of", r, "messages:", got["cards"] ?? "?", "cards,", got["lost"] ?? "?", "missing; without all their words:", short); fails += 1 }
    }
    // Files and Changes of each: how long they take, and whether the lines shown add up to the numbers next to a file's name.
    let shelf = try? await w.web!.callAsyncJavaScript("""
    const api = async (p, b) => { const r = await fetch('/api/' + p, { method: 'POST', body: JSON.stringify(b) }); if (!r.ok) throw new Error(r.status); return r.json(); };
    const o = { files: 0, aside: 0, links: 0, changed: 0, slowest: 0, slowestPart: 0, off: 0, none: 0, failed: 0 }, count = (parts, c) => parts.flatMap((p) => p.hunks || []).flatMap((k) => k.lines).filter((l) => l[0] === c).length;
    for (const id of ids) {
        let t = performance.now(), d;
        try { d = await api('shelf', { session: id }); } catch (e) { o.failed++; continue; }
        o.slowest = Math.max(o.slowest, performance.now() - t); o.files += d.files.length; o.aside += d.files.filter((f) => f.aside).length; o.links += d.links.length; o.changed += d.changed.length;
        for (const f of d.changed.slice(0, 40)) {
            t = performance.now();
            try { const p = (await api('parts', { session: id, id: f.id, n: f.n, changed: f.changed })).parts; if (!p.length) o.none++; else if (p.length < 100 && (count(p, '+') !== f.added || count(p, '-') !== f.removed)) o.off++; } catch (e) { o.failed++; }
            o.slowestPart = Math.max(o.slowestPart, performance.now() - t);
        }
    }
    return Object.entries(o).map(([k, v]) => k + ' ' + Math.round(v)).join(', ');
    """, arguments: ["ids": ids], contentWorld: .page) as? String
    print("files and changes:", shelf ?? "FAIL: nothing came"); if shelf?.hasSuffix("failed 0") != true { fails += 1 }
    let bad = await js("return bad.length + ' ' + bad.slice(0, 3).join(' | ')") as? String ?? "?"
    if !bad.hasPrefix("0 ") { print("FAIL: errors", bad); fails += 1 }
    if let g = await js("return JSON.stringify((window.gone || []).slice(0, 40))") as? String, g != "[]" { try? g.write(toFile: out + "/gone.json", atomically: true, encoding: .utf8) }
    print("chats", ids.count, "messages", rows, "slowest", Int(slowest), "ms for", most)
}
