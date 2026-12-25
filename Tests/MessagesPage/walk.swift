import Foundation

// Uses the page like you would, and looks at what's there after each step.
let card = "(id => document.querySelector('[data-id=\"' + id + '\"]'))"
@MainActor func press(_ k: String, _ more: String = "") async { _ = await js("(document.activeElement || document.body).dispatchEvent(new KeyboardEvent('keydown', { key: '\(k)', bubbles: true, cancelable: true, \(more) }))") }
@MainActor func click(_ sel: String) async { _ = await js("const e = document.querySelector(`\(sel)`); if (!e) throw new Error('nothing at \(sel.replacingOccurrences(of: "'", with: ""))'); e.click()") }
let atNew = "Math.abs(document.querySelector('.divider').getBoundingClientRect().top - document.querySelector('main').getBoundingClientRect().top - 12) < 3 || document.querySelector('main').scrollTop + document.querySelector('main').clientHeight >= document.querySelector('main').scrollHeight - 2"
/// Claude says something more in a chat.
func add(_ sid: String, _ project: String, _ text: String) {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let l = try! JSONSerialization.data(withJSONObject: ["type": "assistant", "uuid": UUID().uuidString, "timestamp": f.string(from: Date()), "message": ["role": "assistant", "stop_reason": "end_turn", "content": [["type": "text", "text": text]]]]) + Data("\n".utf8)
    let h = FileHandle(forWritingAtPath: "\(home)/.claude/projects/-Users-me-\(project)/\(sid).jsonl")!; h.seekToEndOfFile(); h.write(l); try! h.close()
}
@MainActor func run() async {
    await wait("cards", "document.querySelectorAll('article').length > 2 && !messagesPage.state.loading")
    _ = await js("window.errors = []; addEventListener('error', e => errors.push(e.message)); addEventListener('unhandledrejection', e => errors.push(String(e.reason)))")
    await shot("you-light"); await shot("you-dark", dark: true)
    // The oldest on top, the newest at the bottom, and it opens at what's new.
    await check("in order of time", "messagesPage.state.rows.every((r, i, a) => !i || (r.back || r.at) >= (a[i - 1].back || a[i - 1].at)) && [...document.querySelectorAll('#list [data-id]')].map(e => e.dataset.id).join() === messagesPage.state.rows.map(r => r.id).join()")
    await check("opens at what's new", "\(atNew)")
    // The text runs differently in the same moment as the list moves, as on opening a window that gets its size: what you read stays where it is.
    await press("2"); await wait("everything", "messagesPage.state.view === 'all' && !messagesPage.state.entered && document.querySelector('.divider')")
    for (how, before, then) in [("in the same moment", "", ""), ("and something is drawn", "", "document.querySelector('[data-act=foldpins]').click();"), ("a moment later", "await tick();", "")] { for wide in ["420px", ""] {
        let off = await js("const m = document.querySelector('main'), y = () => document.querySelector('.divider').getBoundingClientRect().top - m.getBoundingClientRect().top, tick = () => new Promise(r => setTimeout(r, 120)); m.scrollTop -= 300; await tick(); const all = m.scrollHeight; messagesPage.state.entered = true; messagesPage.state.stamp = null; await messagesPage.load(); for (let i = 0; messagesPage.state.entered && i < 40; i++) await tick(); const was = y(); \(before) document.querySelector('#right').style.maxWidth = '\(wide)'; \(then) await tick(); return [was, y(), Math.abs(m.scrollHeight - all)]") as? [Double] ?? []
        if off.count != 3 || abs(off[0] - 12) > 1 || abs(off[1] - 12) > 2 || off[2] < 100 { print("FAIL: held while the width changed, \(how) (before, after, height changed by)", off); fails += 1 }
    } }
    await press("1"); await wait("for you", "messagesPage.state.view === 'you' && !messagesPage.state.entered && document.querySelector('#list article.new')")
    await check("nothing is empty above a message", "[...document.querySelectorAll('#list article .top')].every(e => e.getBoundingClientRect().height < 36)")
    await check("the command is exact", "[...document.querySelectorAll('#list .command pre')].some(p => p.textContent === 'cd ~/website && npx preview-tool login --name \"My <b>site</b>\"')")
    await check("a report with its agent's name", "[...document.querySelectorAll('article.new')].some(a => a.textContent.includes('Subagent report') && a.textContent.includes('tests'))")
    await check("nothing of a message ran", "!document.title.includes('owned') && !document.querySelector('#right img') && !document.querySelector('nav img') && !document.querySelector('a[href^=\"javascript\"]')")
    await check("a long one is cut", "document.querySelectorAll('#list .body.short').length === 1")
    await check("app mode", "document.documentElement.classList.contains('app')")
    // Only what's left to do, and nothing twice: a question is pinned, whole.
    await check("only what's left to do", "messagesPage.state.rows.every(r => r.shelf === 'new' ? r.isNew : r.shelf === 'waiting' && r.commands) && !document.querySelector('#list .fold, #list .day') && document.querySelector('#list').firstChild.matches('.divider.first')")
    await check("one bright Run for a command, at the top", "document.querySelector('#pins .pin .main[data-act=run]') && document.querySelector('#list [data-act=run]') && !document.querySelector('#list .command .main')")
    await click("#more"); await check("the rest is in a menu", "document.querySelectorAll('.sheet .choice').length === 2"); await press("Escape")
    // Read, undo, later, unread.
    await press("j"); await check("j picks the first in view", "document.querySelector('article.at')?.dataset.id === messagesPage.state.fresh")
    let first = await js("return document.querySelector('article.at').dataset.id") as? String ?? "?"
    let second = await js("return messagesPage.state.rows[1].id") as? String ?? "?"
    await press("m"); await wait("read, and gone", "!messagesPage.state.rows.some(r => r.id === '\(first)') && !\(card)('\(first)')")
    await check("on to the next one", "document.querySelector('article.at')?.dataset.id === '\(second)'")
    await check("toast", "!document.querySelector('#toast').hidden && document.querySelector('#toast').textContent.includes('Message marked as read')")
    await press("z"); await wait("undo brings it back", "messagesPage.state.rows.find(r => r.id === '\(first)')?.isNew && \(card)('\(first)')"); await press("k"); await check("on it again", "document.querySelector('article.at').dataset.id === '\(first)'")
    await click("article.at [data-act=menu]"); await wait("the menu", "document.querySelectorAll('.sheet .choice').length >= 4"); await shot("menu"); await press("Escape")
    await press("h"); await wait("later opens", "document.querySelectorAll('.sheet .choice').length >= 3")
    _ = await js("const i = document.querySelector('.sheet input'); i.value = '45m'; i.dispatchEvent(new Event('input'))")
    await check("says when", "document.querySelector('.sheet p').textContent.startsWith('Comes back ')")
    await shot("later", dark: true)
    _ = await js("document.querySelector('.sheet input').dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }))")
    await wait("put off", "messagesPage.state.pinned.some(r => r.shelf === 'later' && Math.abs(r.until - Date.now() / 1000 - 2700) < 30)")
    await check("closed", "document.querySelector('#over').hidden")
    await check("not in the list any more", "!\(card)('\(first)')")
    _ = await js("messagesPage.state.at = null; document.querySelector('main').scrollTop = 1e6")
    await click("nav [data-act=putoff]"); await check("what was put off", "document.querySelectorAll('.sheet .choice').length === 1"); await click(".sheet .choice")
    await wait("brought back, in view", "!messagesPage.state.pinned.some(r => r.shelf === 'later') && document.querySelector('article.at .dot') && document.querySelector('article.at').dataset.id === '\(first)' && document.querySelector('#toast').textContent.includes('brought back')")
    // Several.
    _ = await js("for (const a of [...document.querySelectorAll('#list article.new, #list article.waiting:not(.fold)')].slice(0, 2)) a.dispatchEvent(new MouseEvent('click', { metaKey: true, bubbles: true }))")
    await check("two chosen", "document.querySelector('#picked').textContent.startsWith('2 chosen')"); await press("Escape")
    // Files.
    await check("which files changed isn't for you", "!document.querySelector('#list .fileline')"); await click("nav [data-session^=\"00000003\"]"); await press("2"); await wait("everything has them", "messagesPage.state.session && messagesPage.state.view === 'all' && !messagesPage.state.entered && document.querySelector('#list .fileline')")
    let old = await js("return messagesPage.state.at = messagesPage.state.rows.find(r => r.isNew && r.shelf === 'new').id") as? String ?? "?"
    await press("m"); await wait("read, and it stays here", "!messagesPage.state.rows.find(r => r.id === '\(old)').isNew"); await press("m"); await wait("m the other way", "messagesPage.state.rows.find(r => r.id === '\(old)').isNew")
    await click("#list article .fileline > [data-act=file]"); await wait("the change shows", "document.querySelector('.diff ins')?.textContent === 'return index.find(name)' && document.querySelector('.diff ins').dataset.show === '11'")
    await press("Escape"); await press("1"); await wait("back", "!messagesPage.state.session && messagesPage.state.view === 'you' && !messagesPage.state.entered && document.querySelector('#list article.new')")
    // Copy goes through the app; going there too.
    await click("#list article.new [data-act=menu]"); _ = await js("[...document.querySelectorAll('.sheet .choice')].find(b => b.textContent.startsWith('Go to session')).click()"); 
    // Search.
    _ = await js("const f = document.querySelector('#find'); f.value = '\"2 failed\"'; f.dispatchEvent(new Event('input'))")
    await wait("found in an output", "messagesPage.state.find && document.querySelector('.steps .extra.mono')"); await check("the line", "document.querySelector('.steps .extra.mono').textContent.includes('46 passed, 2 failed')")
    await click(".step > button"); await wait("whole step", "document.querySelectorAll('.step pre').length === 2 && document.querySelector('.step pre').textContent.includes('echo done')")
    await shot("search")
    _ = await js("const f = document.querySelector('#find'); f.value = 'index'; f.dispatchEvent(new Event('input'))"); await wait("words", "messagesPage.state.find === 'index' && messagesPage.state.rows.length >= 2 && !messagesPage.state.entered")
    _ = await js("document.querySelector('#find').dispatchEvent(new Event('input')); await new Promise(r => setTimeout(r, 260))"); await wait("the same words once more", "!messagesPage.state.entered")
    await check("the newest is in view", "document.querySelector('main').scrollTop + document.querySelector('main').clientHeight >= document.querySelector('main').scrollHeight - 2")
    await check("marked", "CSS.highlights.get('found') && CSS.highlights.get('found').size > 3")
    await press("Escape")
    // A session in order.
    await click("nav [data-session^=\"00000002\"]"); await wait("the session", "messagesPage.state.session && !document.querySelector('#bar').hidden")
    await press("2"); await wait("in order", "messagesPage.state.view === 'all' && !messagesPage.state.entered && document.querySelector('.divider')")
    await click("#bar [data-act=reports]"); await check("its agents' reports", "document.querySelectorAll('.sheet .choice').length === 1 && document.querySelector('.sheet .choice').textContent === 'tests' && document.querySelector('#bar [data-act=reports]').textContent === '1 report'"); await press("Escape")
    await check("what you typed is text", "[...document.querySelectorAll('.typed')].some(p => p.textContent.startsWith('Now the footer, <b>and</b> tests <img')) && !document.querySelector('main img') && !document.title.includes('owned')")
    await check("older ones are one line", "document.querySelectorAll('article.fold').length > 5")
    await check("a session opens at what's new", "\(atNew)")
    await shot("session"); await shot("session-dark", dark: true)
    // A command's message is read once; the command waits on.
    _ = await js("await fetch('/api/seen', { method: 'POST', body: JSON.stringify({ ids: messagesPage.state.rows.filter(r => r.commands).map(r => r.id) }) })"); await press("2"); await wait("only the report is new", "!messagesPage.state.entered && messagesPage.state.rows.filter(r => r.commands).every(r => r.seen && r.shelf === 'waiting' && !\(card)(r.id).querySelector('.dot')) && document.querySelector('.divider')")
    // Up a little: what's drawn again keeps its place, and the way down is there.
    _ = await js("const m = document.querySelector('main'); m.scrollTop -= 700; await new Promise(r => setTimeout(r, 80)); const e = [...document.querySelectorAll('#list article')].find(e => e.getBoundingClientRect().top > m.getBoundingClientRect().top); window.held = [e.dataset.id, e.getBoundingClientRect().top]; messagesPage.state.stamp = null; await messagesPage.load()")
    await check("keeps its place", "Math.abs(document.querySelector('#list [data-id=\"' + held[0] + '\"]').getBoundingClientRect().top - held[1]) < 2"); await check("the way down", "!document.querySelector('#down').hidden && /new$/.test(document.querySelector('#down').textContent)")
    // Only the page moves the list, never the browser too.
    await check("one mover", "await (async e => { const m = document.querySelector('main'), was = m.scrollTop, tick = () => new Promise(r => setTimeout(r, 120)); e.style.height = '700px'; await tick(); const now = m.scrollTop; e.style.height = ''; await tick(); return was > 700 && m.scrollTop === was && now === was; })(document.querySelector('#list > article'))")
    // A folded line that's in view opens downwards, one of which only the last bit shows opens above what you read.
    let g5 = "[...document.querySelectorAll('#list .steps > button')].find(b => b.textContent.includes('5 commands'))"
    for (off, moves) in [(-2, false), (17, true)] {
        let held = await js("const m = document.querySelector('main'), t = m.getBoundingClientRect().top, g = \(g5).closest('.steps'); m.scrollTop += g.getBoundingClientRect().top - t + \(off); await new Promise(r => setTimeout(r, 80)); const n = g.nextElementSibling, a = g.getBoundingClientRect().top, b = n.getBoundingClientRect().top; \(g5).click(); await new Promise(r => setTimeout(r, 80)); const G = \(g5).closest('.steps'); const out = [Math.abs(G.getBoundingClientRect().top - a) < 2, Math.abs(document.querySelector('#list [data-id=\"' + n.dataset.id + '\"]').getBoundingClientRect().top - b) < 2]; \(g5).click(); return JSON.stringify(out)") as? String
        if held != (moves ? "[false,true]" : "[true,false]") { print("FAIL: opened at the top edge, \(off):", held ?? "nil"); fails += 1 }
    }
    // Something above opens: what you're reading stays where it is.
    _ = await js("const m = document.querySelector('main'), t = m.getBoundingClientRect().top, g = [...document.querySelectorAll('#list .steps > button')].find(b => b.textContent.includes('5 commands')); m.scrollTop += g.getBoundingClientRect().bottom - t + 5; await new Promise(r => setTimeout(r, 80)); const e = [...document.querySelectorAll('#list article')].find(e => e.getBoundingClientRect().top > t); window.held = [e.dataset.id, e.getBoundingClientRect().top]; g.click()")
    await check("it opened above", "document.querySelectorAll('#list .step').length >= 5 && document.querySelector('#list .step').getBoundingClientRect().bottom < document.querySelector('main').getBoundingClientRect().top")
    await check("and nothing moved", "Math.abs(document.querySelector('#list [data-id=\"' + held[0] + '\"]').getBoundingClientRect().top - held[1]) < 2")
    _ = await js("[...document.querySelectorAll('#list .steps > button')].find(b => b.textContent.includes('5 commands')).click()")
    _ = await js("document.querySelector('main').scrollTop = 0"); await wait("far up", "!document.querySelector('#down').hidden")
    await click("#down"); _ = await js("for (let i = 0; i < 6; i++) { messagesPage.state.stamp = null; await messagesPage.load(); await new Promise(r => setTimeout(r, 25)); }"); await wait("down", "document.querySelector('#down').hidden && document.querySelector('main').scrollTop + document.querySelector('main').clientHeight >= document.querySelector('main').scrollHeight - 2")
    // At the bottom and away: nothing you haven't read is pushed out, however much follows it.
    let y = "(e => e.getBoundingClientRect().top - document.querySelector('main').getBoundingClientRect().top)"
    func late(_ from: Int) async {
        for i in from..<from + 6 { add("00000002-0000-4000-8000-000000000000", "website", "Late message \(i). " + String(repeating: "Something about the footer. ", count: 60)); try? await Task.sleep(nanoseconds: 300_000_000) }
        await wait("they came", "messagesPage.state.rows.filter(r => r.text.startsWith('Late message')).length === \(from + 5)")
    }
    await check("one is unread, in view", "messagesPage.state.rows.filter(r => r.isNew && r.shelf === 'new').length === 1 && \(y)(document.querySelector('.divider')) >= 0")
    _ = await js("const b = document.querySelector('#reply'); b.value = 'one\\n'.repeat(12); b.dispatchEvent(new Event('input', { bubbles: true })); await new Promise(r => setTimeout(r, 120)); window.lower = document.querySelector('main').clientHeight")
    await check("not when your reply grows either", "\(y)(document.querySelector('.divider')) >= 0 && lower < 180")
    _ = await js("const b = document.querySelector('#reply'); b.value = ''; b.dispatchEvent(new Event('input', { bubbles: true })); await new Promise(r => setTimeout(r, 120))")
    await late(1)
    await check("it's still in view", "\(y)(document.querySelector('.divider')) >= 0 && \(y)(document.querySelector('.divider')) < 30")
    await check("and it says how many follow", "/^[56] new$/.test(document.querySelector('#down').textContent)")
    // The same with nothing unread before: from the first of them on.
    await click(".divider [data-act=allread]"); await wait("all read", "!messagesPage.state.rows.some(r => r.isNew && r.shelf === 'new')")
    _ = await js("document.querySelector('main').scrollTop = 1e6; await new Promise(r => setTimeout(r, 80))")
    await late(7)
    await check("the first of them is in view", "(v => v >= 0 && v < 60)(\(y)(document.querySelector('#list [data-id=\"' + messagesPage.state.rows.find(r => r.text.startsWith('Late message 7')).id + '\"]')))")
    await click("article.fold button"); await check("opens", "document.querySelectorAll('article.fold').length > 4")
    await click(".steps > button"); await check("steps open", "document.querySelectorAll('.step').length >= 5")
    await shot("narrow", NSSize(width: 580, height: 700))
    await check("you can read what waits", "[...document.querySelectorAll('.pin:not(.open) .what')].length > 1 && [...document.querySelectorAll('.pin:not(.open) .what')].every(e => e.clientWidth > 150)")
    await check("the check comes where the time is", "[...document.querySelectorAll('.pin:not(.open) .end')].every(e => { const t = e.querySelector('time').getBoundingClientRect(), a = e.querySelector('.acts').getBoundingClientRect(); return Math.abs(t.right - a.right) < 1 && a.width < t.width + 1 && Math.abs(t.top + t.bottom - a.top - a.bottom) < 3 })")
    // Everything over all.
    await press("Escape"); await wait("all", "!messagesPage.state.session && !messagesPage.state.entered && messagesPage.state.view === 'all' && document.querySelector('#bar').hidden && document.querySelector('#list article.way')")
    await shot("everything", dark: true)
    // From a card to its place in the session.
    await press("1"); await wait("you", "messagesPage.state.view === 'you' && !messagesPage.state.entered && document.querySelector('article.new .place')")
    let id = await js("return document.querySelector('article.new').dataset.id") as? String ?? "?"
    await click("article.new .place"); await wait("jumps to it", "document.querySelector('article.at') && document.querySelector('article.at').dataset.id === '\(id)'")
    // To one in a folded line, and to a command among folded ones.
    for kind in ["note", "ran"] {
        let to = await js("const r = messagesPage.state.rows.find(r => r.kind === '\(kind)'); return r ? r.session + ' ' + r.id : ''") as? String ?? ""
        if to.isEmpty { continue }; let p = to.split(separator: " ")
        _ = await js("const b = document.createElement('button'); Object.assign(b.dataset, { act: 'show', session: '\(p[0])', to: '\(p[1])' }); document.querySelector('#list').append(b); b.click()")
        await wait("to a folded \(kind)", "document.querySelector('article.at')?.dataset.id === '\(p[1])' && !document.querySelector('article.at').classList.contains('fold') && !document.querySelector('#notice').textContent")
    }
    await press("?"); await wait("help", "document.querySelectorAll('.sheet dt').length > 10"); await shot("help"); await press("Escape")
    // Seen on sight: only in front.
    await press("1"); await wait("you", "messagesPage.state.view === 'you' && !messagesPage.state.entered")
    _ = await js("Object.defineProperty(document, 'hidden', { get: () => false, configurable: true }); messagesPage.state.session = null; await messagesPage.load()")
    let before = await js("return messagesPage.state.rows.filter(r => r.isNew && r.shelf === 'new').length") as? Int ?? 0
    try? await Task.sleep(nanoseconds: 1_800_000_000)
    await check("not seen while another app is in front", "messagesPage.state.rows.filter(r => r.isNew && r.shelf === 'new').length === \(before) && \(before) > 0")
    // Nor when you left the window open and went: not for a minute or more. Touch it, and it goes on.
    let left = await js("""
        document.hasFocus = () => true; window.clock = Date.now; Date.now = () => clock() + 61500;
        const m = document.querySelector('main').getBoundingClientRect(), e = [...document.querySelectorAll('#list article.new')].find(e => !e.querySelector('.short')); e.scrollIntoView({ block: 'center' });
        const b = e.getBoundingClientRect(); return b.top >= m.top && b.bottom <= m.bottom ? e.dataset.id : '?'
        """) as? String ?? "?"
    try? await Task.sleep(nanoseconds: 1_900_000_000); await check("not read while you're gone", "messagesPage.idle() > 60 && !messagesPage.state.seen.has('\(left)') && messagesPage.state.rows.find(r => r.id === '\(left)').isNew")
    _ = await js("Date.now = clock; window.dispatchEvent(new Event('pointermove'))"); await wait("read when you're back", "messagesPage.state.seen.has('\(left)')")
    // One that's cut off isn't read by looking at what's left of it, and an open one only once you've been at its end.
    let gone = await js("document.hasFocus = () => true; const e = document.querySelector('#list article.new .body.short').closest('article'); e.scrollIntoView(); return e.dataset.id") as? String ?? "?"
    let end = "(\(card)('\(gone)').getBoundingClientRect().bottom - document.querySelector('main').getBoundingClientRect().bottom)"
    try? await Task.sleep(nanoseconds: 1_400_000_000); _ = await js("\(card)('\(gone)').scrollIntoView({ block: 'end' })")
    try? await Task.sleep(nanoseconds: 700_000_000); await check("a cut one isn't read", "!messagesPage.state.seen.has('\(gone)') && \(card)('\(gone)').querySelector('.short') && \(end) < 2")
    await click("#list [data-id=\"\(gone)\"] [data-act=open]"); _ = await js("\(card)('\(gone)').scrollIntoView()")
    try? await Task.sleep(nanoseconds: 1_700_000_000); await check("not read before you've seen its end", "!messagesPage.state.seen.has('\(gone)') && \(end) > 2")
    _ = await js("\(card)('\(gone)').scrollIntoView({ block: 'end' })"); await wait("read once you have", "!messagesPage.state.rows.find(r => r.id === '\(gone)').isNew")
    await check("it stays while you're there", "\(card)('\(gone)') && !\(card)('\(gone)').querySelector('.dot')")
    func again() async {
        _ = await js("for (const [p, d] of [['move', { to: 'back' }], ['seen', {}]]) await fetch('/api/' + p, { method: 'POST', body: JSON.stringify({ ids: ['\(gone)'], ...d }) }); messagesPage.state.kept.add('\(gone)'); messagesPage.state.stamp = null; await messagesPage.load()")
        await wait("there again, read", "\(card)('\(gone)') && !\(card)('\(gone)').querySelector('.dot')")
    }
    // Elsewhere and back: what you had read is gone, and Everything still has it.
    _ = await js("document.hasFocus = () => false"); await press("2"); await wait("everything still has it", "messagesPage.state.view === 'all' && !messagesPage.state.entered && \(card)('\(gone)')")
    await press("1"); await wait("gone when you come back", "messagesPage.state.view === 'you' && !messagesPage.state.entered && document.querySelector('#list article') && !\(card)('\(gone)')")
    await again(); _ = await js("document.hasFocus = () => true")
    // Away for a while: the same.
    _ = await js("window.clock = Date.now; Date.now = () => clock() + 700000; window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift' })); Date.now = clock; window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift' }))")
    await wait("gone when you've been away", "!\(card)('\(gone)')")
    await again()
    await check("what waits stays new", "document.querySelectorAll('.pin').length === 3")
    _ = await js("window.asked = []; const f = window.fetch; window.fetch = (u, o) => { asked.push(JSON.parse(o.body).idle); return f(u, o); }")
    await wait("it says how long you've been away", "asked.some(n => n >= 2)", 8)
    _ = await js("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift' }))")
    await check("until you touch it", "messagesPage.idle() === 0")
    // Marked as unread by hand, it stays so while you look at it.
    let read = await js("return messagesPage.state.rows.find(r => !r.isNew && r.shelf === 'new').id") as? String ?? "?"
    _ = await js("const e = document.querySelector('#list [data-id=\"\(read)\"]'); e.scrollIntoView(); e.querySelector('[data-act=menu]').click(); [...document.querySelectorAll('.sheet .choice')].find(b => b.textContent.startsWith('Mark as unread')).click()")
    await wait("unread", "messagesPage.state.rows.find(r => r.id === '\(read)').isNew"); _ = await js("\(card)('\(read)').querySelector('[data-act=open]')?.click(); \(card)('\(read)').scrollIntoView()"); try? await Task.sleep(nanoseconds: 1_400_000_000)
    _ = await js("\(card)('\(read)').scrollIntoView({ block: 'end' })"); try? await Task.sleep(nanoseconds: 700_000_000); await check("still unread", "messagesPage.state.rows.find(r => r.id === '\(read)').isNew && !messagesPage.state.seen.has('\(read)')")
    _ = await js("document.hasFocus = () => false")
    await click(".divider [data-act=allread]"); await wait("all read", "!messagesPage.state.rows.some(r => r.isNew && r.shelf === 'new')")
    await check("and gone, but not what waits", "!document.querySelector('#list article') && document.querySelectorAll('.pin').length === 3 && document.querySelector('.caught p').textContent === 'Nothing else is new.'"); await shot("nothing-new")
    await click(".caught [data-act=whole]"); await wait("they're all in Everything", "messagesPage.state.view === 'all' && !messagesPage.state.session && document.querySelectorAll('#list article.done, #list article.new').length > 3"); await press("1"); await wait("for you", "messagesPage.state.view === 'you'")
    // A session with nothing new opens as the chat it is, and the way back is to what you chose.
    _ = await js("[...document.querySelectorAll('nav [data-session]')].find(b => b.textContent.includes('Faster recipe search')).click()"); await wait("the whole chat", "messagesPage.state.session && messagesPage.state.view === 'all' && !messagesPage.state.entered && document.querySelector('#list').textContent.includes('4 times faster')")
    await press("1"); await wait("nothing for you there", "messagesPage.state.view === 'you' && document.querySelector('.caught')?.textContent === 'Nothing new in this session.Show the whole chat'")
    await click(".caught [data-act=whole]"); await wait("and back", "messagesPage.state.session && messagesPage.state.view === 'all'")
    await click("nav button"); await wait("all of them", "!messagesPage.state.session && !messagesPage.state.entered && messagesPage.state.view === 'you'")
    // Commands are a line each, also when nothing else waits, and one click away from being gone.
    _ = await js("await fetch('/api/move', { method: 'POST', body: JSON.stringify({ ids: messagesPage.state.pinned.filter(r => !r.commands).map(r => r.id), to: 'done' }) })")
    await wait("commands alone stay closed", "document.querySelectorAll('.pin').length === 2 && !document.querySelector('.pin.open')")
    _ = await js("document.querySelector('.pin [data-act=read]').dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 2 }))"); try? await Task.sleep(nanoseconds: 400_000_000); await check("not by the second click of two", "document.querySelectorAll('.pin').length === 2")
    await click(".pin [data-act=read]"); await wait("one is gone", "document.querySelectorAll('.pin').length === 1")
    _ = await js("for (const r of messagesPage.state.pinned) await fetch('/api/move', { method: 'POST', body: JSON.stringify({ ids: [r.id], to: 'done' }) })")
    await wait("all caught up", "document.querySelector('.caught p')?.textContent === \"You're all caught up.\" && document.querySelector('#pins').hidden")
    await click(".caught [data-act=whole]"); await wait("what's done is quiet", "messagesPage.state.view === 'all' && !messagesPage.state.entered && document.querySelector('#list [data-act=run]') && document.querySelector('#list [data-act=copyrun]') && !document.querySelector('#list .command .main')")
    await check("no errors", "errors.length === 0"); if let e = await js("return errors.join('; ')") as? String, !e.isEmpty { print("errors:", e) }
    print("went to:", c.went)
}
