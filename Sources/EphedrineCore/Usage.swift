import Foundation

// Claude plan usage from Anthropic's `GET /api/oauth/usage` (the same data as
// claude.ai → Settings → Usage). Pure parsing so it can be tested against a
// captured response.

public struct UsageLimit: Equatable {
    public let key: String        // stable id for alert tracking, e.g. "weekly_scoped:Fable"
    public let label: String      // row label, e.g. "Fable only"
    public let percent: Double
    public let resetsAt: Date?
    public let severity: String?  // API's own rating ("normal", …) when present
    public let window: TimeInterval?   // how long the limit's window is, when known

    public init(key: String, label: String, percent: Double, resetsAt: Date?, severity: String? = nil,
                window: TimeInterval? = nil) {
        self.key = key; self.label = label; self.percent = percent
        self.resetsAt = resetsAt; self.severity = severity
        self.window = window ?? usageWindow(forKey: key)
    }
}

/// The endpoint computes resets_at from the request time, so it jitters by
/// sub-second amounts between fetches (08:10:00.12 on one call, 08:09:59.63 on
/// the next). Round to the minute so equality means "same reset window" and
/// the clock shows 8:10, not 8:09.
public func roundedToMinute(_ d: Date) -> Date {
    Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 60).rounded() * 60)
}

/// Every limit the response reports, in the API's order. Prefers the
/// `limits` array (session / weekly all-models / weekly per-model such as
/// "Fable only"); falls back to the legacy `five_hour` / `seven_day` keys.
public func parseUsageLimits(_ json: [String: Any]) -> [UsageLimit] {
    func date(_ v: Any?) -> Date? { (v as? String).flatMap(parseISO).map(roundedToMinute) }

    if let arr = json["limits"] as? [[String: Any]] {
        let parsed = arr.compactMap { l -> UsageLimit? in
            guard let kind = l["kind"] as? String,
                  let pct = (l["percent"] as? NSNumber)?.doubleValue else { return nil }
            let scope = l["scope"] as? [String: Any]
            let scopeName = ((scope?["model"] as? [String: Any])?["display_name"] as? String)
                ?? ((scope?["surface"] as? [String: Any])?["display_name"] as? String)
            let label: String
            switch kind {
            case "session":    label = "Session (5h)"
            case "weekly_all": label = "Weekly · all models"
            default:
                if let s = scopeName { label = "\(s) only" }
                else { label = kind.replacingOccurrences(of: "_", with: " ").capitalized }
            }
            return UsageLimit(key: scopeName.map { "\(kind):\($0)" } ?? kind, label: label,
                              percent: pct, resetsAt: date(l["resets_at"]),
                              severity: l["severity"] as? String)
        }
        if !parsed.isEmpty { return parsed }
    }

    let legacy: [(String, String)] = [("five_hour", "Session (5h)"), ("seven_day", "Weekly · all models"),
                                      ("seven_day_opus", "Opus only"), ("seven_day_sonnet", "Sonnet only")]
    return legacy.compactMap { key, label in
        guard let o = json[key] as? [String: Any],
              let pct = (o["utilization"] as? NSNumber)?.doubleValue else { return nil }
        return UsageLimit(key: key, label: label, percent: pct, resetsAt: date(o["resets_at"]))
    }
}

public enum UsageLevel { case normal, warning, critical }

/// Bar colour: by percentage, escalated if the API itself flags the limit.
public func usageLevel(percent: Double, severity: String? = nil) -> UsageLevel {
    switch severity?.lowercased() {
    case "critical", "error", "exceeded", "limited", "blocked", "danger": return .critical
    case "warning", "warn":
        return percent >= 90 ? .critical : .warning
    default:
        return percent >= 90 ? .critical : (percent >= 70 ? .warning : .normal)
    }
}

/// Decides when to post a "usage at N%" notification: once when a limit
/// crosses the threshold, and again if a *new* reset window starts while it's
/// still above. Keyed per limit, so new limits (e.g. "Fable only") just work.
/// Two resets this close together are the same window: resets_at can move a
/// little between fetches, and a new window is hours or days away.
public let usageWindowSlack: TimeInterval = 30 * 60

/// Which usage limits to notify about: once per limit per reset window (or,
/// with no reset time, once per crossing). Codable so it survives a relaunch:
/// on 2026-10-18 each of 21 launches re-sent "Fable only 80%".
public struct UsageAlertTracker: Codable, Equatable {
    private var wasAbove: [String: Bool] = [:]
    private var alertedWindow: [String: Date] = [:]

    public init() {}

    /// Limits that should notify now (and records that they did).
    public mutating func check(_ limits: [UsageLimit], threshold: Int) -> [UsageLimit] {
        guard threshold > 0 else { return [] }
        var fire: [UsageLimit] = []
        for l in limits {
            let above = l.percent >= Double(threshold)
            let due: Bool
            if let r = l.resetsAt {
                // Hovering at the line, or a reset that moved a little: already told.
                due = above && !(alertedWindow[l.key].map { abs($0.timeIntervalSince(r)) < usageWindowSlack } ?? false)
            } else {
                due = above && wasAbove[l.key] != true
            }
            if due {
                fire.append(l)
                if let r = l.resetsAt { alertedWindow[l.key] = r }
            }
            wasAbove[l.key] = above
        }
        return fire
    }
}

// ── Pacing: how far through its window each limit is ──

/// How long a limit's window is: 5 hours for the session, 7 days for the
/// weekly ones (all models, or one model's). Nil for a kind we don't know.
public func usageWindow(forKey key: String) -> TimeInterval? {
    let kind = key.components(separatedBy: ":")[0]
    if kind == "session" || kind == "five_hour" { return 5 * 3600 }
    if kind.hasPrefix("weekly") || kind.hasPrefix("seven_day") { return 7 * 86400 }
    return nil
}

/// Where "now" sits in a limit's window, as claude.ai's usage page shows it.
public struct UsagePace: Equatable, Sendable {
    public let elapsed: Double     // 0...1 of the window gone by: the marker on the bar
    public let nowText: String     // "Now: 4 hr 21 min of 5 hr", "Now: day 2 of 7"
    public let runsOutAt: Date?    // at this rate the limit is hit before it resets
}

public func usagePace(_ l: UsageLimit, now: Date) -> UsagePace? {
    guard let window = l.window, let reset = l.resetsAt else { return nil }
    let left = reset.timeIntervalSince(now)
    guard left > 0, left <= window + 300 else { return nil }   // a reset past or further than a window: no marker
    let done = max(0, window - left)
    let elapsed = min(1, done / window)
    let text: String
    if window >= 86400 {
        let days = Int(window / 86400)
        text = "Now: day \(min(days, Int(done / 86400) + 1)) of \(days)"
    } else {
        let mins = Int(done / 60), h = mins / 60, m = mins % 60
        let span = window < 3600 ? "\(Int(window / 60)) min" : "\(Int(window / 3600)) hr"
        text = "Now: " + (h > 0 ? "\(h) hr \(m) min" : "\(m) min") + " of " + span
    }
    // Straight-line projection, once there's enough of the window to judge
    // (5% of it) and some use to go on.
    var runsOut: Date?
    if l.percent > 0, l.percent < 100, elapsed >= 0.05 {
        let perSecond = l.percent / done
        let at = now.addingTimeInterval((100 - l.percent) / perSecond)
        if at < reset { runsOut = at }
    }
    return UsagePace(elapsed: elapsed, nowText: text, runsOutAt: runsOut)
}

/// Whether to ask for Claude's usage again: every 3 minutes, every minute while
/// the menu is open and showing it, and right after a limit resets (`resets`:
/// the times it gave), so an old 90% doesn't stay. After an answer that didn't
/// come, never sooner than the 3 minutes.
public func claudeUsageDue(lastAsked: Date?, menuOpen: Bool, failed: Bool, resets: [Date], now: Date) -> Bool {
    guard let last = lastAsked else { return true }
    let age = now.timeIntervalSince(last)
    if age > 180 { return true }
    if failed { return false }
    return menuOpen && age > 60 || age > 10 && resets.contains { $0 > last && $0 <= now }
}

// ── Usage in the menu bar ──

public enum MenuBarUsage: String, CaseIterable, Sendable {
    case off, session, week, both
    public var label: String {
        switch self {
        case .off: return "Off"
        case .session: return "Session"
        case .week: return "Week"
        case .both: return "Session and week"
        }
    }
}

public struct MenuBarUsageText: Equatable {
    public let text: String        // "38% · 71%"
    public let level: UsageLevel   // the worse of the two
    public let spoken: String      // "Claude: session 38%, week 71%"
}

/// The numbers beside the icon: how much of the 5-hour session and of the week
/// is used. Claude's, or Codex's when there are none of Claude's. A limit whose
/// window is over is left out until the next answer: its number is an old one.
public func menuBarUsage(_ show: MenuBarUsage, claude: [UsageLimit], codex: [UsageLimit], now: Date) -> MenuBarUsageText? {
    guard show != .off else { return nil }
    let who = claude.isEmpty ? "Codex" : "Claude"
    let limits = (claude.isEmpty ? codex : claude).filter { $0.resetsAt.map { $0 > now } ?? true }
    let session = limits.first { ($0.window ?? .infinity) < 86400 }
    let week = limits.first { $0.key == "weekly_all" || $0.key == "seven_day" } ?? limits.first { ($0.window ?? 0) >= 6 * 86400 }
    let shown = [show == .week ? nil : session.map { ("session", $0) }, show == .session ? nil : week.map { ("week", $0) }].compactMap { $0 }
    guard !shown.isEmpty else { return nil }
    func pct(_ l: UsageLimit) -> String { "\(Int(l.percent.rounded()))%" }
    let levels = shown.map { usageLevel(percent: $0.1.percent, severity: $0.1.severity) }
    return MenuBarUsageText(text: shown.map { pct($0.1) }.joined(separator: " · "),
                            level: levels.contains(.critical) ? .critical : levels.contains(.warning) ? .warning : .normal,
                            spoken: who + ": " + shown.map { "\($0.0) \(pct($0.1))" }.joined(separator: ", "))
}
