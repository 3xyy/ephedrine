import Foundation
import Testing
@testable import EphedrineCore

@Test func theChargerHoldsOnlyWhenAskedAndPluggedIn() {
    #expect(chargerHolds(on: true, pluggedIn: true, away: false, mustStop: false))
    #expect(!chargerHolds(on: false, pluggedIn: true, away: false, mustStop: false))
    #expect(!chargerHolds(on: true, pluggedIn: false, away: false, mustStop: false))
    #expect(!chargerHolds(on: true, pluggedIn: true, away: false, mustStop: true))    // critical heat
}

@Test func leavingBeatsTheCharger() {
    // "I'm leaving" promises to sleep a minute after the agents are done.
    #expect(!chargerHolds(on: true, pluggedIn: true, away: true, mustStop: false))
}

private func screen(dark: Bool = false, chosen: Bool = false, agent: Bool = false, background: Bool = false,
                    backgroundSleeps: Bool = false, charger: Bool = false, chargerScreen: Bool = true) -> Bool {
    screenHeld(dark: dark, chosen: chosen, agentWorking: agent, background: background,
               backgroundSleepsScreen: backgroundSleeps, charger: charger, chargerKeepsScreen: chargerScreen)
}

@Test func theChargerKeepsTheScreenOnOnlyIfWanted() {
    #expect(screen(charger: true))
    #expect(!screen(charger: true, chargerScreen: false))
    // An agent or Stay awake keeps the screen on whatever the charger setting says.
    #expect(screen(agent: true, charger: true, chargerScreen: false))
    #expect(screen(chosen: true, charger: true, chargerScreen: false))
}

@Test func aDarkScreenIsNeverHeld() {
    #expect(!screen(dark: true, chosen: true, agent: true, background: true, charger: true))
}

@Test func theScreenWithoutAChargerHoldIsAsBefore() {
    #expect(screen(chosen: true, backgroundSleeps: true))
    #expect(screen(agent: true, background: true, backgroundSleeps: true))
    #expect(screen(background: true))
    #expect(!screen(background: true, backgroundSleeps: true))
    #expect(screen(backgroundSleeps: true))        // an agent just stopped and the detectors haven't answered: stays on
}

@Test func aBackgroundTaskOnTheChargerFollowsBothSettings() {
    #expect(screen(background: true, backgroundSleeps: true, charger: true))                          // the charger wants it on
    #expect(!screen(background: true, backgroundSleeps: true, charger: true, chargerScreen: false))
    #expect(screen(background: true, charger: true, chargerScreen: false))                            // the task does
}

@Test func unpluggingStartsTheWaitOver() {
    let now = Date(timeIntervalSince1970: 100_000)
    func left(evenIfUsed: Bool = false, done: TimeInterval = 9000, idle: TimeInterval = 8000, heldUntil: Date?) -> Int {
        graceLeft(grace: 300, evenIfUsed: evenIfUsed, sinceDone: done, userIdle: idle, heldUntil: heldUntil, now: now)
    }
    // Hours idle on the charger, unplugged 10 s ago: not asleep in your hands.
    #expect(left(heldUntil: now.addingTimeInterval(-10)) == 290)
    #expect(left(evenIfUsed: true, heldUntil: now.addingTimeInterval(-10)) == 290)
    // Long after, or never held: the usual wait.
    #expect(left(idle: 100, heldUntil: now.addingTimeInterval(-5000)) == 200)
    #expect(left(idle: 100, heldUntil: nil) == 200)
    #expect(left(evenIfUsed: true, done: 40, heldUntil: nil) == 260)
    #expect(left(idle: 400, heldUntil: nil) == -100)
}

// ── with the lid shut ──

private func lid(charger: Bool, closed: Bool, battery: Bool = false, hot: Bool = false, busy: Bool = false,
                 cap: TimeInterval = 0, at t: TimeInterval = 1000) -> LidInputs {
    LidInputs(whileClaude: true, claudeBusy: busy, lidClosed: closed, onBattery: battery, batteryPercent: 80,
              batteryFloor: 20, hot: hot, closedCap: cap, charger: charger, now: Date(timeIntervalSince1970: t))
}

@Test func theChargerHoldsTheLidUntilItsUnplugged() {
    var s = LidState()
    #expect(stepLid(&s, lid(charger: true, closed: true)).disableSleep)
    let o = stepLid(&s, lid(charger: false, closed: true, battery: true, at: 1003))
    #expect(!o.disableSleep)               // no linger: unplugged with the lid shut means it's going in a bag
    #expect(o.newlyTripped == nil)         // and it isn't a limit to be told about
    #expect(o.sessionEnded == nil)
}

@Test func theChargerHoldHasNoLidCapButStopsWhenHot() {
    var s = LidState()
    _ = stepLid(&s, lid(charger: true, closed: true, cap: 3600))
    #expect(stepLid(&s, lid(charger: true, closed: true, cap: 3600, at: 9000)).disableSleep)
    let o = stepLid(&s, lid(charger: true, closed: true, hot: true, at: 9003))
    #expect(!o.disableSleep)
    #expect(o.newlyTripped == .hot)
    #expect(!stepLid(&s, lid(charger: true, closed: true, at: 9006)).disableSleep)   // not again until the lid opens
    #expect(stepLid(&s, lid(charger: true, closed: false, at: 9009)).disableSleep)
}

@Test func chargerSettingsStartOffAndAreKept() {
    let name = "charger-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    let s = AppSettings(defaults: d)
    #expect(!s.awakeOnCharger); #expect(s.chargerScreenOn); #expect(s.chargerLid)
    s.awakeOnCharger = true; s.chargerScreenOn = false; s.chargerLid = false
    let again = AppSettings(defaults: d)
    #expect(again.awakeOnCharger); #expect(!again.chargerScreenOn); #expect(!again.chargerLid)
}

@Test func theSleepBannerSaysTheChargerWins() {
    let s = SettingsBanners.sleep(enabled: true, finishMode: .sleepIfIdle, waitSeconds: 300, powerMode: .batteryOnly, awakeOnCharger: true)
    #expect(s.sentence.hasSuffix(" On the charger it stays awake until you unplug it."))
    #expect(!s.sentence.contains("Plugged in, your normal"))      // it said macOS's settings apply
    let off = SettingsBanners.sleep(enabled: false, finishMode: .sleepIfIdle, waitSeconds: 300, powerMode: .always, awakeOnCharger: true)
    #expect(off.headline == "Off, macOS sleeps as usual")
    #expect(off.sentence.hasSuffix(" On the charger it stays awake until you unplug it."))
}
