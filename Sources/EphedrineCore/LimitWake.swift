import Foundation

// A usage-limit wait the Mac slept into. On battery a wait holds the Mac only
// in its last hour (limitWaitHolds), so with the lid open and the owner away
// macOS idle-sleeps first and nothing wakes it: on 2026-11-28 a reset at
// 7:50 PM passed with the Mac asleep since 5:47 PM and "continue" was never
// typed. A sleeping Mac still naps every few minutes, and the app's tick runs
// in those naps. So at the first nap after the resume time, with the lid
// open, Ephedrine asks for a full wake, holds it a few minutes, and the scan
// types "continue". A nap that won't become a full wake is let go.

/// What to do about a usage-limit resume whose time has come.
public enum LimitResumeStep: Equatable, Sendable {
    case wait             // the Mac is napping: decide once it's properly awake
    case missed           // the reset passed while the Mac slept, and the owner woke it: type nothing
    case claudeContinues  // Claude Code continues by itself
    case type
    case notAtPrompt
}

/// `sinceDue`: seconds since the resume time. More than limitWaitGrace is
/// late: the Mac was asleep. Late, nothing is typed unless Ephedrine made
/// this wake for it (`wokenForIt`); hours on, the owner is back and may be
/// doing something else in that session. Claude Code's own "continuing
/// automatically" counts while it's on time or still showing: a late wake can
/// find it over, waiting for Enter.
public func limitResumeStep(sinceDue: TimeInterval, fullyAwake: Bool, wokenForIt: Bool, claudeResumes: Bool,
                            autoResumeShowing: Bool, atPlainPrompt: Bool) -> LimitResumeStep {
    let late = sinceDue > limitWaitGrace
    if late && !fullyAwake { return .wait }
    if late && !wokenForIt { return .missed }
    if claudeResumes && (!late || autoResumeShowing) { return .claudeContinues }
    return atPlainPrompt ? .type : .notAtPrompt
}

/// The sleep countdown and its "Sleeping in 10s" notice wait until the Mac has
/// been fully awake this long. A notification can wake a napping Mac fully for
/// a couple of seconds, which is no time to announce a sleep in.
public let wakeSettle: TimeInterval = 15

public func awakeLongEnoughToCountDown(sinceFullWake: TimeInterval) -> Bool { sinceFullWake >= wakeSettle }

/// The earliest resume time that has come, among those not handled yet.
public func limitResumeDue(_ unhandled: [Date], now: Date) -> Date? {
    unhandled.filter { $0 <= now }.min()
}

public enum LimitWakeEvent: Equatable, Sendable {
    case started                          // ask for a full wake
    case fullyAwake(after: TimeInterval)
    case gaveUp                           // still napping, or told to stop: nothing is held
    case over                             // the hold after the wake has run out
}

public struct LimitWakeInputs {
    public var due: Date?           // limitResumeDue: a resume time that has come and isn't handled
    /// Keep-awake and the setting are on, the lid is open, and nothing says stop
    /// (the battery limit, a heat stop, Claude paused for the battery). "I'm
    /// leaving" doesn't stop it: the apps stay paused and the screen goes back off.
    public var allowed: Bool
    public var fullyAwake: Bool     // systemFullyAwake: false in a nap
    public var sleepStarting: Bool  // macOS announced a sleep in the last minute
    public var now: Date
    public init(due: Date?, allowed: Bool, fullyAwake: Bool, sleepStarting: Bool, now: Date) {
        self.due = due; self.allowed = allowed; self.fullyAwake = fullyAwake
        self.sleepStarting = sleepStarting; self.now = now
    }
}

public struct LimitWake: Equatable {
    /// A nap that hasn't become a full wake by now won't (as for check-ins).
    public static let fullWakeTimeout: TimeInterval = 30
    /// Between tries, so clustered naps don't each ask.
    public static let spacing: TimeInterval = 300
    /// How long after the resume time a nap is still used. Later than that
    /// the limit is the owner's to pick up.
    public static let window: TimeInterval = 3600
    /// Awake this long after the wake: a minute for the network before
    /// anything is typed, then a scan or two. Claude working takes over from
    /// there. Each resume gets one such wake, typed or not, so a pane that
    /// can't be read doesn't have the Mac woken at nap after nap.
    public static let hold: TimeInterval = 240

    private var startedAt: Date?
    private var awakeAt: Date?
    private var lastStart = Date.distantPast
    private var askingFor: Date?   // the resume time this try is for
    private var served: Date?      // the resume time that already got its full wake: one each
    public init() {}

    /// Asked for a full wake and not there yet: ask again each tick.
    public var asking: Bool { startedAt != nil && awakeAt == nil }
    /// Woke the Mac for a resume: keep it awake, and the scan may type late.
    public var holding: Bool { awakeAt != nil }

    /// Call every tick.
    public mutating func step(_ i: LimitWakeInputs) -> LimitWakeEvent? {
        if let start = startedAt {
            if let awake = awakeAt {
                guard !i.allowed || i.now.timeIntervalSince(awake) >= Self.hold else { return nil }
                startedAt = nil; awakeAt = nil
                return .over
            }
            if i.allowed && i.fullyAwake {
                awakeAt = i.now; served = askingFor
                return .fullyAwake(after: i.now.timeIntervalSince(start))
            }
            guard !i.allowed || i.now.timeIntervalSince(start) >= Self.fullWakeTimeout else { return nil }
            startedAt = nil
            return .gaveUp
        }
        guard let due = i.due, due != served, i.allowed, !i.fullyAwake, !i.sleepStarting,
              due <= i.now, i.now.timeIntervalSince(due) <= Self.window,
              i.now.timeIntervalSince(lastStart) >= Self.spacing else { return nil }
        startedAt = i.now; lastStart = i.now; askingFor = due
        return .started
    }
}
