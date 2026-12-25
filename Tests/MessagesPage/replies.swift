import Foundation

/// Replies, answers and comments, with a stand-in for the typing: what would be typed is looked at, word for word.
@MainActor func replies() async {
    MessagesAPI.shared.controller = c
    await wait("cards", "window.messagesPage && document.querySelectorAll('article').length > 2 && !messagesPage.state.loading")
    // The clipboard is left alone.
    _ = await js("window.errors = []; addEventListener('error', e => errors.push(e.message)); addEventListener('unhandledrejection', e => errors.push(String(e.reason))); window.copied = []; window.lose = 0; const f = window.fetch; window.fetch = async (u, o) => { if (u === '/api/copy') { copied.push(JSON.parse(o.body).text); return new Response('{}'); } const r = await f(u, o); if (u === '/api/reply' && window.lose-- > 0) throw new Error('lost'); return r; }")
    func typedIs(_ n: String, _ want: [String]) { if c.typed != want { print("FAIL:", n, c.typed); fails += 1 }; c.typed = [] }
    func write(_ t: String) async { _ = await js("const b = document.querySelector('#reply'); b.focus(); b.value = `\(t)`; b.dispatchEvent(new Event('input', { bubbles: true }))") }
    let send = "document.querySelector('#dock-send')", says = "document.querySelector('#dock-says').textContent"
    await check("no box over all sessions", "document.querySelector('#dock').hidden")

    // The box of a session.
    await click("nav [data-session^=\"00000002\"]"); await wait("the box", "!document.querySelector('#dock').hidden && document.querySelector('#dock-to').textContent.startsWith('To Sign-up page')")
    await check("nothing to send yet", "\(send).disabled")
    await write("Looks good.\\n\\n- go on"); await check("ready", "!\(send).disabled && \(send).textContent === 'Send'")
    await press("m"); await check("keys are letters there", "document.querySelector('#toast').hidden")
    await press("Enter", "metaKey: true"); await check("busy", "\(send).textContent === 'Sending…' && document.querySelector('#reply').disabled")
    await wait("sent", "\(says) === 'Sent' && document.querySelector('#reply').value === ''"); typedIs("the reply", ["00000002: Looks good.\n\n- go on"])

    // It couldn't: the words stay, and why.
    c.outcome = Sent(state: .not, why: "Something is typed in its prompt already.")
    await write("Second"); await click("#dock-send"); await wait("why not", "\(says).startsWith('Something is typed') && document.querySelector('#reply').value === 'Second' && !\(send).disabled"); typedIs("tried once", ["00000002: Second"])
    c.outcome = Sent(state: .queued)
    // The answer got lost on the way: sending again doesn't type again.
    _ = await js("window.lose = 1"); await click("#dock-send"); await wait("unsure", "\(says).includes('may not have gone')")
    await click("#dock-send"); await wait("known now", "\(says).includes('at its next step')"); typedIs("typed once", ["00000002: Second"])
    // The same words once more are a new reply.
    await write("Second"); await click("#dock-send"); await wait("again", "\(says).includes('at its next step') && document.querySelector('#reply').value === ''"); typedIs("a new one", ["00000002: Second"])

    // A comment on words chosen in a message, and one from the labels.
    c.outcome = Sent(state: .taken)
    func choose(_ words: String) async { _ = await js("const w = document.createTreeWalker(document.querySelector('#list'), NodeFilter.SHOW_TEXT); let n; while (n = w.nextNode()) { const i = n.data.indexOf('\(words)'); if (i >= 0 && n.parentElement.closest('.body')) { const g = new Range(); g.setStart(n, i); g.setEnd(n, i + '\(words)'.length); getSelection().removeAllRanges(); getSelection().addRange(g); n.parentElement.dispatchEvent(new MouseEvent('mouseup', { bubbles: true })); break; } }") }
    await choose("off after a reload"); await wait("the bar", "!document.querySelector('#words').hidden"); await shot("words")
    await click("#words [data-act=comment]"); await wait("the comment", "document.querySelector('.sheet textarea') === document.activeElement")
    _ = await js("document.querySelector('.sheet textarea').value = 'Since when?'"); await shot("comment"); await click(".sheet .main")
    await wait("kept", "document.querySelectorAll('#dock-quotes li').length === 1 && document.querySelector('#over').hidden")
    let kept = "(messagesPage.state.saved.get('00000002-0000-4000-8000-000000000000') || '')"
    await wait("a comment is saved by itself", "\(kept).includes('Since when')")
    await choose("password is empty"); await wait("the bar again", "!document.querySelector('#words').hidden"); await click("#words [data-act=comment]"); await click(".sheet .labels button:nth-child(2)")
    await wait("both", "document.querySelectorAll('#dock-quotes li').length === 2"); await wait("saved too", "\(kept).includes('Verify this') && JSON.parse(\(kept)).quotes.every(q => q.chosen)"); await write("Fix both"); await wait("the words as well", "\(kept).includes('Fix both')"); await shot("dock"); await shot("dock-dark", dark: true)
    // It's all there after the page is opened anew.
    w.web!.reload(); try? await Task.sleep(nanoseconds: 500_000_000)
    await wait("the page anew, in the same session", "window.messagesPage && !messagesPage.state.loading && document.querySelectorAll('article').length > 0 && document.querySelector('#bar h2').textContent === 'Sign-up page'"); 
    await wait("the draft is back", "document.querySelector('#reply').value === 'Fix both' && document.querySelectorAll('#dock-quotes li').length === 2")
    await click("#dock-send"); await wait("sent together", "\(says) === 'Sent' && !document.querySelector('#dock-quotes li')")
    if c.typed.count != 1 || c.typed[0].range(of: "^00000002: My comments on the report of your subagent “tests” from [0-9:]+( [AP]M)?:\n\n> off after a reload\nSince when\\?\n\n> password is empty\nVerify this\n\nIn general:\nFix both$", options: .regularExpression) == nil { print("FAIL: the comments", c.typed); fails += 1 }
    c.typed = []

    // Reply on a card, from the list of all sessions; thrown away, and back.
    await press("Escape"); await press("Escape"); await press("1"); await wait("you", "!messagesPage.state.session && document.querySelector('#dock').hidden && document.querySelector('#list article.new')")
    _ = await js("[...document.querySelectorAll('#list article.new')].find(a => a.textContent.includes('tests fail')).querySelector('[data-act=reply]').click()")
    await wait("its box", "!document.querySelector('#dock').hidden && document.querySelectorAll('#dock-quotes li').length === 1 && document.activeElement.id === 'reply'"); await check("needs words", "\(send).disabled")
    await click("#dock-drop"); await check("gone", "!document.querySelector('#dock-quotes li')"); await click("#toast button"); await check("back", "document.querySelectorAll('#dock-quotes li').length === 1"); await click("#dock-quotes [data-act=unquote]"); await check("taken out", "!document.querySelector('#dock-quotes li')"); await click("#dock-close")
    await check("closed", "document.querySelector('#dock').hidden")
    // Not in cmux: copied, and its window comes up.
    _ = await js("window.copied = []; const f = window.fetch; window.fetch = async (u, o) => u === '/api/copy' ? (copied.push(JSON.parse(o.body).text), new Response('{}')) : f(u, o); [...document.querySelectorAll('#list article.new')].find(a => a.textContent.includes('4 times faster')).querySelector('[data-act=reply]').click()")
    await write("Nice"); await check("says so", "\(send).textContent === 'Copy and go there' && \(says).includes('only type into cmux')"); c.went = []; await click("#dock-send")
    await wait("copied", "copied.length === 1 && copied[0].startsWith('Replying to your message from ') && copied[0].endsWith('\\n\\nNice') && document.querySelector('#reply').value === 'Nice'"); typedIs("nothing typed", [])
    if c.went != ["00000003-0000-4000-8000-000000000000"] { print("FAIL: went", c.went); fails += 1 }

    // A question, answered on its card.
    _ = await js("messagesPage.state.folded = false; messagesPage.state.pin = null; messagesPage.state.stamp = null; await messagesPage.load()")
    let ask = "[...document.querySelectorAll('.pin')].find(a => a.querySelector('.ask'))"
    await check("can't send yet", "\(ask).querySelector('[data-act=answer]').disabled && \(ask).querySelectorAll('button.option').length === 2")
    _ = await js("\(ask).querySelectorAll('button.option')[1].click()"); await check("chosen", "\(ask).querySelectorAll('button.option')[1].getAttribute('aria-pressed') === 'true' && !\(ask).querySelector('[data-act=answer]').disabled"); await shot("question")
    _ = await js("const i = \(ask).querySelector('input'); i.focus(); i.value = 'Ask me'; i.setSelectionRange(3, 3); i.dispatchEvent(new Event('input', { bubbles: true }))")
    await check("own words instead, the cursor where it was", "\(ask).querySelectorAll('[aria-pressed=true]').length === 0 && document.activeElement === \(ask).querySelector('input') && document.activeElement.value === 'Ask me' && document.activeElement.selectionStart === 3")
    c.outcome = Sent(state: .not, why: "The session shows something else now."); await press("Enter")
    await wait("why", "\(ask).textContent.includes('something else now') && \(ask).querySelector('input').value === 'Ask me'"); typedIs("own words", ["00000001 answers [\"[] Ask me\"]"])
    c.outcome = Sent(state: .taken); _ = await js("\(ask).querySelectorAll('button.option')[0].click(); \(ask).querySelector('[data-act=answer]').click(); \(ask).querySelector('[data-act=answer]').click()")
    await wait("answered", "document.querySelector('#toast').textContent.includes('Answered')"); typedIs("an option, once", ["00000001 answers [\"[0] -\"]"])

    // What you've started to write is in the list, unless its box shows it.
    let drafts = "[...document.querySelectorAll('nav .draft')].map(e => e.closest('.session').dataset.session.slice(0, 8) + ' ' + e.parentElement.textContent).join()"
    await click("nav [data-session^=\"00000002\"]"); await wait("the draft is in the list", "\(drafts) === '00000003 Draft Nice'"); await shot("draft-in-list")
    await click("nav [data-session^=\"00000003\"]"); await wait("that session", "[...document.querySelectorAll('#list article')].at(-1).textContent.includes('4 times faster')"); _ = await js("[...document.querySelectorAll('#list article')].at(-1).querySelector('[data-act=reply]').click()"); await wait("not where its box is", "\(drafts) === '' && document.querySelector('#reply').value === 'Nice'")

    _ = await js("const b = document.querySelector('nav [data-session^=\"00000002\"]'); b.focus(); messagesPage.state.stamp = null; await messagesPage.load()")
    await check("the keyboard keeps its place in the list", "document.activeElement?.dataset.session?.startsWith('00000002')")

    // The right button: the same menu, where the pointer is. Links, fields and chosen words keep the system's.
    let last = "[...document.querySelectorAll('#list article')].at(-1)", right = "new MouseEvent('contextmenu', { bubbles: true, cancelable: true, clientX: 420, clientY: 300 })"
    await check("its own menu", "(copied = [], getSelection().removeAllRanges(), !\(last).querySelector('.body').dispatchEvent(\(right)) && !document.querySelector('#over').hidden)")
    await check("where the pointer is", "(r => Math.abs(r.left - 420) < 2 && Math.abs(r.top - 300) < 2)(document.querySelector('#over .sheet').getBoundingClientRect())"); await shot("right-click")
    await check("what's in it", "[...document.querySelectorAll('#over .choice')].map(e => e.firstChild.data).join().startsWith('Reply,Copy,Mark as ')"); _ = await js("document.querySelectorAll('#over .choice')[1].click()")
    await wait("copied like with the button", "copied.length === 1 && copied[0].startsWith('Search is about **4 times faster**') && document.querySelector('#over').hidden")
    await check("on what's pinned too", "(copied = [], !document.querySelector('#pins .pin .what').dispatchEvent(\(right)) && !document.querySelector('#over').hidden)"); await press("Escape"); await check("closed again", "document.querySelector('#over').hidden")
    await check("not on a field", "document.querySelector('#reply').dispatchEvent(\(right)) && document.querySelector('#over').hidden")
    await check("nor with words chosen", "(() => { const r = new Range(); r.selectNodeContents(\(last).querySelector('.body p')); getSelection().removeAllRanges(); getSelection().addRange(r); const free = \(last).querySelector('.body').dispatchEvent(\(right)); getSelection().removeAllRanges(); return free && document.querySelector('#over').hidden; })()")
    await check("no errors", "!window.errors || errors.length === 0")
}
