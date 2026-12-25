import Testing
import Foundation
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_797_890_000)
private func f(_ name: String, _ contents: String, written ago: TimeInterval = 0) -> MarkerFile {
    MarkerFile(name: name, contents: contents + "\n", mtime: now.addingTimeInterval(-ago))
}
/// A marker with `left` seconds to go, written `ago`.
private func m(_ name: String, _ left: Double, written ago: TimeInterval = 0) -> MarkerFile {
    f(name, "\(Int(now.timeIntervalSince1970 + left))", written: ago)
}
private func wait(_ sid: String, _ kind: String, ago: Double, _ folder: String = "Coffee") -> MarkerFile {
    f(sid + "~wait", "\(Int(now.timeIntervalSince1970 - ago)) \(kind) \(folder)", written: ago)
}
/// `input`: seconds since anything was touched; `terminal`: since that was with a terminal in front.
private func scan(_ files: [MarkerFile], input ago: Double = 9999, terminal: Double = 9999) -> SessionScan {
    scanSessions(files, now: now, lastInput: now.addingTimeInterval(-min(ago, terminal)),
                 lastTerminalInput: now.addingTimeInterval(-terminal), leaseFallback: 300)
}

@Test func markersCountPerSessionUntilTheyRunOut() {
    let s = scan([m("s1", 100), m("s1~t1", 7000), m("s2", -1), m("codex-9~agent-a", 50), f("s3", "junk", written: 10)])
    #expect(Set(s.live.keys) == ["s1", "codex-9", "s3"])           // junk falls back to the file's age
    #expect(s.live["s1"] == now.timeIntervalSince1970 + 7000)      // the last of its markers
    #expect(s.spent == ["s2"] && s.waiting.isEmpty)
}

// 2026-12-21: a question sat for 53 minutes, and the session read "working" with a two-hour lease.
@Test func anUnansweredQuestionStopsCountingAfterFiveMinutes() {
    func q(_ ago: Double) -> SessionScan {
        scan([m("s1", 200, written: ago), m("s1~ask-t1", 7000, written: ago + 6), wait("s1", "question", ago: ago)], input: 0)
    }
    #expect(q(299).live["s1"] != nil)
    #expect(q(300).live["s1"] == nil)
    #expect(q(300).waiting["s1"] == SessionWait(session: "s1", since: now.addingTimeInterval(-300), kind: .question, folder: "Coffee"))
    #expect(q(300).quietEnds == ["s1"] && q(300).spent.isEmpty)    // its markers stay: the answer puts it back to work
}

@Test func whateverRunsBesideAQuestionStillCounts() {
    let asked = [m("s1~ask-t1", 7000, written: 406), wait("s1", "question", ago: 400)]
    #expect(scan(asked + [m("s1~agent-a1", 900)]).live["s1"] == now.timeIntervalSince1970 + 900)    // a background agent
    #expect(scan(asked + [m("s1~sub-t5", 5000)]).live["s1"] != nil)                                 // its tool call
    #expect(scan(asked + [m("s1~sub-t5", 4000, written: 3200)]).live["s1"] != nil)                  // a build it began long before
    #expect(scan(asked + [m("s1~t2", 6000, written: 405)]).live["s1"] != nil)                       // a build started with the question
    // A call from long before is a leftover (seen live: one whose end fired no hook).
    #expect(scan(asked + [m("s1~t0", 6000, written: 700)]).live["s1"] == nil)
}

// Approving a command fires no hook until it's done. So any input since keeps
// the session counted as working (a build may be running), and a permission
// holds for half an hour in case it was given from a phone.
@Test func aPermissionNeverLetsTheMacSleepUnderAnApprovedBuild() {
    func p(_ ago: Double, input: Double) -> SessionScan {
        scan([m("s1", 100, written: ago), m("s1~t1", 5000, written: ago + 6), wait("s1", "permission", ago: ago)], input: input)
    }
    #expect(p(1799, input: 1805).live["s1"] != nil)
    #expect(p(1800, input: 1806).live["s1"] == nil)
    #expect(p(1800, input: 60).live["s1"] != nil)
    // Two calls at once: which one waits isn't known, so neither is dropped.
    let two = scan([m("s1~t1", 5000, written: 2006), m("s1~t2", 5000, written: 2005), wait("s1", "permission", ago: 2000)])
    #expect(two.live["s1"] != nil && two.waiting["s1"] != nil)
}

// Review 2026-12-21: with any input counting as an answer, moving the mouse in
// a browser within three seconds of the prompt lost the notice for good.
@Test func workingInABrowserDoesntHideThatAnAgentWaits() {
    func p(input: Double, terminal: Double) -> SessionScan {
        scan([m("s1~t1", 5000, written: 10), wait("s1", "permission", ago: 5)], input: input, terminal: terminal)
    }
    var n = WaitNotices()
    let browsing = p(input: 0, terminal: 30)
    #expect(browsing.openWaits["s1"] != nil && n.due(browsing.waiting, fullyAwake: true, now: now).count == 1)
    #expect(browsing.live["s1"] != nil && browsing.working.isEmpty)   // it holds the Mac, but isn't at work
    // Typing in a terminal since may have been the answer: no longer said to wait…
    let typing = p(input: 0, terminal: 1)
    #expect(typing.working == ["s1"])
    // The headline agrees with the count, and says who waits once nobody works.
    let both = scan([m("s2", 5000, written: 10), m("codex-1~t1", 5000, written: 10), wait("codex-1", "question", ago: 5)])
    #expect(both.live.count == 2 && both.working == ["s2"] && liveStatus(both) == "Awake, Claude is working")
    #expect(liveStatus(scan([m("codex-1~t1", 5000, written: 10), wait("codex-1", "question", ago: 5)])).hasPrefix("Codex needs you"))
    #expect(typing.openWaits.isEmpty && typing.waiting["s1"]?.maybeAnswered == true)
    // …but still told if it wasn't yet: Claude Code only says so while its prompt stands.
    var late = WaitNotices()
    #expect(late.due(typing.waiting, fullyAwake: true, now: now).count == 1)
    // A question is answered by its own hook, never by input.
    #expect(scan([wait("s1", "question", ago: 5)], terminal: 1).openWaits["s1"] != nil)
}

// Codex's hook runs as it asks, dated six seconds on. Approved in those six
// seconds, it was announced as waiting and lost its hold after half an hour.
@Test func aCodexCommandApprovedAtOnceIsntWaiting() {
    func c(ago: Double, input: Double) -> SessionScan {
        scan([m("codex-1~t1", 5000, written: ago + 6), wait("codex-1", "permission", ago: ago)], terminal: input)
    }
    var n = WaitNotices()
    let approved = c(ago: 2, input: 6)      // asked 8 s ago, "y" 2 s later
    #expect(approved.openWaits.isEmpty && n.due(approved.waiting, fullyAwake: true, now: now).isEmpty)
    #expect(c(ago: 1810, input: 1814).live["codex-1"] != nil)
    let unanswered = c(ago: 2, input: 9)    // the last key was before it asked
    #expect(unanswered.openWaits["codex-1"] != nil && n.due(unanswered.waiting, fullyAwake: true, now: now).count == 1)
    #expect(c(ago: 1810, input: 1817).live["codex-1"] == nil)
}

@Test func appsAnAgentIsAnsweredIn() {
    for id in ["com.apple.Terminal", "com.cmuxterm.app", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.jetbrains.intellij",
               "com.anthropic.claudefordesktop"] { #expect(canHostAgent(bundleID: id), "\(id)") }
    for id in ["com.apple.Safari", "com.brave.Browser", "com.spotify.client", nil] { #expect(!canHostAgent(bundleID: id)) }
}

@Test func waitsThatHaventStartedOrAreOver() {
    #expect(scan([wait("codex-1", "permission", ago: -3)]) == SessionScan())        // Codex's first six seconds
    #expect(scan([wait("s1", "question", ago: 7200)]).spent == ["s1~wait"])
    #expect(scan([f("s1~wait", "nonsense")]).spent == ["s1~wait"])
    #expect(scan([f("s1~wait", "\(Int(now.timeIntervalSince1970)) question")]).waiting["s1"]?.folder == nil)
    #expect(scan([wait("s1", "question", ago: 1, "My App")]).waiting["s1"]?.folder == "My App")
    #expect(scan([m("s1", 100), wait("s1", "limit", ago: 9)]).live["s1"] != nil)
}

@Test func escIsNotFinished() {
    let stopped = scan([f("s1~stopped", "\(Int(now.timeIntervalSince1970) - 2)")])
    #expect(stopped.interrupted == ["s1"] && stopped.live.isEmpty && stopped.quietEnds == ["s1"])
    #expect(scan([f("s1~stopped", "\(Int(now.timeIntervalSince1970) - 60)")]).spent == ["s1~stopped"])
    // The sound watcher: gone before its lease ran out means finished, unless it was stopped or waits.
    let expiry = now.timeIntervalSince1970 + 7000
    func ends(quiet: Set<String>) -> SessionsFinished? {
        var w = SessionWatch()
        for t in stride(from: 0.0, through: 30, by: 3) { _ = w.step(live: ["s1": expiry], now: now + t) }
        _ = w.step(live: [:], quiet: quiet, now: now + 33)
        return w.step(live: [:], now: now + 36)
    }
    #expect(ends(quiet: []) == .last)
    #expect(ends(quiet: ["s1"]) == nil)
}

@Test func eachWaitIsToldOnce() {
    var n = WaitNotices()
    let a = SessionWait(session: "s1", since: now, kind: .question, folder: "Coffee")
    let b = SessionWait(session: "codex-1", since: now, kind: .permission, folder: nil)
    #expect(n.due(["s1": a], fullyAwake: false, now: now).isEmpty)                    // napping: later
    #expect(n.due(["s1": a], fullyAwake: true, now: now + 3) == [a])
    #expect(n.due(["s1": a, "codex-1": b], fullyAwake: true, now: now + 6) == [b])
    #expect(n.due([:], fullyAwake: true, now: now + 9).isEmpty)
    let again = SessionWait(session: "s1", since: now + 60, kind: .question, folder: "Coffee")
    #expect(n.due(["s1": again], fullyAwake: true, now: now + 60) == [again])         // a new question
    #expect(n.due(["old": a], fullyAwake: true, now: now + 600).isEmpty)              // Ephedrine started long after
    #expect(a.title == "Claude Code needs you in Coffee" && b.title == "Codex needs you")
    #expect(waitingStatus([]) == nil && waitingStatus([a]) == a.title && waitingStatus([a, b]) == "2 agents need you")
}

@Test func inputIsSeenBetweenTwoLooksAndNotInANap() {
    var c = InputClock()
    #expect(c.lastInput(idle: 1, uptime: 100, now: now) == now - 1)
    #expect(c.lastInput(idle: 4, uptime: 103, now: now + 3) == now - 1)             // nothing touched
    #expect(c.lastInput(idle: 2, uptime: 106, now: now + 6) == now + 4)             // touched, 2 s ago
    #expect(c.lastInput(idle: 2.4, uptime: 109, now: now + 9) == now + 6.6)         // again, though idle went up
    #expect(c.lastInput(idle: 5.4, uptime: 112, now: now + 3612) == now + 6.6)      // an hour's sleep isn't input
    #expect(c.lastInput(idle: 0, uptime: 113, now: now + 3613) == now + 3613)
}

/// A command an agent left running: the Mac waits for it, but the session is done.
@Test func aBackgroundCommandHoldsTheMacNotTheSession() {
    func bg(_ sid: String, _ id: String, ago: Double) -> MarkerFile { f("\(sid)~bg-\(id)", "\(Int(now.timeIntervalSince1970 - ago))", written: ago) }
    let s = scan([bg("s1", "b1", ago: 7199), bg("s2", "b2", ago: 7200), bg("s2", "b3", ago: 9000), bg("s3", "b4", ago: 10), m("s4", 100)])
    #expect(Set(s.live.keys) == ["s4"] && s.working == ["s4"] && s.quietEnds.isEmpty)
    #expect(s.spent.isEmpty)   // past the limit it stays noted, or the next turn's end would start its time anew
    var asked: [String] = []
    #expect(s.inBackground(limit: 7200, now: now) { asked.append($0); return $0 != "s3" } == ["s1"] && asked == ["s1", "s3"])   // s3's window is gone
    #expect(s.inBackground(limit: 0, now: now) { _ in true }.isEmpty)
    #expect(s.inBackground(limit: -1, now: now) { _ in true } == ["s1", "s2", "s3"])
    let old = scan([bg("s1", "b1", ago: 31 * 86400), f("s2~bg-b2", "junk")])
    #expect(old.background.isEmpty && old.spent == ["s1~bg-b1", "s2~bg-b2"])
}
