import Testing
import Foundation
@testable import EphedrineCore

private let t0 = Date(timeIntervalSince1970: 2_000_000)

// ── What to do about a resume whose time has come ──

private func resume(sinceDue: TimeInterval = 10, fullyAwake: Bool = true, wokenForIt: Bool = false, claudeResumes: Bool = false,
                    autoResumeShowing: Bool = false, atPlainPrompt: Bool = true) -> LimitResumeStep {
    limitResumeStep(sinceDue: sinceDue, fullyAwake: fullyAwake, wokenForIt: wokenForIt, claudeResumes: claudeResumes,
                    autoResumeShowing: autoResumeShowing, atPlainPrompt: atPlainPrompt)
}

@Test func aResumeOnTimeTypesAtAPlainPrompt() {
    #expect(resume() == .type)
    #expect(resume(atPlainPrompt: false) == .notAtPrompt)
    // Claude Code said it continues by itself: nothing to type.
    #expect(resume(claudeResumes: true) == .claudeContinues)
    // Still on time at the end of the grace.
    #expect(resume(sinceDue: limitWaitGrace) == .type)
}

@Test func aResetTheMacSleptThroughIsNotTypedWhenTheOwnerWakesIt() {
    // Hours later the owner is back and may be doing something else there.
    #expect(resume(sinceDue: limitWaitGrace + 1) == .missed)
    #expect(resume(sinceDue: 6 * 3600, claudeResumes: true) == .missed)
}

@Test func noLateVerdictWhileTheMacNaps() {
    // The scan also runs in naps. Deciding "missed" there closed the wait
    // before Ephedrine could wake the Mac for it.
    #expect(resume(sinceDue: 900, fullyAwake: false) == .wait)
    #expect(resume(sinceDue: 900, fullyAwake: false, wokenForIt: true) == .wait)
}

@Test func aResumeEphedrineWokeTheMacForIsTyped() {
    #expect(resume(sinceDue: 900, wokenForIt: true) == .type)
    #expect(resume(sinceDue: 900, wokenForIt: true, atPlainPrompt: false) == .notAtPrompt)
    // Claude Code's own "continuing automatically" is still counting down: leave it.
    #expect(resume(sinceDue: 900, wokenForIt: true, claudeResumes: true, autoResumeShowing: true, atPlainPrompt: false) == .claudeContinues)
    // It missed its own moment while asleep (2026-11-13: "Usage limit has reset · Press enter to continue").
    #expect(resume(sinceDue: 900, wokenForIt: true, claudeResumes: true) == .type)
}

// ── Waking the Mac for it ──

private func inputs(due: TimeInterval? = -600, allowed: Bool = true, fullyAwake: Bool = false, sleepStarting: Bool = false,
                    at t: TimeInterval) -> LimitWakeInputs {
    LimitWakeInputs(due: due.map { t0 + $0 }, allowed: allowed, fullyAwake: fullyAwake, sleepStarting: sleepStarting, now: t0 + t)
}

@Test func aNapAfterTheResetBecomesAFullWakeAndIsHeldBriefly() {
    var w = LimitWake()
    #expect(w.step(inputs(at: 0)) == .started)
    #expect(w.asking && !w.holding)
    #expect(w.step(inputs(at: 3)) == nil)
    #expect(w.asking)
    #expect(w.step(inputs(fullyAwake: true, at: 6)) == .fullyAwake(after: 6))
    #expect(!w.asking && w.holding)
    // Held long enough for the network to come back and the typing to land, no longer.
    #expect(w.step(inputs(fullyAwake: true, at: 6 + LimitWake.hold - 1)) == nil)
    #expect(w.holding)
    #expect(w.step(inputs(fullyAwake: true, at: 6 + LimitWake.hold)) == .over)
    #expect(!w.asking && !w.holding)
}

@Test func aNapThatWontWakeIsLetGoAndTriedAgainLater() {
    var w = LimitWake()
    #expect(w.step(inputs(at: 0)) == .started)
    #expect(w.step(inputs(at: LimitWake.fullWakeTimeout - 1)) == nil)
    #expect(w.step(inputs(at: LimitWake.fullWakeTimeout)) == .gaveUp)
    // Nothing is held or asked for after giving up.
    #expect(!w.asking && !w.holding)
    // Not at every nap: the next try waits for the spacing.
    #expect(w.step(inputs(at: LimitWake.spacing - 1)) == nil)
    #expect(w.step(inputs(at: LimitWake.spacing)) == .started)
}

@Test func noWakeWithoutAReasonOrAgainstAStop() {
    var w = LimitWake()
    #expect(w.step(inputs(due: nil, at: 0)) == nil)                       // no wait pending
    #expect(w.step(inputs(due: 60, at: 0)) == nil)                        // not due yet
    #expect(w.step(inputs(fullyAwake: true, at: 0)) == nil)               // awake: the scan types as usual
    #expect(w.step(inputs(allowed: false, at: 0)) == nil)                 // lid shut, I'm leaving, battery limit…
    #expect(w.step(inputs(sleepStarting: true, at: 0)) == nil)            // still falling asleep
    #expect(w.step(inputs(due: -LimitWake.window - 1, at: 0)) == nil)     // long past: the owner's to pick up
    #expect(!w.asking && !w.holding)
    #expect(w.step(inputs(due: -LimitWake.window, at: 0)) == .started)
}

@Test func aStopEndsTheWakeAtOnce() {
    var w = LimitWake()
    #expect(w.step(inputs(at: 0)) == .started)
    // The lid closed while it was asking.
    #expect(w.step(inputs(allowed: false, at: 3)) == .gaveUp)
    #expect(!w.asking && !w.holding)

    // The battery hit its limit just as the Mac woke: that isn't a wake to hold.
    var b = LimitWake()
    #expect(b.step(inputs(at: 0)) == .started)
    #expect(b.step(inputs(allowed: false, fullyAwake: true, at: 3)) == .gaveUp)
    #expect(!b.asking && !b.holding)

    var h = LimitWake()
    #expect(h.step(inputs(at: 0)) == .started)
    #expect(h.step(inputs(fullyAwake: true, at: 3)) == .fullyAwake(after: 3))
    // The battery reached its limit during the hold.
    #expect(h.step(inputs(allowed: false, fullyAwake: true, at: 9)) == .over)
    #expect(!h.holding)
}

@Test func oneFullWakePerResume() {
    // The wake worked but nothing got typed (the pane couldn't be read, say), and
    // the resume stays unhandled. It had its few minutes: no waking at every
    // later nap for the rest of the hour.
    var w = LimitWake()
    #expect(w.step(inputs(at: 0)) == .started)
    #expect(w.step(inputs(fullyAwake: true, at: 3)) == .fullyAwake(after: 3))
    #expect(w.step(inputs(fullyAwake: true, at: 3 + LimitWake.hold)) == .over)
    #expect(w.step(inputs(at: 1200)) == nil)
    #expect(w.step(inputs(at: 2400)) == nil)
    // Another session's resume, due later, gets its own.
    #expect(w.step(inputs(due: 2000, at: 2400)) == .started)
}

@Test func theEarliestUnhandledResumeThatHasComeIsTheOneDue() {
    #expect(limitResumeDue([t0 + 50, t0 - 100, t0 - 20], now: t0) == t0 - 100)
    #expect(limitResumeDue([t0], now: t0) == t0)
    #expect(limitResumeDue([t0 + 1], now: t0) == nil)
    #expect(limitResumeDue([], now: t0) == nil)
}

// ── The sleep countdown right after a wake ──

@Test func noSleepCountdownInAMomentaryWake() {
    // 2026-11-28 22:19:50Z: a notification woke the napping Mac fully for 2 s
    // (pmset: "DarkWake to FullWake ... due to Notification"), and in those 2 s
    // Ephedrine showed "Sleeping in 10s", then took it back.
    #expect(!awakeLongEnoughToCountDown(sinceFullWake: 0))
    #expect(!awakeLongEnoughToCountDown(sinceFullWake: 3))
    #expect(!awakeLongEnoughToCountDown(sinceFullWake: wakeSettle - 0.1))
    #expect(awakeLongEnoughToCountDown(sinceFullWake: wakeSettle))
    #expect(awakeLongEnoughToCountDown(sinceFullWake: 3600))
}

// ── "I'm leaving" and Ephedrine's own wake ──

@Test func ephedrinesOwnWakeDoesNotEndAwayMode() {
    // A full wake with the lid open normally means the owner is back.
    #expect(awayEndsOnWake(sinceLastCheck: 600, fullyAwake: true, lidClosed: false))
    // Not when Ephedrine made that wake itself, for a usage-limit resume:
    // nobody is there, and the paused apps (music) must stay paused.
    #expect(!awayEndsOnWake(sinceLastCheck: 600, fullyAwake: true, lidClosed: false, ownWake: true))
}

// ── A menu open over a usage limit ──

private let limitScreen = """
⏺ You've hit your session limit · resets 3:20pm (America/Los_Angeles)

"""

@Test func theLimitMenuIsAnsweredOnce() {
    let menu = limitScreen + " What do you want to do?\n ❯ 1. Stop and wait for limit to reset\n   2. Upgrade your plan\n"
    #expect(limitMenuStep(menu, handled: false, otherNoted: false) == .pick(.waitForReset("1")))
    #expect(limitMenuStep(menu, handled: true, otherNoted: false) == .nothing)
}

@Test func anotherMenuOverALimitIsNotTheLimitMenu() {
    // 2026-11-13: /model opened over a limit still on screen was logged as the
    // limit menu and used up the one try at it.
    let model = limitScreen + " Select model\n ❯ 1. Default (recommended)  Fable 5.2\n   2. Opus 5.5\n   3. Sonnet 5.5\n"
    #expect(limitMenuStep(model, handled: false, otherNoted: false) == .noteOther)
    // Said once; and the limit menu can still be answered afterwards.
    #expect(limitMenuStep(model, handled: false, otherNoted: true) == .nothing)
    #expect(limitMenuStep(limitScreen, handled: false, otherNoted: false) == .nothing)   // no menu at all
}
