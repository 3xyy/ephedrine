import Foundation

// Claude Code's transcripts (~/.claude/projects/<folder>/<session>.jsonl and
// <session>/subagents/**/agent-*.jsonl), read for the Messages window. One JSON
// object a line, written while Claude works. The format isn't documented:
// whatever isn't understood is skipped, and a line that can't be read is counted.

public enum ChatKind: String, Sendable, CaseIterable {
    case you        // what you typed
    case answer     // the last thing said in a turn
    case note       // said on the way
    case question, plan
    case report     // a subagent's
    case ran        // a shell command and what it printed
    case edited     // the files changed in one turn
    case error      // the API gave up
    case stopped    // you pressed Esc
    case recap      // Claude Code's own summary of what happened while you were away
}

public struct ChatQuestion: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public let label: String, why: String
        public init(label: String, why: String) { self.label = label; self.why = why }
    }
    public let text: String, header: String, many: Bool, options: [Option]
    public var answer: String?
    public init(text: String, header: String = "", many: Bool = false, options: [Option] = [], answer: String? = nil) {
        self.text = text; self.header = header; self.many = many; self.options = options; self.answer = answer
    }
}

public struct FileChange: Equatable, Sendable {
    public var path: String, added: Int, removed: Int
    public var created = false, deleted = false
    public var lines: [UInt64]   // where in the transcript the changes themselves are
    public var at: Date?         // the last of them: the message has one time for all of its files
}

public struct ChatItem: Equatable, Sendable, Identifiable {
    public let id: String
    public var at: Date
    public var kind: ChatKind
    public var text: String
    public var turn: Int
    public var code: String?            // ran: the command (text is Claude's own description of it)
    public var output: String?
    public var outputCut = false        // there's more of it in the transcript, at `line`
    public var failed = false
    public var background = false
    public var questions: [ChatQuestion] = []
    public var settled = false          // a question answered, a plan decided
    public var limit = false            // an error: it's the usage limit
    public var planFile: String?        // where Claude Code keeps the plan
    public var planMark: String?        // set once the text is from that file, see `replan`
    public var files: [FileChange] = []
    public var pictures = 0
    public var line: UInt64 = 0         // where its result is in the transcript, or itself while there's none
    public var call: UInt64 = 0         // where it is itself

    public init(id: String, at: Date, kind: ChatKind, text: String, turn: Int = 0) {
        self.id = id; self.at = at; self.kind = kind; self.text = text; self.turn = turn
    }
}

/// "2026-12-23T22:10:05.123Z"
func transcriptDate(_ s: String) -> Date? {
    let u = Array(s.utf8)
    guard u.count >= 20, u.last == 0x5A, u[4] == 0x2D, u[10] == 0x54 else { return nil }
    func n(_ a: Int, _ b: Int) -> Int? {
        var v = 0
        for c in u[a..<b] { guard c >= 48, c <= 57 else { return nil }; v = v * 10 + Int(c - 48) }
        return v
    }
    guard let y = n(0, 4), let mo = n(5, 7), let d = n(8, 10), let h = n(11, 13), let mi = n(14, 16), let sec = n(17, 19) else { return nil }
    var t = tm(); t.tm_year = Int32(y - 1900); t.tm_mon = Int32(mo - 1); t.tm_mday = Int32(d); t.tm_hour = Int32(h); t.tm_min = Int32(mi); t.tm_sec = Int32(sec)
    var ms = 0.0
    if u[19] == 0x2E, u.count > 21, let f = n(20, u.count - 1) { ms = Double(f) / pow(10, Double(u.count - 21)) }
    return Date(timeIntervalSince1970: Double(timegm(&t)) + ms)
}

/// The start and the end of a long text, in bytes. Never through the middle of a character's bytes.
func cutOutput(_ s: String, head: Int = 1500, tail: Int = 2500) -> (text: String, cut: Bool) {
    var s = s
    s.makeContiguousUTF8()   // one from JSON is an NSString underneath, and slow to walk
    let u = s.utf8
    guard u.count > head + tail else { return (s, false) }
    // Swift moves an index inside a character's bytes back to its start.
    return (s[..<u.index(u.startIndex, offsetBy: head)] + "\n…\n" + s[u.index(u.endIndex, offsetBy: -tail)...], true)
}

/// Where Claude Code keeps its plans: ~/.claude/plans. A project's own folder of that name is the project's.
public func isPlanFile(_ path: String) -> Bool {
    let c = path.components(separatedBy: "/")
    return c.count == 6 && c[1] == "Users" && c[3] == ".claude" && c[4] == "plans"
}

public struct TranscriptParser: Sendable {
    public private(set) var items: [ChatItem] = []
    public private(set) var title: String?
    public private(set) var cwd: String?
    public private(set) var unreadable = 0
    /// Everything before this has been read (a line still being written has not).
    public private(set) var offset: UInt64 = 0
    /// Goes up with every change to `items` or `title`.
    public private(set) var revision = 0

    private let agent: Bool, outputs: Bool
    private var carry = Data()
    private var ownTitle = false
    private var turn = 0
    private var ids: Set<String> = []
    private var open: [String: Int] = [:]      // tool_use id -> its item
    private var edits: [String: Bool] = [:]    // Write and Edit calls whose result is still to come
    private var message = "", planEdits: [(path: String, old: String, new: String, all: Bool)] = []   // Markdown files changed in the message that's being read
    private var editItem: Int?                 // this turn's list of changed files
    private var handedBack = false

    /// `agent`: a subagent's transcript, where what counts is its report. `outputs`: false keeps no output and
    /// only the start of a command. They're most of the memory, and only the search needs them there.
    public init(agent: Bool = false, outputs: Bool = true) { self.agent = agent; self.outputs = outputs }

    /// What was added to the file since last time, in any portions.
    public mutating func feed(_ data: Data) {
        var buf = carry; buf.append(data); carry = Data()
        var start = buf.startIndex
        func newline() -> Int? {
            buf.withUnsafeBytes { p in
                let from = start - buf.startIndex
                guard from < p.count, let at = memchr(p.baseAddress! + from, 0x0A, p.count - from) else { return nil }
                return buf.startIndex + (at - UnsafeMutableRawPointer(mutating: p.baseAddress!))
            }
        }
        while let nl = newline() {
            line(buf[start..<nl])
            offset += UInt64(nl - start + 1)
            start = nl + 1
        }
        carry = Data(buf[start...])
    }

    private static let worth = ["\"assistant\"", "\"user\"", "\"queued_command\"", "\"ai-title\"", "\"custom-title\"", "\"away_summary\""].map { Array($0.utf8) }
    private static let result = Array("\"tool_use_id\":\"".utf8)
    private static let resultOnly = Array("\"toolUseResult\":".utf8)   // without it the line can hold your words too

    private mutating func line(_ l: Data) {
        guard l.contains(where: { $0 != 0x20 && $0 != 0x0D && $0 != 0x09 }) else { return }
        // Most lines aren't messages, and results can be megabytes: look before parsing.
        let (skip, whole) = l.withUnsafeBytes { raw -> (Bool, Bool) in
            func find(_ n: [UInt8]) -> Int? {
                guard let base = raw.baseAddress, let at = memmem(base, raw.count, n, n.count) else { return nil }
                return UnsafeRawPointer(at) - base
            }
            let whole = raw.first == 0x7B && raw.last(where: { $0 != 0x20 && $0 != 0x0D }) == 0x7D
            guard whole else { return (false, false) }
            guard Self.worth.contains(where: { find($0) != nil }) else { return (true, true) }
            guard let at = find(Self.result), find(Self.resultOnly) != nil else { return (false, true) }
            let id = raw[(at + Self.result.count)...].prefix { $0 != 0x22 }.prefix(200)
            let known = String(decoding: id, as: UTF8.self)
            return (open[known] == nil && edits[known] == nil, true)
        }
        if skip { return }
        guard whole, let e = (try? JSONSerialization.jsonObject(with: l)) as? [String: Any] else { unreadable += 1; revision += 1; return }
        entry(e)
    }

    private mutating func entry(_ e: [String: Any]) {
        if let c = e["cwd"] as? String, c != cwd, cwd == nil { cwd = c }
        let at = (e["timestamp"] as? String).flatMap(transcriptDate) ?? items.last?.at ?? Date(timeIntervalSince1970: 0)
        let id = e["uuid"] as? String ?? "\(offset)"
        switch e["type"] as? String {
        case "assistant": assistant(e, id: id, at: at)
        case "user": user(e, id: id, at: at)
        case "attachment":
            guard let a = e["attachment"] as? [String: Any], a["type"] as? String == "queued_command", a["commandMode"] as? String == "prompt", a["isMeta"] as? Bool != true,
                  (a["origin"] as? [String: Any])?["kind"] as? String == "human" else { return }
            typed(a["prompt"], id: a["source_uuid"] as? String ?? id, at: at)
        case "system":
            if e["subtype"] as? String == "away_summary", let t = e["content"] as? String { add(ChatItem(id: id, at: at, kind: .recap, text: t)) }
        case "ai-title":
            if !ownTitle, let t = e["aiTitle"] as? String, !t.isEmpty, t != title { title = t; revision += 1 }
        case "custom-title":
            if let t = e["customTitle"] as? String, !t.isEmpty { title = t; ownTitle = true; revision += 1 }
        default: break
        }
    }

    private mutating func add(_ item: ChatItem) {
        guard ids.insert(item.id).inserted else { return }
        var i = item; i.turn = turn; i.line = offset; i.call = offset
        items.append(i); revision += 1
    }

    // ── Claude ──

    private mutating func assistant(_ e: [String: Any], id: String, at: Date) {
        guard let m = e["message"] as? [String: Any], let blocks = m["content"] as? [[String: Any]] else { return }
        if let id = m["id"] as? String, id != message { message = id; planEdits = [] }
        let failed = e["isApiErrorMessage"] as? Bool == true, last = m["stop_reason"] as? String == "end_turn"
        for (n, b) in blocks.enumerated() {
            let bid = n == 0 ? id : "\(id)#\(n)"
            switch b["type"] as? String {
            case "text":
                guard let t = b["text"] as? String, !t.allSatisfy(\.isWhitespace) else { continue }
                var i = ChatItem(id: bid, at: at, kind: failed ? .error : !last ? .note : !agent ? .answer : handedBack ? .note : .report, text: t)
                i.limit = failed && isLimitError(e, t)
                add(i)
            // What Claude says between its steps can be kept as a short summary in here. The chat shows it, so it belongs here too; real thinking doesn't.
            case "thinking":
                guard !agent, e["thinkingDisplay"] as? String == "updates", let t = (b["thinking"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
                add(ChatItem(id: bid, at: at, kind: .note, text: t))
            case "tool_use":
                guard let name = b["name"] as? String, let use = b["id"] as? String else { continue }
                tool(name, use, b["input"] as? [String: Any] ?? [:], id: bid, at: at)
            default: break
            }
        }
    }

    private mutating func tool(_ name: String, _ use: String, _ input: [String: Any], id: String, at: Date) {
        var item: ChatItem
        switch name {
        case "Bash":
            guard let c = input["command"] as? String else { return }
            item = ChatItem(id: id, at: at, kind: .ran, text: input["description"] as? String ?? "")
            // A subagent's own steps aren't shown, and they were two thirds of the memory: only what it's on.
            if agent { if item.text.isEmpty { item.text = String(c.prefix(80)) } } else { item.code = outputs ? c : String(c.prefix(301)) }
        case "AskUserQuestion":
            item = ChatItem(id: id, at: at, kind: .question, text: "")
            item.questions = (input["questions"] as? [[String: Any]] ?? []).map { q in
                ChatQuestion(text: q["question"] as? String ?? "", header: q["header"] as? String ?? "", many: q["multiSelect"] as? Bool ?? false,
                             options: (q["options"] as? [[String: Any]] ?? []).map { .init(label: $0["label"] as? String ?? "", why: $0["description"] as? String ?? "") })
            }
        case "ExitPlanMode":
            item = ChatItem(id: id, at: at, kind: .plan, text: input["plan"] as? String ?? "")
            item.planFile = input["planFilePath"] as? String
            // Changed and handed in within one message, the plan is in here as it was before that.
            for e in planEdits where e.path == item.planFile {
                if e.old.isEmpty { item.text = e.new } else if let r = item.text.range(of: e.old) { item.text = e.all ? item.text.replacingOccurrences(of: e.old, with: e.new) : item.text.replacingCharacters(in: r, with: e.new) }
            }
        case "SubagentHandback":
            guard agent, let t = input["message"] as? String, !t.isEmpty else { return }
            handedBack = true
            item = ChatItem(id: id, at: at, kind: .report, text: t)
            // Its closing words are often the report once more.
            for n in items.indices where items[n].kind == .report && !items[n].id.isEmpty && items[n].text == t { items[n].kind = .note }
        case "Write", "Edit", "NotebookEdit":
            edits[use] = true
            if name != "NotebookEdit", let p = input["file_path"] as? String, p.hasSuffix(".md"), let new = (input["content"] ?? input["new_string"]) as? String {
                planEdits.append((p, input["old_string"] as? String ?? "", new, input["replace_all"] as? Bool ?? false))
            }
            return
        default: return
        }
        add(item)
        if items.last?.id == id { open[use] = items.count - 1 }
    }

    /// The plan that waits for a yes.
    public var openPlan: ChatItem? {
        let plans: [ChatItem] = open.values.compactMap { n in items.indices.contains(n) && items[n].kind == .plan && !items[n].settled ? items[n] : nil }
        return plans.max { $0.at < $1.at }
    }
    /// Its text as the file has it now: the dialog shows that one, and you can change it in your editor.
    public mutating func replan(_ id: String, _ text: String) {
        guard let n = items.lastIndex(where: { $0.id == id && $0.kind == .plan && !$0.settled }) else { return }
        let mark = planMark(text)
        guard items[n].planMark != mark else { return }
        items[n].text = text; items[n].planMark = mark; revision += 1
    }

    // ── You, and what the tools gave back ──

    private mutating func user(_ e: [String: Any], id: String, at: Date) {
        guard let m = e["message"] as? [String: Any] else { return }
        if let blocks = m["content"] as? [[String: Any]] {
            for b in blocks where b["type"] as? String == "tool_result" { result(b, e["toolUseResult"], at: at) }
        }
        guard e["isMeta"] as? Bool != true, e["isCompactSummary"] as? Bool != true, e["toolUseResult"] == nil else { return }
        if let k = (e["origin"] as? [String: Any])?["kind"] as? String, k != "human" { return }
        typed(m["content"], id: id, at: at)
    }

    /// Text that starts like this was put there by Claude Code or another program.
    private static let notTyped = ["<task-notification", "<system-reminder", "<agent-message", "<local-command-", "<command-message", "<bash-stdout", "<bash-stderr",
                                   "<artifact-content", "<user-memory", "<ide_"]

    private mutating func typed(_ content: Any?, id: String, at: Date) {
        var text = "", pictures = 0
        if let s = content as? String { text = s } else if let blocks = content as? [[String: Any]] {
            text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            pictures = blocks.filter { $0["type"] as? String == "image" }.count
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<bash-stdout>"), let n = items.lastIndex(where: { $0.kind == .you && $0.code != nil }), !items[n].settled {
            func inside(_ tag: String) -> String { text.range(of: "<\(tag)>").flatMap { a in text.range(of: "</\(tag)>", options: .backwards, range: a.upperBound..<text.endIndex).map { String(text[a.upperBound..<$0.lowerBound]) } } ?? "" }
            // What it printed is escaped there, the command isn't.
            let out = [inside("bash-stdout"), inside("bash-stderr")].filter { !$0.isEmpty }.joined(separator: "\n").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
            items[n].settled = true; revision += 1
            if !agent, outputs { (items[n].output, items[n].outputCut) = { ($0.text, $0.cut) }(cutOutput(out)) }
            return
        }
        guard !text.isEmpty || pictures > 0, !Self.notTyped.contains(where: { text.hasPrefix($0) }) else { return }
        if text.hasPrefix("[Request interrupted by user") { add(ChatItem(id: id, at: at, kind: .stopped, text: "")); return }
        func inside(_ tag: String) -> String? {
            guard let a = text.range(of: "<\(tag)>"), let b = text.range(of: "</\(tag)>", range: a.upperBound..<text.endIndex) else { return nil }
            return String(text[a.upperBound..<b.lowerBound])
        }
        if text.hasPrefix("<command-name>"), let c = inside("command-name") { text = [c, inside("command-args") ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
        guard !ids.contains(id) else { return }
        // Your own "!": the next line has what it printed.
        if text.hasPrefix("<bash-input>"), let c = inside("bash-input") {
            turn += 1; editItem = nil
            var i = ChatItem(id: id, at: at, kind: .you, text: "! " + c); i.code = c.trimmingCharacters(in: .whitespacesAndNewlines)
            add(i)
            return
        }
        turn += 1; editItem = nil
        var i = ChatItem(id: id, at: at, kind: .you, text: text); i.pictures = pictures
        add(i)
    }

    private mutating func result(_ b: [String: Any], _ r: Any?, at: Date) {
        guard let use = b["tool_use_id"] as? String else { return }
        let bad = b["is_error"] as? Bool == true, d = r as? [String: Any]
        if edits.removeValue(forKey: use) != nil {
            guard !bad, let d, let path = d["filePath"] as? String else { return }
            let new = d["type"] as? String == "create"
            changed(path, hunks: d["structuredPatch"], created: new, deleted: false, whole: new ? d["content"] as? String : nil, at: at)
            return
        }
        guard let n = open.removeValue(forKey: use), items.indices.contains(n) else { return }
        switch items[n].kind {
        case .question:
            let answers = d?["answers"] as? [String: Any] ?? [:]
            for q in items[n].questions.indices {
                switch answers[items[n].questions[q].text] {
                case let s as String: items[n].questions[q].answer = s
                case let l as [String]: items[n].questions[q].answer = l.joined(separator: ", ")
                default: break
                }
            }
            items[n].settled = true
        case .plan:
            items[n].settled = true; items[n].failed = bad; items[n].planMark = nil
            if let t = d?["plan"] as? String, !t.isEmpty { items[n].text = t }   // as it was approved
        case .ran:
            var out = [d?["stdout"], d?["stderr"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: "\n")
            if d == nil { out = (r as? String) ?? (b["content"] as? String) ?? "" }
            if !agent, outputs { (items[n].output, items[n].outputCut) = { ($0.text, $0.cut) }(cutOutput(out)) }
            items[n].failed = bad || d?["hiddenRunFailure"] as? Bool == true
            items[n].background = d?["backgroundTaskId"] != nil
            items[n].line = offset
            for f in (d?["bashEditDiff"] as? [String: Any])?["files"] as? [[String: Any]] ?? [] {
                guard let path = f["filePath"] as? String else { continue }
                changed(path, hunks: f["hunks"], created: f["created"] as? Bool == true, deleted: f["deleted"] as? Bool == true, whole: nil, at: at)
            }
        default: break
        }
        revision += 1
    }

    private mutating func changed(_ path: String, hunks: Any?, created: Bool, deleted: Bool, whole: String?, at: Date) {
        guard !isPlanFile(path) else { return }   // it has a card of its own, and isn't part of the work
        let lines = (hunks as? [[String: Any]] ?? []).flatMap { $0["lines"] as? [String] ?? [] }
        var plus = lines.filter { $0.hasPrefix("+") }.count
        let minus = lines.filter { $0.hasPrefix("-") }.count
        if lines.isEmpty, let whole, !whole.isEmpty { plus = fileLines(whole).count }
        if editItem == nil {
            add(ChatItem(id: "files-\(items.last(where: { $0.kind == .you })?.id ?? "start")", at: at, kind: .edited, text: ""))
            guard items.last?.kind == .edited else { return }
            editItem = items.count - 1
        }
        guard let n = editItem else { return }
        items[n].at = at
        if let f = items[n].files.firstIndex(where: { $0.path == path }) {
            items[n].files[f].added += plus; items[n].files[f].removed += minus
            items[n].files[f].created = items[n].files[f].created || created
            items[n].files[f].deleted = deleted
            items[n].files[f].lines.append(offset); items[n].files[f].at = at
        } else {
            items[n].files.append(FileChange(path: path, added: plus, removed: minus, created: created, deleted: deleted, lines: [offset], at: at))
        }
        revision += 1
    }
}
