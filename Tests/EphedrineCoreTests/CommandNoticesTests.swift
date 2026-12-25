import Foundation
import Testing
@testable import EphedrineCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func handed(_ id: String, _ session: String = "a", at: TimeInterval = 0, _ commands: [String] = ["shop-cli login"], shelf: MessageShelf = .waiting) -> MessageRow {
    MessageRow(item: ChatItem(id: id, at: t0.addingTimeInterval(at), kind: .answer, text: "Run this"), session: session, shelf: shelf, isNew: true, commands: commands.map { RowCommand(command: HandedCommand(shown: $0, run: $0)) })
}
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

@Test func aCommandForYouIsToldOnce() {
    var n = CommandNotices()
    let r = [(row: handed("1"), name: "Shop")]
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(10)).isEmpty)      // you may be at it already
    let told = n.due(r, working: [], seen: nil, fullyAwake: true, now: at(40))
    #expect(told.map(\.message) == ["1"] && told.map(\.session) == ["a"])
    #expect(told.first?.title == "A command for you in Shop" && told.first?.body == "shop-cli login")
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(60)).isEmpty)
}

@Test func onlyWhatWaitsIsTold() {
    var n = CommandNotices()
    let r = [(row: handed("run", "a", shelf: .done), name: "A"), (row: handed("later", "b", shelf: .later), name: "B"), (row: handed("none", "c", []), name: "C")]
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(40)).isEmpty)
}

@Test func notWhileClaudeWorksOrTheMacNapsButAfterwards() {
    var n = CommandNotices()
    let r = [(row: handed("1"), name: "Shop")]
    #expect(n.due(r, working: ["a"], seen: nil, fullyAwake: true, now: at(40)).isEmpty)
    #expect(n.due(r, working: [], seen: nil, fullyAwake: false, now: at(60)).isEmpty)
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(80)).count == 1)
}

@Test func whatYouLookAtIsntToldLaterEither() {
    var n = CommandNotices()
    let r = [(row: handed("1"), name: "Shop")]
    #expect(n.due(r, working: [], seen: at(40), fullyAwake: true, now: at(40)).isEmpty)
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(60)).isEmpty)
}

@Test func aSessionHasOneNoticeWithTheNewest() {
    var n = CommandNotices()
    let r = [(row: handed("1", at: 0), name: "Shop"), (row: handed("2", at: 5, ["one", "two"]), name: "Shop"), (row: handed("3", "b"), name: "Site")]
    let told = n.due(r, working: [], seen: nil, fullyAwake: true, now: at(40))
    #expect(told.map(\.message).sorted() == ["2", "3"])
    #expect(told.first { $0.message == "2" }?.title == "2 commands for you in Shop" && told.first { $0.message == "2" }?.body == "one\ntwo")
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(60)).isEmpty)      // "1" isn't told after it
}

@Test func theNoticeShowsACommandAsItIsOrNotAtAll() {
    #expect(CommandNotice.body([String(repeating: "x", count: 300)]) == String(repeating: "x", count: 180) + "…")
    #expect(CommandNotice.body(["echo a\u{202E}b"]) == "It has characters you can't see. Look at it in Messages.")
    #expect(CommandNotice.body(["cd site\nnpm test"]) == "cd site\nnpm test")
}

@Test func aNoticeGoesOnceItsCommandIsDone() {
    var n = CommandNotices()
    _ = n.due([(row: handed("1"), name: "Shop"), (row: handed("2", "b"), name: "Site")], working: [], seen: nil, fullyAwake: true, now: at(40))
    #expect(n.over([(row: handed("1"), name: "Shop"), (row: handed("2", "b", shelf: .done), name: "Site")]) == ["b"])
    #expect(n.over([(row: handed("1"), name: "Shop"), (row: handed("2", "b", shelf: .done), name: "Site")]).isEmpty)
    #expect(n.over([(row: handed("1", shelf: .later), name: "Shop")]) == ["a"])
}

@Test func whatCameAfterYouLeftThePageIsTold() {
    var n = CommandNotices()
    let r = [(row: handed("before", "b", at: -20), name: "Site"), (row: handed("1", at: 10), name: "Shop")]   // you ran one at 0 and went elsewhere
    #expect(n.due(r, working: [], seen: at(0), fullyAwake: true, now: at(20)).isEmpty)
    #expect(n.due(r, working: [], seen: at(0), fullyAwake: true, now: at(40)).map(\.message) == ["1"])
    #expect(n.due(r, working: [], seen: at(0), fullyAwake: true, now: at(60)).isEmpty)
}

@Test func whatWaitedForClaudeOrTheMacIsntOldNews() {
    // Handed to you at 0, Claude went on until 700.
    var n = CommandNotices()
    let r = [(row: handed("1"), name: "Shop")]
    for s in stride(from: 20.0, through: 700, by: 20) { #expect(n.due(r, working: ["a"], seen: nil, fullyAwake: true, now: at(s)).isEmpty) }
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(720)).map(\.message) == ["1"])
    // The Mac slept in between.
    n = CommandNotices()
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(10)).isEmpty)
    #expect(n.due(r, working: [], seen: nil, fullyAwake: false, now: at(3000)).isEmpty)
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(9000)).map(\.message) == ["1"])
}

@Test func whatWaitedBeforeEphedrineStartedIsntToldAgain() {
    var n = CommandNotices()
    let r = [(row: handed("old"), name: "Shop"), (row: handed("fresh", "b", at: 1900), name: "Site")]
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(2000)).map(\.message) == ["fresh"])
    #expect(n.due(r, working: [], seen: nil, fullyAwake: true, now: at(2020)).isEmpty)
}

@Test func aCommandPutOffIsToldAgainWhenItComesBack() {
    var n = CommandNotices()
    #expect(n.due([(row: handed("1"), name: "Shop")], working: [], seen: nil, fullyAwake: true, now: at(40)).count == 1)
    #expect(n.over([(row: handed("1", shelf: .later), name: "Shop")]) == ["a"])
    var back = handed("1"); back.place = at(3600)
    #expect(n.due([(row: back, name: "Shop")], working: [], seen: at(50), fullyAwake: true, now: at(3640)).map(\.message) == ["1"])
    #expect(n.due([(row: back, name: "Shop")], working: [], seen: at(50), fullyAwake: true, now: at(3660)).isEmpty)
}

/// Ephedrine has just said it gave up there: the same error isn't told a second time. One that comes later is news again.
@Test func givingUpIsToldOnce() {
    func stopped(_ id: String, _ session: String, _ s: Double) -> CommandNotices.Handed {
        var r = MessageRow(item: ChatItem(id: id, at: at(s), kind: .error, text: "API Error"), session: session, shelf: .new, isNew: true); r.isStopped = true; return (r, "Shop")
    }
    var n = CommandNotices(); let two = [stopped("1", "a", 0), stopped("2", "b", 0)]
    #expect(n.due(two, working: [], gaveUp: ["a": at(50)], seen: nil, fullyAwake: true, now: at(100)).map(\.session) == ["b"])
    #expect(n.due([stopped("3", "a", 60)], working: [], gaveUp: ["a": at(50)], seen: nil, fullyAwake: true, now: at(200)).map(\.message) == ["3"])
    // A command there still waits for you.
    #expect(n.due([(row: handed("4"), name: "Shop")], working: [], gaveUp: ["a": at(50)], seen: nil, fullyAwake: true, now: at(300)).map(\.message) == ["4"])
}

@Test func aSessionThatStoppedWithAnErrorIsTold() {
    var n = CommandNotices(), row = MessageRow(item: ChatItem(id: "e", at: t0, kind: .error, text: "API Error: Connection lost mid-response."), session: "a", shelf: .new, isNew: true)
    #expect(n.due([(row, "Shop")], working: [], seen: nil, fullyAwake: true, now: at(40)).isEmpty)   // one that something came after
    row.isStopped = true
    #expect(n.due([(row, "Shop")], working: ["a"], seen: nil, fullyAwake: true, now: at(89)).isEmpty)
    #expect(n.due([(row, "Shop")], working: [], retrying: ["a"], seen: nil, fullyAwake: true, now: at(900)).isEmpty)   // Ephedrine still has a try
    let told = n.due([(row, "Shop")], working: ["a"], retrying: ["b"], seen: nil, fullyAwake: true, now: at(901))
    #expect(told == [CommandNotice(session: "a", message: "e", title: "Shop stopped with an error", body: "API Error: Connection lost mid-response.")])
    #expect(n.due([(row, "Shop")], working: [], seen: nil, fullyAwake: true, now: at(960)).isEmpty && n.over([(row, "Shop")]).isEmpty)
    row.isNew = false; #expect(n.over([(row, "Shop")]) == ["a"])
}
/// Closed after the error: whoever closed it has seen it. A command waits all the same.
@Test func aClosedSessionsErrorIsNoNews() {
    var n = CommandNotices(), row = MessageRow(item: ChatItem(id: "e", at: t0, kind: .error, text: "API Error"), session: "a", shelf: .new, isNew: true), asked: [String] = []
    row.isStopped = true
    #expect(n.due([(row, "Shop")], working: [], seen: nil, fullyAwake: true, now: at(100), isOpen: { asked.append($0); return false }).isEmpty && asked == ["a"])
    #expect(n.due([(row, "Shop")], working: [], seen: nil, fullyAwake: true, now: at(120), isOpen: { _ in true }).isEmpty)   // settled then
}
/// A pane is named with its id in capitals, the sessions by the same in small letters.
@Test func aSessionWithATryToComeIsKnownByItsPane() {
    let sessions = ["cmux:5d2f": "a", "/dev/ttys003": "b", "cmux:9a8b": "c"]
    #expect(sessionsRetrying(attempts: ["cmux:5D2F": 0, "/dev/ttys003": 4, "cmux:9A8B": 5, "cmux:0000": 0], mode: .fast, sessions: sessions) == ["a", "b"])
    #expect(sessionsRetrying(attempts: ["cmux:9A8B": 500], mode: .persistent, sessions: sessions) == ["c"])
    #expect(sessionsRetrying(attempts: ["cmux:5D2F": 0], mode: .off, sessions: sessions).isEmpty)
}
