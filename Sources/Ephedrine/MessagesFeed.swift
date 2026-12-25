import Foundation
import EphedrineCore

// Follows Claude Code's transcripts for the Messages window: finds them, reads
// what was added, and keeps the sessions in memory. The rules are in core
// (Transcript.swift, MessageBoard.swift). Nothing of a message is written to
// disk or to the log. While the window or the page in the browser is open it has
// everything; otherwise only what the menu's count needs, or nothing at all.

let messageStatePath = "\(home)/.claude/ephedrine/messages.json"
private let projectsDir = "\(home)/.claude/projects", plans = "\(home)/.claude/plans"

/// One transcript file and how far it's read.
private final class FollowedFile {
    let path: String
    var parser: TranscriptParser
    var inode: UInt64 = 0, size: UInt64 = 0, changed = Date.distantPast
    let agent: Bool
    private var outputs = false
    init(path: String, agent: Bool) { self.path = path; self.agent = agent; parser = TranscriptParser(agent: agent, outputs: false) }

    /// Reads what's new. A file that shrank or was replaced is read again from its start.
    /// `outputs`: what commands printed is wanted too, for the search.
    func follow(outputs wanted: Bool) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0 else { return false }
        let now = UInt64(st.st_size), id = UInt64(st.st_ino), before = parser.revision
        if id != inode || now < size || (!agent && wanted != outputs) {
            outputs = wanted; inode = id; size = 0
            parser = TranscriptParser(agent: agent, outputs: wanted)
        }
        changed = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
        guard now > size, let f = FileHandle(forReadingAtPath: path) else { return parser.revision != before }
        defer { try? f.close() }
        guard (try? f.seek(toOffset: size)) != nil else { return false }
        while size < now {
            let got: Int = autoreleasepool {
                guard let d = try? f.read(upToCount: 4 << 20), !d.isEmpty else { return 0 }
                parser.feed(d)
                return d.count
            }
            if got == 0 { break }
            size += UInt64(got)
        }
        return parser.revision != before
    }

    /// A plan that waits for a yes is read from its file, see `replan`. Only from Claude Code's own folder for them.
    func readPlan(in folder: String) -> Bool {
        guard !agent, let i = parser.openPlan, let f = i.planFile, let t = planText(f, in: folder) else { return false }
        let before = parser.revision
        parser.replan(i.id, t)
        return parser.revision != before
    }
}

/// nil: it isn't there, isn't in that folder, or is too long to be shown whole.
func planText(_ file: String, in folder: String) -> String? {
    guard (file as NSString).deletingLastPathComponent == folder, file.hasSuffix(".md"), case .text(let t, false) = lookAtFile(file).look else { return nil }
    return t
}

/// Counts up, from several threads.
private final class Counter {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    func add() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n - 1 }
}

/// Everything on its own queue; the API asks from there too.
final class MessagesFeed {
    static let shared = MessagesFeed()
    let queue = DispatchQueue(label: "ephedrine.messages", qos: .userInitiated)

    // Only touched on `queue`.
    private(set) var state: MessageState
    private(set) var revision = 1
    private(set) var loading = true
    private(set) var sessions: [ChatSession] = []     // newest first
    private var hidden: [String: Set<String>] = [:]
    private var files: [String: FollowedFile] = [:]   // by path
    private var agentFacts: [String: (name: String, at: Date)] = [:]
    private var daysWanted = 14
    private(set) var days = 14
    private var lastScan = Date.distantPast
    private var working: Set<String> = [], needs: Set<String> = []
    private var haystacks: [String: (revision: Int, text: [UInt8])] = [:]
    private var saveProblem: String?
    var problem: String? { saveProblem }
    private var lastTick = Date()
    private var page = PageUse()
    private var outputs = false                       // what commands printed is in memory too
    private let run = String(UInt32.random(in: 0...UInt32.max), radix: 36)
    /// What a page compares to see whether anything changed, over a restart of the app too.
    var stamp: String { "\(run).\(revision)" }

    init() {
        if let d = fm.contents(atPath: messageStatePath), let s = try? JSONDecoder().decode(MessageState.self, from: d) { state = s; return }
        state = MessageState(firstOpened: Date())
        if fm.fileExists(atPath: messageStatePath) {   // not ours any more: keep it, start anew
            logLine("messages: what was done and later can't be read, kept as messages-unreadable.json")
            try? fm.removeItem(atPath: messageStatePath.replacingOccurrences(of: ".json", with: "-unreadable.json"))
            try? fm.moveItem(atPath: messageStatePath, toPath: messageStatePath.replacingOccurrences(of: ".json", with: "-unreadable.json"))
        }
        _ = save()   // what's older than now counts as done from here on, also after a restart
    }

    func look(back d: Int) { queue.async { [self] in if d != daysWanted { daysWanted = d; days = d; lastScan = .distantPast } } }

    /// What the app knows of the sessions that work or wait right now.
    func sessionsNow(working w: Set<String>, needs n: Set<String>) {
        queue.async { [self] in
            guard w != working || n != needs else { return }
            working = w; needs = n; rebuild()
        }
    }

    /// Looks for new messages, at most once a second. On `queue`.
    func refresh() {
        let now = Date()
        // Later comes back, and "seen" becomes done, by the clock alone.
        if now.timeIntervalSince(lastTick) > 60 || state.later.values.contains(where: { $0 > lastTick && $0 <= now }) { lastTick = now; revision += 1 }
        guard now.timeIntervalSince(lastScan) > 1 else { return }
        var changed = false
        let found = transcripts()
        for gone in Set(files.keys).subtracting(found.map(\.path)) { files[gone] = nil; changed = true }
        // Newest first, so the window has what matters at once; four files at a time.
        var from = 0
        while from < found.count {
            let batch = found[from..<min(from + 48, found.count)].map { t in files[t.path] ?? FollowedFile(path: t.path, agent: t.agent) }
            for f in batch { files[f.path] = f }
            let next = Counter(), any = Counter()
            DispatchQueue.concurrentPerform(iterations: min(outputs ? 4 : 2, batch.count)) { _ in
                while case let n = next.add(), n < batch.count { if batch[n].follow(outputs: outputs) { _ = any.add() } }
            }
            if any.value > 0 { changed = true }
            from += batch.count
            if loading { rebuild() }
        }
        if loading { loading = false; changed = true }
        for f in files.values where f.readPlan(in: plans) { changed = true }
        if changed { rebuild() }
        lastScan = Date()
    }

    /// A page asked for something. While you're at it, everything is needed.
    func use(idle: Double? = nil) {
        let now = Date()
        page.ask(idle: idle, now: now)
        if !outputs, page.inUse(now) { outputs = true; lastScan = .distantPast }
    }

    /// Now and then, with no page open: `follow` keeps the menu's count right and finds commands for you, otherwise everything is let go.
    func rest(follow: Bool) -> (line: String?, handed: [CommandNotices.Handed], working: Set<String>, seen: Date) {
        let now = Date(), open = page.isOpen(now)
        if outputs, !page.inUse(now) { outputs = false; haystacks = [:]; if !open { days = daysWanted } }
        guard follow || outputs || open else {
            if !files.isEmpty { files = [:]; sessions = []; hidden = [:]; agentFacts = [:]; loading = true; lastScan = .distantPast; revision += 1 }
            return (nil, [], [], page.used)
        }
        refresh()
        var waiting = 0, new = 0, handed: [CommandNotices.Handed] = []
        for s in sessions { for r in rows(s) {
            if r.shelf == .waiting { waiting += 1 } else if r.isNew { new += 1 }
            if r.isCommand || r.isStopped { handed.append((r, s.name)) }
        } }
        return (messagesSummary(waiting: waiting, new: new), handed, working, page.used)
    }

    func showOlder() { days = min(days * 2, 365); lastScan = .distantPast; refresh() }

    // ── The files ──

    private func transcripts() -> [(path: String, agent: Bool, at: Date)] {
        let from = Date().addingTimeInterval(-Double(days) * 86400)
        var out: [(path: String, agent: Bool, at: Date)] = []
        func at(_ p: String) -> Date? {
            var st = stat()
            guard lstat(p, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }   // never through a link
            return Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec))
        }
        func names(_ dir: String) -> [String] { (try? fm.contentsOfDirectory(atPath: dir)) ?? [] }
        for folder in names(projectsDir) {
            let dir = "\(projectsDir)/\(folder)"
            for n in names(dir) where n.hasSuffix(".jsonl") {
                let sid = String(n.dropLast(6)), path = "\(dir)/\(n)"
                guard UUID(uuidString: sid) != nil, let t = at(path), t > from else { continue }
                out.append((path, false, t))
                let sub = "\(dir)/\(sid)/subagents"
                var places = [sub]
                places += names("\(sub)/workflows").map { "\(sub)/workflows/\($0)" }
                for p in places { for a in names(p) where a.hasPrefix("agent-") && a.hasSuffix(".jsonl") {
                    if let t = at("\(p)/\(a)"), t > from { out.append(("\(p)/\(a)", true, t)) }
                } }
            }
        }
        return out.sorted { $0.at > $1.at }
    }

    /// What Claude Code notes beside a subagent's transcript.
    private func agentName(_ path: String) -> String {
        if let f = agentFacts[path], Date().timeIntervalSince(f.at) < 60 { return f.name }
        let d = fm.contents(atPath: String(path.dropLast(6)) + ".meta.json").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let name = (d["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? d["agentType"] as? String ?? "subagent"
        agentFacts[path] = (name, Date())
        return name
    }

    private func rebuild() {
        var by: [String: ChatSession] = [:], agents: [String: [ChatAgent]] = [:]
        for f in files.values {
            let parts = f.path.split(separator: "/").map(String.init)
            if f.agent {
                guard let i = parts.lastIndex(of: "subagents"), i > 0 else { continue }
                var a = ChatAgent(id: String(parts.last!.dropFirst(6).dropLast(6)), name: agentName(f.path))
                a.workflow = parts.contains("workflows"); a.items = f.parser.items
                a.working = Date().timeIntervalSince(f.changed) < 90 && !a.items.contains { $0.kind == .report } && working.contains(parts[i - 1])
                agents[parts[i - 1], default: []].append(a)
            } else {
                let sid = String(parts.last!.dropLast(6)), folder = f.parser.cwd.map { ($0 as NSString).lastPathComponent } ?? ""
                var s = ChatSession(id: sid, name: f.parser.title ?? (folder.isEmpty ? "Session \(shortSessionID(sid))" : folder), folder: folder)
                s.items = f.parser.items; s.unreadable = f.parser.unreadable; s.path = f.parser.cwd ?? ""
                s.working = working.contains(sid); s.needsYou = needs.contains(sid)
                by[sid] = s
            }
        }
        for (sid, a) in agents { by[sid]?.agents = a.sorted { ($0.items.first?.at ?? .distantPast, $0.id) < ($1.items.first?.at ?? .distantPast, $1.id) } }
        let list = by.values.filter { !$0.items.isEmpty || $0.unreadable > 0 }.sorted { ($0.lastAt, $0.id) > ($1.lastAt, $1.id) }
        hidden = repeatedMessages(list)
        sessions = list.filter { s in s.items.contains { !(hidden[s.id]?.contains($0.id) ?? false) } || s.unreadable > 0 }
        revision += 1
    }

    // ── What the API asks for (on `queue`) ──

    /// The plan as you read it, if it still waits and is still that one.
    func plan(_ id: String, session: String, mark: String) -> Result<ChatItem, CantType> {
        refresh()
        guard let i = self.session(session)?.items.first(where: { $0.id == id && $0.kind == .plan }), !i.settled else { return .failure(CantType("That plan is decided already.")) }
        guard let f = i.planFile, let t = planText(f, in: plans) else { return .failure(CantType("The plan's file can't be read. Decide in the session.")) }
        return planMark(t) == mark ? .success(i) : .failure(CantType("The plan has changed since. Read it again."))
    }
    func isDecided(_ id: String, session: String) -> Bool { lastScan = .distantPast; refresh(); return self.session(session)?.items.first { $0.id == id }?.settled ?? false }

    func rows(_ s: ChatSession) -> [MessageRow] { messageRows(s, state: state, hidden: hidden[s.id] ?? [], now: Date()) }
    func session(_ id: String) -> ChatSession? { sessions.first { $0.id == id } }

    /// The newest `limit` messages that have every word.
    func search(_ q: String, in only: String?, limit: Int = 120) -> (rows: [MessageRow], more: Bool) {
        guard let matches = messageMatches(q) else { return ([], false) }
        var found: [MessageRow] = []
        for s in sessions where only == nil || s.id == only {
            for r in rows(s) {
                let key = r.item.id, old = haystacks[key]
                let stamp = r.item.output?.utf8.count ?? r.item.files.count
                let text = old?.revision == stamp ? old!.text : searchable(r, session: s.name)
                if old?.revision != stamp { haystacks[key] = (stamp, text) }
                if matches(text) { found.append(r) }
            }
        }
        found.sort { $0.item.at > $1.item.at }
        return (Array(found.prefix(limit)), found.count > limit)
    }

    /// One command Claude ran, whole.
    func step(session: String, id: String) -> [String: Any]? {
        guard let i = self.session(session)?.items.first(where: { $0.id == id }), i.kind == .ran else { return nil }
        let call = wholeLine(session: session, agent: nil, at: i.call)
        let result = i.line == i.call ? nil : wholeLine(session: session, agent: nil, at: i.line)
        let use = ((result?["message"] as? [String: Any])?["content"] as? [[String: Any]])?.first { $0["type"] as? String == "tool_result" }?["tool_use_id"] as? String
        return runJSON(call: call, use: use, result: result)
    }

    func transcript(_ session: String) -> String? { files.values.first { !$0.agent && $0.path.hasSuffix("/\(session).jsonl") }?.path }

    /// The whole line of the transcript a command's output or a file's change came from.
    func wholeLine(session: String, agent: String?, at offset: UInt64) -> [String: Any]? {
        guard let f = files.values.first(where: { f in
            agent.map { f.agent && f.path.hasSuffix("/agent-\($0).jsonl") && f.path.contains("/\(session)/") } ?? (!f.agent && f.path.hasSuffix("/\(session).jsonl"))
        }), offset < f.size, let h = FileHandle(forReadingAtPath: f.path) else { return nil }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: offset)) != nil else { return nil }
        var line = Data()
        while line.count < 64 << 20, let d = try? h.read(upToCount: 1 << 20), !d.isEmpty {
            if let nl = d.firstIndex(of: 0x0A) { line.append(d[..<nl]); break }
            line.append(d)
        }
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    /// The files a message names, by the rules in NamedFiles.swift. `touched`: from `touchedFiles`.
    func named(_ i: ChatItem, in s: ChatSession, touched: [String]) -> [NamedFile] {
        switch i.kind {
        case .answer, .note, .report, .error, .recap, .plan: return namedFiles(i.text, cwd: s.path, home: home, touched: touched)
        default: return []
        }
    }

    /// The file the page asks for: number `n` of those a message names, or of those it changed. Never a path from the page.
    func file(session: String, message: String, changed: Bool, n: Int) -> NamedFile? {
        guard let s = self.session(session), let i = s.items.first(where: { $0.id == message }) ?? s.agents.lazy.flatMap(\.items).first(where: { $0.id == message }) else { return nil }
        let all = changed ? i.files.map { NamedFile(shown: $0.path, path: $0.path) } : named(i, in: s, touched: touchedFiles(s))
        return all.indices.contains(n) ? all[n] : nil
    }

    /// A session's documents, pictures, links and changes.
    func shelf(_ id: String) -> SessionShelf? {
        guard let s = session(id) else { return nil }
        let touched = touchedFiles(s)
        return sessionShelf(s, hidden: hidden[id] ?? []) { self.named($0, in: s, touched: touched) }
    }

    /// The lines of a session's transcripts that changed a file, the oldest first; the newest 100 of them.
    func history(_ path: String, session: String) -> [(at: Date, line: [String: Any])] {
        guard let s = self.session(session) else { return [] }
        var at: [(at: Date, agent: String?, line: UInt64)] = []
        for (agent, items) in [(nil, s.items)] + s.agents.map({ ($0.id, $0.items) }) as [(String?, [ChatItem])] {
            for i in items { for f in i.files where f.path == path { at += f.lines.map { (i.at, agent, $0) } } }
        }
        return at.sorted { ($0.at, $0.line) < ($1.at, $1.line) }.suffix(100).compactMap { c in wholeLine(session: session, agent: c.agent, at: c.line).map { (lineDate($0) ?? c.at, $0) } }.sorted { $0.0 < $1.0 }
    }

    // ── What you did ──

    /// Changes the state and saves it. nil when it's saved, else why not.
    func change(_ what: (inout MessageState) -> Void) -> String? {
        let before = state
        what(&state)
        guard state != before else { return saveProblem }
        state.tidy(now: Date())
        revision += 1
        return save()
    }

    /// Ephedrine typed "continue" somewhere by itself: that's no answer of yours to what's in the chat.
    func typedContinue(_ at: Date = Date()) {
        queue.async { [self] in
            // What counts as old news is settled when you first open the window, so that isn't saved before.
            if fm.fileExists(atPath: messageStatePath) { _ = change { $0.typedContinue(at) } } else { state.typedContinue(at); revision += 1 }
        }
    }

    private func save() -> String? {
        do {
            let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
            let url = URL(fileURLWithPath: messageStatePath)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try e.encode(state).write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: messageStatePath)
            saveProblem = nil
        } catch {
            let why = "Couldn't save what's done, later and seen: \(error.localizedDescription)"
            if why != saveProblem { logLine("messages: \(why)") }
            saveProblem = why
        }
        return saveProblem
    }
}
