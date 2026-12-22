import Foundation

// ── Stay awake while plugged in ──
//
// A setting, not something you start: on the charger the Mac stays awake with
// nothing working, and unplugging it puts everything back to normal.

/// Whether the charger is keeping the Mac awake right now. "I'm leaving" goes
/// first: it says to sleep once the agents are done, plugged in or not.
/// `mustStop`: critical heat (the battery limit can't be reached on the charger).
public func chargerHolds(on: Bool, pluggedIn: Bool, away: Bool, mustStop: Bool) -> Bool {
    on && pluggedIn && !away && !mustStop
}

/// Whether the screen is kept on too while the Mac is kept awake.
/// `background`: only a detector or a usage-limit wait is holding it, and
/// `backgroundSleepsScreen` is the setting that lets the screen off for those.
/// A dark screen (away, or the lid shut with nothing attached) is never held:
/// holding it kept the panel powered (2026-10-12).
public func screenHeld(dark: Bool, chosen: Bool, agentWorking: Bool, background: Bool,
                       backgroundSleepsScreen: Bool, charger: Bool, chargerKeepsScreen: Bool) -> Bool {
    if dark { return false }
    if chosen || agentWorking { return true }
    if charger && chargerKeepsScreen { return true }
    if background { return !backgroundSleepsScreen }
    return !charger
}

/// Seconds left before the Mac may sleep once the agents are done. The wait
/// starts over when the charger stops holding it (`heldUntil`): pulling the
/// plug isn't a key press, and hours of idling at the desk don't count.
public func graceLeft(grace: TimeInterval, evenIfUsed: Bool, sinceDone: TimeInterval, userIdle: TimeInterval,
                      heldUntil: Date?, now: Date) -> Int {
    let waited = evenIfUsed ? sinceDone : userIdle
    let free = heldUntil.map { max(0, now.timeIntervalSince($0)) } ?? .infinity
    return Int(grace - min(waited, free))
}
