import Foundation

/// Files the messages name: clicked, read, commented on. They're made by chats.py, in <home>/work.
@MainActor func files() async {
    MessagesAPI.shared.controller = c
    await wait("cards", "window.messagesPage && document.querySelectorAll('article').length > 2 && !messagesPage.state.loading")
    _ = await js("window.api = async (p, b) => { const r = await fetch('/api/' + p, { method: 'POST', body: JSON.stringify(b) }); if (!r.ok) throw new Error(r.status); return r.json(); }; window.errors = []; addEventListener('error', e => errors.push(e.message)); addEventListener('unhandledrejection', e => errors.push(String(e.reason))); window.copied = []; window.asked = []; window.hold = 0; const f = window.fetch; window.fetch = async (u, o) => { asked.push([u, o.body]); if (u === '/api/copy') { copied.push(JSON.parse(o.body).text); return new Response('{\"problem\":\"\"}'); } const r = await f(u, o); if (window.hold && u === '/api/file') { const n = hold; hold = 0; await new Promise(d => setTimeout(d, n)); } return r; }")
    let work = (home.hasPrefix("/") ? home : fm.currentDirectoryPath + "/" + home) + "/work", reader = "document.querySelector('#reader')", paper = "document.querySelector('#reader .paper')"
    func went(_ n: String, _ want: [String]) { if c.went != want { print("FAIL:", n, c.went); fails += 1 }; c.went = [] }
    func look(_ shown: String) async { _ = await js("[...document.querySelectorAll('article[data-id] .named')].find(a => a.textContent === `\(shown)`).click()") }
    await click("nav [data-session^=\"00000007\"]"); await press("2"); await wait("the session", "messagesPage.state.view === 'all' && !messagesPage.state.entered && document.querySelector('#bar h2')?.textContent === 'Release notes' && document.querySelectorAll('.named').length")

    // What's a file is a link that acts as a button; what isn't stays as it was.
    await check("the names", "JSON.stringify([...document.querySelectorAll('.named')].map(a => a.textContent)) === JSON.stringify(['docs/plan.md', '\(work)/docs/plan.md', 'src/app.js:640', 'the picture', 'docs/gone.md', 'docs/closed.md', './run.sh', 'empty.md'])")
    await check("not these", "[...document.querySelectorAll('article .body li')].at(-1).querySelector('.named') === null && document.querySelector('article .body pre .named') === null && !document.querySelector('article .body').textContent.includes('undefined')")
    await shot("named")

    // A document, drawn like a message, and as harmless.
    await look("docs/plan.md"); await wait("the plan", "!\(reader).hidden && \(paper).querySelector('h1')?.textContent === 'The plan'")
    await check("drawn", "\(paper).querySelector('strong').textContent === 'first' && \(paper).querySelectorAll('td').length === 2 && \(paper).querySelector('pre').textContent.trim() === 'owner: me'")
    await check("no HTML of its own", "!\(paper).querySelector('img, script') && \(paper).textContent.includes('onerror') && !document.title.includes('owned')")
    await check("its head", "\(reader).querySelector('h2').textContent === 'plan.md' && \(reader).querySelector('.folder').textContent.startsWith('Changed ') && document.activeElement === \(reader) && document.querySelector('main').inert")
    await check("nothing was sent of its path", "asked.filter(a => a[0] === '/api/file').length === 1 && !asked.find(a => a[0] === '/api/file')[1].includes('plan')")
    await check("room to read", "document.querySelectorAll('#pins [data-pin]').length === 0 && document.querySelector('.pintitle .count').textContent === '3'"); await shot("reader")
    await click("#pins [data-act=foldpins]"); await check("they're there on a click", "document.querySelectorAll('#pins [data-pin]').length === 3 && !\(reader).hidden"); await click("#pins [data-act=foldpins]")
    await click("#reader [data-act=openfile]"); await wait("opened", "asked.some(a => a[0] === '/api/openfile')"); await click("#reader [data-act=showfile]"); await wait("shown", "asked.some(a => a[0] === '/api/showfile')")
    try? await Task.sleep(nanoseconds: 200_000_000); went("opened, then shown", ["open plan.md", "show plan.md"])
    await click("#reader [data-act=copypath]"); await wait("its path", "copied[0] === '\(work)/docs/plan.md'")

    // A comment on its words names the file.
    _ = await js("const p = [...document.querySelectorAll('#reader .body p')].at(-1), r = new Range(); r.selectNodeContents(p); getSelection().removeAllRanges(); getSelection().addRange(r); p.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }))")
    await wait("offered", "!document.querySelector('#words').hidden"); await click("#words [data-act=comment]")
    _ = await js("const t = document.querySelector('#over textarea'); t.value = 'Not the last one'"); await click("#over .main")
    await wait("noted", "document.querySelectorAll('#dock-quotes li').length === 1 && document.querySelector('#dock-quotes .path').textContent === 'plan.md'"); await check("still open", "!\(reader).hidden")
    await press("j"); await press("m"); await check("no keys go to the messages behind", "messagesPage.state.at === null && document.querySelector('#toast').textContent !== 'Message marked as read'")
    await press("Escape"); await check("closed", "\(reader).hidden && !document.querySelector('main').inert && document.activeElement.closest('article') && document.querySelectorAll('#pins [data-pin]').length === 3")

    // Code, at its line, and a comment on two lines.
    await look("src/app.js:640"); await wait("the code", "\(paper).querySelectorAll('[data-n]').length === 1300"); await check("as text", "!\(paper).querySelector('b') && \(paper).querySelector('[data-n=\"1300\"]').textContent === 'line 1300 <b>of</b> the code'")
    await wait("at its line", "(() => { const l = \(paper).querySelector('.here'), a = l.getBoundingClientRect(), b = \(paper).getBoundingClientRect(); return l.dataset.n === '640' && a.top > b.top && a.bottom < b.bottom; })()"); await shot("reader-code", dark: true)
    _ = await js("const l = n => document.querySelector('#reader [data-n=\"' + n + '\"]').firstChild, r = new Range(); r.setStart(l(639), 0); r.setEnd(l(641), 0); getSelection().removeAllRanges(); getSelection().addRange(r); document.querySelector('#reader .here').dispatchEvent(new MouseEvent('mouseup', { bubbles: true }))")
    await wait("offered again", "!document.querySelector('#words').hidden"); await click("#words [data-act=comment]"); _ = await js("document.querySelector('#over textarea').value = 'Why two?'"); await click("#over .main")
    await wait("both", "document.querySelectorAll('#dock-quotes li').length === 2 && [...document.querySelectorAll('#dock-quotes .path')].at(-1).textContent === 'app.js:639'")
    await click("#dock-send"); await wait("sent", "document.querySelector('#dock-says').textContent === 'Sent'")
    let want = "00000007: My comments on docs/plan.md:\n\n> The last line.\nNot the last one\n\nOn src/app.js:\n\nLines 639 to 640:\n> line 639 <b>of</b> the code\n> line 640 <b>of</b> the code\nWhy two?"
    if c.typed != [want] { print("FAIL: the reply", c.typed); fails += 1 }; c.typed = []

    // From one file to the next: an answer that comes late doesn't win.
    await press("Escape"); _ = await js("window.hold = 700"); await look("docs/plan.md"); await press("Escape"); await look("the picture")
    await wait("the picture", "\(paper).querySelector('img')?.complete && \(paper).querySelector('img').naturalWidth === 10 && \(paper).querySelector('img').src.startsWith('blob:')"); try? await Task.sleep(nanoseconds: 800_000_000)
    await check("it stays", "\(reader).querySelector('h2').textContent === 'chart.png' && \(paper).querySelector('img')"); await press("Escape")

    // Gone, locked, a script, empty.
    await look("docs/gone.md"); await wait("gone", "\(paper).textContent.includes(\"isn't there any more\")")
    await check("how it was written, and what came after", "\(paper).querySelector('h1').textContent === 'Gone' && \(paper).textContent.includes('This is how Claude wrote it') && \(paper).querySelector('.diff ins')?.textContent === 'It said that.' && !\(reader).querySelector('[data-act=openfile], [data-act=showfile]')"); await shot("reader-gone")
    await press("Escape"); await look("docs/closed.md"); await wait("locked", "\(paper).textContent.includes(\"aren't allowed\") && \(paper).querySelector('h1')?.textContent === 'Closed' && !\(paper).textContent.includes('secret')")
    await press("Escape"); await look("./run.sh"); await wait("a script", "\(paper).textContent.includes('echo hi')"); await check("isn't opened", "!\(reader).querySelector('[data-act=openfile]') && \(reader).querySelector('[data-act=showfile]')")
    _ = await js("return api('openfile', { session: '00000007-0000-4000-8000-000000000000', id: document.querySelector('.named').closest('[data-id]').dataset.id, n: 6 })"); went("not by asking either", [])
    await press("Escape"); await look("empty.md"); await wait("empty", "\(paper).textContent === 'The file is empty.'"); await press("Escape")

    // While macOS asks about a folder, reading waits. Nothing else does.
    MessagesAPI.shared.look = { _ in Thread.sleep(forTimeInterval: 3.2); return LookedFile(look: .no(.closed), size: 0, changed: nil) }
    await look("docs/closed.md"); let start = Date()
    await check("the list still answers", "await api('list', {}).then(d => d.rows.length > 0)"); if Date().timeIntervalSince(start) > 1.5 { print("FAIL: it waited", Date().timeIntervalSince(start)); fails += 1 }
    await wait("says what it waits for", "\(paper).textContent.includes('If macOS asks')", 4)
    await wait("what to do about it", "\(paper).textContent.includes('Files and Folders') && \(paper).textContent.includes('Written before.')"); await press("Escape")
    MessagesAPI.shared.look = { lookAtFile($0) }

    // From the list of changed files too. It changed since: what changed is on top.
    await check("read there", "document.querySelectorAll('.fileline [data-act=look]').length === 4")
    let p = "\(work)/docs/plan.md", t = home + "/.claude/projects/-Users-me-work/00000007-0000-4000-8000-000000000000.jsonl"
    try! (String(contentsOfFile: p, encoding: .utf8) + "And one more.\n").write(toFile: p, atomically: true, encoding: .utf8)
    let stamp = ISO8601DateFormatter().string(from: Date()), h = FileHandle(forWritingAtPath: t)!; h.seekToEndOfFile()
    h.write(Data("{\"timestamp\":\"\(stamp)\",\"uuid\":\"u-more\",\"type\":\"assistant\",\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"tool_use\",\"id\":\"more\",\"name\":\"Edit\",\"input\":{}}]}}\n{\"timestamp\":\"\(stamp)\",\"uuid\":\"u-done\",\"type\":\"user\",\"toolUseResult\":{\"filePath\":\"\(p)\",\"structuredPatch\":[{\"oldStart\":16,\"newStart\":16,\"lines\":[\"+And one more.\"]}]},\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"more\",\"content\":\"x\"}]}}\n".utf8)); try? h.close()
    await wait("the change is there", "document.querySelector('.fileline [title$=\"plan.md\"]').textContent.includes('+2')")
    _ = await js("document.querySelector('.fileline [title$=\"plan.md\"]').parentElement.querySelector('[data-act=look]').click()"); await wait("since you opened it", "\(paper).querySelector('.since summary')?.textContent.startsWith('What changed since you opened it')")
    await check("only that", "\(paper).querySelectorAll('.since .diff ins').length === 1 && \(paper).textContent.includes('And one more.')"); _ = await js("document.querySelector('.since').open = true"); await shot("reader-since")
    // Another session: the file goes too.
    await click("nav [data-session^=\"00000002\"]"); await wait("closed with it", "\(reader).hidden && !document.querySelector('main').inert")
    await check("a file that isn't named", "await api('file', { session: '00000007-0000-4000-8000-000000000000', id: 'nope', n: 0 }).then(() => false, () => true) && await api('file', { session: '00000007-0000-4000-8000-000000000000', id: 'nope', n: 0, path: '/etc/hosts' }).then(() => false, () => true)")
    await check("no errors", "errors.length === 0 || (console.log(errors), false)"); if let e = await js("return errors.join('; ')") as? String, !e.isEmpty { print("ERRORS:", e) }
}
