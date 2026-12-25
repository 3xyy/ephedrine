import Foundation

/// Deciding on a plan: what's shown is what the session shows, a yes is in its words, and comments send it back.
@MainActor func plans() async {
    c.offers = nil; MessagesAPI.shared.controller = c
    await wait("cards", "window.messagesPage && document.querySelectorAll('article').length > 2 && !messagesPage.state.loading")
    _ = await js("window.api = async (p, b) => { const r = await fetch('/api/' + p, { method: 'POST', body: JSON.stringify(b) }); if (!r.ok) throw new Error(r.status); return r.json(); }; window.errors = []; addEventListener('error', e => errors.push(e.message)); addEventListener('unhandledrejection', e => errors.push(String(e.reason)))")
    let sid = "00000008-0000-4000-8000-000000000000", file = home + "/.claude/plans/dark.md", pin = "document.querySelector('.pin.open')", says = "document.querySelector('#dock-says').textContent", send = "document.querySelector('#dock-send')"
    func typedIs(_ n: String, _ want: [String]) { if c.typed != want { print("FAIL:", n, c.typed); fails += 1 }; c.typed = [] }
    func write(_ t: String) async { _ = await js("const b = document.querySelector('#reply'); b.focus(); b.value = `\(t)`; b.dispatchEvent(new Event('input', { bubbles: true }))") }

    // The session doesn't show it (yet): why, and the way there. It's asked again by itself.
    await click("nav [data-session^=\"00000008\"]"); await wait("the plan is pinned", "\(pin)?.textContent.includes('Plan to approve')")
    await wait("why it can't be decided here", "\(pin).textContent.includes(\"isn't on the session's screen\") && \(pin).querySelector('[data-act=go]') && !\(pin).querySelector('[data-act=planyes]')")
    await check("a reply stays a reply", "\(send).textContent === 'Send'")
    c.offers = ["Yes, and use auto mode", "Yes, manually approve edits"]
    await wait("then what it offers", "[...\(pin).querySelectorAll('[data-act=planyes]')].map(e => e.textContent).join('|') === 'Yes, and use auto mode|Yes, manually approve edits'", 8)
    await check("as the file has it", "\(pin).querySelector('h1').textContent === 'Dark mode, step by step' && \(pin).querySelectorAll('.body li').length === 3 && \(pin).querySelector('td')")
    await check("a line in its place", "[...document.querySelectorAll('#list article')].at(-1).matches('.fold') && [...document.querySelectorAll('#list article')].at(-1).textContent.includes('Plan to approve')")
    await check("how the others ended", "[...document.querySelectorAll('#list article .kind')].map(e => e.textContent).filter(t => /plan/i.test(t)).join() === 'Plan sent back,Approved plan,Plan to approve' && document.querySelector('#list').textContent.includes('Name the colours')")
    let looked = c.looks; try? await Task.sleep(nanoseconds: 2_500_000_000); if c.looks != looked { print("FAIL: it keeps looking at the session's screen", c.looks - looked); fails += 1 }
    await shot("plan"); await shot("plan-dark", dark: true); await shot("plan-small", NSSize(width: 620, height: 560)); w.web!.window!.setContentSize(NSSize(width: 1040, height: 760))

    // A long one scrolls in the strip, and what decides it stays in sight. In the chat it's there whole.
    let whole = try! String(contentsOfFile: file, encoding: .utf8)
    try! (whole + (1...60).map { "\n## Step \($0)\n\nSomething about it.\n" }.joined()).write(toFile: file, atomically: true, encoding: .utf8)
    await wait("the long one", "\(pin).textContent.includes('Step 60') && \(pin).querySelector('[data-act=planyes]')", 8)
    let inSight = "(() => { const b = \(pin).querySelector('[data-act=planyes]').getBoundingClientRect(), p = document.querySelector('#pins').getBoundingClientRect(); return b.top >= p.top && b.bottom <= p.bottom && document.elementFromPoint(b.left + 9, b.top + 9).dataset.act === 'planyes' && document.elementFromPoint(b.left + 9, p.bottom - 3).matches('.decide'); })()"
    await check("the buttons are in sight", inSight); await shot("plan-long"); _ = await js("\(pin).querySelector('.body h2:nth-of-type(30)').scrollIntoView({ block: 'center' })"); await check("further down too", inSight)
    await click(".pin.open [data-act=show]"); await wait("whole in the chat", "[...document.querySelectorAll('#list article')].at(-1).textContent.includes('Step 60') && [...document.querySelectorAll('#list article')].at(-1).querySelectorAll('[data-act=planyes]').length === 2")
    try! whole.write(toFile: file, atomically: true, encoding: .utf8); await wait("short again", "!document.querySelector('#list').textContent.includes('Step 60')", 8)

    // The session's name keeps its room: what it's doing is cut first.
    await check("the name in the bar", "(() => { const h = document.querySelector('#bar h2'), n = document.querySelector('#bar .now'), was = [h.textContent, n.textContent]; h.textContent = 'A session with quite a name'; n.textContent = 'Doing something that takes a lot of words to say, more than there is room for'; const ok = h.scrollWidth <= h.clientWidth + 1 && n.scrollWidth > n.clientWidth; [h.textContent, n.textContent] = was; return ok; })()")

    // One whose file is elsewhere is shown as the chat has it, and can't be decided here.
    await check("only Claude Code's own folder is read", "(() => { const r = messagesPage.state.pinned.find(r => r.session.startsWith('00000009')); return r.text === '# As the chat has it' && !r.mark; })()")
    await check("nor asked about", "await api('planlook', { session: '00000009-0000-4000-8000-000000000000', id: messagesPage.state.pinned.find(r => r.session.startsWith('00000009')).id }).then(d => !!d.why && !d.options)")

    // It changes while you read: the page follows, and a yes to the old one doesn't go.
    let old = await js("return messagesPage.state.pinned.find(r => r.session.startsWith('00000008')).mark") as? String ?? ""
    try! "# Dark mode, shorter\n\n1. Follow the system\n2. Look at **every** page\n".write(toFile: file, atomically: true, encoding: .utf8)
    await check("no yes to what isn't there any more", "await api('plan', { session: '\(sid)', id: messagesPage.state.pinned.find(r => r.session.startsWith('00000008')).id, mark: '\(old)', yes: 'Yes, and use auto mode', key: 'a-key-of-mine' }).then(d => d.state === 'not' && d.why.includes('has changed'))")
    await check("nor back", "await api('reply', { session: '\(sid)', text: 'no', quotes: [], plan: messagesPage.state.pinned.find(r => r.session.startsWith('00000008')).id, mark: '\(old)', key: 'b-key-of-mine' }).then(d => d.state === 'not' && d.why.includes('has changed'))"); typedIs("nothing typed for the old one", [])
    await wait("the new one is there", "\(pin).querySelector('h1').textContent === 'Dark mode, shorter' && \(pin).querySelectorAll('[data-act=planyes]').length === 2", 8)

    // A yes that doesn't go says why, and what it offers is looked up again.
    c.outcome = Sent(state: .not, why: "Something is typed there already. Decide in the session."); c.offers = ["Yes, clear the context first"]
    await click(".pin.open [data-act=planyes]"); await wait("says that it's going", "\(pin).querySelector('[data-act=planyes]').textContent === 'Sending…' && [...\(pin).querySelectorAll('.quick button')].every(e => e.disabled)", 2)
    await wait("why not", "\(pin).textContent.includes('Something is typed there already.') && \(pin).querySelector('[data-act=planyes]').textContent === 'Yes, clear the context first' && !\(pin).querySelector('[data-act=planyes]').disabled")
    _ = await js("\(pin).querySelector('[data-act=planyes]').dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }))"); try? await Task.sleep(nanoseconds: 500_000_000)   // meant for what was there before
    typedIs("the first one, once", ["00000008 dark.md yes(\"Yes, and use auto mode\")"])

    // Words chosen in the pinned plan: a comment. Then the box sends the plan back.
    _ = await js("const p = \(pin).querySelectorAll('.body li')[1], r = new Range(); r.selectNodeContents(p); getSelection().removeAllRanges(); getSelection().addRange(r); p.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }))")
    await wait("offered", "!document.querySelector('#words').hidden"); await click("#words [data-act=comment]"); _ = await js("document.querySelector('#over textarea').value = 'Only the start page'"); await click("#over .main")
    await wait("it goes back with this", "\(send).textContent === 'Send back' && document.querySelector('#dock-to').textContent === 'To Dark mode: the plan goes back with this' && document.querySelectorAll('#dock-quotes li').length === 1")
    await write("And no switch"); await shot("plan-back")
    c.sendsBack = Sent(state: .not, why: "The session shows another plan now."); await click("#dock-send"); await wait("it didn't go back", "\(says) === 'The session shows another plan now.'"); typedIs("no words without a prompt", ["00000008 dark.md back"])
    await check("your words are still there", "document.querySelector('#reply').value === 'And no switch' && document.querySelectorAll('#dock-quotes li').length === 1")
    c.sendsBack = Sent(state: .taken); await click("#dock-send"); await wait("half of it", "\(says).startsWith(\"The plan is sent back, but your words didn't go along: something is typed there already.\")"); typedIs("back, then the words", ["00000008 dark.md back", "00000008: Replying to these words in your plan:\n> Look at every page\n\nOnly the start page\nAnd no switch"])
    c.outcome = Sent(state: .taken); await click("#dock-send"); await wait("gone", "document.querySelector('#reply').value === '' && !document.querySelector('#dock-quotes li')"); typedIs("both again", ["00000008 dark.md back", "00000008: Replying to these words in your plan:\n> Look at every page\n\nOnly the start page\nAnd no switch"])
    _ = await js("document.activeElement.blur()"); await click(".pin.open [data-act=planback]"); await check("the button leads to the box", "document.activeElement.id === 'reply' && document.querySelector('#reply').placeholder === 'What should change in the plan…'")

    // A yes, and the chat says so: it isn't pinned any more.
    await click(".pin.open [data-act=planyes]"); await wait("said", "document.querySelector('#toast').textContent === 'Approved'"); typedIs("yes", ["00000008 dark.md yes(\"Yes, clear the context first\")"])
    let t = home + "/.claude/projects/-Users-me-palette/\(sid).jsonl", use = (try! String(contentsOfFile: t, encoding: .utf8)).components(separatedBy: "\"id\":\"").last!.components(separatedBy: "\"")[0], h = FileHandle(forWritingAtPath: t)!
    h.seekToEndOfFile(); h.write(Data("{\"timestamp\":\"\(ISO8601DateFormatter().string(from: Date()))\",\"uuid\":\"u-yes\",\"type\":\"user\",\"toolUseResult\":{\"plan\":\"# Dark mode, agreed\"},\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"\(use)\",\"content\":\"x\"}]}}\n".utf8)); try? h.close()
    await wait("decided", "!messagesPage.state.pinned.some(r => r.session.startsWith('00000008')) && [...document.querySelectorAll('#list article')].at(-1).textContent.includes('Dark mode, agreed') && !document.querySelector('[data-act=planyes]')", 8); await check("and a reply is one again", "\(send).textContent === 'Send'")
    // A session that broke off goes on with one click. At the usage limit that happens by itself.
    await click("nav [data-session^=\"00000011\"]"); await wait("the limit", "[...document.querySelectorAll('#list article')].at(-1).textContent.includes('session limit')"); await check("nothing to click there", "!document.querySelector('#list [data-act=quick]')")
    await click("nav [data-session^=\"00000010\"]"); await wait("the error", "document.querySelector('#list [data-act=quick]')?.textContent === 'Continue' && [...document.querySelectorAll('#list article')].at(-1).textContent.includes('Stopped with an error')"); await shot("broke-off")
    await click("#list [data-act=quick]"); await wait("sent", "document.querySelector('#toast').textContent === 'Sent “Continue”'"); typedIs("continue", ["00000010: Continue"])
    if let e = await js("return errors.join('; ')") as? String, !e.isEmpty { print("ERRORS:", e); fails += 1 }
}
