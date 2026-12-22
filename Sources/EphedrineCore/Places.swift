import Foundation

// The menu's Sessions list, and going to one: where each agent session runs,
// as its hook noted it in ~/.claude/ephedrine/places/<session> (hook.sh and the
// OpenCode plugin write them). Any program can write those files, so every
// value is checked before it goes near a script or a command.

public struct SessionPlace: Equatable, Sendable {
    public var cwd: String?
    public var pid: Int32?              // the agent's process
    public var tty: String?             // "/dev/ttys003"
    public var app: String?             // bundle id of the app it was started in
    public var tmuxPane: String?        // "%3"
    public var tmuxSocket: String?
    public var cmuxSurface: String?
    public var job: String?             // a Claude Code background session's id: it's in no window of its own
    public init() {}

    /// From the environment of a process in the window, for one that left no note.
    public init(env: [String: String], pid: Int32, tty: String?) {
        let facts = [("tty", tty), ("app", env["__CFBundleIdentifier"]), ("tmux", env["TMUX_PANE"]),
                     ("tmux_socket", env["TMUX"].map { String($0.prefix { $0 != "," }) }), ("cmux", env["CMUX_SURFACE_ID"])]
        self = parsePlace(facts.compactMap { k, v in v.flatMap { $0.unicodeScalars.contains(where: breaksLine) ? nil : "\(k)=\($0)\n" } }.joined())
        self.pid = pid
    }

    /// The folder's own name.
    public var folder: String? {
        guard let n = cwd.map({ ($0 as NSString).lastPathComponent }), !n.isEmpty, n != "/" else { return nil }
        return n
    }
}

func breaksLine(_ u: Unicode.Scalar) -> Bool {
    u.value < 0x20 || (0x7F...0x9F).contains(u.value) || u.value == 0x2028 || u.value == 0x2029
}

private func matches(_ s: String, _ pattern: String) -> Bool {
    s.range(of: "^(?:" + pattern + ")$", options: .regularExpression) != nil
}

public func validTTY(_ s: String) -> Bool { matches(s, "/dev/tty[a-z]?[0-9]{1,5}") }

/// Lines end with "\n" and nothing else: a folder can be named with one of
/// Unicode's other line breaks (U+2028), and a cloned repository's folder isn't
/// named by you, so what follows one must not read as another fact.
public func parsePlace(_ text: String) -> SessionPlace {
    var p = SessionPlace()
    for line in text.unicodeScalars.split(separator: "\n").map({ String(String.UnicodeScalarView($0)) }) {
        guard let eq = line.firstIndex(of: "="), !line.unicodeScalars.contains(where: breaksLine) else { continue }
        let v = String(line[line.index(after: eq)...])
        switch line[..<eq] {
        case "cwd": if v.hasPrefix("/"), v.count <= 1024 { p.cwd = v }
        case "pid": if let n = Int32(v), n > 1 { p.pid = n }
        case "tty": if validTTY(v) { p.tty = v }
        case "app": if matches(v, "[A-Za-z0-9][A-Za-z0-9._-]{0,199}") { p.app = v }
        case "tmux": if matches(v, "%[0-9]{1,9}") { p.tmuxPane = v }
        case "tmux_socket": if v.hasPrefix("/"), v.count <= 256 { p.tmuxSocket = v }
        case "cmux": if UUID(uuidString: v) != nil { p.cmuxSurface = v }
        case "job": if !v.isEmpty { p.job = v }   // whatever it is, it means no window; checked before it goes in a command
        default: break
        }
    }
    return p
}

/// What Claude Code notes about one of its processes in ~/.claude/sessions/<pid>.json.
/// Not documented, so anything missing just means it isn't known.
public struct ClaudeProcess: Equatable, Sendable {
    public let pid: Int32, session: String
    public let background: Bool
    public let job: String?         // a background session's short id, what `claude attach` takes
    public let showing: String?     // the background session on this process's screen instead of its own
    public let name: String?        // `claude attach` takes a part of it too
    public let started: Date?
}

public func parseClaudeProcess(_ data: Data) -> ClaudeProcess? {
    guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let pid = (d["pid"] as? NSNumber)?.int32Value, pid > 1, let sid = d["sessionId"] as? String else { return nil }
    func job(_ k: String) -> String? { (d[k] as? String).flatMap { validJob($0) ? $0 : nil } }
    return ClaudeProcess(pid: pid, session: sid, background: d["kind"] as? String == "bg", job: job("jobId"), showing: job("parkedJobId"),
                         name: (d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                         started: (d["startedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) })
}

private func validJob(_ s: String) -> Bool { matches(s, "[0-9a-f]{6,16}") }   // it goes into a command

/// Where to look for a session's window.
public enum SessionWindow: Equatable, Sendable {
    case own                    // the process it runs in is the one in the window
    case shownBy(Int32)         // a background session, on the screen of this process
    case hidden(job: String?)   // a background session no window shows
}

/// A background session (Claude Code's agent view, or one sent there with ←)
/// runs apart from any terminal, and its environment is from whichever window
/// started Claude's daemon, long closed maybe. The window is that of the
/// process showing it: the one it was sent off from, or a `claude attach`.
public func sessionWindow(_ sid: String, _ place: SessionPlace, _ procs: [ClaudeProcess],
                          running: () -> [(pid: Int32, argv: [String])]) -> SessionWindow {
    let own = procs.first { $0.session == sid && $0.pid == place.pid } ?? procs.first { $0.session == sid }
    guard place.job != nil || own?.background == true else { return .own }
    guard let job = [own?.job, place.job, String(sid.prefix(8))].compactMap({ $0 }).first(where: validJob) else { return .hidden(job: nil) }
    let commands = running()
    func attached(_ to: (String) -> Bool) -> Int32? {
        commands.first { c in
            guard let i = c.argv.firstIndex(of: "attach"), i + 1 < c.argv.count, c.argv[..<i].contains(where: { $0.contains("claude") }) else { return false }
            return to(c.argv[i + 1])
        }?.pid
    }
    if let pid = attached({ $0 == job || $0 == sid }) { return .shownBy(pid) }
    if let p = procs.first(where: { $0.showing == job && $0.pid != own?.pid }) { return .shownBy(p.pid) }
    if let name = own?.name, let pid = attached({ !$0.isEmpty && name.range(of: $0, options: .caseInsensitive) != nil }) { return .shownBy(pid) }
    return .hidden(job: job)
}

/// The cmux pane a session is in, if it is in one. An editor opened from a pane
/// hands that pane's id down to its own terminals, so the app above the
/// session has a say (`host`, nil when there is none to be found).
public func cmuxPane(_ p: SessionPlace, host: String?, cmux: String) -> String? {
    host == nil || host == cmux ? p.cmuxSurface : nil
}

/// One open session, for the menu.
public struct SessionRow: Equatable, Sendable {
    public enum State: Equatable, Sendable { case needsYou, working, done }
    public let session: String, agent: CodingAgent, state: State
    public let folder: String?, title: String?
    public let since: Date?            // when it asked, or its turn began or ended
    public let canGo: Bool             // its window can be found
    public init(session: String, agent: CodingAgent, state: State, folder: String?, title: String?, since: Date?, canGo: Bool) {
        self.session = session; self.agent = agent; self.state = state; self.folder = folder
        self.title = title; self.since = since; self.canGo = canGo
    }

    /// Its title when the agent gave it one, else the folder, else the agent.
    public var name: String { title ?? folder ?? agent.displayName }

    /// "Claude Code in Coffee, working for 12 min"
    public func detail(now: Date) -> String {
        let who = agent.displayName + (title != nil ? folder.map { " in \($0)" } ?? "" : "")
        let ago = since.map { sessionSpan(now.timeIntervalSince($0)) }
        switch state {
        case .needsYou: return who + ", needs you"
        case .working: return who + ", working" + (ago.map { " for \($0)" } ?? "")
        case .done: return who + ", done" + (ago.map { " \($0) ago" } ?? "")
        }
    }
}

/// "under a minute", "12 min", "3 h", "2 days".
public func sessionSpan(_ t: TimeInterval) -> String {
    let m = Int(max(0, t) / 60)
    if m < 1 { return "under a minute" }
    if m < 60 { return "\(m) min" }
    if m < 48 * 60 { return "\(m / 60) h" }
    return "\(m / 1440) days"
}

/// The open sessions, those that need you first (longest wait first), then
/// those at work, then the finished ones, newest first. `places`: each noted
/// place with its file's date. `alive`: whether the agent's process still runs.
/// A session at work whose hook hasn't noted a place yet is listed without one.
public func sessionRows(_ scan: SessionScan, places: [String: (place: SessionPlace, at: Date)],
                        alive: (SessionPlace, Date) -> Bool, titles: [String: String]) -> [SessionRow] {
    let waits = scan.openWaits
    var rows: [SessionRow] = []
    var newestIn: [Int32: Date] = [:]   // Claude Code has one session a process: an older one there was left behind by /clear or /resume
    for p in places.values {
        if let pid = p.place.pid { newestIn[pid] = max(newestIn[pid] ?? .distantPast, p.at) }
    }
    for sid in Set(places.keys).union(scan.live.keys).union(waits.keys) {
        let noted = places[sid]
        let there = noted.map { alive($0.place, $0.at) } ?? false
        let busy = scan.live[sid] != nil || waits[sid] != nil
        guard there || busy else { continue }
        let agent = agentForSession(sid)
        if !busy, agent == .claude, let n = noted, let pid = n.place.pid, let newest = newestIn[pid], n.at < newest { continue }
        rows.append(SessionRow(session: sid, agent: agent, state: waits[sid] != nil ? .needsYou : busy ? .working : .done,
                               folder: noted?.place.folder ?? waits[sid]?.folder, title: titles[sid],
                               since: waits[sid]?.since ?? noted?.at, canGo: there))
    }
    func rank(_ s: SessionRow.State) -> Int { switch s { case .needsYou: return 0; case .working: return 1; case .done: return 2 } }
    return rows.sorted { a, b in
        if a.state != b.state { return rank(a.state) < rank(b.state) }
        let x = a.since ?? .distantPast, y = b.since ?? .distantPast
        if x != y { return a.state == .needsYou ? x < y : x > y }
        return a.session < b.session
    }
}

/// Where the shortcut goes: the session that has waited for you the longest,
/// and on another press the next one. With none waiting, the one that finished
/// last, then the ones before it. `last`: where it went the time before.
public func nextToVisit(_ rows: [SessionRow], last: String?) -> SessionRow? {
    let go = rows.filter(\.canGo)
    let waiting = go.filter { $0.state == .needsYou }
    let list = waiting.isEmpty ? go.filter { $0.state == .done } : waiting
    guard let at = list.firstIndex(where: { $0.session == last }) else { return list.first }
    return list[(at + 1) % list.count]
}

/// The last title Claude Code gave the session, from the end of its transcript
/// (it repeats them). One you set with /rename wins over its own.
public func sessionTitle(transcriptTail: String) -> String? {
    var own: String?, given: String?
    for line in transcriptTail.split(separator: "\n") {
        guard line.contains("-title\""), line.count < 4096,
              let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
        switch d["type"] as? String {
        case "ai-title": given = d["aiTitle"] as? String ?? given
        case "custom-title": own = d["customTitle"] as? String ?? own
        default: break
        }
    }
    guard let t = (own ?? given)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t.count > 60 ? String(t.prefix(59)) + "…" : t
}

/// AppleScript that brings the tab with this tty to the front, for the
/// terminals that tell which tab has which. Answers "ok" if it found it.
/// nil for an app without that, or a tty that isn't one.
public func showTabScript(app: String, tty: String) -> String? {
    guard validTTY(tty) else { return nil }
    switch app {
    case "com.apple.Terminal":
        return """
        tell application "Terminal"
          repeat with i from 1 to count windows
            try
              repeat with j from 1 to count tabs of window i
                if (tty of tab j of window i) is \(appleScriptQuoted(tty)) then
                  set w to window i
                  set selected of tab j of w to true
                  if miniaturized of w then set miniaturized of w to false
                  set index of w to 1
                  activate
                  return "ok"
                end if
              end repeat
            end try
          end repeat
        end tell
        return ""
        """
    case "com.googlecode.iterm2":
        return """
        tell application "iTerm2"
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                try
                  if (tty of s) is \(appleScriptQuoted(tty)) then
                    select w
                    select t
                    select s
                    activate
                    return "ok"
                  end if
                end try
              end repeat
            end repeat
          end repeat
        end tell
        return ""
        """
    default: return nil
    }
}

/// "1 needs you, 2 working, 3 done"
public func sessionsSummary(_ rows: [SessionRow]) -> String {
    func n(_ s: SessionRow.State) -> Int { rows.filter { $0.state == s }.count }
    let w = n(.needsYou)
    return [w > 0 ? "\(w) need\(w == 1 ? "s" : "") you" : nil, n(.working) > 0 ? "\(n(.working)) working" : nil,
            n(.done) > 0 ? "\(n(.done)) done" : nil].compactMap { $0 }.joined(separator: ", ")
}

/// The first app up the process tree from `pid` (its own process included):
/// the terminal, editor or agent app a session runs in. `isApp`: whether a
/// process is an app with windows.
public func hostApp(of pid: Int32, _ all: [ProcEntry], isApp: (Int32) -> Bool) -> Int32? {
    let up = Dictionary(all.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
    var p = pid
    for _ in 0..<32 {
        if p <= 1 { return nil }
        if isApp(p) { return p }
        guard let next = up[p], next != p else { return nil }
        p = next
    }
    return nil
}

/// Whether the noted process is still the same one: it runs, and it started
/// before it was noted (a pid is used again after a while). An empty list of
/// processes means they couldn't be read, so nothing is called gone.
public func placeAlive(_ p: SessionPlace, noted: Date, _ all: [ProcEntry]) -> Bool {
    guard !all.isEmpty else { return true }
    guard let pid = p.pid, let e = all.first(where: { $0.pid == pid }) else { return false }
    return Double(e.start) / 1_000_000 <= noted.timeIntervalSince1970 + 2
}
