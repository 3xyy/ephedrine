import Foundation
import Testing
@testable import EphedrineCore

private let day = Date(timeIntervalSince1970: 1_797_800_000)
private func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

private func answer(_ id: String, _ at: Date = day, model: String = "claude-opus-5-6", output: Int = 0, input: Int = 0, read: Int = 0,
                    cwd: String = "/w/Coffee") -> Data {
    Data(#"{"type":"assistant","timestamp":"\#(iso(at))","cwd":"\#(cwd)","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":\#(input),"cache_read_input_tokens":\#(read),"cache_creation_input_tokens":0,"output_tokens":\#(output)}}}"#.utf8)
}

private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Test func tokensAreWeighedByTheirPrice() {
    let u: [String: Any] = ["input_tokens": 100, "cache_read_input_tokens": 1000, "cache_creation_input_tokens": 50,
                            "cache_creation": ["ephemeral_1h_input_tokens": 20, "ephemeral_5m_input_tokens": 30], "output_tokens": 10]
    // Opus 5.6: $4 in, reads at 0.05, writes at 1.25 and 2, output at 5.
    // 100 + 50 (reads) + 37.5 + 40 (writes) + 50 (output)
    let w = claudeWeight(u, model: "claude-opus-5-6")
    #expect(near(w, 1110))
    #expect(near(claudeWeight(["cache_creation_input_tokens": 100], model: "claude-opus-5-6"), 500))   // an older line without the kinds
    #expect(claudeWeight([:], model: "<synthetic>") == 0)
}

@Test func eachModelHasItsPrice() {
    func p(_ m: String, _ prompt: Double = 0) -> [Double] { let x = claudePrice(m, prompt: prompt); return [x.input, x.read] }
    #expect(p("claude-fable-5-2") == [8, 0.025]); #expect(p("claude-fable-5-1") == [10, 0.025]); #expect(p("claude-fable-5") == [10, 0.1])
    #expect(p("claude-opus-5-5") == [4, 0.05]); #expect(p("claude-opus-5") == [5, 0.1]); #expect(p("claude-opus-4-8") == [5, 0.1])
    #expect(p("claude-opus-4-1-20250805") == [15, 0.1]); #expect(p("claude-opus-4-20250514") == [15, 0.1])
    #expect(p("claude-sonnet-5-6") == [2, 0.05]); #expect(p("claude-sonnet-5") == [2, 0.1]); #expect(p("claude-sonnet-4-6") == [3, 0.1])
    #expect(p("claude-haiku-5-5", 100_000) == [0.1, 0.1]); #expect(p("claude-haiku-5-5", 100_001) == [0.5, 0.1]); #expect(p("claude-haiku-4-5") == [1, 0.1])
    #expect(p("claude-opus-5-6[1m]") == [4, 0.05]); #expect(p("claude-opus-6") == [4, 0.05]); #expect(p("something-new") == [4, 0.05])
}

@Test func anAnswerCountsOnceForItsFirstSession() {
    var t = UseTally()
    t.take(answer("m1", output: 10), session: "a")
    t.take(answer("m1", output: 30), session: "a")     // its next block: the whole answer now
    t.take(answer("m1", output: 30), session: "b")     // b resumed a, and copied its lines
    t.take(answer("m2", output: 10), session: "b")
    let s = t.shares(.claude, since: day.addingTimeInterval(-10))
    #expect(s.map(\.session) == ["a", "b"]); #expect(near(s[0].share, 0.75)); #expect(near(s[1].share, 0.25))
}

@Test func onlyThisWeekCounts() {
    var t = UseTally()
    t.take(answer("old", day.addingTimeInterval(-100), output: 1000), session: "a")
    t.take(answer("new", output: 10), session: "b")
    #expect(t.shares(.claude, since: day.addingTimeInterval(-50)).map(\.session) == ["b"])
    t.forget(before: day.addingTimeInterval(-50))
    #expect(t.shares(.claude, since: .distantPast).map(\.session) == ["b"])
    #expect(UseTally().shares(.claude, since: .distantPast).isEmpty)
}

@Test func aSessionIsNamedAndCanBeReopened() {
    var t = UseTally()
    t.take(Data(#"{"type":"ai-title","aiTitle":"Its own"}"#.utf8), session: "a")
    t.take(answer("m1", output: 10, cwd: "/w/it's here"), session: "a")
    t.take(answer("m2", output: 10, cwd: "/w/it's here/sub"), session: "a")   // after a cd
    var s = t.shares(.claude, since: .distantPast)[0]
    #expect(s.name == "Its own"); #expect(s.folder == "it's here"); #expect(s.last == day)
    #expect(s.resumeCommand == #"cd '/w/it'\''s here' && claude --resume a"#)
    t.take(Data(#"{"type":"custom-title","customTitle":"Yours"}"#.utf8), session: "a")
    s = t.shares(.claude, since: .distantPast)[0]
    #expect(s.name == "Yours")
    let odd = SessionUse(session: "codex-x1", agent: .codex, title: nil, cwd: "/w/a\u{1B}]b", last: day, share: 0.004)
    #expect(odd.resumeCommand == "codex resume x1"); #expect(odd.percent == "under 1%")
    func reopen(_ cwd: String) -> String { SessionUse(session: "a", agent: .claude, title: nil, cwd: cwd, last: day, share: 1).resumeCommand }
    #expect(reopen("/w/a\\'; x; '") == "claude --resume a")     // fish would end the quotes there
    #expect(reopen("-") == "claude --resume a")
    #expect(SessionUse(session: "a", agent: .claude, title: nil, cwd: "/", last: day, share: 0.376).name == "A session")
    #expect(SessionUse(session: "a", agent: .claude, title: nil, cwd: nil, last: day, share: 0.376).percent == "38%")
}

private func codexStep(_ input: Int, _ cached: Int, _ output: Int, _ at: Date = day) -> Data {
    Data(#"{"timestamp":"\#(iso(at))","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output)}}}}"#.utf8)
}

@Test func codexsRunningTotalIsSplitIntoSteps() {
    var t = UseTally()
    t.take(Data(#"{"type":"session_meta","payload":{"id":"x","cwd":"/w/One"}}"#.utf8), session: "codex-a")
    t.take(codexStep(1000, 900, 50, day.addingTimeInterval(-100)), session: "codex-a")    // 150, before the week
    t.take(codexStep(1300, 1000, 100), session: "codex-a")                                // 400 in all: 250 more
    t.take(codexStep(1300, 1000, 100), session: "codex-a")                                // said again
    t.take(codexStep(40, 0, 10, day.addingTimeInterval(5)), session: "codex-a")           // started counting again: 50
    t.take(codexStep(100, 0, 0), session: "codex-b")
    let s = t.shares(.codex, since: day.addingTimeInterval(-10))
    #expect(s.map(\.session) == ["codex-a", "codex-b"]); #expect(near(s[0].share, 0.75)); #expect(s[0].folder == "One")
    #expect(t.shares(.claude, since: .distantPast).isEmpty)
}

@Test func onlyLinesThatCountAreParsed() {
    #expect(UseTally.wanted(answer("m"), .claude)); #expect(UseTally.wanted(codexStep(1, 0, 0), .codex))
    #expect(UseTally.wanted(Data(#"{"type":"ai-title","aiTitle":"x"}"#.utf8), .claude))
    #expect(UseTally.wanted(Data(#"{"type":"session_meta","payload":{}}"#.utf8), .codex))
    #expect(!UseTally.wanted(Data(#"{"type":"user","message":"{\"type\":\"assistant\"}"}"#.utf8), .claude))
    #expect(!UseTally.wanted(Data(#"{"type":"event_msg","payload":{"type":"agent_message"}}"#.utf8), .codex))
    // Quoted inside another line it isn't an answer.
    var t = UseTally()
    t.take(Data(#"{"type":"progress","data":{"type":"assistant","timestamp":"\#(iso(day))","message":{"id":"m","usage":{"output_tokens":5}}}}"#.utf8), session: "a")
    #expect(t.shares(.claude, since: .distantPast).isEmpty)
}

@Test func aTranscriptsPathSaysItsSession() {
    #expect(transcriptSession("-w-Coffee/abc-1.jsonl") == "abc-1")
    #expect(transcriptSession("-w-Coffee/abc-1/subagents/agent-a1.jsonl") == "abc-1")
    #expect(transcriptSession("-w-Coffee/abc-1/subagents/workflows/wf_1/agent-a1.jsonl") == "abc-1")
    #expect(transcriptSession("-w-Coffee/abc-1/subagents/agent-a1.meta.json") == nil)
    #expect(transcriptSession("-w-Coffee/--some-flag.jsonl") == nil); #expect(transcriptSession("-w-Coffee/-c/subagents/agent-a1.jsonl") == nil)
    #expect(transcriptSession("-w-Coffee/abc-1\n.jsonl") == nil)
    #expect(transcriptSession("-w-Coffee/x; rm.jsonl") == nil); #expect(transcriptSession("x.jsonl") == nil)
    #expect(codexRolloutSession("rollout-2026-12-21T09-34-14-01a297f3-9999-70e1-b209-bfe8df7060ac.jsonl") == "codex-01a297f3-9999-70e1-b209-bfe8df7060ac")
    #expect(codexRolloutSession("rollout-2026.jsonl") == nil); #expect(codexRolloutSession("notes.jsonl") == nil)
}

@Test func theWeekBeganSevenDaysBeforeItsReset() {
    func l(_ k: String, _ r: Date?) -> UsageLimit { UsageLimit(key: k, label: k, percent: 1, resetsAt: r) }
    let r = day.addingTimeInterval(86400)
    #expect(weekBegan([l("session", day.addingTimeInterval(60)), l("weekly_scoped:Fable", day.addingTimeInterval(5)), l("weekly_all", r)], now: day)
            == r.addingTimeInterval(-7 * 86400))
    #expect(weekBegan([], now: day) == day.addingTimeInterval(-7 * 86400))
    #expect(weekBegan([l("weekly_all", day.addingTimeInterval(-60))], now: day) == day.addingTimeInterval(-7 * 86400))   // an old answer
}

@Test func aGrowingFileIsReadFromWhereItWasLeft() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("lines-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    func add(_ s: String) throws { let h = try #require(FileHandle(forWritingAtPath: path)); try h.seekToEnd(); try h.write(contentsOf: Data(s.utf8)); try h.close() }
    func read(_ from: UInt64) -> (UInt64, [String]) { var got: [String] = []; let at = readNewLines(path, from: from) { got.append(String(decoding: $0, as: UTF8.self)) }; return (at, got) }
    try Data("one\ntwo\nthr".utf8).write(to: URL(fileURLWithPath: path))
    var (at, got) = read(0)
    #expect(got == ["one", "two"]); #expect(at == 8)         // "thr" isn't finished
    try add("ee\nfour\n")
    (at, got) = read(at)
    #expect(got == ["three", "four"])
    #expect(read(at).1.isEmpty)
    let long = String(repeating: "x", count: 3 << 20)        // longer than one read
    try add(long + "\nend\n")
    #expect(read(at).1 == [long, "end"])
    try Data("new\n".utf8).write(to: URL(fileURLWithPath: path))
    #expect(read(at).1 == ["new"])                           // it got shorter: another file now
    #expect(readNewLines(path + "-none", from: 7) { _ in } == 7)
}
