import Foundation

// Coding agents besides Claude Code: which process is one, which session
// marker belongs to which, and the "is it busy" measure for agents that
// can't report through hooks.

public enum CodingAgent: String, CaseIterable, Sendable {
    case claude, codex, opencode, aider, gemini, qwen, amp, cursor, goose, droid, crush, copilot, kiro,
         cline, auggie, pi, hermes, kimi, openhands

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .opencode: return "OpenCode"
        case .aider: return "Aider"
        case .gemini: return "Gemini CLI"
        case .qwen: return "Qwen Code"
        case .amp: return "Amp"
        case .cursor: return "Cursor Agent"
        case .goose: return "Goose"
        case .droid: return "Droid"
        case .crush: return "Crush"
        case .copilot: return "Copilot CLI"
        case .kiro: return "Kiro CLI"
        case .cline: return "Cline"
        case .auggie: return "Auggie"
        case .pi: return "Pi"
        case .hermes: return "Hermes"
        case .kimi: return "Kimi CLI"
        case .openhands: return "OpenHands"
        }
    }

    /// Executable (or script) names, as `ps` shows them.
    var executables: [String] {
        switch self {
        case .claude: return ["claude"]
        case .codex: return ["codex"]
        case .opencode: return ["opencode"]
        case .aider: return ["aider"]
        case .gemini: return ["gemini"]
        case .qwen: return ["qwen"]
        case .amp: return ["amp"]
        case .cursor: return ["cursor-agent"]
        case .goose: return ["goose"]
        case .droid: return ["droid"]
        case .crush: return ["crush"]
        case .copilot: return ["copilot"]
        case .kiro: return ["kiro-cli", "kiro-cli-chat"]
        case .cline: return ["cline"]
        case .auggie: return ["auggie"]
        case .pi: return ["pi"]
        case .hermes: return ["hermes"]
        case .kimi: return ["kimi"]
        case .openhands: return ["openhands"]
        }
    }

    /// Where its npm package sits, for one started as `node …/cli.js`.
    var packagePaths: [String] {
        switch self {
        case .codex: return ["/@openai/codex/"]
        case .opencode: return ["/opencode-ai/"]
        case .gemini: return ["/@google/gemini-cli/"]
        case .qwen: return ["/@qwen-code/"]
        case .amp: return ["/@sourcegraph/amp/"]
        case .copilot: return ["/@github/copilot/"]
        case .auggie: return ["/@augmentcode/auggie/"]
        case .pi: return ["/@mariozechner/pi-coding-agent/"]
        default: return []
        }
    }

    /// Agents that report through Ephedrine's own hooks or plugin when set up.
    public static let hookable: [CodingAgent] = [.claude, .codex, .opencode]

    /// The prefix its session markers carry (hook.sh's agent argument). Claude
    /// Code's have none: they're older than the other agents.
    public var markerPrefix: String { self == .claude ? "" : rawValue + "-" }
}

private func baseName(_ path: String) -> String {
    let base = path.split(separator: "/").last.map(String.init) ?? path
    return base.hasPrefix("-") ? String(base.dropFirst()) : base   // a login shell: "-zsh"
}

private let agentByExecutable: [String: CodingAgent] = {
    var m: [String: CodingAgent] = [:]
    for a in CodingAgent.allCases { for e in a.executables { m[e] = a } }
    return m
}()

/// Runtimes an agent may be started under: `node /opt/homebrew/bin/gemini`,
/// `python3 …/bin/aider`.
private func isInterpreter(_ name: String) -> Bool {
    ["node", "bun", "deno", "ruby", "python", "python3"].contains(name) || name.hasPrefix("python3.")
}

private func strippedScript(_ name: String) -> String {
    for ext in [".js", ".mjs", ".cjs", ".ts", ".py"] where name.hasSuffix(ext) { return String(name.dropLast(ext.count)) }
    return name
}

/// Which coding agent a process is, if any. `comm` is the executable path
/// (spaces kept), `args` the whole command line. Claude Code by its own rules
/// (isClaudeCode: not the Chrome extension's helper, not the desktop app).
/// Other agents by executable name, or for a node/python/bun one by the
/// script it runs. Helpers an agent starts (MCP servers, language servers)
/// aren't agents themselves: they belong to its process tree.
public func codingAgent(_ p: ProcText) -> CodingAgent? {
    let comm = p.comm.isEmpty ? String(p.args.split(separator: " ").first ?? "") : p.comm
    if isClaudeCode(ProcText(comm: comm, args: p.args)) { return .claude }
    // A desktop app's own executables and helpers ("Codex.app/Contents/MacOS/
    // Codex", "Codex Helper (Renderer)") aren't the agent: a battery pause would
    // freeze the app. The CLI an app ships in Resources is. (An interpreter may
    // live in an app, Homebrew's Python does: what it runs still counts.)
    let inApp = comm.contains(".app/Contents/MacOS/") || comm.contains(".app/Contents/Frameworks/")
    let exe = baseName(comm)
    let first = String(exe.split(separator: " ").first ?? "")   // a process that renamed itself: "codex app-server"
    let tokens = p.args.split(separator: " ").map(String.init)
    if !inApp, let a = agentByExecutable[first], a != .claude, nativeNameMeansAgent(a, args: Array(tokens.dropFirst())) { return a }
    guard isInterpreter(first.lowercased()) else { return nil }
    if let script = tokens.dropFirst().first(where: { !$0.hasPrefix("-") }),
       let a = agentByExecutable[strippedScript(baseName(script))], a != .claude {
        return a
    }
    return CodingAgent.allCases.first { a in a.packagePaths.contains { p.args.contains($0) } }
}

/// Names other tools share, told apart by the command that follows. AWS's
/// `copilot` always takes one of its own (`copilot svc deploy`); GitHub's
/// runs bare or with flags. The `goose` migration tool ends in one
/// (`goose -dir db postgres … up`); the agent's are others.
private func nativeNameMeansAgent(_ a: CodingAgent, args: [String]) -> Bool {
    switch a {
    case .copilot:
        let aws: Set = ["app", "completion", "deploy", "docs", "env", "init", "job", "pipeline", "run", "secret", "storage", "svc", "task", "version"]
        return args.first.map { !aws.contains($0) } ?? true
    case .goose:
        let migrations: Set = ["up", "up-by-one", "up-to", "down", "down-to", "redo", "reset", "status", "version", "create", "fix", "validate"]
        let agent: Set = ["session", "s", "run", "web", "acp", "recipe", "schedule", "configure", "info", "project", "projects", "bench", "mcp"]
        if args.isEmpty { return true }
        return args.contains(where: agent.contains) && !args.contains(where: migrations.contains)
    default: return true
    }
}

/// The same from a command line alone (`ps -o args`), for callers that have
/// no executable path.
public func codingAgent(args: String) -> CodingAgent? {
    codingAgent(ProcText(comm: "", args: args))
}

/// Which agent a session marker belongs to, from its name ("codex-<id>").
public func agentForSession(_ sid: String) -> CodingAgent {
    for a in CodingAgent.hookable where a != .claude && sid.hasPrefix(a.markerPrefix) { return a }
    return .claude
}

/// The start of a session's own id, for the log: "0a1b2c3d", "ses_0a0b0c0d".
/// (Counting from its end cut "opencode-ses_…" into "ncode-se".)
public func shortSessionID(_ sid: String) -> String {
    let agent = agentForSession(sid)
    let own = agent == .claude ? sid[...] : sid.dropFirst(agent.markerPrefix.count)
    return String(own.prefix(own.hasPrefix("ses_") ? 12 : 8))
}

/// The menu's status line while sessions are live: "Awake, Claude is working",
/// "Awake, Codex is working (2 sessions)", "Awake, Claude Code and Codex are working".
public func workingStatus(sessions: [String]) -> String {
    guard !sessions.isEmpty else { return "" }
    var seen: [CodingAgent] = []
    for s in sessions { let a = agentForSession(s); if !seen.contains(a) { seen.append(a) } }
    let count = sessions.count > 1 ? " (\(sessions.count) sessions)" : ""
    if seen == [.claude] { return "Awake, Claude is working" + count }
    if seen.count == 1 { return "Awake, \(seen[0].displayName) is working" + count }
    let names = seen.map(\.displayName)
    return "Awake, " + names.dropLast().joined(separator: ", ") + " and " + names.last! + " are working" + count
}

/// The same with those that only wait for you left out, so the headline and
/// the count agree. When nobody else is working, it says who waits.
public func liveStatus(_ s: SessionScan) -> String {
    if s.working.isEmpty, let w = waitingStatus(Array(s.openWaits.values)) { return w }
    return workingStatus(sessions: s.working)
}

// ── Busy by processor use, for agents without hooks ──

/// One row of `ps -axo pid=,ppid=,time=,args=`.
public struct ProcCPU: Equatable, Sendable {
    public let pid: Int32, ppid: Int32
    public let cpu: Double   // seconds used so far
    public let args: String
    public init(pid: Int32, ppid: Int32, cpu: Double, args: String) {
        self.pid = pid; self.ppid = ppid; self.cpu = cpu; self.args = args
    }
}

/// `ps`'s cumulative time: "0:01.23", "12:03.45", "1:02:03.45" or "2-01:02:03.45".
public func parseCPUTime(_ s: String) -> Double? {
    var rest = Substring(s.trimmingCharacters(in: .whitespaces))
    var days = 0.0
    if let dash = rest.firstIndex(of: "-") {
        guard let d = Double(rest[..<dash]) else { return nil }
        days = d; rest = rest[rest.index(after: dash)...]
    }
    let parts = rest.split(separator: ":")
    guard (2...3).contains(parts.count) else { return nil }
    var total = 0.0
    for p in parts {
        guard let v = Double(p) else { return nil }
        total = total * 60 + v
    }
    return days * 86400 + total
}

public func parseProcCPU(psLines: [String]) -> [ProcCPU] {
    psLines.compactMap { line in
        let p = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard p.count == 4, let pid = Int32(p[0]), let ppid = Int32(p[1]), let cpu = parseCPUTime(String(p[2])) else { return nil }
        return ProcCPU(pid: pid, ppid: ppid, cpu: cpu, args: String(p[3]))
    }
}

/// Busy = an agent's process tree (the agent and everything it runs: tool
/// commands, builds, its model calls' rendering) used at least `busyShare` of
/// one core since the last sample. Measured 2026-12-21: an idle OpenCode (TUI,
/// server and pty helper) used 0.54 s in 30 s (1.8%), idle Claude Code
/// sessions 0.06 to 0.1 s. Agents in `skip` report through their hooks instead.
public struct AgentActivity: Sendable {
    public static let busyShare = 0.05
    /// A sample older than this (or across a sleep, which `uptime` leaves out)
    /// isn't compared against: take a fresh pair instead.
    public static let maxGap: TimeInterval = 180
    public static let minGap: TimeInterval = 2
    private var last: (uptime: TimeInterval, cpu: [Int32: Double])?

    public init() {}

    /// True if the next `busy` call would have nothing recent to compare with.
    public func needsBaseline(uptime: TimeInterval) -> Bool {
        guard let l = last else { return true }
        let gap = uptime - l.uptime
        return gap < Self.minGap || gap > Self.maxGap
    }

    /// Records this sample and returns the busy agents (nil: no usable
    /// earlier sample, nothing to compare against yet).
    public mutating func busy(_ procs: [ProcCPU], uptime: TimeInterval, skip: Set<CodingAgent>) -> [CodingAgent]? {
        defer { last = (uptime, Dictionary(procs.map { ($0.pid, $0.cpu) }, uniquingKeysWith: { a, _ in a })) }
        guard let l = last, uptime - l.uptime >= Self.minGap, uptime - l.uptime <= Self.maxGap else { return nil }
        let elapsed = uptime - l.uptime
        var children: [Int32: [ProcCPU]] = [:]
        for p in procs { children[p.ppid, default: []].append(p) }
        let kinds = Dictionary(procs.map { ($0.pid, codingAgent(args: $0.args)) }, uniquingKeysWith: { a, _ in a })
        var out: [CodingAgent] = []
        var counted = Set<Int32>()
        // The topmost process of a run of the same agent is the root (a node
        // wrapper above the native binary, a server above its workers), so its
        // whole tree is measured as one.
        let roots = procs.filter { p in
            guard let kind = kinds[p.pid] ?? nil, !skip.contains(kind) else { return false }
            return p.ppid == p.pid || (kinds[p.ppid] ?? nil) != kind
        }
        for p in roots {
            guard let kind = kinds[p.pid] ?? nil, !counted.contains(p.pid) else { continue }
            var used = 0.0
            var stack = [p]
            while let q = stack.popLast() {
                guard counted.insert(q.pid).inserted else { continue }
                used += max(0, q.cpu - (l.cpu[q.pid] ?? 0))   // a process new since then: all it used
                stack.append(contentsOf: children[q.pid] ?? [])
            }
            if used / elapsed >= Self.busyShare, !out.contains(kind) { out.append(kind) }
        }
        return out
    }
}
