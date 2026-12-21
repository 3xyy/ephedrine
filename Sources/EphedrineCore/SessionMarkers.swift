import Foundation

// What the marker files in ~/.claude/ephedrine/sessions say (hook.sh and the
// OpenCode plugin write them): which sessions are working, which wait for
// their human, and which were just interrupted. Pure, so every rule is tested.

public struct MarkerFile: Equatable, Sendable {
    public let name: String, contents: String?, mtime: Date?
    public init(name: String, contents: String?, mtime: Date?) { self.name = name; self.contents = contents; self.mtime = mtime }
}

/// A session that asked its human something and has no answer yet.
public struct SessionWait: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case question     // it asked, or shows a plan to approve; answering fires a hook at once
        case permission   // it wants to run a tool; approving fires nothing until that tool is done
        case limit        // the usage limit reset while the Mac slept: Claude Code waits for Enter
    }
    public let session: String, since: Date, kind: Kind, folder: String?
    public init(session: String, since: Date, kind: Kind, folder: String?) {
        self.session = session; self.since = since; self.kind = kind; self.folder = folder
    }

    /// How long the session still counts as working, so there's time to answer
    /// (from a phone, too) before the Mac may sleep. A permission gets longer:
    /// it may have been given from a phone, and a build be running since.
    var hold: TimeInterval {
        switch kind { case .question: return 300; case .permission: return 1800; case .limit: return 0 }
    }

    /// "Claude Code needs you in Scholr" and what for.
    public var title: String { agentForSession(session).displayName + " needs you" + (folder.map { " in \($0)" } ?? "") }
    public var body: String {
        switch kind {
        case .question: return "It asked you something and is waiting for the answer."
        case .permission: return "It's waiting for your permission to go on."
        case .limit: return "The usage limit reset while the Mac slept. Press Enter there to go on."
        }
    }
}

public struct SessionScan: Equatable, Sendable {
    public var live: [String: TimeInterval] = [:]     // working sessions, and when the last marker of each runs out
    public var waiting: [String: SessionWait] = [:]
    public var interrupted: Set<String> = []          // stopped with Esc: over, but not finished
    public var spent: [String] = []                   // files to remove
    public init() {}

    /// Sessions whose markers going away isn't "finished".
    public var quietEnds: Set<String> { interrupted.union(waiting.keys) }
}

/// How long a `~stopped` or `~wait` mark is good for: the first is only read
/// once or twice, the second as long as a tool call's lease.
private let stoppedFor: TimeInterval = 60
private let waitFor: TimeInterval = 7200

private struct Marker { let rest: String; let expiry: TimeInterval; let written: Date }

/// The main turn stands still while it waits; its subagents may not.
private func isAgents(_ m: Marker) -> Bool { m.rest.hasPrefix("agent-") || m.rest.hasPrefix("sub-") }

/// `lastInput`: when a key or the mouse was last touched. After it, a
/// permission may have been given (nothing says so), so that wait no longer counts.
public func scanSessions(_ files: [MarkerFile], now: Date, lastInput: Date, leaseFallback: TimeInterval) -> SessionScan {
    var out = SessionScan()
    let epoch = now.timeIntervalSince1970
    var markers: [String: [Marker]] = [:]

    for f in files {
        let parts = f.name.split(separator: "~", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let sid = parts[0], rest = parts.count > 1 ? parts[1] : ""
        let words = (f.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", maxSplits: 2).map(String.init)
        if rest == "stopped" {
            if let at = words.first.flatMap(Double.init), epoch - at < stoppedFor { out.interrupted.insert(sid) }
            else { out.spent.append(f.name) }
        } else if rest == "wait" {
            guard words.count >= 2, let since = Double(words[0]), let kind = SessionWait.Kind(rawValue: words[1]),
                  epoch - since < waitFor else { out.spent.append(f.name); continue }
            guard since <= epoch else { continue }   // Codex's: not long enough yet to call it waiting
            let wait = SessionWait(session: sid, since: Date(timeIntervalSince1970: since), kind: kind,
                                   folder: words.count > 2 ? words[2] : nil)
            // Input since: a question's answer would have cleared it, a permission's wouldn't.
            if kind == .permission && lastInput > wait.since { continue }
            out.waiting[sid] = wait
        } else if let e = markerExpiry(contents: f.contents, mtime: f.mtime, leaseFallback: leaseFallback), epoch < e {
            markers[sid, default: []].append(Marker(rest: rest, expiry: e, written: f.mtime ?? now))
        } else {
            out.spent.append(f.name)   // also reaps a tool marker whose PostToolUse never came
        }
    }
    for (sid, all) in markers {
        let counted = out.waiting[sid].map { stillWorking(all, during: $0, now: now) } ?? all
        if let last = counted.map(\.expiry).max() { out.live[sid] = last }
    }
    return out
}

/// The markers that still count while a session waits: all of them for
/// `hold`, then only its subagents', unless another of the main turn's calls
/// runs beside the one that waits.
private func stillWorking(_ all: [Marker], during wait: SessionWait, now: Date) -> [Marker] {
    guard wait.kind != .limit, now.timeIntervalSince(wait.since) >= wait.hold else { return all }
    let tools = all.filter { !$0.rest.isEmpty && !isAgents($0) }
    // Calls made at the same time run side by side. An older one is a leftover:
    // a turn doesn't go on before its calls are back.
    let newest = tools.map(\.written).max() ?? now
    let sideBySide = tools.filter { newest.timeIntervalSince($0.written) <= 10 }
    // Which one asked is known for a question, not for a permission.
    let onlyTheAsker = wait.kind == .question ? sideBySide.allSatisfy { $0.rest.hasPrefix("ask-") } : sideBySide.count <= 1
    return onlyTheAsker ? all.filter(isAgents) : all
}

/// Which waits to tell the owner about: each once, and not one that is old
/// news by the time it can be told (Ephedrine just started, or the Mac slept).
public struct WaitNotices: Sendable {
    public static let stale: TimeInterval = 600
    private var told: [String: Date] = [:]
    public init() {}

    public mutating func due(_ waiting: [String: SessionWait], fullyAwake: Bool, now: Date) -> [SessionWait] {
        guard fullyAwake else { return [] }   // a notification would pull a nap into a full wake
        var out: [SessionWait] = []
        for (sid, w) in waiting.sorted(by: { $0.key < $1.key }) where told[sid] != w.since {
            told[sid] = w.since
            if now.timeIntervalSince(w.since) < Self.stale { out.append(w) }
        }
        return out
    }
}

/// The status line while nothing works but someone waits: "Claude Code needs you in Scholr".
public func waitingStatus(_ waiting: [SessionWait]) -> String? {
    guard let first = waiting.max(by: { $0.since < $1.since }) else { return nil }
    return waiting.count == 1 ? first.title : "\(waiting.count) agents need you"
}

/// When a key or the mouse was last touched, from the system's idle time.
/// That idle time stands still while the Mac sleeps, so "now minus idle" jumps
/// forward by every nap and would look like input. Without input it grows
/// exactly as fast as the time awake; only when it's behind that was there any.
public struct InputClock: Sendable {
    private var last: (at: Date, idle: Double, uptime: TimeInterval)?
    public init() {}

    public mutating func lastInput(idle: Double, uptime: TimeInterval, now: Date) -> Date {
        var at = now.addingTimeInterval(-idle)
        if let l = last, idle + 0.5 >= l.idle + (uptime - l.uptime) { at = l.at }
        last = (at, idle, uptime)
        return at
    }
}
