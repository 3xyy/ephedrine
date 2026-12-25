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
    /// Someone has typed in a terminal since it asked, so a permission may have
    /// been given: nothing says so until the tool is done. A question's answer
    /// clears the wait itself.
    public let maybeAnswered: Bool
    public init(session: String, since: Date, kind: Kind, folder: String?, maybeAnswered: Bool = false) {
        self.session = session; self.since = since; self.kind = kind; self.folder = folder; self.maybeAnswered = maybeAnswered
    }

    /// Codex's hook runs the moment it asks, and hook.sh dates the wait six
    /// seconds later; Claude Code's runs after six seconds without a key.
    static let codexDelay: TimeInterval = 6
    var askedAt: Date { agentForSession(session) == .codex ? since.addingTimeInterval(-Self.codexDelay) : since }

    /// How long the session still counts as working, so there's time to answer
    /// (from a phone, too) before the Mac may sleep. A permission gets longer:
    /// it may have been given from a phone, and a build be running since.
    var hold: TimeInterval {
        switch kind { case .question: return 300; case .permission: return 1800; case .limit: return 0 }
    }

    /// "Claude Code needs you in Coffee" and what for.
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
    public var waiting: [String: SessionWait] = [:]   // see also `openWaits`
    public var interrupted: Set<String> = []          // stopped with Esc: over, but not finished
    public var spent: [String] = []                   // files to remove
    /// Commands still running in the background after a session's turn, and since when. They keep the Mac
    /// awake (`inBackground`), but the session is done: it's neither live nor working.
    public var background: [String: [Date]] = [:]
    public init() {}

    /// The sessions whose background commands may keep the Mac awake: for `limit` seconds each, counted from
    /// when it was first seen (0: not at all, -1: no limit). `isOpen` is only asked where it matters.
    public func inBackground(limit: Int, now: Date, isOpen: (String) -> Bool) -> [String] {
        background.filter { $0.value.contains { limit < 0 || now.timeIntervalSince($0) < Double(limit) } }.keys.sorted().filter(isOpen)
    }

    /// Those that still need an answer as far as anyone can tell: what the menu and status.json say.
    public var openWaits: [String: SessionWait] { waiting.filter { !$0.value.maybeAnswered } }

    /// Those really at work: one that asked you something still has its markers, but it's standing still.
    public var working: [String] { live.keys.filter { openWaits[$0] == nil }.sorted() }

    /// Sessions whose markers going away isn't "finished".
    public var quietEnds: Set<String> { interrupted.union(waiting.keys) }
}

/// How long a `~stopped` or `~wait` mark is good for: the first is only read
/// once or twice, the second as long as a tool call's lease.
private let stoppedFor: TimeInterval = 60
private let waitFor: TimeInterval = 7200
/// A background command's mark stays past any limit, or the next turn's end would start its time anew.
private let backgroundFor: TimeInterval = 30 * 86400

private struct Marker { let rest: String; let expiry: TimeInterval; let written: Date }

/// The main turn stands still while it waits; its subagents may not.
private func isAgents(_ m: Marker) -> Bool { m.rest.hasPrefix("agent-") || m.rest.hasPrefix("sub-") }

/// `lastInput`: when a key or the mouse was last touched, `lastTerminalInput`:
/// the same with an app in front that an agent can run in. Any input since a
/// permission was asked for keeps the session counted as working (a build may
/// have been approved); only input there takes "needs you" away again, so
/// working in a browser doesn't hide it.
public func scanSessions(_ files: [MarkerFile], now: Date, lastInput: Date, lastTerminalInput: Date,
                         leaseFallback: TimeInterval) -> SessionScan {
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
            let folder = words.count > 2 ? words[2] : nil
            let wait = SessionWait(session: sid, since: Date(timeIntervalSince1970: since), kind: kind, folder: folder)
            out.waiting[sid] = kind == .permission && lastTerminalInput > wait.askedAt
                ? SessionWait(session: sid, since: wait.since, kind: kind, folder: folder, maybeAnswered: true) : wait
        } else if rest.hasPrefix("bg-") {
            guard let since = words.first.flatMap(Double.init), epoch - since < backgroundFor else { out.spent.append(f.name); continue }
            out.background[sid, default: []].append(Date(timeIntervalSince1970: since))
        } else if let e = markerExpiry(contents: f.contents, mtime: f.mtime, leaseFallback: leaseFallback), epoch < e {
            markers[sid, default: []].append(Marker(rest: rest, expiry: e, written: f.mtime ?? now))
        } else {
            out.spent.append(f.name)   // also reaps a tool marker whose PostToolUse never came
        }
    }
    for (sid, all) in markers {
        let counted = out.waiting[sid].map { stillWorking(all, during: $0, lastInput: lastInput, now: now) } ?? all
        if let last = counted.map(\.expiry).max() { out.live[sid] = last }
    }
    return out
}

/// The markers that still count while a session waits: all of them for
/// `hold`, then only its subagents', unless another of the main turn's calls
/// runs beside the one that waits.
private func stillWorking(_ all: [Marker], during wait: SessionWait, lastInput: Date, now: Date) -> [Marker] {
    guard wait.kind != .limit, now.timeIntervalSince(wait.since) >= wait.hold else { return all }
    if wait.kind == .permission && lastInput > wait.askedAt { return all }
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
/// Claude Code only says so while its prompt stands unanswered, so that is told
/// whatever happened since; Codex's may have been approved in those six seconds.
public struct WaitNotices: Sendable {
    public static let stale: TimeInterval = 600
    private var told: [String: Date] = [:]
    public init() {}

    public mutating func due(_ waiting: [String: SessionWait], fullyAwake: Bool, now: Date) -> [SessionWait] {
        guard fullyAwake else { return [] }   // a notification would pull a nap into a full wake
        var out: [SessionWait] = []
        for (sid, w) in waiting.sorted(by: { $0.key < $1.key })
        where told[sid] != w.since && !(w.maybeAnswered && agentForSession(sid) == .codex) {
            told[sid] = w.since
            if now.timeIntervalSince(w.since) < Self.stale { out.append(w) }
        }
        return out
    }
}

/// The status line while nothing works but someone waits: "Claude Code needs you in Coffee".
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

/// Apps an agent runs in, or is answered in: terminals, editors with one, and
/// the agents' own apps. Input with one of these in front may be an answer.
public func canHostAgent(bundleID: String?) -> Bool {
    guard let id = bundleID?.lowercased() else { return false }
    let known = ["com.apple.terminal", "com.googlecode.iterm2", "com.cmuxterm.app", "com.mitchellh.ghostty", "dev.warp.warp-stable",
                 "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty", "co.zeit.hyper", "org.tabby", "com.raphaelamorim.rio",
                 "dev.commandline.waveterm", "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.exafunction.windsurf",
                 "dev.zed.zed", "com.apple.dt.xcode", "com.sublimetext.4", "org.gnu.emacs", "com.anthropic.claudefordesktop",
                 "com.openai.codex", "com.conductor.app"]
    let families = ["com.jetbrains.", "com.todesktop.", "com.t3tools.", "dev.zed.", "com.google.android.studio"]   // Cursor is a ToDesktop app
    return known.contains(id) || families.contains { id.hasPrefix($0) }
}
