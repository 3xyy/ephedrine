import Testing
import Foundation
@testable import EphedrineCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private let far = t0.timeIntervalSince1970 + 7200   // a tool call's two-hour lease

/// Steps the watch every 3 s (the app's tick) from `from` to `to` seconds with
/// the same markers, and returns everything it reported.
private func run(_ w: inout SessionWatch, _ live: [String: TimeInterval], from: TimeInterval, to: TimeInterval) -> [SessionsFinished] {
    var out: [SessionsFinished] = []
    for t in stride(from: from, through: to, by: 3) {
        if let f = w.step(live: live, now: t0 + t) { out.append(f) }
    }
    return out
}

// ── Which session finished ──

@Test func aSessionThatStopsIsDoneOnceItStaysGone() {
    var w = SessionWatch()
    #expect(run(&w, ["a": far], from: 0, to: 12).isEmpty)
    // Stop removed its markers: wait one tick, in case the next prompt was queued.
    #expect(w.step(live: [:], now: t0 + 15) == nil)
    #expect(w.step(live: [:], now: t0 + 18) == .last)
    // Said once.
    #expect(run(&w, [:], from: 21, to: 30).isEmpty)
}

@Test func oneOfSeveralSessionsFinishing() {
    var w = SessionWatch()
    #expect(run(&w, ["a": far, "b": far], from: 0, to: 12).isEmpty)
    #expect(w.step(live: ["b": far], now: t0 + 15) == nil)
    #expect(w.step(live: ["b": far], now: t0 + 18) == .one)
    // b follows: now nothing is left working.
    #expect(w.step(live: [:], now: t0 + 21) == nil)
    #expect(w.step(live: [:], now: t0 + 24) == .last)
}

@Test func twoSessionsFinishingATickApart() {
    var w = SessionWatch()
    #expect(run(&w, ["a": far, "b": far], from: 0, to: 12).isEmpty)
    #expect(w.step(live: ["b": far], now: t0 + 15) == nil)
    // a is confirmed while b has only just gone: b may still come back, so a isn't "the last".
    #expect(w.step(live: [:], now: t0 + 18) == .one)
    #expect(w.step(live: [:], now: t0 + 21) == .last)
}

@Test func aLeaseThatRunsOutIsNotDone() {
    // Esc fires no hook: the marker just stops being live when its lease is up
    // (and the app reaps the file). Nobody finished anything.
    var w = SessionWatch()
    let lease = t0.timeIntervalSince1970 + 12
    #expect(run(&w, ["a": lease], from: 0, to: 9).isEmpty)
    #expect(run(&w, [:], from: 12, to: 24).isEmpty)
}

@Test func aSessionThatStartsAgainRightAwayIsNotDone() {
    var w = SessionWatch()
    #expect(run(&w, ["a": far], from: 0, to: 12).isEmpty)
    #expect(w.step(live: [:], now: t0 + 15) == nil)
    // A queued prompt (or a background agent's result) put it straight back to work.
    #expect(w.step(live: ["a": far], now: t0 + 18) == nil)
    // It's the same stretch of work: stopping 3 s later still counts as a long one.
    #expect(w.step(live: [:], now: t0 + 21) == nil)
    #expect(w.step(live: [:], now: t0 + 24) == .last)
}

@Test func anExtraCheckRightAwayDoesNotConfirmEarly() {
    // The app also re-checks between ticks (a setting changed, a menu click).
    // The wait for a queued prompt is by the clock, not by the number of checks.
    var w = SessionWatch()
    #expect(run(&w, ["a": far], from: 0, to: 12).isEmpty)
    #expect(w.step(live: [:], now: t0 + 15) == nil)
    #expect(w.step(live: [:], now: t0 + 15.1) == nil)
    #expect(w.step(live: [:], now: t0 + 15 + SessionWatch.settle - 0.1) == nil)
    #expect(w.step(live: [:], now: t0 + 15 + SessionWatch.settle) == .last)
    #expect(w.step(live: [:], now: t0 + 18) == nil)
}

@Test func aQuickAnswerMakesNoSound() {
    // You asked, it answered within seconds, you're looking at it.
    var w = SessionWatch()
    #expect(run(&w, ["a": far], from: 0, to: 6).isEmpty)
    #expect(run(&w, [:], from: 9, to: 21).isEmpty)
    // From SessionWatch.minTurn on it counts.
    #expect(run(&w, ["b": far], from: 24, to: 24 + SessionWatch.minTurn - 1).isEmpty)
    #expect(run(&w, [:], from: 24 + SessionWatch.minTurn, to: 24 + SessionWatch.minTurn + 3) == [.last])
}

@Test func whatEndedWhileTheMacSleptIsNotAnnounced() {
    var w = SessionWatch()
    #expect(run(&w, ["a": far, "b": far], from: 0, to: 12).isEmpty)
    // Ten minutes between two steps: the Mac was asleep. a ended somewhere in there.
    #expect(run(&w, ["b": far], from: 612, to: 624).isEmpty)
    // b carried on through it and still counts when it stops.
    #expect(run(&w, [:], from: 627, to: 630) == [.last])
}

@Test func anEndSeenJustBeforeSleepIsNotAnnouncedAfterIt() {
    var w = SessionWatch()
    #expect(run(&w, ["a": far], from: 0, to: 12).isEmpty)
    #expect(w.step(live: [:], now: t0 + 15) == nil)
    #expect(run(&w, [:], from: 615, to: 624).isEmpty)
}

// ── Which sound that is ──

@Test func theLastSessionGetsItsOwnSoundOnlyIfOneIsChosen() {
    #expect(doneEvent(.one, allDoneSound: "Hero") == .sessionDone)
    #expect(doneEvent(.last, allDoneSound: "Hero") == .allDone)
    // "None" for everything finished: the last session sounds like any other.
    #expect(doneEvent(.last, allDoneSound: "") == .sessionDone)
}

@Test func soundDefaults() {
    #expect(SoundEvent.sessionDone.defaultSound == "Glass")
    #expect(SoundEvent.allDone.defaultSound == "")   // the owner asked for per-session
    let builtIn: Set = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
    for e in SoundEvent.allCases {
        #expect(e.defaultSound.isEmpty || builtIn.contains(e.defaultSound), "\(e)")
        #expect(!e.label.isEmpty && !e.detail.isEmpty, "\(e)")
    }
    #expect(Set(SoundEvent.allCases.map(\.label)).count == SoundEvent.allCases.count)
    // Each of the others has a sound of its own.
    let chosen = SoundEvent.allCases.map(\.defaultSound).filter { !$0.isEmpty }
    #expect(chosen.count == SoundEvent.allCases.count - 1 && Set(chosen).count == chosen.count)
}

@Test func soundNamesComeFromTheSoundFolders() {
    let names = soundNames(inFolders: [["Hero.aiff", "Glass.aiff", ".DS_Store", "._Glass.aiff", "notes.txt", "Folder"],
                                       ["Glass.aiff", "zap.mp3", "Alarm.WAV", "tone.caf", "x.m4a"]])
    #expect(names == ["Alarm", "Glass", "Hero", "tone", "x", "zap"])
    #expect(soundNames(inFolders: []).isEmpty)
}

// ── Whether it plays ──

private func ask(_ g: inout SoundGate, _ e: SoundEvent = .sessionDone, on: Bool = true, chosen: String = "Glass",
                 fullyAwake: Bool = true, lidShutAlone: Bool = false, quiet: Bool = false, at t: TimeInterval = 0) -> String? {
    g.sound(for: e, on: on, chosen: chosen, fullyAwake: fullyAwake, lidShutAlone: lidShutAlone, quiet: quiet, now: t0 + t)
}

@Test func noSoundInQuietHoursOrWhileAway() {
    // The app passes quiet = inside the quiet hours, or "I'm leaving" is on.
    var g = SoundGate()
    #expect(ask(&g, quiet: true) == nil)
    #expect(ask(&g, .battery, chosen: "Submarine", quiet: true) == nil)
    // And like any refusal it doesn't count as having played.
    #expect(ask(&g, at: 0.5) == "Glass")
}

@Test func aSoundPlaysWhenNothingIsInTheWay() {
    var g = SoundGate()
    #expect(ask(&g) == "Glass")
}

@Test func noSoundWhenSwitchedOffOrSetToNone() {
    var g = SoundGate()
    #expect(ask(&g, on: false) == nil)
    #expect(ask(&g, chosen: "") == nil)
}

@Test func noSoundInANapOrWithTheLidShut() {
    var g = SoundGate()
    #expect(ask(&g, fullyAwake: false) == nil)
    #expect(ask(&g, lidShutAlone: true) == nil)
    // A refusal doesn't count as having played: the next one goes through at once.
    #expect(ask(&g, at: 0.5) == "Glass")
}

@Test func theSameSoundDoesNotRepeatWithinMoments() {
    // Two battery notices in one tick, three sessions done in one tick.
    var g = SoundGate()
    #expect(ask(&g, at: 0) == "Glass")
    #expect(ask(&g, at: 1) == nil)
    // Another event isn't held back by it.
    #expect(ask(&g, .battery, chosen: "Submarine", at: 1) == "Submarine")
    #expect(ask(&g, at: SoundGate.repeatGap - 0.1) == nil)
    #expect(ask(&g, at: SoundGate.repeatGap) == "Glass")
}

// ── Settings ──

private func freshDefaults() -> UserDefaults {
    let name = "ephedrine-test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@Test func soundSettingsStartOnWithTheDefaults() {
    let s = AppSettings(defaults: freshDefaults())
    #expect(s.soundsOn)
    for e in SoundEvent.allCases { #expect(s.sound(for: e) == e.defaultSound) }
}

@Test func aChosenSoundIsRemembered() {
    let d = freshDefaults()
    let s = AppSettings(defaults: d)
    s.setSound("Hero", for: .allDone)
    s.setSound("", for: .sessionDone)   // None
    s.soundsOn = false
    let again = AppSettings(defaults: d)
    #expect(again.sound(for: .allDone) == "Hero")
    #expect(again.sound(for: .sessionDone) == "")
    #expect(again.sound(for: .battery) == SoundEvent.battery.defaultSound)
    #expect(!again.soundsOn)
}

@Test func soundsBannerMentionsQuietHoursOnlyWhenTheyApply() {
    #expect(!SettingsBanners.sounds(on: true).sentence.contains("quiet hours"))
    #expect(SettingsBanners.sounds(on: true, quietHours: true).sentence.contains("quiet hours"))
    // Off is off: nothing to add.
    #expect(SettingsBanners.sounds(on: false, quietHours: true).sentence == SettingsBanners.sounds(on: false).sentence)
}

@Test func soundsBannerSaysWhetherTheyAreOn() {
    let on = SettingsBanners.sounds(on: true)
    let off = SettingsBanners.sounds(on: false)
    #expect(on.headline == "Sounds are on")
    #expect(off.headline == "Sounds are off")
    #expect(on.sentence != off.sentence && !on.sentence.isEmpty && !off.sentence.isEmpty)
}
