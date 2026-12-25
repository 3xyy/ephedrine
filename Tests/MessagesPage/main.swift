import Cocoa
import WebKit
// Shows the real Messages window, off the screen and never in front, with made-up chats, and walks through it.
// The page's files come from the folder Messages beside this program.

let home = CommandLine.arguments[1], fm = FileManager.default, out = CommandLine.arguments[2]
func logLine(_ s: String) { print("LOG", s) }
func bringForward(_ w: NSWindow) { w.setFrameOrigin(NSPoint(x: -4000, y: -4000)); w.orderBack(nil) }
final class AppController {
    var went: [String] = []
    func goToSession(_ s: String, told: ((String?) -> Void)? = nil) { went.append(s); told?(s.hasPrefix("00000003") ? "Its window can't be found." : nil) }
    func openNamedFile(_ path: String, show: Bool) -> String? { went.append((show ? "show " : "open ") + (path as NSString).lastPathComponent); return nil }
    func canGoToSession(_ s: String) -> Bool { !s.hasPrefix("00000004") }
    // What would be typed, and what the page is told of it.
    var typed: [String] = [], outcome = Sent(state: .taken), takes = 0.3
    func canTypeInto(_ s: String) -> Bool { ["00000001", "00000002", "00000005", "00000006", "00000007", "00000008", "00000010", "00000011"].contains(String(s.prefix(8))) }
    func sendReply(_ text: String, to sid: String, transcript: String, done: @escaping (Sent) -> Void) { say(sid.prefix(8) + ": " + text, done) }
    func sendAnswers(_ a: [CardAnswer], to q: [ChatQuestion], in sid: String, answered: @escaping () -> Bool, done: @escaping (Sent) -> Void) { say("\(sid.prefix(8)) answers \(a.map { "\($0.chosen) \($0.own ?? "-")" })", done) }
    func runInSession(_ command: String, _ sid: String, transcript: String, done: @escaping (Sent) -> Void) { say("\(sid.prefix(8)) runs \(command)", done) }
    // What the session offers for a plan: nil when it shows something else.
    var offers: [String]? = ["Yes, and use auto mode", "Yes, manually approve edits"], looks = 0, sendsBack = Sent(state: .taken)
    func planOptions(_ file: String, in sid: String, done: @escaping (Result<[String], CantType>) -> Void) { DispatchQueue.main.async { self.looks += 1; let o = self.offers; DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { done(o.map { .success($0) } ?? .failure(CantType("That plan isn't on the session's screen any more."))) } } }
    func decidePlan(_ a: PlanAnswer, _ file: String, in sid: String, decided: @escaping () -> Bool, done: @escaping (Sent) -> Void) {
        DispatchQueue.main.async { self.typed.append("\(sid.prefix(8)) \((file as NSString).lastPathComponent) \(a)"); let o = a == .back ? self.sendsBack : self.outcome; DispatchQueue.global().asyncAfter(deadline: .now() + self.takes) { done(o) } }
    }
    private func say(_ s: String, _ done: @escaping (Sent) -> Void) { DispatchQueue.main.async { self.typed.append(s); let o = self.outcome; DispatchQueue.global().asyncAfter(deadline: .now() + self.takes) { done(o) } } }
    func tellMessagesWhoWorks() { MessagesFeed.shared.sessionsNow(working: ["00000002-0000-4000-8000-000000000000"], needs: ["00000001-0000-4000-8000-000000000000"]) }
}
var link: URL?
func openBrowserPage(_ u: URL) { link = u }
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let c = AppController(), w = MessagesWindowController()
var fails = 0
/// With the display off or locked, the page counts as hidden and asks less often: the walks go the same way at night.
let awake = "Object.defineProperty(document, 'hidden', { get: () => false, configurable: true })"
func browserLike() -> WKWebViewConfiguration {
    let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent()
    c.userContentController.addUserScript(WKUserScript(source: awake, injectionTime: .atDocumentStart, forMainFrameOnly: true)); return c
}
@MainActor func js(_ s: String) async -> Any? { do { return try await w.web!.callAsyncJavaScript(s, contentWorld: .page) } catch { print("JS ERROR", String(describing: (error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error).prefix(200)); fails += 1; return nil } }
@MainActor func wait(_ what: String, _ cond: String, _ secs: Double = 6) async { let t = Date(); while Date().timeIntervalSince(t) < secs { if await js("return !!(\(cond))") as? Bool == true { return }; try? await Task.sleep(nanoseconds: 60_000_000) }; print("NOT SEEN:", what); if ProcessInfo.processInfo.environment["SAY"] != nil { print(await js("return JSON.stringify([messagesPage.state.at, messagesPage.state.jump, messagesPage.state.entered, messagesPage.state.view, messagesPage.state.session, messagesPage.state.limit, messagesPage.state.rows.length, document.querySelector(\"#notice\").textContent, (document.querySelector(\"article.at\")||{}).className])") ?? "") }; fails += 1 }
@MainActor func check(_ what: String, _ cond: String) async { if await js("return !!(\(cond))") as? Bool != true { print("FAIL:", what); fails += 1 } }
@MainActor func shot(_ name: String, dark: Bool = false, _ size: NSSize = NSSize(width: 1040, height: 760)) async {
    w.web!.window!.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.web!.window!.setContentSize(size)
    try? await Task.sleep(nanoseconds: 350_000_000)
    if let i = try? await w.web!.takeSnapshot(configuration: nil), let t = i.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: "\(out)/\(name).png")) }
    await legible(name, dark ? "dark" : "light")
    w.web!.window!.appearance = NSAppearance(named: dark ? .aqua : .darkAqua); try? await Task.sleep(nanoseconds: 250_000_000)
    await legible(name, dark ? "light" : "dark")
    w.web!.window!.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
}
/// Every word in view stands out from what's behind it: 4.5 to 1, large ones 3 to 1. What can't be used right now is exempt.
@MainActor func legible(_ name: String, _ mode: String) async {
    // An empty entry that got onto the page as a word.
    if let bare = await js("const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), out = []; while (w.nextNode()) if (/^(null|undefined|NaN|false|true|\\[object .*)$/.test(w.currentNode.data.trim()) && w.currentNode.parentElement.offsetParent) out.push(w.currentNode.data.trim() + ' in ' + w.currentNode.parentElement.className); return out.join(', ')") as? String, !bare.isEmpty { print("FAIL: \(name) \(mode) shows", bare); fails += 1 }
    let found = await js("""
    for (const a of document.getAnimations()) a.finish();   // what a colour ends as, not on its way there
    const nums = (c) => { const m = /^rgba?\\(([^)]+)\\)$/.exec(c); if (!m) throw new Error('a colour I cannot read: ' + c); const a = m[1].split(/[ ,\\/]+/).map(Number); return a.length < 4 ? [...a, 1] : a; };
    const over = (a, b) => [0, 1, 2].map((i) => a[i] * a[3] + b[i] * (1 - a[3])).concat(1);
    const lum = (c) => c.slice(0, 3).map((v) => { v /= 255; return v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4; }).reduce((s, v, i) => s + v * [.2126, .7152, .0722][i], 0);
    const behind = (e) => { const all = []; for (; e; e = e.parentElement) { const c = nums(getComputedStyle(e).backgroundColor); if (c[3]) all.push(c); if (c[3] === 1) break; } return all.reverse().reduce((b, c) => over(c, b), [255, 255, 255, 1]); };
    const low = new Map(); let seen = 0;
    const look = (e, color, box, text) => {
      if (e.closest(':disabled, [aria-disabled=true]') || !box.width || box.bottom < 0 || box.top > innerHeight || box.right < 0 || box.left > innerWidth) return;
      const at = document.elementFromPoint(Math.min(innerWidth - 1, Math.max(0, box.left + box.width / 2)), Math.min(innerHeight - 1, Math.max(0, box.top + box.height / 2)));
      if (!at || !(e.contains(at) || at.contains(e))) return;
      seen++;
      const st = getComputedStyle(e), b = behind(e), f = over(nums(color), b), [x, y] = [lum(f), lum(b)].sort((p, q) => q - p), r = (x + .05) / (y + .05), size = parseFloat(st.fontSize), big = size >= 24 || size >= 18.66 && +st.fontWeight >= 700;
      if (r < (big ? 3 : 4.5)) low.set(e.tagName.toLowerCase() + '.' + e.className + ' ' + color + ' ' + r.toFixed(2), text.trim().slice(0, 30));
    };
    const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    while (walk.nextNode()) { const n = walk.currentNode; if (!n.data.trim()) continue; const g = new Range(); g.selectNodeContents(n); look(n.parentElement, getComputedStyle(n.parentElement).color, g.getBoundingClientRect(), n.data); }
    for (const e of document.querySelectorAll('input, textarea')) if (e.placeholder && !e.value) look(e, getComputedStyle(e, '::placeholder').color, e.getBoundingClientRect(), e.placeholder);
    return [seen, ...[...low].map(([k, v]) => k + ' “' + v + '”')];
    """) as? [Any] ?? []
    if (found.first as? Int ?? 0) < 4 { print("FAIL: \(name), \(mode): hardly any words to measure"); fails += 1 }
    for f in found.dropFirst() { print("FAIL: too pale in \(name), \(mode):", f); fails += 1 }
}
func curl(_ a: String...) -> String { sh("/usr/bin/curl", ["-s", "-m", "4", "-o", "/dev/null", "-w", "%{http_code}"] + a) }
func sh(_ tool: String, _ a: String...) -> String { sh(tool, a) }
func sh(_ tool: String, _ a: [String]) -> String {
    let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = a; p.standardOutput = o; try! p.run(); p.waitUntilExit()
    return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}
/// The page over the server, in a web view that isn't ours (no scheme of its own).
@MainActor func browser() async {
    MessagesAPI.shared.controller = c
    await wait("cards", "document.querySelectorAll('article').length > 2")
    _ = await js("return (await fetch('/api/browser', { method: 'POST', body: '{}' })).json()")
    let t = Date(); while link == nil, Date().timeIntervalSince(t) < 5 { try? await Task.sleep(nanoseconds: 50_000_000) }
    guard let link else { print("NO LINK"); fails += 1; return }
    let base = "http://127.0.0.1:\(link.port!)", J = "Content-Type: application/json"
    func same(_ n: String, _ got: String, _ want: String) { if got != want { print("FAIL:", n, got, want); fails += 1 } }
    let r = await Task.detached { [curl(base + "/"), curl(base + "/messages.json"), curl(base + "/..%2f..%2fInfo.plist"), curl("-H", "Host: evil.example", base + "/"), curl("-d", "{}", "-H", J, "-H", "Origin: " + base, base + "/api/list"),
        curl("-d", "{}", "-H", J, "-H", "Origin: https://evil.example", base + "/api/enter"), curl("-X", "OPTIONS", "-H", "Origin: https://evil.example", base + "/api/list"), curl("-d", "{\"code\":\"0\"}", "-H", J, "-H", "Origin: " + base, base + "/api/enter")] }.value
    same("answers", r.joined(separator: " "), "200 404 404 421 401 403 405 401")
    let lan = Host.current().addresses.first { $0.contains(".") && !$0.hasPrefix("127.") }
    if let lan { let x = await Task.detached { curl("http://\(lan):\(link.port!)/") }.value; same("from the network address", x, "000") } else { print("no other address to try") }
    let own = w.web!; let b = WKWebView(frame: own.frame, configuration: browserLike())
    b.load(URLRequest(url: link))
    func jb(_ s: String) async -> Any? { try? await b.callAsyncJavaScript(s, contentWorld: .page) }
    func waitB(_ n: String, _ cond: String) async { let t = Date(); while Date().timeIntervalSince(t) < 8 { if await jb("return !!(\(cond))") as? Bool == true { return }; try? await Task.sleep(nanoseconds: 80_000_000) }; print("NOT SEEN:", n); fails += 1 }
    await waitB("cards in the browser", "document.querySelectorAll('article').length > 2")
    await waitB("the code has left the address", "location.hash === '' && location.pathname === '/' && !document.documentElement.classList.contains('app')")
    _ = await jb("document.querySelector('#list article [data-act=read]').click()"); await waitB("read works there", "document.querySelector('#toast').textContent.includes('marked as read')")
    b.reload(); try? await Task.sleep(nanoseconds: 700_000_000); await waitB("after a reload", "document.querySelectorAll('article').length > 1")
    // A page of another site, in the same browser: gets nothing, changes nothing.
    let other = WKWebView(frame: own.frame, configuration: b.configuration)
    other.loadHTMLString("<p>hi", baseURL: URL(string: "http://127.0.0.1:1/")); try? await Task.sleep(nanoseconds: 500_000_000)
    let before = MessagesServer.shared.refused
    let tried = try? await other.callAsyncJavaScript("const out = []; for (const o of [{ method: 'POST', body: '{}' }, { method: 'POST', body: '{}', headers: { 'content-type': 'application/json' } }, { method: 'POST', body: '{}', mode: 'no-cors' }, {}]) try { const r = await fetch('\(base)/api/list', o); out.push(r.type + r.status); } catch (e) { out.push('no'); } return out.join(' ')", contentWorld: .page) as? String
    same("another site", tried ?? "nil", "no no no no")
    same("its questions came and were refused", "\(MessagesServer.shared.refused - before)", "4")   // the second is only asked about (OPTIONS)
    // Nor can it type into a session, with a session's real name.
    _ = try? await other.callAsyncJavaScript("for (const p of ['reply', 'answer', 'draft', 'run']) for (const h of [{}, { 'content-type': 'application/json' }, { 'content-type': 'application/json', 'x-ephedrine': 'guess' }]) for (const mode of ['cors', 'no-cors']) try { await fetch('\(base)/api/' + p, { method: 'POST', mode, headers: h, body: JSON.stringify({ session: '00000002-0000-4000-8000-000000000000', id: '00000002-0000-4000-8000-000000000000', text: 'rm -rf', run: 'cd ~/website && npx preview-tool login --name \"My <b>site</b>\"', answers: [], key: 'aaaaaaaaaaaa' + p + mode }) }) } catch (e) {}", contentWorld: .page)
    let bare = await Task.detached { ["reply", "answer", "draft", "run"].map { curl("-d", "{\"session\":\"00000002-0000-4000-8000-000000000000\",\"id\":\"x\",\"text\":\"hi\",\"key\":\"aaaaaaaaaaaaaa\"}", "-H", J, "-H", "Origin: " + base, base + "/api/" + $0) } }.value
    same("without the key", bare.joined(separator: " "), "401 401 401 401"); same("nothing was typed", c.typed.joined(separator: "|"), "")
    same("no draft was left", (await jb("return JSON.stringify([...messagesPage.state.saved])") as? String) ?? "nil", "[]")
    // From the page itself it does.
    _ = await jb("document.querySelector('nav [data-session^=\"00000002\"]').click()"); await waitB("the box there", "!document.querySelector('#dock').hidden")
    _ = await jb("const b = document.querySelector('#reply'); b.value = 'From the browser'; b.dispatchEvent(new Event('input', { bubbles: true })); document.querySelector('#dock-send').click()")
    await waitB("sent there", "document.querySelector('#dock-says').textContent === 'Sent'"); same("typed", c.typed.joined(separator: "|"), "00000002: From the browser")
    // A draft goes from one page to the other, and is gone in both.
    func write(_ t: String) -> String { "const b = document.querySelector('#reply'); b.value = '\(t)'; b.dispatchEvent(new Event('input', { bubbles: true }))" }
    _ = await js("document.querySelector('nav [data-session^=\"00000002\"]').click()"); await wait("the box in the window", "!document.querySelector('#dock').hidden")
    _ = await jb(write("Half a thought")); await wait("it's in the window too", "document.querySelector('#reply').value === 'Half a thought'")
    _ = await js(write("Half a thought, and more")); await waitB("and back", "document.querySelector('#reply').value === 'Half a thought, and more'")
    _ = await jb("document.querySelector('#dock-send').click()"); await wait("sent there, gone here", "document.querySelector('#reply').value === ''")
    try? await Task.sleep(nanoseconds: 1_800_000_000); await check("and stays gone", "document.querySelector('#reply').value === '' && !messagesPage.state.saved.get('00000002-0000-4000-8000-000000000000')")
    let port = await Task.detached { sh("/usr/sbin/lsof", "-nP", "-a", "-p", "\(getpid())", "-iTCP", "-sTCP:LISTEN", "-Fn") }.value.split(separator: "\n").filter { $0.hasPrefix("n") }
    same("listens on", port.joined(separator: " "), "n127.0.0.1:\(link.port!)")
    // The same link again, and after closing.
    let again = WKWebView(frame: own.frame, configuration: browserLike()); again.load(URLRequest(url: link)); try? await Task.sleep(nanoseconds: 3_000_000_000)
    let said = try? await again.callAsyncJavaScript("return document.querySelectorAll('article').length + ' ' + document.querySelector('#notice').textContent", contentWorld: .page) as? String
    print("the link a second time:", said ?? "nil"); if said?.hasPrefix("0 This link was used already") != true { fails += 1 }
    MessagesServer.shared.stop(); try? await Task.sleep(nanoseconds: 300_000_000)
    let closed = await Task.detached { curl(base + "/") }.value; same("closed", closed, "000")
}
Task { @MainActor in
    w.show(c)
    w.web!.configuration.userContentController.addUserScript(WKUserScript(source: awake, injectionTime: .atDocumentStart, forMainFrameOnly: true)); _ = await js(awake)
    switch CommandLine.arguments.dropFirst(3).first {
    case "browser": await browser()
    case "mine": await mine()
    case "replies": await replies()
    case "runs": await runs()
    case "files": await files()
    case "shelf": await shelf()
    case "plans": await plans()
    default: await run()
    }
    print(fails == 0 ? "ALL FINE" : "\(fails) PROBLEMS"); exit(fails == 0 ? 0 : 1)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 100) { print("TIME"); exit(2) }
app.run()
