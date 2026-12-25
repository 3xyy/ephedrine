import Foundation

// Control from other apps (Raycast, Shortcuts, scripts): ephedrine:// links in,
// ~/.claude/ephedrine/status.json out. Any app, or a web page after the
// browser's "Open Ephedrine?" prompt, can open a link, so only these exact
// routes are taken, numbers are range-checked, and nothing from a link is
// ever used as a path, a command or a setting value.

public enum ControlSwitch: String, Equatable, Sendable { case on, off, toggle }

public enum ControlCommand: Equatable, Sendable {
    case stayAwakeIndefinitely
    case stayAwake(minutes: Int)
    case addStayAwake(minutes: Int)
    case stayAwakeOff
    case away(ControlSwitch)
    case keepAwake(ControlSwitch)   // "Keep awake while agents work" (settings.enabled)
    case openSettings
    case openMessages

    /// For the log.
    public var summary: String {
        switch self {
        case .stayAwakeIndefinitely: return "stay awake until turned off"
        case .stayAwake(let m): return "stay awake \(m) min"
        case .addStayAwake(let m): return "add \(m) min"
        case .stayAwakeOff: return "turn stay awake off"
        case .away(let s): return "I'm leaving \(s.rawValue)"
        case .keepAwake(let s): return "keep awake while agents work \(s.rawValue)"
        case .openSettings: return "open Settings"
        case .openMessages: return "open Messages"
        }
    }
}

/// The longest Stay awake a link can ask for: the Custom panel's 30 days.
public let controlMaxMinutes = 30 * 24 * 60

/// ephedrine://stay-awake[?minutes=N], stay-awake/add?minutes=N, stay-awake/off,
/// away/on|off|toggle, keep-awake/on|off|toggle, messages, settings. Anything else is
/// refused with the reason (for the log).
public func parseControlURL(_ url: URL) -> Result<ControlCommand, ControlURLError> {
    guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
          c.scheme?.lowercased() == "ephedrine" else { return .failure(.notOurs) }
    guard c.user == nil, c.password == nil, c.port == nil, c.fragment == nil else { return .failure(.unexpectedPart) }
    let route = (c.host ?? "").lowercased()
    let rest = c.path.split(separator: "/").map { $0.lowercased() }
    guard rest.count <= 1 else { return .failure(.unknownRoute) }
    let sub = rest.first

    let items = c.queryItems ?? []
    if items.contains(where: { $0.name != "minutes" }) { return .failure(.unexpectedQuery) }
    let minuteItems = items.filter { $0.name == "minutes" }
    guard minuteItems.count <= 1 else { return .failure(.unexpectedQuery) }
    var minutes: Int?
    if let item = minuteItems.first {
        guard let v = item.value, v.allSatisfy(\.isNumber), let n = Int(v),
              (1...controlMaxMinutes).contains(n) else { return .failure(.badMinutes) }
        minutes = n
    }
    func noMinutes(_ cmd: ControlCommand) -> Result<ControlCommand, ControlURLError> {
        minutes == nil ? .success(cmd) : .failure(.unexpectedQuery)
    }
    func onOff(_ make: (ControlSwitch) -> ControlCommand) -> Result<ControlCommand, ControlURLError> {
        guard let s = sub.flatMap(ControlSwitch.init(rawValue:)) else { return .failure(.unknownRoute) }
        return noMinutes(make(s))
    }

    switch route {
    case "stay-awake":
        switch sub {
        case nil: return .success(minutes.map { .stayAwake(minutes: $0) } ?? .stayAwakeIndefinitely)
        case "add": return minutes.map { .success(.addStayAwake(minutes: $0)) } ?? .failure(.badMinutes)
        case "off": return noMinutes(.stayAwakeOff)
        default: return .failure(.unknownRoute)
        }
    case "away": return onOff { .away($0) }
    case "keep-awake": return onOff { .keepAwake($0) }
    case "messages": return sub == nil ? noMinutes(.openMessages) : .failure(.unknownRoute)
    case "settings": return sub == nil ? noMinutes(.openSettings) : .failure(.unknownRoute)
    default: return .failure(.unknownRoute)
    }
}

/// Raycast says what it did itself (its HUD), so it needs no second notice.
public let raycastBundleID = "com.raycast.macos"

/// Whether to tell the owner that a link turned the main switch off. Unlike
/// the rest, that one shows nowhere until the Mac sleeps under a working
/// agent, and a web page can ask for it (after the browser's prompt).
public func linkNeedsNotice(enabledBefore: Bool, enabledNow: Bool, sender: String) -> Bool {
    enabledBefore && !enabledNow && sender != raycastBundleID
}

public enum ControlURLError: String, Error, Equatable, Sendable {
    case notOurs = "not an ephedrine:// link"
    case unexpectedPart = "has a user, port or fragment"
    case unknownRoute = "unknown command"
    case unexpectedQuery = "unexpected parameters"
    case badMinutes = "minutes must be a whole number from 1 to 43200"
}

/// What other apps can read in ~/.claude/ephedrine/status.json.
public struct ControlStatus: Codable, Equatable, Sendable {
    public struct StayAwake: Codable, Equatable, Sendable {
        public var until: Date?        // a timer
        public var indefinite: Bool    // until turned off
        public init(until: Date?, indefinite: Bool) { self.until = until; self.indefinite = indefinite }
        private enum CodingKeys: String, CodingKey { case until, indefinite }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(until, forKey: .until); try c.encode(indefinite, forKey: .indefinite)
        }
    }
    /// One Claude usage limit, as in the menu. A reader works out the "Now"
    /// mark itself from resetsAt and windowSeconds: written here it would
    /// change every second.
    public struct Usage: Codable, Equatable, Sendable {
        public var label: String
        public var percent: Double
        public var resetsAt: Date?
        public var windowSeconds: Double?   // 5 hours, 7 days; null for a kind we don't know
        public init(_ l: UsageLimit) {
            label = l.label; percent = l.percent; resetsAt = l.resetsAt; windowSeconds = l.window
        }
        private enum CodingKeys: String, CodingKey { case label, percent, resetsAt, windowSeconds }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(label, forKey: .label); try c.encode(percent, forKey: .percent)
            try c.encode(resetsAt, forKey: .resetsAt); try c.encode(windowSeconds, forKey: .windowSeconds)
        }
    }
    /// An agent that asked something and has no answer yet.
    public struct Waiting: Codable, Equatable, Sendable {
        public var agent: String, kind: String, folder: String?, since: Date
        public init(_ w: SessionWait) {
            agent = agentForSession(w.session).displayName; kind = w.kind.rawValue; folder = w.folder; since = w.since
        }
        private enum CodingKeys: String, CodingKey { case agent, kind, folder, since }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(agent, forKey: .agent); try c.encode(kind, forKey: .kind)
            try c.encode(folder, forKey: .folder); try c.encode(since, forKey: .since)
        }
    }
    public var format = 1
    public var version: String        // Ephedrine's version
    public var pid: Int32             // a reader treats a dead pid as "not running"
    public var enabled: Bool          // keep awake while agents work
    public var keepingAwake: Bool
    public var headline: String       // the menu card's first line
    public var detail: String?
    public var stayAwake: StayAwake?
    public var away: Bool
    public var workingSessions: Int
    public var workingAgents: [String]
    public var waiting: [Waiting]     // the longest wait first
    public var usage: [Usage]         // empty until the menu's usage has been fetched
    public var updatedAt: Date

    public init(version: String, pid: Int32, enabled: Bool, keepingAwake: Bool, headline: String, detail: String?,
                stayAwake: StayAwake?, away: Bool, workingSessions: Int, workingAgents: [String], waiting: [Waiting],
                usage: [Usage], updatedAt: Date) {
        self.version = version; self.pid = pid; self.enabled = enabled; self.keepingAwake = keepingAwake
        self.headline = headline; self.detail = detail; self.stayAwake = stayAwake; self.away = away
        self.workingSessions = workingSessions; self.workingAgents = workingAgents; self.waiting = waiting; self.usage = usage; self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, pid, enabled, keepingAwake, headline, detail, stayAwake, away, workingSessions, workingAgents,
             waiting, usage, updatedAt
    }

    /// Every key, always: an empty `detail` or `stayAwake` is written as null
    /// (Codable would leave it out), so readers see one fixed shape.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format); try c.encode(version, forKey: .version); try c.encode(pid, forKey: .pid)
        try c.encode(enabled, forKey: .enabled); try c.encode(keepingAwake, forKey: .keepingAwake)
        try c.encode(headline, forKey: .headline); try c.encode(detail, forKey: .detail)
        try c.encode(stayAwake, forKey: .stayAwake); try c.encode(away, forKey: .away)
        try c.encode(workingSessions, forKey: .workingSessions); try c.encode(workingAgents, forKey: .workingAgents)
        try c.encode(waiting, forKey: .waiting); try c.encode(usage, forKey: .usage); try c.encode(updatedAt, forKey: .updatedAt)
    }

    public func encoded() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return (try? e.encode(self)) ?? Data()
    }

    public static func decode(_ data: Data) -> ControlStatus? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(ControlStatus.self, from: data)
    }

    /// Everything but the time and the wording, which follow the clock
    /// ("Awake for 41:02 more"): a change here is worth a write at once.
    func sameState(as o: ControlStatus) -> Bool {
        var a = self, b = o
        a.updatedAt = .distantPast; b.updatedAt = .distantPast
        a.headline = ""; b.headline = ""; a.detail = nil; b.detail = nil
        return a == b
    }
}

/// Whether to rewrite status.json: at once when the state or the wording
/// changes, otherwise at most every `every` seconds for numbers that only
/// follow the clock, so a 3 s tick doesn't rewrite the file all day.
/// `there`: whether the file still exists (someone may have deleted it).
public func statusWriteDue(last: ControlStatus?, lastWrite: Date?, there: Bool = true, next: ControlStatus, now: Date,
                           every: TimeInterval = 30) -> Bool {
    guard there, let last, let lastWrite else { return true }
    if !next.sameState(as: last) { return true }
    if next.headline == last.headline && next.detail == last.detail { return false }
    // "Idle, sleeping in 0:12" to "Sleeping in 9s" is over before the next turn.
    func words(_ s: String?) -> String { (s ?? "").filter { !$0.isNumber && $0 != ":" } }
    if words(next.headline) != words(last.headline) || words(next.detail) != words(last.detail) { return true }
    return now.timeIntervalSince(lastWrite) >= every
}
