import Foundation
import Testing
@testable import EphedrineCore

// Lines as Claude Code 2.1.358 writes them, with made-up texts.
private let reset = Date(timeIntervalSince1970: 1_798_099_200)   // 2026-12-24 08:00:00 UTC
private func stamp(_ s: TimeInterval) -> String {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: reset.addingTimeInterval(s))
}
private func line(_ at: TimeInterval, _ d: [String: Any]) -> String {
    var d = d; d["timestamp"] = stamp(at)
    return String(decoding: try! JSONSerialization.data(withJSONObject: d, options: [.withoutEscapingSlashes]), as: UTF8.self)
}
private func user(_ at: TimeInterval, _ text: String, origin: String? = nil, meta: Bool = false, note: String? = nil) -> String {
    var d: [String: Any] = ["type": "user", "message": ["role": "user", "content": text]]
    if let origin { d["origin"] = ["kind": origin] }
    if meta { d["isMeta"] = true }
    if let note { d["usageLimitNote"] = note }
    return line(at, d)
}
private func says(_ at: TimeInterval, _ text: String = "Ok") -> String { line(at, ["type": "assistant", "message": ["role": "assistant", "content": [["type": "text", "text": text]]]]) }
private func hit(_ at: TimeInterval, resets: Date? = reset) -> String {
    var d: [String: Any] = ["type": "assistant", "isApiErrorMessage": true, "apiError": "usage_limit_reached",
                            "message": ["content": [["type": "text", "text": "You've hit your 5-hour limit · resets 12am (America/Los_Angeles) · out of usage credits"]]]]
    if let resets { d["apiErrorParams"] = ["rate_limit_info": ["resetsAt": Int(resets.timeIntervalSince1970), "rateLimitType": "five_hour"]] }
    return line(at, d)
}
private func wrapUp(_ at: TimeInterval) -> String { user(at, "[A short grace allowance remains", meta: true, note: "wrap_up") }
private func release(_ at: TimeInterval) -> String { user(at, "[Earlier usage-limit notes no longer apply.", meta: true, note: "release") }
private func notice(_ at: TimeInterval, _ text: String = "Usage limit reached · set to continue automatically at 12am") -> String { line(at, ["type": "system", "subtype": "informational", "content": text]) }
private func stop(_ lines: String...) -> LimitStop? { stop(lines) }
private func stop(_ lines: [String]) -> LimitStop? {
    var r = LimitReader(timeZone: TimeZone(identifier: "America/Los_Angeles")!); r.feed(Data((lines.joined(separator: "\n") + "\n").utf8)); return r.stop
}

// ── What the transcript says ──

@Test func aChatThatStoppedAtALimitIsSeen() {
    // Its last words before the reset aren't "it went on".
    let s = stop(user(-900, "Build it", origin: "human"), says(-800), wrapUp(-300), says(-260), notice(-259))
    #expect(s?.reset == reset && s?.over == nil && s?.at == reset.addingTimeInterval(-259))
    #expect(stop(wrapUp(-300), says(-260)) == LimitStop(at: reset.addingTimeInterval(-300)))   // no time given
    #expect(stop(user(-900, "Build it", origin: "human"), says(-800)) == nil)
    #expect(stop(user(-900, "What does \"Usage limit reached\" mean?", origin: "human"), says(-800, "You've hit your limit · resets 3am")) == nil)
}

@Test func anExactResetTimeWins() {
    #expect(stop(hit(-100, resets: reset.addingTimeInterval(600)))?.reset == reset.addingTimeInterval(600))
    #expect(stop(hit(-100, resets: nil))?.reset == reset)   // read from its words, by its own time zone
    // A date further off isn't mistaken for the next 12am, nor for "not said".
    #expect(stop(notice(-100, "Usage limit reached · set to continue automatically at Dec 27, 12am"))?.reset == .distantFuture)
    // An older notice's time is that day's, however late it's read.
    #expect(stop(notice(-3600, "Usage limit reached again · set to continue automatically at 11:40pm"))?.reset == reset.addingTimeInterval(-1200))
}

@Test func whoWentOnIsTold() {
    let start = [wrapUp(-300), says(-260), notice(-259)]
    func then(_ l: String...) -> LimitStop.Over? { stop(start + l)?.over }
    #expect(then(user(40, "continue", origin: "human")) == .you)
    #expect(then(user(40, "continue")) == .you)                                            // older versions note no origin
    #expect(then(user(76, "Your claude.ai usage limit has reset. Continue", origin: "auto-continuation", meta: true)) == .claude)
    #expect(then(notice(-100, "Automatic continue was turned off — the task will not resume on its own")) == .turnedOff)
    #expect(then(line(-50, ["type": "attachment", "attachment": ["type": "queued_command", "commandMode": "prompt", "prompt": "go", "origin": ["kind": "human"]]])) == .you)
    #expect(then(user(20, "Agent done", origin: "peer", meta: true), says(24)) == .running)   // woken after the reset, and it works
}

/// 2026-12-24: a background agent reported after the limit, and the chat hit it again. Nobody had continued it.
@Test func whatComesInBeforeTheResetIsntGoingOn() {
    let s = stop(wrapUp(-300), says(-260), notice(-259), user(-150, "Agent done", origin: "peer", meta: true), release(-149), hit(-149),
                 user(-148, "<task-notification>", origin: "task-notification"))
    #expect(s?.over == nil && s?.reset == reset && s?.at == reset.addingTimeInterval(-149))
    // Answered within what was left: still stopped.
    let t = stop(wrapUp(-300), says(-260), notice(-259), user(-150, "<task-notification>", origin: "task-notification"), says(-140))
    #expect(t?.over == nil && t?.reset == reset)
    #expect(stop(notice(-259), wrapUp(-100), says(-90))?.reset == reset)   // said again without the time
    // What a step printed isn't you.
    #expect(stop(notice(-259), line(20, ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t", "content": "ok"], ["type": "text", "text": "ok"]]]]))?.over == nil)
    // The last words of the same turn, seconds past the reset, aren't a new start.
    #expect(stop(wrapUp(-20), notice(-19), says(5))?.over == nil)
}

@Test func aLimitHitAgainCountsAgain() {
    let next = reset.addingTimeInterval(5 * 3600)
    let s = stop(notice(-259), user(30, "continue", origin: "human"), says(60), hit(9000, resets: next))
    #expect(s?.over == nil && s?.reset == next)
    #expect(stop("{\"type\":\"user\",\"mess", notice(-259), "{broken")?.reset == reset)   // a cut line at either end
    #expect(stop(notice(-259), line(30, ["type": "user", "isSidechain": true, "message": ["content": "go"]]))?.over == nil)
}

/// Read as it grows: a line cut in two is one line, and nothing counts twice.
@Test func aGrowingTranscriptIsFollowed() {
    let all = Data([user(-900, "Build it", origin: "human"), wrapUp(-300), notice(-259), user(40, "continue", origin: "human"), hit(9000, resets: reset.addingTimeInterval(18000)), ""].joined(separator: "\n").utf8)
    var r = LimitReader(), seen: [LimitStop?] = []
    for i in stride(from: 0, to: all.count, by: 7) { r.feed(all.subdata(in: i..<min(i + 7, all.count))); if seen.last != .some(r.stop) { seen.append(r.stop) } }
    #expect(seen.map { $0?.over } == [nil, nil, nil, .you, nil] && seen.last??.reset == reset.addingTimeInterval(18000))
    // Its raw requests hold every earlier message, old limits too: not a new one.
    #expect(stop(notice(-259), user(40, "continue", origin: "human"), "{\"type\":\"api-request-blob\",\"timestamp\":\"\(stamp(50))\",\"apiError\":\"usage_limit_reached\"}")?.over == .you)
}

/// What the first look leaves out is looked for by words: each kind of limit line has one.
@Test func everyKindOfLimitLineIsFoundAfterAnEarlierOne() {
    let before = [notice(-9000), user(-8000, "continue", origin: "human")]
    #expect(stop(before)?.over == .you)
    let bare = line(-259, ["type": "assistant", "isApiErrorMessage": true, "apiError": "usage_limit_reached", "message": ["content": [["type": "text", "text": "Out of usage"]]]])
    for line in [notice(-259), wrapUp(-259), hit(-259, resets: reset), bare] { #expect(stop(before + [line])?.over == nil) }
}

@Test func theFileIsFollowedAndReadAgainWhenReplaced() throws {
    let path = NSTemporaryDirectory() + "limit-\(UUID().uuidString).jsonl"
    defer { try? FileManager.default.removeItem(atPath: path) }
    func write(_ l: [String]) throws { try Data((l.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: path)) }
    var f = LimitFollower(path: path, first: 3000)
    #expect(!f.look().known)
    try write([user(-900, "Build it", origin: "human"), hit(-259, resets: reset)])
    #expect(f.look().stop?.reset == reset && f.look().stop?.over == nil)
    let h = try #require(FileHandle(forWritingAtPath: path)); try h.seekToEnd(); try h.write(contentsOf: Data((user(40, "continue", origin: "human") + "\n").utf8)); try h.close()
    #expect(f.look().stop?.over == .you)
    #expect(f.size == (try FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64))   // each part once
    try write([hit(-100, resets: reset.addingTimeInterval(600))])   // shorter: another file
    #expect(f.look().stop?.reset == reset.addingTimeInterval(600))
    // Only the end of a long one is read.
    try write([hit(-259, resets: reset), user(-200, String(repeating: "x", count: 4000), origin: "peer")])
    var late = LimitFollower(path: path, first: 3000)
    #expect(late.look() == (true, nil))
}

// ── When to type ──

private func look(_ at: TimeInterval, stop s: LimitStop? = LimitStop(at: reset.addingTimeInterval(-259), reset: reset), chat: Bool = true, read: Bool = true, notice: Bool = true,
                  claudeHolds: Bool = false, atPrompt: Bool = true, stuck: Bool = false, awake: Bool = true, woken: Bool = false) -> LimitLook {
    LimitLook(now: reset.addingTimeInterval(at), chatKnown: chat, stop: s, screenRead: read, noticeShowing: notice, claudeHoldsPrompt: claudeHolds, atPrompt: atPrompt, stuck: stuck, fullyAwake: awake, wokenForIt: woken)
}
private func went(_ o: LimitStop.Over) -> LimitStop { var s = LimitStop(at: reset.addingTimeInterval(-259), reset: reset); s.over = o; return s }
private func isOver(_ s: LimitStep) -> Bool { if case .over = s { return true }; return false }
private func isGiveUp(_ s: LimitStep) -> Bool { if case .giveUp = s { return true }; return false }

@Test func continueIsTypedSoonAfterTheReset() {
    var w = LimitWait(reset: reset)
    #expect(w.step(look(-10)) == .wait && w.step(look(24)) == .wait && w.step(look(25)) == .type)
    // The notice scrolled away, or the pane shows something older: the transcript knows better (2026-12-10 and 11).
    #expect(w.step(look(-600, read: true, notice: false)) == .wait && w.step(look(30, notice: false)) == .type)
    // Without a transcript the screen has to say it.
    #expect(w.step(look(30, stop: nil, chat: false)) == .type)
    #expect(isOver(w.step(look(-600, stop: nil, chat: false, notice: false))))
    #expect(w.step(look(-600, stop: nil, chat: false, read: false, notice: false)) == .wait)
    #expect(isOver(w.step(look(-600, stop: nil, chat: true, notice: false))) && w.step(look(30, stop: nil, chat: true, notice: true)) == .type)
}

@Test func nothingIsTypedWhereTheChatWentOn() {
    for o in [LimitStop.Over.you, .claude, .running, .turnedOff] { var w = LimitWait(reset: reset); #expect(isOver(w.step(look(30, stop: went(o)))), "\(o)") }
}

/// Claude Code continues by itself 76 to 88 s after a reset, when it does. Two "continue"s at once would be worse than one later.
@Test func claudesOwnMomentIsLeftToIt() {
    var w = LimitWait(reset: reset)
    #expect(w.step(look(54)) == .type && w.step(look(60)) == .wait && w.step(look(119)) == .wait && w.step(look(121)) == .type)
    // A dialog of its own holds the prompt: only once that's clearly not coming.
    #expect(w.step(look(30, claudeHolds: true)) == .wait && w.step(look(149, claudeHolds: true)) == .wait && w.step(look(151, claudeHolds: true)) == .type)
}

@Test func oneLookDoesntUseUpTheWait() {
    var w = LimitWait(reset: reset)
    #expect(w.step(look(30, atPrompt: false)) == .wait && w.step(look(40)) == .type)       // a draft, a menu: until it's free
    #expect(w.step(look(200, read: false)) == .wait)
    #expect(w.step(look(300, atPrompt: false)) == .wait && isGiveUp(w.step(look(330, atPrompt: false))))
    var s = LimitWait(reset: reset)
    #expect(isGiveUp(s.step(look(30, stuck: true))))
}

@Test func itChecksThatTheChatWentOnAndTriesAgain() {
    var w = LimitWait(reset: reset)
    #expect(w.step(look(30)) == .type); w.typed(at: reset.addingTimeInterval(30))
    #expect(w.step(look(35)) == .wait)                                                      // not in the transcript yet
    #expect(w.step(look(50, stop: went(.you))) == .wait)                                    // our own "continue"
    #expect(isOver(w.step(look(160, stop: went(.you)))))
    // It wrote so much since that the limit is out of the part that's read: it went on.
    var busy = LimitWait(reset: reset); busy.typed(at: reset.addingTimeInterval(30))
    #expect(isOver(busy.step(look(125, stop: nil, chat: true, notice: false))))
    // The limit was still on: the same reset again. Three tries in all.
    var again = LimitWait(reset: reset); again.typed(at: reset.addingTimeInterval(30))
    let same = LimitStop(at: reset.addingTimeInterval(33), reset: reset)
    #expect(again.step(look(80, stop: same)) == .wait && again.step(look(125, stop: same)) == .type)
    again.typed(at: reset.addingTimeInterval(125))
    #expect(again.step(look(190, stop: same)) == .type); again.typed(at: reset.addingTimeInterval(190))
    #expect(isGiveUp(again.step(look(255, stop: same))))
}

@Test func aLaterLimitStartsTheWaitAnew() {
    var w = LimitWait(reset: reset); w.typed(at: reset.addingTimeInterval(30))
    let next = reset.addingTimeInterval(5 * 3600)
    #expect(w.step(look(9000, stop: LimitStop(at: reset.addingTimeInterval(8990), reset: next))) == .wait && w.reset == next && w.tries == 0)
    // The week's limit isn't waited out.
    var v = LimitWait(reset: reset)
    #expect(isOver(v.step(look(40, stop: LimitStop(at: reset.addingTimeInterval(33), reset: reset.addingTimeInterval(40 * 3600))))))
}

@Test func aResetTheMacSleptThrough() {
    var w = LimitWait(reset: reset)
    #expect(w.step(look(3600, awake: false)) == .wait)                  // napping: judged once it's awake
    #expect(w.step(look(3600)) == .missed)                              // you woke it: you may be doing something else there
    #expect(w.step(look(3600, woken: true)) == .type)                   // Ephedrine woke it for this
    #expect(w.step(look(3600, stop: went(.you), awake: false)) != .missed)
}

@Test func waitsAreTakenFromTheTranscriptToo() {
    let s = LimitStop(at: reset.addingTimeInterval(-259), reset: reset)
    #expect(limitWaitFrom(s, fallback: nil, now: reset.addingTimeInterval(-100))?.reset == reset)
    #expect(limitWaitFrom(LimitStop(at: s.at), fallback: reset, now: reset)?.reset == reset && limitWaitFrom(LimitStop(at: s.at), fallback: nil, now: reset) == nil)
    #expect(limitWaitFrom(went(.you), fallback: nil, now: reset) == nil)
    #expect(limitWaitFrom(s, fallback: nil, now: reset.addingTimeInterval(330)) == nil)     // long over when the app started
    #expect(limitWaitFrom(LimitStop(at: reset.addingTimeInterval(-7 * 3600), reset: reset), fallback: nil, now: reset.addingTimeInterval(-60)) == nil)   // more than 6 hours: the week's
}

@Test func theLiveScreenIsCheckedOnceMore() {
    let prompt = "╭──────────╮\n│ > │\n╰──────────╯\n  ? for shortcuts", limit = "∷ Usage limit reached · set to continue automatically at 12am\n"
    #expect(limitPromptFree(limit + prompt) && limitPromptFree("a lot of other text\n" + prompt))
    #expect(!limitPromptFree("$ ls") && !limitPromptFree(limit + "│ > half a though │\n  ? for shortcuts") && !limitPromptFree("✻ Baking… (12s · esc to interrupt)\n" + prompt))
    #expect(!limitPromptFree("Allow this?\n❯ 1. Yes\n  2. No\n  ? for shortcuts") && !limitPromptFree("Allow this?\n❯ 1. Yes\n  2. No\n❯ \n  ? for shortcuts"))
    #expect(claudeHoldsPrompt("Usage limit reached · continuing automatically at 3am · esc to cancel") && !claudeHoldsPrompt(limit + prompt))
}

@Test func theMenuSaysWhoGoesOnAndWhen() {
    func text(_ w: [(TimeInterval, Int)], at: TimeInterval = -600) -> String? {
        limitWaitText(w.map { (reset.addingTimeInterval($0.0), $0.1) }, now: reset.addingTimeInterval(at)) { "T\(Int($0.timeIntervalSince(reset)))" }?.title
    }
    #expect(text([]) == nil && text([(0, 0)]) == "1 chat goes on at T0" && text([(0, 0), (30, 0), (0, 0)]) == "3 chats go on at T0")
    #expect(text([(3600, 0), (0, 0)]) == "2 chats go on at T0 and later" && text([(0, 0), (0, 1)], at: 30) == "Continuing 2 chats")
}
