import Foundation

// ───────────────────────────── Lid-closed mode ─────────────────────────────
//
// Pure decision logic for "stay awake with the lid closed" (`pmset disablesleep`).
// The app feeds it the lid / power / Claude state every tick and applies the
// result; everything here is deterministic so it can be unit-tested.

/// A one-off "stay awake with the lid closed" session started from the menu.
public enum LidSession: Equatable {
    case untilLidOpens        // ends the next time the lid goes closed → open
    case until(Date)          // ends at a time
    case indefinite           // ends only when turned off
}

/// Why lid-closed mode was forced off despite something wanting it.
public enum LidGuard: String {
    case lowBattery, unplugged, hot
}

/// `batteryFloor` value meaning "never on battery, only on the charger".
public let lidOnlyPluggedIn = 100
/// The lowest battery limit there is: nothing Ephedrine does runs a battery flat.
public let minBatteryFloor = 10

/// How hot the Mac may get before lid-closed mode gives up. macOS has no
/// public °C reading; this is its thermal pressure, the one it throttles on.
public enum LidHeatLimit: String, CaseIterable {
    case warm, hot, veryHot
}

public func lidTooHot(_ t: ProcessInfo.ThermalState, limit: LidHeatLimit) -> Bool {
    switch limit {
    case .warm:    return t != .nominal
    case .hot:     return t == .serious || t == .critical
    case .veryHot: return t == .critical
    }
}

public struct LidState: Equatable {
    public var session: LidSession?
    public var lidWasClosed = false
    public var lastClaudeBusy = Date.distantPast
    /// Set when a guard forces lid mode off; stays set until the guard clears
    /// AND the lid is open, so a Mac that cooled down in a bag doesn't re-arm.
    public var tripped: LidGuard?
    public var closedSince: Date?
    public var capped = false          // the lid-shut cap already stopped Claude-driven mode this close
    public var nappingSince: Date?     // lid shut and the Mac not fully awake since then
    public init(session: LidSession? = nil) { self.session = session }

    /// A Remote Control check-in starts the lid-shut cap over, or work it
    /// picks up after hours asleep would be stopped at once.
    public mutating func restartClosedClock(now: Date) {
        if closedSince != nil { closedSince = now }
        capped = false
    }
}

public struct LidInputs {
    public var whileClaude: Bool      // the "While Claude is working" setting (and the master switch)
    public var claudeBusy: Bool       // Claude working, retrying, or waiting out a usage limit
    public var lidClosed: Bool
    public var onBattery: Bool
    public var batteryPercent: Int?   // nil = no battery / unknown
    public var batteryFloor: Int      // the battery setting (awakeBatteryFloor applies the 10% minimum)
    public var hot: Bool              // past the heat limit (lidTooHot)
    public var closedCap: TimeInterval   // Claude-driven mode stops once the lid's been shut this long; 0 = never
    public var checkIn: Bool         // a Remote Control check-in is open (RemoteCheckIn.isOpen)
    public var fullyAwake: Bool      // systemFullyAwake: false during a nap (DarkWake)
    public var now: Date
    public init(whileClaude: Bool, claudeBusy: Bool, lidClosed: Bool, onBattery: Bool,
                batteryPercent: Int?, batteryFloor: Int, hot: Bool, closedCap: TimeInterval = 0,
                checkIn: Bool = false, fullyAwake: Bool = true, now: Date) {
        self.whileClaude = whileClaude; self.claudeBusy = claudeBusy; self.lidClosed = lidClosed
        self.onBattery = onBattery; self.batteryPercent = batteryPercent; self.batteryFloor = batteryFloor
        self.hot = hot; self.closedCap = closedCap; self.checkIn = checkIn; self.fullyAwake = fullyAwake
        self.now = now
    }
}

public enum LidSessionEnd: String {
    case lidOpened, timeUp, lowBattery, unplugged, hot
}

public struct LidOutput: Equatable {
    public var disableSleep: Bool
    public var sessionEnded: LidSessionEnd?
    public var newlyTripped: LidGuard?    // report once per trip (notification)
    public var capReached = false         // the lid-shut cap just stopped Claude-driven mode (once per close)
    public var napRelease = false         // wanted, but the Mac is only napping with the lid shut, so let it sleep
}

/// Keep lid mode on this long after Claude stops, so the gap between turns,
/// subagents, or an auto-continue retry doesn't put the Mac to sleep.
public let lidClaudeLinger: TimeInterval = 60

/// A lid-shut nap is let go after this long, so one odd capabilities read
/// can't end lid mode on a Mac that's really awake.
public let lidNapRelease: TimeInterval = 15

public func stepLid(_ s: inout LidState, _ i: LidInputs) -> LidOutput {
    var out = LidOutput(disableSleep: false, sessionEnded: nil, newlyTripped: nil)
    let opened = s.lidWasClosed && !i.lidClosed
    if i.lidClosed && !s.lidWasClosed { s.closedSince = i.now }
    if !i.lidClosed { s.closedSince = nil; s.capped = false }
    s.lidWasClosed = i.lidClosed
    if i.claudeBusy { s.lastClaudeBusy = i.now }

    switch s.session {
    case .untilLidOpens? where opened:
        s.session = nil; out.sessionEnded = .lidOpened
    case .until(let end)? where i.now >= end:
        s.session = nil; out.sessionEnded = .timeUp
    default: break
    }

    var fromClaude = i.whileClaude
        && (i.claudeBusy || i.now.timeIntervalSince(s.lastClaudeBusy) < lidClaudeLinger)
    // The cap is a backstop for automatic mode (say, a stuck session that looks
    // busy forever); a session the user started runs as chosen.
    if fromClaude, i.closedCap > 0, let since = s.closedSince, i.now.timeIntervalSince(since) >= i.closedCap {
        fromClaude = false
        if !s.capped { s.capped = true; out.capReached = true }
    }
    let wanted = s.session != nil || fromClaude || i.checkIn
    let guardNow = lidGuard(i)

    if let g = guardNow, wanted || s.tripped != nil {
        if s.tripped == nil { out.newlyTripped = g }
        s.tripped = g
        if s.session != nil { s.session = nil; out.sessionEnded = LidSessionEnd(rawValue: g.rawValue) }
    } else if guardNow == nil && !i.lidClosed {
        s.tripped = nil
    }

    // Never hold a lid-shut nap (DarkWake): no screen, Low Power Mode, nothing
    // can type "continue", and Wi-Fi that drops may not come back. Only a
    // check-in still waiting for its full wake keeps one. On 2026-10-21 a
    // check-in that never got one left a usage-limit wait holding the Mac
    // half awake for 9h21m.
    let napping = i.lidClosed && !i.fullyAwake
    if !napping { s.nappingSince = nil } else if s.nappingSince == nil { s.nappingSince = i.now }
    let letGo = napping && !i.checkIn && i.now.timeIntervalSince(s.nappingSince ?? i.now) >= lidNapRelease

    out.disableSleep = s.tripped == nil && wanted && !letGo
    out.napRelease = s.tripped == nil && wanted && letGo
    return out
}

/// The battery or heat limit that says "sleep anyway" right now, if any.
public func lidGuard(_ i: LidInputs) -> LidGuard? {
    let floor = awakeBatteryFloor(i.batteryFloor)
    let unplugged = i.onBattery && floor >= lidOnlyPluggedIn
    let low = i.onBattery && (i.batteryPercent.map { $0 <= floor } ?? false)
    return i.hot ? .hot : unplugged ? .unplugged : low ? .lowBattery : nil
}

/// On battery at or below this, Ephedrine stops keeping the Mac awake for
/// anything ("I'm leaving", Stay awake, Claude, lid mode, usage-limit waits),
/// so a night on battery can't end with a dead Mac. The battery setting, never
/// under 10%; `lidOnlyPluggedIn` means never on battery at all.
public func awakeBatteryFloor(_ setting: Int) -> Int {
    setting >= lidOnlyPluggedIn ? lidOnlyPluggedIn : max(minBatteryFloor, setting)
}

/// Latches when the battery reaches the floor and holds until the Mac is
/// plugged in, so hovering around the floor can't flip keep-awake on and off.
public struct BatteryStop: Equatable {
    public private(set) var stopped = false
    public init() {}

    /// True only at the moment it stops (to log and notify once).
    public mutating func step(onBattery: Bool, percent: Int?, floor: Int) -> Bool {
        if !onBattery { stopped = false; return false }
        guard !stopped, let p = percent, p <= floor else { return false }
        stopped = true
        return true
    }
}

/// A limit says "sleep anyway" now, or tripped earlier and holds until the lid opens.
public func lidGuardActive(_ s: LidState, _ i: LidInputs) -> Bool {
    lidGuard(i) != nil || s.tripped != nil
}

/// Whether Claude working would keep the Mac awake with the lid shut right
/// now: keep-awake (`enabled`) and "While Claude is working" (`i.whileClaude`)
/// on, no battery or heat stop latched, and no lid limit in the way, now or
/// tripped earlier ("Only on the charger" on battery among them).
public func claudeCanHoldLid(enabled: Bool, batteryStopped: Bool, heatStopped: Bool, _ s: LidState, _ i: LidInputs) -> Bool {
    enabled && i.whileClaude && !batteryStopped && !heatStopped && !lidGuardActive(s, i)
}

// ── Remote Control check-ins ──
//
// `claude remote-control` asks Anthropic for new messages; nothing can reach a
// sleeping Mac. With the lid shut, macOS still naps awake every 10 to 18
// minutes (a DarkWake: no screen, no Wi-Fi). A check-in turns one of those naps
// into a full wake for `window`, so Remote Control can fetch what was sent from
// a phone. If Claude starts working, Claude-driven lid mode keeps the Mac awake
// as usual; if not, the window closes and it sleeps again. On the charger only.

public enum CheckInEnd: String {
    case windowOver, noFullWake, lidOpened, turnedOff, guarded
}

public enum CheckInEvent: Equatable {
    case started                          // switch sleep off and ask for a full wake
    case fullyAwake(after: TimeInterval)
    case ended(CheckInEnd)
}

public struct CheckInInputs {
    public var enabled: Bool          // the setting, lid setup, and Claude-driven lid mode all on
    public var lidClosed: Bool
    public var fullyAwake: Bool       // systemFullyAwake: false during a nap
    public var sleepStarting: Bool    // macOS announced a sleep in the last minute
    public var externalDisplay: Bool
    public var guarded: Bool          // lidGuard says sleep anyway
    public var onBattery: Bool        // no check-ins: a nap on battery never becomes a full wake
    public var now: Date
    public init(enabled: Bool, lidClosed: Bool, fullyAwake: Bool, sleepStarting: Bool,
                externalDisplay: Bool, guarded: Bool, onBattery: Bool = false, now: Date) {
        self.enabled = enabled; self.lidClosed = lidClosed; self.fullyAwake = fullyAwake
        self.sleepStarting = sleepStarting; self.externalDisplay = externalDisplay
        self.guarded = guarded; self.onBattery = onBattery; self.now = now
    }
}

public struct RemoteCheckIn: Equatable {
    /// Fully awake this long, waiting for a message.
    public static let window: TimeInterval = 120
    /// A nap that hasn't become a full wake by now won't (on 2026-10-05 sleep
    /// switched off inside a nap held the Mac there, no Wi-Fi, for 74 minutes).
    public static let fullWakeTimeout: TimeInterval = 30
    /// Between check-ins, so clustered naps don't each wake the Mac.
    public static let spacing: TimeInterval = 300
    /// Not right as the lid closes: capabilities drop the same way while it falls asleep.
    public static let afterClose: TimeInterval = 60

    public private(set) var startedAt: Date?
    public private(set) var awakeAt: Date?
    public private(set) var lastStart = Date.distantPast
    private var closedSince: Date?
    public init() {}

    /// Holding the Mac awake (feeds LidInputs.checkIn).
    public var isOpen: Bool { startedAt != nil }

    /// Call every tick.
    public mutating func step(_ i: CheckInInputs) -> CheckInEvent? {
        if !i.lidClosed { closedSince = nil } else if closedSince == nil { closedSince = i.now }
        if let start = startedAt {
            let end: CheckInEnd?
            if !i.lidClosed { end = .lidOpened }
            else if !i.enabled { end = .turnedOff }
            else if i.guarded { end = .guarded }
            else if let awake = awakeAt { end = i.now.timeIntervalSince(awake) >= Self.window ? .windowOver : nil }
            else if i.fullyAwake { awakeAt = i.now; return .fullyAwake(after: i.now.timeIntervalSince(start)) }
            else { end = i.now.timeIntervalSince(start) >= Self.fullWakeTimeout ? .noFullWake : nil }
            guard let e = end else { return nil }
            cancel()
            return .ended(e)
        }
        // Not on battery: macOS never turned a lid-shut nap on battery into a
        // full wake (0 of 323, Oct 13 to 21; 39 of 39 on the charger).
        guard i.enabled, i.lidClosed, !i.fullyAwake, !i.sleepStarting, !i.externalDisplay, !i.guarded,
              !i.onBattery, let closed = closedSince, i.now.timeIntervalSince(closed) >= Self.afterClose,
              i.now.timeIntervalSince(lastStart) >= Self.spacing else { return nil }
        startedAt = i.now; awakeAt = nil; lastStart = i.now
        return .started
    }

    /// Drop an open check-in (say the sleep switch failed). Spacing still applies.
    public mutating func cancel() { startedAt = nil; awakeAt = nil }
}

/// Re-asks macOS to sleep when it should be asleep but isn't. macOS only
/// clamshell-sleeps at the moment the lid closes: switching disablesleep off
/// with the lid already shut leaves the Mac awake until something asks, and on
/// 2026-10-07 the one request went unanswered, leaving it awake in the dark for up to 55 minutes.
public struct LidSleepWatch {
    public static let settle: TimeInterval = 20      // give a normal sleep time to start first
    public static let retryEvery: TimeInterval = 60
    private var stuckSince: Date?
    private var lastRequest = Date.distantPast
    public init() {}

    /// True when it's time to request sleep (again). `sleepStarting`: macOS
    /// announced a sleep that hasn't happened yet (it can take 30s).
    public mutating func step(lidClosed: Bool, sleepDisabled: Bool, fullyAwake: Bool,
                              externalDisplay: Bool, lidWanted: Bool, sleepStarting: Bool, now: Date) -> Bool {
        guard lidClosed, !sleepDisabled, fullyAwake, !externalDisplay, !lidWanted, !sleepStarting else {
            stuckSince = nil; return false
        }
        let since = stuckSince ?? now
        stuckSince = since
        guard now.timeIntervalSince(since) >= Self.settle,
              now.timeIntervalSince(lastRequest) >= Self.retryEvery else { return false }
        lastRequest = now
        return true
    }
}

/// Menu/status wording for a session.
public func lidSessionText(_ s: LidSession, now: Date) -> String {
    switch s {
    case .untilLidOpens: return "until you open the lid"
    case .indefinite:    return "until you turn it off"
    case .until(let d):  return "until \(clockStr(d)) (\(fmtDuration(Int(d.timeIntervalSince(now)))) left)"
    }
}

/// "7h 05m", "45m", "30s": for spans too long for fmtCountdown's m:ss.
public func fmtDuration(_ secs: Int) -> String {
    let s = max(0, secs)
    if s < 60 { return "\(s)s" }
    let m = (s + 59) / 60   // round up: "1m left" until it's really gone
    return m >= 60 ? String(format: "%dh %02dm", m / 60, m % 60) : "\(m)m"
}

/// The next `count` whole hours after `now` (for the "Until…" submenu).
public func nextWholeHours(after now: Date, count: Int, calendar: Calendar = .current) -> [Date] {
    guard let top = calendar.dateInterval(of: .hour, for: now)?.start else { return [] }
    return (1...max(1, count)).compactMap { calendar.date(byAdding: .hour, value: $0, to: top) }
}

/// The sudoers drop-in that lets the app flip `disablesleep` and the battery
/// profile's Low Power Mode without a password. Only these four exact command
/// lines are allowed.
public func lidSudoersRule(user: String) -> String {
    "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, "
        + "/usr/bin/pmset -b lowpowermode 0, /usr/bin/pmset -b lowpowermode 1\n"
}

/// The next moment at `time`'s hour:minute strictly after `now` (today, else tomorrow).
public func nextOccurrence(ofTimeIn time: Date, after now: Date, calendar: Calendar = .current) -> Date {
    let hm = calendar.dateComponents([.hour, .minute], from: time)
    let today = calendar.date(bySettingHour: hm.hour ?? 0, minute: hm.minute ?? 0, second: 0, of: now) ?? now
    return today > now ? today : (calendar.date(byAdding: .day, value: 1, to: today) ?? today)
}

/// Applies on/off changes to a slow external switch (`sudo pmset`) strictly in
/// order on one serial queue, so a synchronous "off" at quit can never be
/// overtaken by an earlier asynchronous "on" that's still running.
public final class SerialSwitch {
    private let queue: DispatchQueue
    private let apply: (Bool) -> Bool

    public init(label: String, apply: @escaping (Bool) -> Bool) {
        queue = DispatchQueue(label: label)
        self.apply = apply
    }
    /// `done` runs on the switch's queue with whether the change worked.
    public func setAsync(_ on: Bool, done: @escaping (Bool) -> Void) {
        queue.async { [apply] in done(apply(on)) }
    }
    /// Waits for anything queued before it. Keep slow work (dialogs) off this
    /// queue: quit and sleep wait on it.
    @discardableResult
    public func setSync(_ on: Bool) -> Bool { queue.sync { apply(on) } }
}

// ── Background reasons on battery ──

/// Only wait out usage limits resetting within this (session limits are ≤5h).
public let limitWaitCap: TimeInterval = 6 * 3600
/// Stay awake this long past a reset so the resume can land.
public let limitWaitGrace: TimeInterval = 5 * 60
/// On battery, a usage-limit wait keeps the Mac awake only this close to the reset.
public let limitWaitOnBattery: TimeInterval = 3600

/// Whether scheduled usage-limit resumes (reset + 1 min each) keep the Mac
/// awake now. On 2026-10-13 a 4h40m wait held it awake on battery from 80%
/// down to the battery limit; on battery only a reset within the hour counts.
public func limitWaitHolds(resumeAts: [Date], now: Date, onBattery: Bool) -> Bool {
    resumeAts.contains { at in
        now < at + limitWaitGrace && (!onBattery || at.timeIntervalSince(now) <= limitWaitOnBattery)
    }
}

/// On battery, an owner whose last input was this recent counts as at the Mac.
public let limitWaitPresence: TimeInterval = 5 * 60

/// Whether scheduled usage-limit resumes want lid mode (sleep off with the lid
/// shut). Lid mode has to be on before the lid closes: a Mac that has
/// clamshell-slept on battery can't be woken fully again. So on battery a wait
/// of any length wants it while the lid is shut or the owner is at the Mac, not
/// only in its last hour. Walk away with the lid open and macOS idle-sleeps as
/// before. 2026-10-20: limit at 23:24, reset at 1:30, lid closed at 00:29 with
/// lid mode off, and the Mac slept through the reset.
public func limitWaitHoldsLid(resumeAts: [Date], now: Date, onBattery: Bool, lidShut: Bool, userIdle: TimeInterval) -> Bool {
    limitWaitHolds(resumeAts: resumeAts, now: now, onBattery: onBattery)
        || ((lidShut || userIdle < limitWaitPresence) && resumeAts.contains { now < $0 + limitWaitGrace })
}

/// "Also keep awake while…" detectors have no end of their own (a dev server
/// runs all day; one held the Mac awake 12.6 hours on 2026-10-09). On battery
/// they get an hour, then the Mac may sleep. The activity stopping or the
/// charger coming and going starts the hour over.
public struct DetectorBatteryCap {
    public static let limit: TimeInterval = 3600
    private var used: TimeInterval = 0   // time awake with the detector active, on battery
    private var last: Date?
    public init() {}

    /// Call every tick while a detector could hold the Mac. Only time awake
    /// counts: a gap between calls (the Mac slept, or Claude was holding it
    /// anyway) uses none of the hour. On 2026-11-30 the hour ran out on the
    /// wall clock with the lid shut, leaving the command no time after the wake.
    public mutating func allows(active: Bool, onBattery: Bool, now: Date) -> Bool {
        guard active, onBattery else { used = 0; last = nil; return active }
        if let l = last {
            let dt = now.timeIntervalSince(l)
            if dt > 0, dt <= AwaySleep.gap { used += dt }
        }
        last = now
        return used < Self.limit
    }
}

/// The detectors' last answer. A scan is three `ps` runs (about 0.3 s of CPU), so
/// it runs off the main thread, and only while nothing else holds the Mac: not
/// while Claude works or Stay awake is on, when the answer is thrown away.
///
/// Straight after such a hold there's no answer yet. Counting that as "nothing
/// running" armed the sleep countdown, and the scan started on that tick cancelled
/// it 3 s later (at least 39 times from Oct 22 to Nov 5, pre-sleep notification and all).
/// So the Mac stays held until the first scan after the hold answers: at most
/// `maxWait`, and never in a nap, where nothing is scanned.
public struct DetectorWatch {
    public static let maxWait: TimeInterval = 15
    /// Scanning on every 3 s tick cost about 10% of a core whenever Claude wasn't working.
    public static let rescanEvery: TimeInterval = 30
    /// Idle this long, the Mac can sleep soon (macOS's own timer can be a minute).
    public static let idleSoon: TimeInterval = 30
    /// What the last answer found running, nil for nothing (or no answer yet).
    public private(set) var label: String?
    private var answered = false
    private var generation = 0
    private var waitingSince: Date?
    private var lastScanAt: Date?

    public init() {}

    /// Claude or Stay awake holds the Mac, or the detectors are off.
    public mutating func hold() {
        label = nil; answered = false; waitingSince = nil
        generation += 1   // a scan already running answers for before the hold
    }

    /// Whether to start a scan this tick. Every tick until one answers after a
    /// hold, and every tick while nothing is found and the Mac could sleep soon
    /// (the owner idle, or the sleep countdown near its end), so something started
    /// a moment ago still keeps it awake. Not while a usage-limit wait or Claude
    /// seen on screen holds it anyway (`othersHold`): that can last hours.
    /// Otherwise every `rescanEvery`.
    public func scanDue(now: Date, userIdle: TimeInterval, sleepSoon: Bool, othersHold: Bool) -> Bool {
        guard answered, let last = lastScanAt else { return true }
        if label == nil && !othersHold && (sleepSoon || userIdle >= Self.idleSoon) { return true }
        return now.timeIntervalSince(last) >= Self.rescanEvery
    }

    /// A scan is starting. Pass the token back to `answer`.
    public mutating func scanStarting(now: Date) -> Int { lastScanAt = now; return generation }

    public mutating func answer(token: Int, label: String?) {
        guard token == generation else { return }
        self.label = label; answered = true
    }

    /// No answer since the hold ended yet, so keep holding: only when the Mac was
    /// held on the previous tick and is fully awake, and for at most `maxWait`.
    public mutating func waiting(wasBlocked: Bool, fullyAwake: Bool, now: Date) -> Bool {
        if answered { return false }
        let since = waitingSince ?? now
        waitingSince = since
        return wasBlocked && fullyAwake && now.timeIntervalSince(since) < Self.maxWait
    }
}

/// The version of the sudoers rule this build installs (2 added Low Power Mode).
public let lidRuleVersion = 2

/// Lid setup is installed but was done by an older build (or before the app
/// kept a stamp): the Low Power Mode rule may be missing, so offer to re-run it.
public func lidRuleNeedsRerun(setupInstalled: Bool, stamp: String?) -> Bool {
    guard setupInstalled else { return false }
    return stamp?.trimmingCharacters(in: .whitespacesAndNewlines) != "\(lidRuleVersion)"
}

/// What Settings says under a password field. Never the password itself.
public enum SavedPasswordState: Equatable { case found, missing, unreadable }

public func savedPasswordLine(_ state: SavedPasswordState) -> String {
    switch state {
    case .found: return "A password is saved"
    case .missing: return "No password saved"
    case .unreadable: return "A password is saved but Ephedrine can't read it. Enter it again."
    }
}

public func passwordFieldPlaceholder(_ state: SavedPasswordState, empty: String) -> String {
    state == .found ? "Saved (hidden). Type a new one to replace it" : empty
}

/// How far Settings' clock can trail a Save: a tick (once a second), plus room for a late one.
public let settingsClockLag: TimeInterval = 1.5

/// The "Saved" label shows for 4 seconds after Save. `now` is Settings' clock,
/// which can be up to a tick behind `savedAt`, so the label still shows at once.
public func savedLabelVisible(savedAt: Date?, now: Date) -> Bool {
    guard let savedAt else { return false }
    let d = now.timeIntervalSince(savedAt)
    return d >= -settingsClockLag && d < 4
}
