import Foundation

// ── Pausing the agents at a level of a usage limit ──
//
// At the level the owner set, Ephedrine asks an agent's sessions to stop at
// their next step, so what's left of the limit is still there when it's needed.
// The hook does the stopping (hook.sh, `paused`): it reads the file written
// here. Claude's limits stop Claude Code and Codex's stop Codex.

public enum PauseWindow: String, Codable, CaseIterable, Sendable {
    case session, week
    public var name: String { self == .session ? "5-hour limit" : "weekly limit" }
}

/// The limit a window's level is measured on: the agent's main one. Not a
/// model's own ("Fable only"): the other models still work when that's used up.
public func pausingLimit(_ w: PauseWindow, in limits: [UsageLimit]) -> UsageLimit? {
    let main = limits.filter { ["session", "five_hour", "weekly_all", "seven_day"].contains($0.key) || $0.key.hasPrefix("codex:codex:") }
    switch w {
    case .session: return main.first { ($0.window ?? .infinity) < 86400 }
    case .week: return main.first { ($0.window ?? 0) >= 6 * 86400 }
    }
}

public struct UsagePauseReason: Codable, Equatable, Sendable {
    public let window: PauseWindow
    public let percent: Int
    public let resetsAt: Date?
    public init(window: PauseWindow, percent: Int, resetsAt: Date?) {
        self.window = window; self.percent = percent; self.resetsAt = resetsAt
    }
}

public enum UsagePauseEvent: Equatable, Sendable {
    case paused(UsagePauseReason)
    /// `byReset`: the limit reset. Otherwise the level was changed or turned off.
    case lifted(UsagePauseReason, byReset: Bool)
}

/// Whether the stopped sessions go on by themselves. After a weekly reset they
/// wait for the owner: days have passed, and nobody may remember what they were doing.
public func continuesByItself(_ r: UsagePauseReason, byReset: Bool) -> Bool { !(byReset && r.window == .week) }

/// One agent's pause. Codable so a relaunch neither says it twice nor forgets "go on anyway".
public struct UsagePause: Codable, Equatable {
    /// After the reset, before anything goes on (as for a usage-limit wait).
    public static let afterReset: TimeInterval = limitResetSettle

    public private(set) var reasons: [UsagePauseReason] = []
    public private(set) var since: Date?
    private var waived: [PauseWindow: Date] = [:]   // the reset of the window the owner said to go on in
    public init() {}

    public var paused: Bool { !reasons.isEmpty }
    /// With both limits reached, the one that ends last.
    public var main: UsagePauseReason? {
        reasons.max { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }
    }

    /// Call every tick. `sessionAt` and `weekAt` are percentages, 0 for off.
    public mutating func step(_ limits: [UsageLimit], sessionAt: Int, weekAt: Int, now: Date) -> UsagePauseEvent? {
        let was = paused
        var next: [UsagePauseReason] = []
        var ended: (reason: UsagePauseReason, byReset: Bool)?
        for w in PauseWindow.allCases {
            let level = w == .session ? sessionAt : weekAt
            let old = reasons.first { $0.window == w }
            // A number from a window that's over says nothing about the new one.
            let limit = pausingLimit(w, in: limits).flatMap { ($0.resetsAt ?? .distantFuture) > now ? $0 : nil }
            if level > 0, let l = limit, l.percent >= Double(level), !isWaived(w, l.resetsAt) {
                next.append(UsagePauseReason(window: w, percent: Int(l.percent.rounded()), resetsAt: l.resetsAt))
            } else if level > 0, limit == nil, let old, let reset = old.resetsAt, now < reset + Self.afterReset {
                next.append(old)   // no news: until its reset
            } else if let old {
                ended = (old, old.resetsAt.map { now >= $0 } ?? false)
            }
        }
        reasons = next
        if !was, let main { since = now; return .paused(main) }
        if was, next.isEmpty { since = nil; return ended.map { .lifted($0.reason, byReset: $0.byReset) } }
        return nil
    }

    private func isWaived(_ w: PauseWindow, _ reset: Date?) -> Bool {
        guard let until = waived[w] else { return false }
        return reset.map { abs($0.timeIntervalSince(until)) < usageWindowSlack } ?? true
    }

    /// "Go on anyway": the limits reached now don't pause again until they've reset.
    public mutating func waive() {
        for r in reasons { waived[r.window] = r.resetsAt ?? .distantPast }
        reasons = []; since = nil
    }

    /// Its level was changed, so an earlier "go on anyway" doesn't stand.
    public mutating func forgetWaiver(_ w: PauseWindow) { waived[w] = nil }
}

// ── What the hook reads ──

/// How long the hook believes the file. Renewed while Ephedrine runs, so one
/// that died can't keep anybody paused.
public let usagePauseLease: TimeInterval = 600

public func usagePauseRenewDue(written: Date?, now: Date) -> Bool {
    written.map { now.timeIntervalSince($0) >= usagePauseLease / 2 || now < $0 } ?? true
}

/// When it runs out, which pause it is, and what to say, a line each. The text
/// goes into JSON as it is, so nothing that would need escaping.
public func usagePauseFile(since: Date, note: String, now: Date) -> String {
    let safe = String(String.UnicodeScalarView(note.unicodeScalars.filter { (0x20..<0x7F).contains($0.value) && $0 != "\"" && $0 != "\\" }))
    return "\(Int((now + usagePauseLease).timeIntervalSince1970))\n\(Int(since.timeIntervalSince1970))\n\(safe)\n"
}

/// What a stopped session shows. Codex has no way to be stopped by a hook: its
/// tool call is refused with this, so it's told what to do about it.
public func usagePauseNote(_ r: UsagePauseReason, agent: CodingAgent) -> String {
    let at = "Paused by Ephedrine: the \(r.window.name) is at \(r.percent)%"
    let reset = r.resetsAt.map { clockStr($0) }
    if agent != .claude {
        return at + (reset.map { " and resets \($0)" } ?? "")
            + ". Call no more tools. End your turn now and say in a sentence where you stopped. The user can send a message to go on."
    }
    if r.window == .session, let reset { return at + ". It goes on by itself after the reset at \(reset). To go on now, send a message." }
    return at + (reset.map { " and resets \($0)" } ?? "") + ". To go on, send a message."
}

// ── Going on again ──

/// Claude Code's screen shows that Ephedrine stopped it. Only lines with text count:
/// a tall window has empty rows between the note and the prompt.
public func usagePauseVisible(_ text: String) -> Bool {
    text.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }.suffix(25).contains { $0.contains("Paused by Ephedrine: the ") }
}

/// Stopped by a pause and at an empty prompt: "continue" can be typed.
public func usagePauseAtPrompt(_ text: String) -> Bool {
    usagePauseVisible(text) && claudeUIVisible(text) && !menuVisible(text) && !claudeWorkingVisible(text) && !draftVisible(text)
}

/// The scan's key for the window a session is in, nil where nothing can be typed:
/// a cmux pane or a Terminal tab, not tmux, another terminal or a background session.
public func typingKey(_ p: SessionPlace, cmuxPrefix: String) -> String? {
    guard p.job == nil, p.tmuxPane == nil else { return nil }
    if let surface = p.cmuxSurface { return cmuxPrefix + surface }
    return p.app == "com.apple.Terminal" ? p.tty : nil
}
