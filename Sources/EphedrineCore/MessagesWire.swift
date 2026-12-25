import Foundation

// What the Messages page is given, as JSON, and what it may ask for.

private func seconds(_ d: Date) -> Double { (d.timeIntervalSince1970 * 1000).rounded() / 1000 }

/// A command Claude ran comes with its start only; `runJSON` has the rest once it's opened.
public func messageJSON(_ r: MessageRow, session: String, state: MessageState, found: String? = nil, named: [NamedFile] = []) -> [String: Any] {
    let i = r.item
    var d: [String: Any] = ["id": i.id, "session": r.session, "name": session, "kind": i.kind.rawValue, "at": seconds(i.at), "shelf": r.shelf.rawValue, "text": i.text]
    if let a = r.agent { d["agent"] = a; d["who"] = r.who }
    if r.isNew { d["isNew"] = true }
    if r.isSeen { d["seen"] = true }
    if r.isCommand {
        d["command"] = true
        d["commands"] = r.commands.map { c in
            var x: [String: Any] = ["shown": c.command.shown, "run": c.command.run]
            if let why = whyNotRun(c.command.run) { x["why"] = why }
            if hiddenCharacters(c.command.run) { x["hidden"] = true }
            if let ran = c.ran { x["ran"] = seconds(ran.at); x["finished"] = ran.settled; x["output"] = ran.output ?? ""; if ran.outputCut { x["cut"] = true } }
            return x
        }
    }
    if i.kind == .you, i.code != nil { d["output"] = i.output ?? ""; if i.outputCut { d["cut"] = true } }
    if r.place > i.at { d["back"] = seconds(r.place) }
    // Claude's commands with their start, the rest when opened. Yours is whole.
    if let c = i.code { d["code"] = i.kind == .you ? c : String(c.prefix(300)) + (c.count > 300 ? "…" : "") }
    if let found { d["found"] = found }
    if r.isLast { d["last"] = true }
    if r.isStopped { d["stopped"] = true }
    if !named.isEmpty { d["named"] = named.map { ["shown": $0.shown, "path": $0.path] } }
    if i.failed { d["failed"] = true }
    if i.background { d["background"] = true }
    if i.settled { d["settled"] = true }
    if let m = i.planMark, r.agent == nil { d["mark"] = m }
    if i.pictures > 0 { d["pictures"] = i.pictures }
    if r.shelf == .later, let u = state.later[i.id] { d["until"] = seconds(u) }
    if !i.questions.isEmpty {
        d["questions"] = i.questions.map { q in
            var x: [String: Any] = ["text": q.text, "header": q.header, "many": q.many, "options": q.options.map { ["label": $0.label, "why": $0.why] }]
            if let a = q.answer { x["answer"] = a }
            return x
        }
    }
    if !i.files.isEmpty {
        d["files"] = i.files.map { ["path": $0.path, "added": $0.added, "removed": $0.removed, "created": $0.created, "deleted": $0.deleted, "lines": $0.lines] }
    }
    return d
}

/// What a session or subagent is on right now: its newest command, while it works.
func doingNow(_ items: [ChatItem], working: Bool) -> String? {
    guard working, let last = items.last(where: { $0.kind != .recap }) else { return nil }
    switch last.kind {
    case .ran: return last.text.isEmpty ? last.code.map { String($0.prefix(80)) } : last.text
    case .edited: return "Editing files"
    default: return nil
    }
}

public func sessionJSON(_ s: ChatSession, rows: [MessageRow], canGo: Bool, canType: Bool = false) -> [String: Any] {
    var d: [String: Any] = ["id": s.id, "name": s.name, "folder": s.folder, "resume": s.path.isEmpty ? "" : resumeCommand(s), "at": seconds(s.lastAt), "state": s.needsYou ? "needs" : s.working ? "working" : "idle",
                            "new": rows.filter(\.isNew).count, "waiting": rows.filter { $0.shelf == .waiting }.count, "canGo": canGo, "canType": canType]
    if let t = doingNow(s.items, working: s.working) { d["doing"] = t }
    if s.unreadable > 0 { d["unreadable"] = s.unreadable }
    // The newest first; a workflow's many agents would bury the rest.
    let agents = s.agents.filter { !$0.workflow }.suffix(40).reversed()
    if !agents.isEmpty {
        d["agents"] = agents.map { a -> [String: Any] in
            var x: [String: Any] = ["id": a.id, "name": a.name, "working": a.working, "at": seconds(a.items.last?.at ?? .distantPast)]
            if let t = doingNow(a.items, working: a.working) { x["doing"] = t }
            if let r = a.items.last(where: { $0.kind == .report }) { x["report"] = r.id }
            return x
        }
    }
    let flow = s.agents.filter(\.workflow).count
    if flow > 0 { d["workflowAgents"] = flow }
    return d
}

/// Opens a closed session again, for you to paste.
public func resumeCommand(_ s: ChatSession) -> String { "cd \(shellQuoted(s.path)) && claude --resume \(s.id)" }

/// A command Claude ran, whole, from its two lines in the transcript.
public func runJSON(call: [String: Any]?, use: String?, result: [String: Any]?) -> [String: Any] {
    var d: [String: Any] = [:]
    let calls = ((call?["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "tool_use" }
    if let c = (calls.first { $0["id"] as? String == use } ?? calls.first)?["input"] as? [String: Any], let text = c["command"] as? String { d["code"] = text }
    if let r = result, let out = wholeOutput(r) {
        // Millions of lines would only stop the page.
        let most = 2_000_000
        d["output"] = out.utf8.count > most ? String(out.prefix(most)) : out
        if out.utf8.count > most { d["cut"] = true }
    }
    return d
}

/// The menu's line: "2 wait for you, 3 new".
public func messagesSummary(waiting: Int, new: Int) -> String? {
    var parts: [String] = []
    if waiting > 0 { parts.append(waiting == 1 ? "1 waits for you" : "\(waiting) wait for you") }
    if new > 0 { parts.append("\(new) new") }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
}

/// A command's whole output, from its line in the transcript.
public func wholeOutput(_ line: [String: Any]) -> String? {
    let r = line["toolUseResult"]
    if let d = r as? [String: Any] {
        let t = [d["stdout"], d["stderr"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: "\n")
        return t.isEmpty ? nil : t
    }
    if let s = r as? String { return s }
    let blocks = (line["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    return blocks.first { $0["type"] as? String == "tool_result" }?["content"] as? String
}

/// A file's lines. The last line break ends the last line, no new one starts there; Windows' own ones count too.
func fileLines(_ t: String) -> [String] { var l = t.components(separatedBy: "\n"); if l.last == "" { l.removeLast() }; return l }

/// One file's changes from a transcript line: [{ old, new, lines, more: how many aren't sent }].
public func fileHunks(_ line: [String: Any], path: String) -> [[String: Any]] {
    guard let r = line["toolUseResult"] as? [String: Any] else { return [] }
    var hunks: [[String: Any]] = []
    func part(_ old: Any, _ new: Any, _ l: [String]) -> [String: Any] {
        var d: [String: Any] = ["old": old, "new": new, "lines": Array(l.prefix(2000))]
        if l.count > 2000 { d["more"] = l.count - 2000 }
        return d
    }
    if r["filePath"] as? String == path { hunks = r["structuredPatch"] as? [[String: Any]] ?? [] }
    for f in (r["bashEditDiff"] as? [String: Any])?["files"] as? [[String: Any]] ?? [] where f["filePath"] as? String == path { hunks += f["hunks"] as? [[String: Any]] ?? [] }
    if hunks.isEmpty, r["filePath"] as? String == path, r["type"] as? String == "create", let c = r["content"] as? String {
        return [part(0, 1, fileLines(c).map { "+" + $0 })]
    }
    return hunks.map { part($0["oldStart"] ?? 0, $0["newStart"] ?? 0, $0["lines"] as? [String] ?? []) }
}

/// A file as the page shows it. `history`: its changes in the session's transcripts, the oldest first. `before`: when you last opened it.
/// One part for each time a file was changed.
public func changeParts(_ path: String, _ h: some Sequence<(at: Date, line: [String: Any])>) -> [[String: Any]] {
    h.compactMap { c in let k = fileHunks(c.line, path: path); return k.isEmpty ? nil : ["at": seconds(c.at), "hunks": k] }
}

public func fileJSON(_ path: String, line: Int?, _ f: LookedFile, home: String, cwd: String, canOpen: Bool, before: Date?, history: [(at: Date, line: [String: Any])]) -> [String: Any] {
    let folder = (path as NSString).deletingLastPathComponent
    var d: [String: Any] = ["path": path, "name": (path as NSString).lastPathComponent, "folder": folder == home || folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder,
                            "size": f.size, "sort": fileSort(path)?.rawValue ?? "", "canOpen": canOpen,
                            // How Claude knows it: from its folder on, when it's in there.
                            "from": cwd.count > 1 && path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : path]
    if let line { d["line"] = line }
    if let c = f.changed { d["changed"] = seconds(c) }
    if let before { d["before"] = seconds(before) }
    func changes(_ h: some Sequence<(at: Date, line: [String: Any])>) -> [[String: Any]] { changeParts(path, h) }
    switch f.look {
    case .text(let t, let cut): d["text"] = t; if cut { d["cut"] = true }
    case .picture(let p, let type): d["picture"] = p.base64EncodedString(); d["type"] = type
    case .no(let why):
        d["why"] = why.words
        if why == .gone { d["gone"] = true }
        // What the transcript has instead: the last time it was written as a whole, and what changed after that.
        if why != .folder, why != .notShown, why != .tooBig, let n = history.lastIndex(where: { writtenWhole($0.line, path: path) != nil }) {
            let t = writtenWhole(history[n].line, path: path)!
            d["wrote"] = ["text": t.utf8.count > 1 << 20 ? String(t.prefix(1 << 20)) : t, "at": seconds(history[n].at), "later": changes(history[(n + 1)...])]
        }
    }
    if let before, case .text = f.look { let c = changes(history.filter { $0.at > before }); if !c.isEmpty { d["since"] = c } }
    return d
}

/// When a transcript's line was written.
public func lineDate(_ line: [String: Any]) -> Date? { (line["timestamp"] as? String).flatMap(transcriptDate) }

/// The page's files, the only ones that are served, and their types.
public func messagesPageFile(_ path: String) -> (name: String, type: String)? {
    switch path {
    case "", "/", "/index.html": return ("index.html", "text/html; charset=utf-8")
    case "/style.css": return ("style.css", "text/css; charset=utf-8")
    case "/markdown.js", "/model.js", "/reader.js", "/shelf.js", "/page.js": return (String(path.dropFirst()), "text/javascript; charset=utf-8")
    default: return nil
    }
}

/// Nothing from anywhere else runs, loads or is asked, whatever a message holds.
public let messagesPageHeaders = [
    "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src blob:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "Cache-Control": "no-store", "Cross-Origin-Resource-Policy": "same-origin"
]

/// What a reply from the page is about.
public func replyQuotes(_ v: Any?) -> [ReplyQuote] {
    (v as? [[String: Any]] ?? []).prefix(200).compactMap { d in
        guard let w = d["words"] as? String else { return nil }
        return ReplyQuote(words: w, chosen: d["chosen"] as? Bool ?? false, note: d["note"] as? String ?? "", time: String((d["time"] as? String ?? "").prefix(40)), who: d["who"] as? String,
                          file: (d["file"] as? String).map { String($0.prefix(1000)) }, line: d["line"] as? Int, to: d["to"] as? Int, plan: d["plan"] as? Bool ?? false)
    }
}

/// The answers to a card, or nil when one is missing or isn't there to choose.
public func cardAnswers(_ v: Any?, _ questions: [ChatQuestion]) -> [CardAnswer]? {
    guard let list = v as? [[String: Any]], list.count == questions.count, !list.isEmpty else { return nil }
    var out: [CardAnswer] = []
    for (d, q) in zip(list, questions) {
        let own = cleanAnswer(d["own"] as? String ?? ""), chosen = Set(d["chosen"] as? [Int] ?? []).sorted()
        guard chosen.allSatisfy(q.options.indices.contains) else { return nil }
        if !own.isEmpty { guard chosen.isEmpty, !q.many else { return nil }; out.append(CardAnswer(own: own)) } else {
            guard q.many ? !chosen.isEmpty : chosen.count == 1 else { return nil }
            out.append(CardAnswer(chosen: chosen))
        }
    }
    return out
}
