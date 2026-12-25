import Cocoa
import EphedrineCore

// What the Messages page asks for. The window and the page in the browser use the
// same. Every request is a POST with a JSON object, answered with one.
// Only a request that comes from the page itself gets here: the window's own
// scheme, or the local server after its checks.

/// What became of a reply. `not`: nothing was typed. `half`: some of it is in the prompt or the card.
struct Sent {
    enum State: String { case taken, queued, unsure, half, not }
    var state: State, why = ""
    var json: [String: Any] { ["state": state.rawValue, "why": why] }
}
/// Why nothing can be typed there.
struct CantType: Error { let why: String; init(_ why: String) { self.why = why } }

final class MessagesAPI {
    static let shared = MessagesAPI()
    weak var controller: AppController?
    private let feed = MessagesFeed.shared
    private var askedAt = Date.distantPast      // on the feed's queue
    // By the page's key for each send: asked twice, sent once. On the feed's queue.
    private var sent: [String: [String: Any]] = [:], sending: [String: [([String: Any]) -> Void]] = [:]
    // Commands started here that their chat doesn't have yet: it gets them when they've ended.
    private var running: [(session: String, id: String, run: String, at: Date, queued: Bool)] = [], runs = 0
    private var starting: Set<String> = []            // being typed right now

    /// `reply` is called once, on any queue.
    func answer(_ path: String, _ body: Data, reply: @escaping (Int, Data) -> Void) {
        func send(_ d: [String: Any], _ status: Int = 200) { reply(status, (try? JSONSerialization.data(withJSONObject: d)) ?? Data("{}".utf8)) }
        guard let q = (try? JSONSerialization.jsonObject(with: body.isEmpty ? Data("{}".utf8) : body)) as? [String: Any] else { send(["error": "Not JSON"], 400); return }
        let sid = q["session"] as? String, ids = q["ids"] as? [String] ?? []
        feed.queue.async { [self] in
            feed.use(idle: q["idle"] as? Double)
            askWhoWorks()
            switch path {
            case "/api/list":
                feed.refresh()
                let had = running.count
                running.removeAll { r in Date().timeIntervalSince(r.at) > 3600 || feed.session(r.session)?.items.contains { $0.kind == .you && $0.code == r.run && $0.at > r.at.addingTimeInterval(-15) && $0.settled } ?? true }
                if running.count != had { runs += 1 }
                let stamp = feed.stamp + ".\(runs)"
                send(q["stamp"] as? String == stamp ? ["same": true] : list(q, sid, stamp))
            case "/api/step":
                guard let sid, let id = q["id"] as? String, let d = feed.step(session: sid, id: id) else { send(["error": "It isn't in the transcript any more"], 404); return }
                send(d)
            case "/api/changes":
                guard let sid, let file = q["path"] as? String, let lines = q["lines"] as? [NSNumber] else { send(["error": "Which file?"], 400); return }
                let hunks = lines.prefix(200).flatMap { n in feed.wholeLine(session: sid, agent: q["agent"] as? String, at: n.uint64Value).map { fileHunks($0, path: file) } ?? [] }
                send(["hunks": hunks])
            case "/api/file":
                guard let (sid, f) = asked(q) else { send(["error": "That message doesn't name this file any more."], 404); return }
                let history = feed.history(f.path, session: sid), before = feed.state.opened?[f.path], cwd = feed.session(sid)?.path ?? ""
                // Not on this queue: while macOS asks you about a folder, reading waits, and everything else would too.
                reading.async { [self] in
                    let l = look(f.path)
                    var d = fileJSON(f.path, line: f.line, l, home: home, cwd: cwd, canOpen: canOpenFile(f.path), before: before, history: history)
                    guard d["text"] != nil || d["picture"] != nil || d["wrote"] != nil else { send(d); return }
                    feed.queue.async { [feed] in d["problem"] = feed.change { $0.opened = ($0.opened ?? [:]).merging([f.path: Date()]) { $1 } } ?? ""; send(d) }
                }
            case "/api/shelf":
                guard let sid, let x = feed.shelf(sid) else { send(["error": "This session isn't there any more."], 404); return }
                send(shelfJSON(x, session: sid, home: home, cwd: feed.session(sid)?.path ?? "", looked: feed.state.looked ?? [:]))
            case "/api/parts":
                guard let (sid, f) = asked(q) else { send(["error": "That message doesn't name this file any more."], 404); return }
                let yours = q["recent"] as? Bool == true ? feed.session(sid)?.items.last { $0.kind == .you }?.at : nil
                send(["parts": changeParts(f.path, feed.history(f.path, session: sid).filter { $0.at > yours ?? .distantPast })])
            case "/api/git":
                guard let sid, let folder = feed.session(sid)?.path, folder.hasPrefix("/") else { send(["why": "This session's folder isn't known."]); return }
                reading.async { [self] in
                    let a = lookGit(folder)
                    feed.queue.async { [self] in
                        if case .files(let root, let files, _) = a { gits[sid] = (root, files) } else { gits[sid] = nil }
                        send(gitJSON(a, home: home, looked: feed.state.looked ?? [:]))
                    }
                }
            case "/api/looked":
                guard let sid, let on = q["on"] as? Bool, let (key, mark) = ticked(q, sid) else { send(["error": "That file isn't among the changes any more."], 404); return }
                send(["problem": feed.change { var l = $0.looked ?? [:]; l[key] = on ? LookedAt(mark: mark, at: Date()) : nil; $0.looked = l } ?? ""])
            case "/api/openfile", "/api/showfile":
                guard let (_, f) = asked(q) else { send(["error": "That message doesn't name this file any more."], 404); return }
                let show = path == "/api/showfile"
                reading.async { [self] in
                    guard show || canOpenFile(f.path) else { send(["problem": "Ephedrine only opens documents and pictures. “Show in Finder” shows this one."]); return }
                    DispatchQueue.main.async { [self] in
                        guard let controller else { send(["problem": "Ephedrine isn't ready."]); return }
                        send(["problem": controller.openNamedFile(f.path, show: show) ?? ""])
                    }
                }
            case "/api/move":
                guard let to = (q["to"] as? String).flatMap(MessageState.Move.init(rawValue:)), !ids.isEmpty, ids.count <= 5000 else { send(["error": "Which messages?"], 400); return }
                let was = feed.state.places(ids), until = (q["until"] as? Double).map(Date.init(timeIntervalSince1970:))
                let problem = feed.change { $0.move(ids, to, until: until, now: Date()) }
                send(["was": was, "problem": problem ?? ""])
            case "/api/restore":
                guard let was = q["was"] as? [String: [String: Double]] else { send(["error": "What?"], 400); return }
                send(["problem": feed.change { $0.restore(was) } ?? ""])
            case "/api/seen":
                send(["problem": feed.change { $0.look(Array(ids.prefix(5000)), now: Date()) } ?? ""])
            case "/api/older":
                feed.showOlder()
                send(["days": feed.days])
            case "/api/go":
                guard let sid else { send(["error": "Which session?"], 400); return }
                DispatchQueue.main.async { [self] in
                    guard let controller else { send(["problem": "Ephedrine isn't ready."]); return }
                    controller.goToSession(sid) { send(["problem": $0 ?? ""]) }
                }
            case "/api/draft":
                guard let id = q["id"] as? String, let text = q["text"] as? String, id.count <= 100, text.utf8.count < 1 << 20 else { send(["error": "What?"], 400); return }
                send(["problem": feed.change { $0.drafts[id] = text.isEmpty ? nil : text } ?? ""])
            case "/api/reply":
                guard let sid, let text = q["text"] as? String else { send(["error": "What?"], 400); return }
                let whole = composeReply(text, replyQuotes(q["quotes"]))
                if q["copy"] as? Bool == true { send(["text": whole]); return }
                guard let path = feed.transcript(sid) else { send(["state": "not", "why": "That chat isn't there any more."]); return }
                once(q["key"], send) { [self] done in
                    guard let controller = self.controller else { done(Sent(state: .not, why: "Ephedrine isn't ready.")); return }
                    func reply(after sentBack: Bool) {
                        controller.sendReply(whole, to: sid, transcript: path) { [feed = self.feed] s in
                            var s = s
                            if sentBack, s.state == .not { s.why = "The plan is sent back, but your words didn't go along: " + s.why.prefix(1).lowercased() + s.why.dropFirst() + " Send them again." }
                            feed.queue.async { if s.state == .taken || s.state == .queued { _ = feed.change { $0.drafts[sid] = nil } }; done(s) }
                        }
                    }
                    // While a plan waits there's no prompt to type into: it's turned down first, then come your words.
                    guard let id = q["plan"] as? String, let mark = q["mark"] as? String else { reply(after: false); return }
                    self.decide(.back, id, mark, sid) { s in if s.state == .taken { reply(after: true) } else { done(s) } }
                }
            case "/api/answer":
                guard let sid, let id = q["id"] as? String, let item = feed.session(sid)?.items.first(where: { $0.id == id }), !item.settled, item.questions.allSatisfy({ $0.answer == nil }) else {
                    send(["state": "not", "why": "That question is answered already."]); return
                }
                guard let answers = cardAnswers(q["answers"], item.questions) else { send(["state": "not", "why": "Not every question has an answer."]); return }
                once(q["key"], send) { [self] done in
                    guard let controller = self.controller else { done(Sent(state: .not, why: "Ephedrine isn't ready.")); return }
                    controller.sendAnswers(answers, to: item.questions, in: sid, answered: { [feed = self.feed] in
                        feed.queue.sync { feed.refresh(); return feed.session(sid)?.items.first { $0.id == id }.map { $0.settled || $0.questions.contains { $0.answer != nil } } ?? false }
                    }, done: { [feed = self.feed] s in feed.queue.async { done(s) } })
                }
            case "/api/planlook":
                // What the session offers for this plan right now, in its own words.
                guard let sid, let id = q["id"] as? String, let item = feed.session(sid)?.items.first(where: { $0.id == id }), !item.settled, let file = item.planFile, item.planMark != nil else { send(["why": "That plan is decided already."]); return }
                guard let controller else { send(["why": "Ephedrine isn't ready."]); return }
                controller.planOptions(file, in: sid) { r in
                    switch r { case .success(let o): send(["options": o]); case .failure(let e): send(["why": e.why]) }
                }
            case "/api/plan":
                guard let sid, let id = q["id"] as? String, let mark = q["mark"] as? String, let yes = q["yes"] as? String else { send(["error": "Which plan?"], 400); return }
                once(q["key"], send) { [self] done in self.decide(.yes(yes), id, mark, sid, done) }
            case "/api/run":
                // Only a command that stands in that message, word for word.
                guard let sid, let id = q["id"] as? String, let run = q["run"] as? String, let item = feed.session(sid)?.items.first(where: { $0.id == id }), item.kind == .answer || item.kind == .note,
                      handedCommands(item.text).contains(where: { $0.run == run }) else { send(["state": "not", "why": "That command isn't in the message."]); return }
                if let why = whyNotRun(run) { send(["state": "not", "why": why]); return }
                guard let path = feed.transcript(sid) else { send(["state": "not", "why": "That chat isn't there any more."]); return }
                once(q["key"], send) { [self] done in
                    guard let controller = self.controller else { done(Sent(state: .not, why: "Ephedrine isn't ready.")); return }
                    // Two clicks in two places, the window and the browser, are still one run.
                    let what = "\(sid) \(id) \(run)"
                    guard !self.starting.contains(what), !self.running.contains(where: { $0.session == sid && $0.id == id && $0.run == run }) else { done(Sent(state: .not, why: "It's running already.")); return }
                    self.starting.insert(what)
                    controller.runInSession(run, sid, transcript: path) { [self] s in
                        feed.queue.async { [self] in
                            starting.remove(what)
                            if s.state == .taken || s.state == .queued { running.append((sid, id, run, Date(), s.state == .queued)); runs += 1 }
                            done(s)
                        }
                    }
                }
            case "/api/browser":
                MessagesServer.shared.openInBrowser { send(["problem": $0 ?? ""]) }
            case "/api/copy":
                guard let text = q["text"] as? String else { send(["error": "What?"], 400); return }
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    send(["problem": NSPasteboard.general.setString(text, forType: .string) ? "" : "Couldn't copy."])
                }
            default: send(["error": "Unknown"], 404)
            }
        }
    }

    private var gits: [String: (root: String, files: [GitFile])] = [:]   // what git said last, per session: the page only says which. On the feed's queue
    var lookGit: (String) -> GitAnswer = { lookAtGit($0) }
    var look: (String) -> LookedFile = { lookAtFile($0) }      // another one in the walk through the page
    private let reading = DispatchQueue(label: "ephedrine.messages.files", qos: .userInitiated, attributes: .concurrent)
    /// What's ticked off, and how it is now.
    private func ticked(_ q: [String: Any], _ sid: String) -> (key: String, mark: String)? {
        if let n = q["git"] as? Int { return gits[sid].flatMap { g in g.files.indices.contains(n) ? (lookedKey(git: g.root + "/" + g.files[n].path), changeMark(g.files[n])) : nil } }
        guard let (_, f) = asked(q), let x = feed.shelf(sid)?.changed.first(where: { $0.path == f.path }) else { return nil }
        return (lookedKey(session: sid, f.path), changeMark(x))
    }
    private func asked(_ q: [String: Any]) -> (session: String, file: NamedFile)? {
        if let sid = q["session"] as? String, let n = q["git"] as? Int, let g = gits[sid], g.files.indices.contains(n) { return (sid, NamedFile(shown: g.files[n].path, path: g.root + "/" + g.files[n].path)) }
        guard let sid = q["session"] as? String, let id = q["id"] as? String, let n = q["n"] as? Int, let f = feed.file(session: sid, message: id, changed: q["changed"] as? Bool ?? false, n: n) else { return nil }
        return (sid, f)
    }

    /// On the feed's queue, and so is `done`.
    private func decide(_ a: PlanAnswer, _ id: String, _ mark: String, _ sid: String, _ done: @escaping (Sent) -> Void) {
        guard let controller else { done(Sent(state: .not, why: "Ephedrine isn't ready.")); return }
        switch feed.plan(id, session: sid, mark: mark) {
        case .failure(let e): done(Sent(state: .not, why: e.why))
        case .success(let i):
            controller.decidePlan(a, i.planFile ?? "", in: sid, decided: { [feed] in feed.queue.sync { feed.isDecided(id, session: sid) } }) { [feed] s in feed.queue.async { done(s) } }
        }
    }

    /// Sends once per key, however often it's asked: a page that got no answer asks again.
    private func once(_ key: Any?, _ reply: @escaping ([String: Any], Int) -> Void, _ go: (@escaping (Sent) -> Void) -> Void) {
        guard let key = key as? String, (8...100).contains(key.count) else { reply(["error": "Which send?"], 400); return }
        if let s = sent[key] { reply(s, 200); return }
        if sending[key] != nil { sending[key]!.append { reply($0, 200) }; return }
        sending[key] = [{ reply($0, 200) }]
        go { [self] s in   // on the feed's queue
            if sent.count > 500 { sent = [:] }
            sent[key] = s.json
            sending.removeValue(forKey: key)?.forEach { $0(s.json) }
        }
    }

    private func list(_ q: [String: Any], _ sid: String?, _ stamp: String) -> [String: Any] {
        let find = (q["find"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), limit = min(max(q["limit"] as? Int ?? 60, 20), 5000)
        var rows: [[MessageRow]] = [], every: [[MessageRow]] = [], names: [String: String] = [:]
        let sessions: [[String: Any]] = feed.sessions.map { s in
            let r = feed.rows(s)
            names[s.id] = s.name; every.append(r)
            if sid == nil || s.id == sid { rows.append(r) }
            return sessionJSON(s, rows: r, canGo: controller?.canGoToSession(s.id) ?? false, canType: controller?.canTypeInto(s.id) ?? false)
        }
        let all = q["view"] as? String == "all"
        let got: (rows: [MessageRow], more: Bool) = find.isEmpty ? messagesPage(rows, all: all, keep: Set((q["keep"] as? [String] ?? []).prefix(2000)), limit: limit) : { ($0.rows.reversed(), $0.more) }(feed.search(find, in: sid, limit: limit))
        var touched: [String: [String]] = [:]
        func json(_ r: MessageRow) -> [String: Any] {
            let s = feed.session(r.session)
            if let s, touched[s.id] == nil { touched[s.id] = touchedFiles(s) }
            return messageJSON(r, session: names[r.session] ?? "", state: feed.state, found: find.isEmpty ? nil : searchExcerpt(r, find), named: s.map { feed.named(r.item, in: $0, touched: touched[$0.id] ?? []) } ?? [])
        }
        return ["stamp": stamp, "sessions": sessions, "loading": feed.loading, "days": feed.days, "more": got.more, "problem": feed.problem ?? "", "drafts": feed.state.drafts,
                "rows": got.rows.map(json), "pinned": pinnedMessages(every, state: feed.state).map(json), "running": running.map { ["id": $0.id, "session": $0.session, "run": $0.run, "at": $0.at.timeIntervalSince1970, "queued": $0.queued] }]
    }

    /// Which sessions work or wait right now, every 3 seconds while a page asks. On the feed's queue.
    private func askWhoWorks() {
        guard Date().timeIntervalSince(askedAt) > 3 else { return }
        askedAt = Date()
        DispatchQueue.main.async { [self] in controller?.tellMessagesWhoWorks() }
    }
}
