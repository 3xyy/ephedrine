import Testing
import Foundation
@testable import EphedrineCore

// What Codex 0.179 answered on the owner's Mac (2026-12-21), the account id left out.
private let answer = """
{"method":"remoteControl/status/changed","params":{}}
{"id":1,"result":{"userAgent":"x"}}
{"id":2,"result":{"ordinaryUsageAllowed":true,"rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":96,"windowDurationMins":300,"resetsAt":1797850194},"secondary":{"usedPercent":65,"windowDurationMins":10080,"resetsAt":1798334445},"planType":"plus"},"rateLimitsByLimitId":{"codex_spark":{"limitId":"codex_spark","limitName":"GPT-5.5 Spark","primary":{"usedPercent":3,"windowDurationMins":300,"resetsAt":1797850194},"secondary":null},"codex":{"limitId":"codex","limitName":null,"primary":{"usedPercent":96,"windowDurationMins":300,"resetsAt":1797850194},"secondary":{"usedPercent":65,"windowDurationMins":10080,"resetsAt":1798334445}}}}}
"""

@Test func codexUsageBecomesMenuRows() throws {
    let now = Date(timeIntervalSince1970: 1_797_840_000)
    let rows = parseCodexUsage(try #require(codexRateLimits(output: answer)), now: now)
    #expect(rows.map(\.label) == ["Codex session (5h)", "Codex weekly", "Codex · GPT-5.5 Spark session (5h)"])
    #expect(rows.map(\.percent) == [96, 65, 3])
    #expect(rows.map(\.key) == ["codex:codex:primary", "codex:codex:secondary", "codex:codex_spark:primary"])
    #expect(rows[0].window == TimeInterval(5 * 3600) && rows[1].window == TimeInterval(7 * 86400))
    #expect(rows[0].resetsAt == Date(timeIntervalSince1970: 1_797_850_200))   // to the minute, like Claude's
    // The bars get the same pacing as Claude's: 2 h 10 min in, 96% used.
    let pace = try #require(usagePace(rows[0], now: now))
    #expect(pace.nowText == "Now: 2 hr 10 min of 5 hr" && pace.runsOutAt != nil)
    #expect(ControlStatus.Usage(rows[1]).windowSeconds == TimeInterval(7 * 86400))
}

@Test func anUnstartedCodexWindowHasNoResetTime() {
    let now = Date(timeIntervalSince1970: 1_797_890_610)
    func row(_ used: Int, resetsIn s: Double) -> UsageLimit? {
        parseCodexUsage(["rateLimits": ["primary": ["usedPercent": used, "windowDurationMins": 300, "resetsAt": now.timeIntervalSince1970 + s]]], now: now).first
    }
    #expect(row(0, resetsIn: 18000)?.resetsAt == nil)       // nothing used: "in 5 hours" is always 5 hours away
    #expect(row(0, resetsIn: 9000)?.resetsAt != nil)        // rounded down to 0, but running
    #expect(row(1, resetsIn: 18000)?.resetsAt != nil)
    #expect(row(0, resetsIn: 18000)?.label == "Codex session (5h)")  // no per-limit list: the single one
}

@Test func noCodexUsageWithoutAnAnswer() {
    #expect(codexRateLimits(output: "") == nil)
    #expect(codexRateLimits(output: #"{"id":1,"result":{"rateLimits":{}}}"#) == nil)
    #expect(codexRateLimits(output: #"{"id":2,"error":{"code":-32600,"message":"not signed in"}}"#) == nil)
    #expect(parseCodexUsage(["rateLimits": ["primary": NSNull(), "secondary": ["windowDurationMins": 300]]], now: Date()).isEmpty)
    // An error is an answer too: waiting on took 15 s each time.
    #expect(codexAnswered(output: #"{"id":2,"error":{"code":-32600}}"#) && codexAnswered(output: answer))
    #expect(!codexAnswered(output: #"{"id":1,"result":{}}"# + "\nnot json"))
    let requests = codexUsageRequest.split(separator: "\n")
    #expect(requests.count == 3 && requests.allSatisfy { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) != nil })
}

@Test func codexWindowNames() {
    #expect(codexWindowName(300 * 60) == "session (5h)" && codexWindowName(10080 * 60) == "weekly")
    #expect(codexWindowName(43200 * 60) == "(30d)" && codexWindowName(1440 * 60) == "(24h)" && codexWindowName(nil) == "limit" && codexWindowName(1800) == "(30m)")
}

@Test func codexIsAskedOnlyWhenItMatters() {
    let t = Date(timeIntervalSince1970: 1000)
    #expect(codexUsageDue(lastAsked: nil, menuOpening: false, codexWorkedSince: false, now: t))
    #expect(!codexUsageDue(lastAsked: t, menuOpening: true, codexWorkedSince: true, now: t + 60))
    #expect(codexUsageDue(lastAsked: t, menuOpening: true, codexWorkedSince: false, now: t + 61))
    #expect(!codexUsageDue(lastAsked: t, menuOpening: false, codexWorkedSince: false, now: t + 9999))   // Codex idle: leave it be
    #expect(!codexUsageDue(lastAsked: t, menuOpening: false, codexWorkedSince: true, now: t + 600))
    #expect(codexUsageDue(lastAsked: t, menuOpening: false, codexWorkedSince: true, now: t + 601))
    // A limit that reset since: its old percentage must go, though Codex is idle. Once.
    #expect(codexUsageDue(lastAsked: t, menuOpening: false, codexWorkedSince: false, resets: [t + 700], now: t + 700))
    #expect(!codexUsageDue(lastAsked: t, menuOpening: false, codexWorkedSince: false, resets: [t + 700], now: t + 699))
    #expect(!codexUsageDue(lastAsked: t + 710, menuOpening: false, codexWorkedSince: false, resets: [t + 700], now: t + 9999))
}
