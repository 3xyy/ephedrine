import Testing
import Foundation
@testable import EphedrineCore

private func parse(_ s: String) -> Result<ControlCommand, ControlURLError> { parseControlURL(URL(string: s)!) }

@Test func controlRoutes() {
    #expect(parse("ephedrine://stay-awake") == .success(.stayAwakeIndefinitely))
    #expect(parse("ephedrine://stay-awake?minutes=30") == .success(.stayAwake(minutes: 30)))
    #expect(parse("ephedrine://stay-awake/add?minutes=60") == .success(.addStayAwake(minutes: 60)))
    #expect(parse("ephedrine://stay-awake/off") == .success(.stayAwakeOff))
    #expect(parse("ephedrine://away/on") == .success(.away(.on)))
    #expect(parse("ephedrine://away/off") == .success(.away(.off)))
    #expect(parse("ephedrine://away/toggle") == .success(.away(.toggle)))
    #expect(parse("ephedrine://keep-awake/off") == .success(.keepAwake(.off)))
    #expect(parse("ephedrine://settings") == .success(.openSettings))
    #expect(parse("ephedrine://messages") == .success(.openMessages) && parse("ephedrine://messages/x") == .failure(.unknownRoute) && parse("ephedrine://messages?minutes=3") == .failure(.unexpectedQuery))
    #expect(parse("EPHEDRINE://Stay-Awake/OFF") == .success(.stayAwakeOff))       // case doesn't matter
    #expect(parse("ephedrine://stay-awake/?minutes=5") == .success(.stayAwake(minutes: 5)))   // trailing slash
    #expect(parse("ephedrine://stay-awake?minutes=43200") == .success(.stayAwake(minutes: 43200)))
}

@Test func controlRefusesAnythingElse() {
    #expect(parse("https://stay-awake") == .failure(.notOurs))
    #expect(parse("ephedrine://nope") == .failure(.unknownRoute))
    #expect(parse("ephedrine://") == .failure(.unknownRoute))
    #expect(parse("ephedrine://away") == .failure(.unknownRoute))               // needs on/off/toggle
    #expect(parse("ephedrine://away/maybe") == .failure(.unknownRoute))
    #expect(parse("ephedrine://stay-awake/off/now") == .failure(.unknownRoute))
    #expect(parse("ephedrine://stay-awake?minutes=0") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=-5") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=43201") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=1.5") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=+5") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=%D9%A3") == .failure(.badMinutes))   // a non-ASCII digit
    #expect(parse("ephedrine://stay-awake?minutes=99999999999999999999") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake/add") == .failure(.badMinutes))
    #expect(parse("ephedrine://stay-awake?minutes=5&minutes=6") == .failure(.unexpectedQuery))
    #expect(parse("ephedrine://stay-awake?minutes=5&x=1") == .failure(.unexpectedQuery))
    #expect(parse("ephedrine://stay-awake/off?minutes=5") == .failure(.unexpectedQuery))
    #expect(parse("ephedrine://settings?path=/etc") == .failure(.unexpectedQuery))
    #expect(parse("ephedrine://settings/x") == .failure(.unknownRoute))
    #expect(parse("ephedrine://user@stay-awake") == .failure(.unexpectedPart))
    #expect(parse("ephedrine://stay-awake:80") == .failure(.unexpectedPart))
    #expect(parse("ephedrine://stay-awake#x") == .failure(.unexpectedPart))
}

private func status(headline: String = "Awake for 41:02 more", away: Bool = false, at t: Double = 0) -> ControlStatus {
    ControlStatus(version: "1.3.5", pid: 42, enabled: true, keepingAwake: true, headline: headline, detail: nil,
                  stayAwake: .init(until: Date(timeIntervalSince1970: 3600), indefinite: false), away: away,
                  workingSessions: 1, workingAgents: ["Codex"], waiting: [],
                  usage: [.init(UsageLimit(key: "session", label: "Session (5h)", percent: 42, resetsAt: Date(timeIntervalSince1970: 7200)))],
                  updatedAt: Date(timeIntervalSince1970: t))
}

@Test func statusFileRoundTrips() {
    let s = status()
    let data = s.encoded()
    #expect(ControlStatus.decode(data) == s)
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"until\" : \"1970-01-01T01:00:00Z\""))
    #expect(text.contains("\"workingAgents\" : [\n    \"Codex\"\n  ]"))
    // Empty ones are written as null, not left out.
    var idle = s; idle.stayAwake = nil; idle.detail = nil
    let idleText = String(decoding: idle.encoded(), as: UTF8.self)
    #expect(idleText.contains("\"stayAwake\" : null") && idleText.contains("\"detail\" : null"))
    #expect(ControlStatus.decode(idle.encoded()) == idle)
}

@Test func statusFileIsWrittenOnChangeNotEveryTick() {
    let t0 = Date(timeIntervalSince1970: 1000)
    #expect(statusWriteDue(last: nil, lastWrite: nil, next: status(), now: t0))                      // first one
    #expect(statusWriteDue(last: status(), lastWrite: t0, there: false, next: status(), now: t0 + 3))   // deleted meanwhile
    #expect(!statusWriteDue(last: status(), lastWrite: t0, next: status(at: 3), now: t0 + 3))        // nothing new
    #expect(!statusWriteDue(last: status(), lastWrite: t0, next: status(headline: "Awake for 41:00 more"), now: t0 + 3))
    #expect(statusWriteDue(last: status(), lastWrite: t0, next: status(headline: "Awake for 40:30 more"), now: t0 + 30))
    #expect(statusWriteDue(last: status(), lastWrite: t0, next: status(away: true), now: t0 + 3))    // a real change: now
}

// New wording goes out at once; the same wording with later numbers waits.
@Test func statusFileKeepsUpWithTheHeadline() {
    let t0 = Date(timeIntervalSince1970: 1000), idle = status(headline: "Idle, sleeping in 0:12")
    #expect(!statusWriteDue(last: idle, lastWrite: t0, next: status(headline: "Idle, sleeping in 0:09"), now: t0 + 3))
    #expect(statusWriteDue(last: idle, lastWrite: t0, next: status(headline: "Sleeping in 9s…"), now: t0 + 3))
    #expect(statusWriteDue(last: status(headline: "Sleeping in 3s…"), lastWrite: t0, next: idle, now: t0 + 3))
    var detail = idle; detail.detail = "Then sleeps"
    #expect(statusWriteDue(last: idle, lastWrite: t0, next: detail, now: t0 + 3))
}

// "I'm back" clicked a moment after input already brought you back used to pause everything again.
@Test func onlyLeavingStartsAwayMode() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    for back in [nil, now - 1, now - 60] {
        #expect(awayStep(.off, away: false, lastReturnByInput: back, now: now) == .nothing)
        #expect(awayStep(.off, away: true, lastReturnByInput: back, now: now) == .exit)
        #expect(awayStep(.toggle, away: true, lastReturnByInput: back, now: now) == .exit)
        #expect(awayStep(.on, away: true, lastReturnByInput: back, now: now) == .nothing)
    }
    for asked in [ControlSwitch.on, .toggle] {
        #expect(awayStep(asked, away: false, lastReturnByInput: nil, now: now) == .enter)
        #expect(awayStep(asked, away: false, lastReturnByInput: now - 60, now: now) == .enter)
        #expect(awayStep(asked, away: false, lastReturnByInput: now - 1, now: now) == .ignore)
    }
}

// A link that turns the main switch off says so; nothing else does.
@Test func onlyALinkThatTurnsKeepAwakeOffIsAnnounced() {
    #expect(linkNeedsNotice(enabledBefore: true, enabledNow: false, sender: "com.apple.Safari"))
    #expect(linkNeedsNotice(enabledBefore: true, enabledNow: false, sender: "unknown app"))
    #expect(!linkNeedsNotice(enabledBefore: true, enabledNow: false, sender: raycastBundleID))   // Raycast shows its own
    #expect(!linkNeedsNotice(enabledBefore: false, enabledNow: false, sender: "com.apple.Safari"))
    #expect(!linkNeedsNotice(enabledBefore: true, enabledNow: true, sender: "com.apple.Safari"))
}

// Raycast draws the same usage bars from these; a null is always written, so
// every reader sees the same keys.
@Test func statusFileCarriesTheUsageLimits() throws {
    var s = status()
    s.usage = [.init(UsageLimit(key: "weekly_scoped:Fable", label: "Fable only", percent: 12.5, resetsAt: nil)),
               .init(UsageLimit(key: "mystery", label: "New kind", percent: 1, resetsAt: nil))]
    s.stayAwake = .init(until: nil, indefinite: true)
    s.waiting = [.init(SessionWait(session: "codex-1", since: Date(timeIntervalSince1970: 60), kind: .permission, folder: nil))]
    let root = try #require(try JSONSerialization.jsonObject(with: s.encoded()) as? [String: Any])
    let usage = try #require(root["usage"] as? [[String: Any]])
    #expect(usage[0]["label"] as? String == "Fable only" && usage[0]["percent"] as? Double == 12.5)
    #expect(usage[0]["windowSeconds"] as? Double == TimeInterval(7 * 86400) && usage[0]["resetsAt"] is NSNull)
    #expect(usage[1]["windowSeconds"] is NSNull)
    #expect((root["stayAwake"] as? [String: Any])?["until"] is NSNull)
    let waits = try #require(root["waiting"] as? [[String: Any]])
    #expect(waits[0]["agent"] as? String == "Codex" && waits[0]["kind"] as? String == "permission" && waits[0]["folder"] is NSNull)
    #expect(ControlStatus.decode(s.encoded()) == s)
    // A fetch that brings new numbers is a change worth writing at once.
    var later = status(); later.usage[0].percent = 43
    #expect(statusWriteDue(last: status(), lastWrite: Date(timeIntervalSince1970: 1000), next: later, now: Date(timeIntervalSince1970: 1003)))
}
