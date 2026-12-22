import Foundation

// Sound effects: which events have one, which Claude session just finished,
// and whether a sound may play right now. The app plays them itself (NSSound)
// rather than as notification sounds, so "done" needs no banner.

/// The moments Ephedrine can mark with a sound. Each has its own choice in
/// Settings › Sounds; "" means none.
public enum SoundEvent: String, CaseIterable, Sendable {
    case needsYou, sessionDone, allDone, sleepSoon, battery, usage, attention

    public var label: String {
        switch self {
        case .needsYou: return "An agent needs you"
        case .sessionDone: return "A session finishes"
        case .allDone: return "Every session has finished"
        case .sleepSoon: return "About to sleep"
        case .battery: return "Battery limit"
        case .usage: return "Usage limit"
        case .attention: return "Something went wrong"
        }
    }

    public var detail: String {
        switch self {
        case .needsYou:
            return "Claude Code, Codex or OpenCode asked you something or wants permission, and you haven't answered for 6 seconds."
        case .sessionDone:
            return "One agent is done with its turn and waiting for you. Turns shorter than \(Int(SessionWatch.minTurn)) seconds stay quiet."
        case .allDone:
            return "The last agent still working is done. Set to None, it sounds like any other session finishing."
        case .sleepSoon: return "Comes with the notice that the Mac sleeps in a few seconds."
        case .battery: return "The battery reached your limit, or the agents are about to be paused to save it."
        case .usage: return "Your usage passed the alert level. With “Continue after a usage limit resets” on, also when a session hits its limit."
        case .attention:
            return "Auto-continue gave up, the Mac got too hot, lid-closed mode stopped, or the cmux password needs saving again."
        }
    }

    /// One of the sounds that come with macOS.
    public var defaultSound: String {
        switch self {
        case .needsYou: return "Ping"
        case .sessionDone: return "Glass"
        case .allDone: return ""
        case .sleepSoon: return "Purr"
        case .battery: return "Submarine"
        case .usage: return "Funk"
        case .attention: return "Basso"
        }
    }
}

/// The names to offer, from the file names in the sound folders (macOS's own
/// and the owner's ~/Library/Sounds): what NSSound(named:) can find.
public func soundNames(inFolders folders: [[String]]) -> [String] {
    let kinds: Set = ["aiff", "aif", "wav", "caf", "mp3", "m4a"]
    var names = Set<String>()
    for file in folders.joined() where !file.hasPrefix(".") {
        let url = URL(fileURLWithPath: file)
        if kinds.contains(url.pathExtension.lowercased()) { names.insert(url.deletingPathExtension().lastPathComponent) }
    }
    return names.sorted { ($0.lowercased(), $0) < ($1.lowercased(), $1) }
}

public enum SessionsFinished: Equatable, Sendable {
    case one    // a session finished, others are still working
    case last   // it was the last one working
}

/// The last session to finish gets the "everything finished" sound when one
/// is chosen, otherwise the same sound as any other session.
public func doneEvent(_ finished: SessionsFinished, allDoneSound: String) -> SoundEvent {
    finished == .last && !allDoneSound.isEmpty ? .allDone : .sessionDone
}

/// Tells when a Claude Code session has finished its turn, from the hook
/// markers alone (no hook changes). Stepped once per tick with the sessions
/// that have a live marker and each one's latest expiry.
///
/// A session whose markers are gone *before* they expire was cleared by the
/// Stop hook: done. Gone at or after the expiry, the lease ran out (Esc fires
/// no hook, and the app reaps the file): nobody finished anything. A session
/// seen gone must stay gone for `settle`, since a queued prompt or a background
/// agent's result puts it straight back to work. Turns under `minTurn` stay
/// quiet (you asked, it answered, you're looking at it). After a gap between
/// steps (the Mac slept) nothing that ended in it is announced.
public struct SessionWatch {
    public static let minTurn: TimeInterval = 10
    /// How long a session must stay gone before it counts as finished.
    public static let settle: TimeInterval = 2

    private struct Turn { var start: Date; var expiry: TimeInterval }
    private var working: [String: Turn] = [:]
    private var ended: [String: (start: Date, at: Date)] = [:]   // gone by a hook, not yet confirmed
    private var lastStep: Date?

    public init() {}

    /// `quiet`: sessions whose markers went because they were interrupted (Esc
    /// has a hook now) or wait for an answer. Over for the moment, not finished.
    public mutating func step(live: [String: TimeInterval], quiet: Set<String> = [], now: Date) -> SessionsFinished? {
        defer { lastStep = now }
        if let last = lastStep, now.timeIntervalSince(last) > AwaySleep.gap {
            ended.removeAll()
            working = working.filter { live[$0.key] != nil }
        }
        // Gone on the step before and still gone: finished. Back: the same turn goes on.
        var finished = 0
        var resumed: [String: Date] = [:]
        for (sid, e) in ended {
            if live[sid] != nil { resumed[sid] = e.start }
            else if now.timeIntervalSince(e.at) < Self.settle { continue }
            else if e.at.timeIntervalSince(e.start) >= Self.minTurn { finished += 1 }
            ended[sid] = nil
        }
        for (sid, turn) in working where live[sid] == nil {
            working[sid] = nil
            if now.timeIntervalSince1970 < turn.expiry, !quiet.contains(sid) { ended[sid] = (turn.start, now) }
        }
        for (sid, expiry) in live {
            working[sid] = Turn(start: working[sid]?.start ?? resumed[sid] ?? now, expiry: expiry)
        }
        guard finished > 0 else { return nil }
        return live.isEmpty && ended.isEmpty ? .last : .one
    }
}

/// Inside the quiet hours? Minutes since midnight on the local clock. `from`
/// later than `to` runs across midnight; the same time twice is no quiet time.
public func inQuietHours(minuteOfDay: Int, from: Int, to: Int) -> Bool {
    guard from != to else { return false }
    return from < to ? (minuteOfDay >= from && minuteOfDay < to) : (minuteOfDay >= from || minuteOfDay < to)
}

public func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
    let c = calendar.dateComponents([.hour, .minute], from: date)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

/// Whether an event's sound plays now, and which. Quiet when sounds are off,
/// the event is set to None, the Mac is only napping, the lid is shut with
/// no other display (nobody is there, and the lid-shut hold mutes the speakers
/// anyway), or `quiet`: it's inside the quiet hours, or "I'm leaving" is on. The same event doesn't sound twice within `repeatGap`: several
/// sessions can finish in one tick, and two battery notices can come at once.
public struct SoundGate {
    public static let repeatGap: TimeInterval = 2
    private var last: [SoundEvent: Date] = [:]

    public init() {}

    public mutating func sound(for event: SoundEvent, on: Bool, chosen: String, fullyAwake: Bool,
                               lidShutAlone: Bool, quiet: Bool, now: Date) -> String? {
        guard on, !chosen.isEmpty, fullyAwake, !lidShutAlone, !quiet else { return nil }
        if let l = last[event], now.timeIntervalSince(l) < Self.repeatGap { return nil }
        last[event] = now
        return chosen
    }
}
