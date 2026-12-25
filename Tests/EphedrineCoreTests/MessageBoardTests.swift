import Foundation
import Testing
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_798_020_000)
private func item(_ id: String, _ kind: ChatKind, _ minutesAgo: Double, _ text: String = "Hi") -> ChatItem { ChatItem(id: id, at: now.addingTimeInterval(-minutesAgo * 60), kind: kind, text: text) }
private func session(_ items: [ChatItem], working: Bool = true, agents: [ChatAgent] = []) -> ChatSession {
    var s = ChatSession(id: "s", name: "Site", folder: "site"); s.items = items; s.working = working; s.agents = agents; return s
}
private func shelves(_ s: ChatSession, _ st: MessageState = MessageState(firstOpened: now), at: Date = now) -> [String: String] {
    Dictionary(uniqueKeysWithValues: messageRows(s, state: st, now: at).map { ($0.item.id, $0.shelf.rawValue + ($0.isNew ? "!" : "")) })
}
private let command = "Run this:\n```bash\nnpx tool login\n```"

@Test func seenIsSinceItLastCameBack() {
    var st = MessageState(firstOpened: now); let s = session([item("c", .answer, 60, command)])
    func seen(_ minutesAgo: Double = 0) -> Bool { messageRows(s, state: st, now: now.addingTimeInterval(-minutesAgo * 60))[0].isSeen }
    #expect(!seen()); st.look(["c"], now: now.addingTimeInterval(-3000)); #expect(seen())
    st.move(["c"], .later, until: now.addingTimeInterval(-1200), now: now.addingTimeInterval(-2400)); #expect(!seen())
    st.look(["c"], now: now.addingTimeInterval(-600)); #expect(seen())
    st.move(["c"], .back, now: now.addingTimeInterval(-300)); #expect(!seen())
}

@Test func eachKindHasItsList() {
    var asked = item("answered", .question, 9); asked.settled = true
    let s = session([item("you", .you, 60), item("n", .note, 50), item("r", .ran, 49), item("q", .question, 8), asked, item("p", .plan, 7), item("c", .note, 6, command),
                     item("a", .answer, 5), item("e", .error, 4), item("f", .edited, 3), item("x", .stopped, 2), item("z", .recap, 1)])
    #expect(shelves(s) == ["you": "way", "n": "way", "r": "way", "q": "waiting!", "answered": "done", "p": "waiting!", "c": "waiting!", "a": "new!", "e": "new!", "f": "new", "x": "way", "z": "way"])
}

/// It stands still until you write there, whatever its hooks said last.
@Test func aSessionThatStoppedWithAnErrorIsKnown() {
    func stopped(_ items: [ChatItem], working: Bool = false) -> [String] { messageRows(session(items, working: working), state: MessageState(firstOpened: now), now: now).filter(\.isStopped).map(\.item.id) }
    let e = item("e", .error, 4); var limit = item("l", .error, 3); limit.limit = true
    #expect(stopped([item("you", .you, 9), e]) == ["e"] && stopped([e], working: true) == ["e"] && stopped([item("a", .answer, 9)]).isEmpty)
    #expect(stopped([e, item("you", .you, 3)]).isEmpty && stopped([e, item("n", .note, 3)], working: true).isEmpty && stopped([e, limit]).isEmpty)
}

@Test func whatYouWriteNextAnswersItButNotACommand() {
    let s = session([item("a", .answer, 9), item("q", .question, 8), item("c", .answer, 7, command), item("you", .you, 5), item("b", .answer, 4)])
    #expect(shelves(s) == ["a": "done", "q": "done", "c": "waiting!", "you": "way", "b": "new!"])
    // Sent seconds after Claude's: you may not have seen it.
    let quick = session([item("a", .answer, 5 + 5.0 / 60), item("you", .you, 5)])
    #expect(shelves(quick)["a"] == "new!")
}

/// After an error or a limit Ephedrine types "continue" itself. You haven't read a thing by that.
@Test func ephedrinesOwnContinueIsNoAnswerOfYours() {
    let s = session([item("r", .answer, 9), item("q", .question, 8), item("e", .error, 7), item("c", .you, 5, "continue"), item("b", .answer, 4)])
    #expect(shelves(s) == ["r": "done", "q": "done", "e": "done", "c": "way", "b": "new!"])   // typed by you
    var st = MessageState(firstOpened: now); st.typedContinue(now.addingTimeInterval(-298))
    #expect(shelves(s, st) == ["r": "new!", "q": "waiting!", "e": "done", "c": "way", "b": "new!"])   // the error is over all the same
    // Your own, at another time or in other words, still is one.
    st.continued = [now.addingTimeInterval(-600), now.addingTimeInterval(-200)]; #expect(shelves(s, st)["r"] == "done")
    st.continued = [now.addingTimeInterval(-298)]
    #expect(shelves(session([item("r", .answer, 9), item("c", .you, 5, "continue with the tests")]), st)["r"] == "done")
    #expect(shelves(session([item("r", .answer, 9), item("c", .you, 5, "continue"), item("y", .you, 3, "ok")]), st)["r"] == "done")
    // A command you've written past twice is old; Ephedrine's doesn't count there either.
    let twice = session([item("c", .answer, 9, command), item("1", .you, 6, "ok"), item("2", .you, 5, "continue")])
    #expect(shelves(twice)["c"] == "done" && shelves(twice, st)["c"] == "waiting!")
    // Kept 60 days, and a state from before this existed is still read.
    st.continued = [now.addingTimeInterval(-61 * 86400), now]; st.tidy(now: now); #expect(st.continued == [now])
    var old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(st)) as! [String: Any]; old["continued"] = nil
    #expect((try? JSONDecoder().decode(MessageState.self, from: JSONSerialization.data(withJSONObject: old)))?.continued == nil && (try? JSONDecoder().decode(MessageState.self, from: JSONSerialization.data(withJSONObject: old))) != nil)
}

@Test func doneLaterAndBackAreKept() {
    let s = session([item("a", .answer, 30), item("q", .question, 20)])
    var st = MessageState(firstOpened: now)
    st.move(["a", "q"], .done, now: now)
    #expect(shelves(s, st) == ["a": "done", "q": "done"])
    st.move(["q"], .back, now: now)
    #expect(shelves(s, st) == ["a": "done", "q": "waiting!"])
    st.move(["a", "q"], .later, until: now.addingTimeInterval(3600), now: now)
    #expect(shelves(s, st) == ["a": "later", "q": "later"] && st.done.isEmpty && st.back.isEmpty)
    // By the clock, so it's right after the Mac slept past the time too. Back means new again, even if it was seen before.
    st.look(["a"], now: now)
    #expect(shelves(s, st, at: now.addingTimeInterval(3601)) == ["a": "new!", "q": "waiting!"])
    // Put back, an old one you've answered long ago comes back as well.
    let old = session([item("o", .answer, 9000), item("you", .you, 1)])
    st.move(["o"], .back, now: now)
    #expect(shelves(old, st)["o"] == "new!")
}

@Test func lookingClearsTheNumberNotTheList() {
    let s = session([item("a", .answer, 30), item("q", .question, 20)])
    var st = MessageState(firstOpened: now); st.look(["a", "q"], now: now)
    #expect(shelves(s, st) == ["a": "new", "q": "waiting!"])
    // Half a day after you've seen it, news is done. A question never is by itself.
    #expect(shelves(s, st, at: now.addingTimeInterval(13 * 3600)) == ["a": "done", "q": "waiting!"])
}

@Test func onTheFirstOpeningOldNewsIsDone() {
    #expect(shelves(session([item("old", .answer, 25 * 60), item("oldc", .answer, 25 * 60, command), item("today", .answer, 23 * 60)])) == ["old": "done", "oldc": "done", "today": "new!"])
}

@Test func aSessionThatStoppedLeavesYouItsLastWords() {
    let items = [item("n1", .note, 9), item("n2", .note, 8), item("r", .ran, 7)]
    #expect(shelves(session(items, working: true)) == ["n1": "way", "n2": "way", "r": "way"])
    #expect(shelves(session(items, working: false)) == ["n1": "way", "n2": "new!", "r": "way"])
}

@Test func aSubagentsReportIsYoursItsStepsArent() {
    var a = ChatAgent(id: "ag", name: "tests"); a.items = [item("s", .note, 9), item("t", .you, 10), item("rep", .report, 8), item("cmd", .report, 7, command)]
    var w = ChatAgent(id: "wf", name: "one of 30"); w.workflow = true; w.items = [item("wrep", .report, 6)]
    let rows = messageRows(session([item("n", .note, 8.5)], agents: [a, w]), state: MessageState(firstOpened: now), now: now)
    #expect(rows.map(\.item.id) == ["n", "rep", "cmd", "wrep"])      // by time
    #expect(rows.map(\.shelf) == [.way, .new, .new, .way] && rows[1].who == "tests" && rows[1].agent == "ag")
}

/// A resumed session's file begins with a copy: shown once, where it goes on.
@Test func aCopiedMessageIsShownInTheNewestSession() {
    var new = session([item("a", .answer, 9), item("b", .answer, 1)]), old = session([item("a", .answer, 9), item("only", .answer, 8)])
    new.id = "new"; old.id = "old"
    let twice = repeatedMessages([new, old])
    #expect(twice == ["old": ["a"]])
    #expect(messageRows(old, state: MessageState(firstOpened: now), hidden: twice["old"] ?? [], now: now).map(\.item.id) == ["only"])
}

@Test func onlyFinishedShellBlocksAreCommands() {
    #expect(shellBlocks("Do\n```bash\nnpm i\n\nnpm test\n```\nthen\n~~~ZSH title=x\n  echo `hi`\n~~~") == ["npm i\n\nnpm test", "  echo `hi`"])
    #expect(shellBlocks("```swift\nlet a = 1\n```\n```\nplain\n```\n```console\n$ ls\n```\n`bash`").isEmpty)
    #expect(shellBlocks("```bash\nstill writing").isEmpty && shellBlocks("```sh\n  \n```").isEmpty)
    // A longer fence holds a shorter one; in a list the indent isn't part of the command.
    #expect(shellBlocks("````md\n```bash\nrm x\n```\n````").isEmpty)
    #expect(shellBlocks("````bash\ncat a\n```\ncat b\n````") == ["cat a\n```\ncat b"])
    #expect(shellBlocks("1. Run\n   ```sh\n   cd a &&\n     make\n   ```") == ["cd a &&\n  make"])
}

@Test func laterMeansTheNextMorning() {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    func d(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { c.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
    #expect(nextMorning(d(23, 23, 40), calendar: c) == d(24, 8) && nextMorning(d(23, 7), calendar: c) == d(24, 8))
    #expect(nextMorning(d(24, 1, 30), calendar: c) == d(24, 8))   // still up at half past one: this morning
}

@Test func theStateSurvivesSavingAndForgetsTheOld() throws {
    var st = MessageState(firstOpened: now)
    st.move(["old"], .done, now: now.addingTimeInterval(-61 * 86400)); st.move(["a"], .done, now: now); st.look(["b"], now: now); st.drafts = ["c": "half a reply", "d": ""]
    st.tidy(now: now)
    let again = try JSONDecoder().decode(MessageState.self, from: JSONEncoder().encode(st))
    #expect(again == st && st.done.keys.sorted() == ["a"] && st.drafts == ["c": "half a reply"])
}

@Test func theSearchFindsEveryWordAnywhere() throws {
    var q = item("q", .question, 1, ""); q.questions = [ChatQuestion(text: "Delete the café page?", options: [.init(label: "Keep", why: "one more release")])]
    var ran = item("r", .ran, 1, "Run tests"); ran.code = "npm test"; ran.output = "46 passed"
    func hits(_ s: String) -> [String] {
        [q, ran].filter { i in messageMatches(s)?(searchable(MessageRow(item: i, session: "s", shelf: .way), session: "Site")) ?? false }.map(\.id)
    }
    #expect(hits("CAFE") == ["q"] && hits("release keep") == ["q"] && hits("npm passed") == ["r"] && hits("site") == ["q", "r"] && hits("npm café").isEmpty)
    #expect(hits("\"46 passed\"") == ["r"] && hits("“passed 46”").isEmpty && hits("passed 46") == ["r"])
    #expect(messageMatches("  ") == nil && messageMatches("\"\"") == nil)
}
