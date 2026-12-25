import Cocoa
import IOKit.pwr_mgt
import EphedrineCore

// ── Waking the Mac for a usage-limit resume it slept into (LimitWake has the rules) ──

extension AppController {
    /// Call every tick. True while the Mac is held awake for the resume.
    func stepLimitWake(mustStop: Bool) -> Bool {
        let now = Date()
        let due = limitResumeDue((settings.autoResumeLimit ? limitUnhandledAts : []) + pauseResumeAts, now: now)
        let lidShut = lidClosedNow()
        let paused = !claudePausedProcesses.isEmpty
        // With the main switch off Ephedrine holds nothing awake, so it wakes nothing either.
        let waits = settings.autoResumeLimit || !pauseResumeAts.isEmpty
        let allowed = settings.enabled && waits && !lidShut && !mustStop && !paused
        let event = limitWake.step(LimitWakeInputs(due: due, allowed: allowed, fullyAwake: fullyAwake,
                                                   sleepStarting: now.timeIntervalSince(lastWillSleep) < 60, now: now))
        switch event {
        case .started?:
            let caps = systemCapabilities().map { String(format: " (capabilities 0x%x)", $0) } ?? ""
            logLine("usage limit: the reset passed while the Mac slept, waking it from this nap to continue\(caps)")
            declareLimitWake()
        case .fullyAwake(let after)?:
            logLine("usage limit: fully awake after \(Int(after))s, staying awake up to \(Int(LimitWake.hold / 60)) minutes so continue can be typed")
            // The wake request lit the screen. With "I'm leaving" on nobody is there:
            // the apps stay paused (awayCheck knows this wake is ours) and the screen goes back off.
            if awayMode { sleepDisplayNow() }
        case .gaveUp?:
            releaseLimitWake()
            logLine(allowed ? "usage limit: the Mac didn't wake fully (still napping after \(Int(LimitWake.fullWakeTimeout))s), trying again at a later nap"
                            : "usage limit: stopped waking the Mac for the resume")
        case .over?:
            releaseLimitWake()
            logLine("usage limit: no longer holding the Mac awake for the resume")
        case nil:
            if limitWake.asking { declareLimitWake() }   // ask again until it wakes
        }
        // Say once why a due resume isn't getting a wake: the wait is lost until the owner is back.
        if let due, settings.enabled, waits, !fullyAwake, !allowed, limitWakeSkipNoted != due {
            limitWakeSkipNoted = due
            let why = lidShut ? "the lid is shut" : paused ? "the agents are paused for the battery"
                : "the battery is at its limit or the Mac is too hot"
            logLine("usage limit: the reset passed while the Mac slept, and it isn't being woken for it (\(why))")
        }
        return limitWake.holding
    }

    /// The same request Remote Control check-ins make: "the user is active" turns a nap into a full wake.
    private func declareLimitWake() {
        let r = IOPMAssertionDeclareUserActivity("Ephedrine: continuing after a usage limit" as CFString,
                                                 kIOPMUserActiveLocal, &limitWakeID)
        if r != kIOReturnSuccess { logLine(String(format: "usage limit: wake request failed (0x%x)", r)) }
    }

    func releaseLimitWake() {
        if limitWakeID != 0 { IOPMAssertionRelease(limitWakeID); limitWakeID = 0 }
    }
}
