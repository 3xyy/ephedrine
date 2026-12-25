import Foundation

/// Commands that Claude hands you: run from the page, and what they print, word for word. And answers of one click.
@MainActor func runs() async {
    MessagesAPI.shared.controller = c
    await wait("cards", "window.messagesPage && document.querySelectorAll('#list article').length > 2 && !messagesPage.state.loading")
    _ = await js("window.errors = []; addEventListener('error', e => errors.push(e.message)); addEventListener('unhandledrejection', e => errors.push(String(e.reason))); window.copied = []; window.lose = 0; const f = window.fetch; window.fetch = async (u, o) => { if (u === '/api/copy') { copied.push(JSON.parse(o.body).text); return new Response('{}'); } const r = await f(u, o); if (u === '/api/run' && window.lose-- > 0) throw new Error('lost'); return r; }")
    func typedIs(_ n: String, _ want: [String]) { if c.typed != want { print("FAIL:", n, c.typed); fails += 1 }; c.typed = [] }
    /// What Claude Code writes once a command has ended.
    func ended(_ sid: String, _ project: String, _ command: String, _ out: String) {
        let at = ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        for t in ["<bash-input>\(command)</bash-input>", "<bash-stdout>\(out)</bash-stdout><bash-stderr></bash-stderr>"] {
            let l = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": UUID().uuidString, "timestamp": at, "message": ["role": "user", "content": t]]) + Data("\n".utf8)
            let h = FileHandle(forWritingAtPath: "\(home)/.claude/projects/-Users-me-\(project)/\(sid).jsonl")!; h.seekToEndOfFile(); h.write(l); try! h.close()
        }
    }
    let shop = "00000005-0000-4000-8000-000000000000", web = "00000002-0000-4000-8000-000000000000"
    func pin(_ s: String) -> String { "[...document.querySelectorAll('.pin')].find(p => p.textContent.includes('\(s)'))" }

    // Pinned: what waits, from every session. What was run by hand isn't there, and its output stands in its place.
    await check("three wait", "document.querySelectorAll('.pin').length === 3 && document.querySelector('.pintitle .count').textContent === '3'")
    await check("the question first, open", "document.querySelector('.pin').classList.contains('open') && document.querySelectorAll('.pin.open').length === 1 && document.querySelectorAll('.pin.open button.option').length === 2")
    await check("and only there; commands are a line each", "!document.querySelector('#list article.fold, #list button.option') && document.querySelectorAll('.pin:not(.open) [data-act=run]').length >= 1")
    await click("#view-all"); await wait("everything", "messagesPage.state.view === 'all' && !messagesPage.state.entered && messagesPage.state.rows.some(r => r.kind === 'ran') && document.querySelector('#list .out')")
    await check("in the chat it's one line", "[...document.querySelectorAll('#list article.fold')].some(a => a.textContent.includes('Asks you')) && !document.querySelector('#list button.option')")
    await check("only the last word gets a button", "document.querySelectorAll('#list .quick').length === 1 && [...document.querySelectorAll('#list article')].some(a => a.textContent.includes('Want me to look at the folder first?'))")
    await check("run by hand", "[...document.querySelectorAll('#list .command')].some(x => x.querySelector('pre').textContent === 'ls ~/Pictures/import' && x.querySelector('.out')?.textContent === 'a <b>.jpg\\nc.jpg' && x.textContent.includes('Ran '))")
    await click("#view-you"); await wait("for you", "messagesPage.state.view === 'you' && !messagesPage.state.entered")
    await shot("pins"); await shot("pins-dark", dark: true)

    // Run from the one line. Nothing of the message but the command is run.
    await check("the line has its button", "\(pin("Sign-up page")).querySelector('[data-act=run]') && \(pin("Sign-up page")).querySelector('.what').textContent === 'cd ~/website && npx preview-tool login --name \"My <b>site</b>\"'")
    // Cut off, it's opened first: nothing runs that can't be read.
    await shot("cut", NSSize(width: 580, height: 760)); await check("it says so", "\(pin("Sign-up page")).querySelector('[data-act=run]').textContent === 'Open'")
    _ = await js("\(pin("Sign-up page")).querySelector('[data-act=run]').click()"); await check("open now", "\(pin("Sign-up page")).classList.contains('open') && document.activeElement.dataset.act === 'run' && \(pin("Sign-up page")).querySelector('pre').textContent.endsWith('</b>\"')"); typedIs("nothing yet", [])
    _ = await js("\(pin("Sign-up page")).querySelector('.pinopen').click()"); await shot("whole"); await wait("wide enough", "\(pin("Sign-up page")).querySelector('[data-act=run]').textContent === 'Run'")
    // A click where another card was a moment ago, or the second one of a double-click, runs nothing.
    let mouse = { (n: Int) in "\(pin("Sign-up page")).querySelector('[data-act=run]').dispatchEvent(new MouseEvent('click', { bubbles: true, detail: \(n) }))" }
    _ = await js("document.querySelector('[data-act=foldpins]').click(); document.querySelector('[data-act=foldpins]').click(); \(mouse(1))"); try? await Task.sleep(nanoseconds: 700_000_000)
    _ = await js(mouse(2)); try? await Task.sleep(nanoseconds: 500_000_000); typedIs("not by accident", [])
    let first = await js("const b = \(pin("Sign-up page")).querySelector('[data-act=run]'), again = b.cloneNode(true); b.dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 })); const on = \(pin("Sign-up page")).textContent.includes('Starting…'); \(pin("Sign-up page")).append(again); again.click(); again.remove(); return on") as? Bool; if first != true { print("FAIL: a click after a moment does run"); fails += 1 }
    await check("at once", "\(pin("Sign-up page")).textContent.includes('Starting…')")
    try? await Task.sleep(nanoseconds: 120_000_000); await check("the second click changes nothing", "(t => t.includes('Starting…') && !t.includes('already'))(\(pin("Sign-up page")).textContent)")
    await wait("running", "\(pin("Sign-up page")).textContent.includes('Running…')"); typedIs("run once", ["00000002 runs cd ~/website && npx preview-tool login --name \"My <b>site</b>\""])
    await check("still pinned while it runs", "\(pin("Sign-up page"))")
    ended(web, "website", "cd ~/website && npx preview-tool login --name \"My <b>site</b>\"", "Signed in as &lt;b&gt;me&lt;/b&gt;")
    await wait("ended", "document.querySelector('#toast').textContent.includes('It ran') && !\(pin("Sign-up page"))", 9)
    await click("#toast button"); await wait("shows it", "messagesPage.state.session === '\(web)' && document.querySelector('#list article.at .out')?.textContent === 'Signed in as <b>me</b>'")
    await shot("ran")

    // Two in one message, one of them needs a terminal. The page can't make up a command.
    await press("Escape"); await press("1"); await wait("you", "!messagesPage.state.session && !messagesPage.state.entered && messagesPage.state.view === 'you'")
    _ = await js("\(pin("Shop checkout")).querySelector('.pinopen').click()")
    await check("only what's about them", "\(pin("Shop checkout")).querySelectorAll('.command').length === 3 && !\(pin("Shop checkout")).textContent.includes('The tests go on') && \(pin("Shop checkout")).textContent.includes('opens the browser once')")
    await check("what can't be seen isn't even copied", "(c => c.textContent.includes('It has hidden characters') && !c.querySelector('button'))(\(pin("Shop checkout")).querySelectorAll('.command')[2])")
    await check("the one with sudo is only copied", "\(pin("Shop checkout")).querySelectorAll('[data-act=run]').length === 1 && \(pin("Shop checkout")).querySelectorAll('.command')[1].textContent.includes('asks for your password')")
    await shot("commands"); _ = await js("\(pin("Shop checkout")).querySelectorAll('[data-act=copyrun]')[1].click()"); await wait("copied", "copied.join() === 'sudo shop-cli install'")
    let made = await js("const id = \(pin("Shop checkout")).dataset.pin, got = []; for (const run of ['rm -rf ~', 'sudo shop-cli install', 'shop-cli login --test ', 'shop-cli login']) got.push((await (await fetch('/api/run', { method: 'POST', body: JSON.stringify({ session: '\(shop)', id, run, key: 'aaaaaaaaaaaaaaaa' + got.length }) })).json()).state); return got.join(' ')") as? String
    if made != "not not not not" { print("FAIL: made up commands", made ?? "nil"); fails += 1 }; typedIs("none of them", [])

    c.outcome = Sent(state: .not, why: "No prompt")
    // Clicked in the window and in the browser at once, and again while it runs: one run.
    let both = await js("const id = \(pin("Shop checkout")).dataset.pin, go = key => fetch('/api/run', { method: 'POST', body: JSON.stringify({ session: '\(shop)', id, run: 'shop-cli login --test', key }) }).then(r => r.json()); const two = await Promise.all([go('bbbbbbbbbbbbbbb1'), go('bbbbbbbbbbbbbbb2')]); window.third = go; return two.map(d => d.state + (d.why || '')).sort().join('; ')") as? String
    if both != "notIt's running already.; notNo prompt" { print("FAIL: two at once:", both ?? "nil"); fails += 1 }; typedIs("one of them", ["00000005 runs shop-cli login --test"])

    // It couldn't: why, and again. Lost on the way: asked again, run once. While Claude works: it waits.
    c.outcome = Sent(state: .not, why: "Something is typed in its prompt already."); let run = "\(pin("Shop checkout")).querySelector('[data-act=run]')"
    _ = await js("\(run).click()"); await wait("why not", "\(pin("Shop checkout")).textContent.includes('Something is typed in its prompt already.') && \(run)"); typedIs("tried", ["00000005 runs shop-cli login --test"])
    c.outcome = Sent(state: .queued); _ = await js("window.lose = 1; \(run).click()")
    await wait("later", "\(pin("Shop checkout")).textContent.includes('Runs when Claude is done') && !\(pin("Shop checkout")).textContent.includes('Something is typed') && !\(pin("Shop checkout")).textContent.includes('already')"); typedIs("once", ["00000005 runs shop-cli login --test"])
    if await js("return (await third('bbbbbbbbbbbbbbb3')).why") as? String != "It's running already." { print("FAIL: started again while it runs"); fails += 1 }; typedIs("not again", [])
    ended(shop, "shop", "shop-cli login --test", "ok"); await wait("the other one still waits", "\(pin("Shop checkout"))?.querySelector('.out')?.textContent === 'ok'", 9)
    await check("again, quietly", "\(run).textContent === 'Run again' && \(run).classList.contains('plain')")

    // One click for the answer it asks for, only on the newest message of a session that's done.
    await check("yes", "[...document.querySelectorAll('#list .quick')].length === 1 && document.querySelector('.quick').textContent === 'Yes'")
    c.outcome = Sent(state: .taken); _ = await js("const b = document.querySelector('.quick button'); b.scrollIntoView(); b.click(); document.querySelector('.quick button').click()")
    await wait("sent", "document.querySelector('#toast').textContent === 'Sent “Yes”'"); typedIs("yes, once", ["00000006: Yes"])

    // Everything you can click is big enough to hit.
    let small = await js("return [...document.querySelectorAll('button')].filter(b => b.offsetParent && !b.closest('[hidden]')).map(b => [b, b.getBoundingClientRect()]).filter(([, r]) => r.width && (r.height < 23.5 || r.width < 23.5)).map(([b, r]) => (b.dataset.act || b.id) + ' ' + Math.round(r.width) + 'x' + Math.round(r.height)).join(', ')") as? String ?? "?"
    if !small.isEmpty { print("FAIL: too small:", small); fails += 1 }
    // Folded, it stays out of the way, on every view. And small: the list and the box still have room.
    await click("[data-act=foldpins]"); await check("folded", "document.querySelectorAll('.pin').length === 0 && document.querySelector('.pintitle .count').textContent === '2'")
    await check("one line high, and above what's below it", "document.querySelector('#pins').offsetHeight < 45 && getComputedStyle(document.querySelector('#pins')).zIndex === '4'")
    await press("q"); await check("q opens it", "document.querySelector('.pin.open')?.contains(document.activeElement)")
    await click("nav [data-session=\"\(web)\"]"); await wait("in a session too", "messagesPage.state.session === '\(web)' && document.querySelectorAll('.pin').length === 2 && !document.querySelector('#dock').hidden")
    await shot("small", NSSize(width: 580, height: 700))
    await check("nothing is empty above a message", "[...document.querySelectorAll('#list article .top')].length && [...document.querySelectorAll('#list article .top')].every(e => e.getBoundingClientRect().height < 36)")
    await check("room for the list", "document.querySelector('main').clientHeight > 180 && document.documentElement.scrollWidth <= innerWidth && document.querySelector('#right').scrollWidth <= document.querySelector('#right').clientWidth")
    // A click on a notification goes to its message: with the window open, and when it opens for it.
    let at = "(e => { const r = e?.getBoundingClientRect(), m = document.querySelector('main').getBoundingClientRect(); return !!r && r.top >= m.top && r.top < m.top + 90 && !!e.querySelector('[data-act=run], .run') })(document.querySelector('#list [data-id=\"'+ID+'\"]'))"
    let handed = await js("return (messagesPage.state.pinned.find(r => r.shelf === 'waiting' && r.session.startsWith('00000005') && r.commands) || {}).id") as? String ?? "?"
    func there(_ s: String) -> String { "messagesPage.state.session.startsWith('00000005') && messagesPage.state.at === '\(handed)' && " + s.replacingOccurrences(of: "ID", with: "'\(handed)'") }
    w.show(c, session: "00000005-0000-4000-8000-000000000000", message: handed); await wait("the message of the notification", there(at))
    w.windowWillClose(Notification(name: Notification.Name("closed")))
    w.show(c, session: "00000005-0000-4000-8000-000000000000", message: handed)
    let t = Date(); while Date().timeIntervalSince(t) < 8, (try? await w.web!.callAsyncJavaScript("return !!(window.messagesPage && messagesPage.state.rows.length)", contentWorld: .page)) as? Bool != true { try? await Task.sleep(nanoseconds: 60_000_000) }
    await wait("and in a window opened for it", there(at)); await shot("notified")
    _ = await js("window.errors = window.errors || []")
    await check("no errors", "errors.length === 0"); if let e = await js("return errors.join('; ')") as? String, !e.isEmpty { print("errors:", e) }
}
