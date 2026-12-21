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
private func wait(_ sid: String, _ kind: String, ago: Double, _ folder: String = "Scholr") -> MarkerFile {
    f(sid + "~wait", "\(Int(now.timeIntervalSince1970 - ago)) \(kind) \(folder)", written: ago)
}
private func scan(_ files: [MarkerFile], input ago: Double = 9999) -> SessionScan {
    scanSessions(files, now: now, lastInput: now.addingTimeInterval(-ago), leaseFallback: 300)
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
    #expect(q(300).waiting["s1"] == SessionWait(session: "s1", since: now.addingTimeInterval(-300), kind: .question, folder: "Scholr"))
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

// Approving a command fires no hook until it's done. So a permission counts as
// waiting only while nobody has touched the Mac, and holds for half an hour in
// case it was given from a phone.
@Test func aPermissionIsOnlyTrustedWhileNobodyWasThere() {
    func p(_ ago: Double, input: Double) -> SessionScan {
        scan([m("s1", 100, written: ago), m("s1~t1", 5000, written: ago + 6), wait("s1", "permission", ago: ago)], input: input)
    }
    #expect(p(100, input: 200).waiting["s1"]?.kind == .permission && p(100, input: 200).live["s1"] != nil)
    #expect(p(1799, input: 1805).live["s1"] != nil)
    #expect(p(1800, input: 1806).live["s1"] == nil)
    #expect(p(1800, input: 60).waiting.isEmpty && p(1800, input: 60).live["s1"] != nil)   // maybe approved: a build may be running
    // Two calls at once: which one waits isn't known, so neither is dropped.
    let two = scan([m("s1~t1", 5000, written: 2006), m("s1~t2", 5000, written: 2005), wait("s1", "permission", ago: 2000)])
    #expect(two.live["s1"] != nil && two.waiting["s1"] != nil)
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
    let a = SessionWait(session: "s1", since: now, kind: .question, folder: "Scholr")
    let b = SessionWait(session: "codex-1", since: now, kind: .permission, folder: nil)
    #expect(n.due(["s1": a], fullyAwake: false, now: now).isEmpty)                    // napping: later
    #expect(n.due(["s1": a], fullyAwake: true, now: now + 3) == [a])
    #expect(n.due(["s1": a, "codex-1": b], fullyAwake: true, now: now + 6) == [b])
    #expect(n.due([:], fullyAwake: true, now: now + 9).isEmpty)
    let again = SessionWait(session: "s1", since: now + 60, kind: .question, folder: "Scholr")
    #expect(n.due(["s1": again], fullyAwake: true, now: now + 60) == [again])         // a new question
    #expect(n.due(["old": a], fullyAwake: true, now: now + 600).isEmpty)              // Ephedrine started long after
    #expect(a.title == "Claude Code needs you in Scholr" && b.title == "Codex needs you")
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
