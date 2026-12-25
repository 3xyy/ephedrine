import Foundation
import Testing
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_798_020_000)
private func row(_ id: String, _ shelf: MessageShelf, _ minutesAgo: Double, new: Bool = false, _ kind: ChatKind = .note) -> MessageRow {
    var r = MessageRow(item: ChatItem(id: id, at: now.addingTimeInterval(-minutesAgo * 60), kind: kind, text: "Hi"), session: "s", shelf: shelf); r.isNew = new; return r
}
private func ids(_ p: (rows: [MessageRow], more: Bool)) -> String { p.rows.map(\.item.id).joined() + (p.more ? "+" : "") }

@Test func whatWaitsIsNeverLeftOut() {
    let a = [row("a", .waiting, 90, new: true), row("b", .way, 50), row("c", .done, 40), row("d", .later, 30), row("e", .way, 20), row("f", .done, 10)]
    let b = [row("g", .new, 45, new: true), row("h", .way, 5)]
    // For you: what waits is pinned, what's done or put off is gone.
    #expect(ids(messagesPage([a, b], all: false, limit: 1)) == "g" && ids(messagesPage([a], all: false, limit: 2)) == "")
    // Everything: the oldest first, and at least from three before the first new one.
    #expect(ids(messagesPage([a, b], all: true, limit: 2)) == "abgcdefh")
    // Pinned whatever the page shows: what waits, then what comes back later.
    #expect(pinnedMessages([a, b], state: MessageState(firstOpened: now)).map(\.item.id) == ["a", "d"])
    let late = (0..<9).map { row("\($0)", .way, 60 - Double($0)) } + [row("n", .new, 9, new: true), row("x", .way, 8), row("y", .way, 7)]
    #expect(ids(messagesPage([late], all: true, limit: 2)) == "678nxy+")
    #expect(ids(messagesPage([Array(late.prefix(5))], all: true, limit: 2)) == "34+")
    #expect(ids(messagesPage([], all: true, limit: 2)) == "")
}

@Test func forYouIsWhatsLeftToDo() {
    let handed = RowCommand(command: .init(shown: "ls", run: "ls"))
    var c = row("c", .waiting, 80, new: true), d = row("d", .waiting, 70, new: true), r = row("r", .new, 60), s = row("s", .new, 50, .error)
    c.commands = [handed]; d.commands = [handed]; d.isSeen = true; r.isSeen = true; s.isSeen = true; s.isStopped = true
    let all = [row("q", .waiting, 90, new: true, .question), c, d, r, s, row("f", .new, 40, .edited), row("x", .done, 30), row("l", .later, 20), row("w", .way, 10), row("n", .new, 5, new: true)]
    // A question is pinned whole. Of a message with a command only that is, so it's read here once. Stopped with an error: until it goes on.
    #expect(ids(messagesPage([all], all: false, limit: 20)) == "csn")
    // What you've just read stays while you're there, what's done doesn't.
    #expect(ids(messagesPage([all], all: false, keep: ["d", "r", "x", "l", "w"], limit: 20)) == "cdrsn")
    #expect(ids(messagesPage([all], all: true, limit: 20)) == "qcdrsfxlwn")
    #expect(messageJSON(d, session: "", state: MessageState(firstOpened: now))["seen"] as? Bool == true && messageJSON(c, session: "", state: MessageState(firstOpened: now))["seen"] == nil)
}

@Test func aMessageIsHandedOverWhole() throws {
    var i = ChatItem(id: "q", at: now, kind: .question, text: "")
    i.questions = [ChatQuestion(text: "Delete it?", header: "Old screen", many: false, options: [.init(label: "Yes", why: "nothing uses it"), .init(label: "No", why: "")])]
    i.questions[0].answer = "No"; i.pictures = 2; i.failed = true; i.background = true; i.settled = true
    i.files = [FileChange(path: "/a/b.swift", added: 3, removed: 1, created: true, lines: [77])]
    var r = MessageRow(item: i, session: "s", shelf: .later); r.agent = "x1"; r.who = "tests"; r.commands = [.init(command: .init(shown: "! ls", run: "ls"))]
    var st = MessageState(firstOpened: now); st.move(["q"], .later, until: now.addingTimeInterval(60), now: now)
    let d = messageJSON(r, session: "Site", state: st)
    #expect(JSONSerialization.isValidJSONObject(d))
    #expect(d["agent"] as? String == "x1" && d["who"] as? String == "tests" && d["name"] as? String == "Site" && d["kind"] as? String == "question" && d["shelf"] as? String == "later")
    #expect(d["until"] as? Double == 1_798_020_060 && d["at"] as? Double == 1_798_020_000 && d["pictures"] as? Int == 2 && d["command"] as? Bool == true && d["isNew"] == nil)
    #expect(d["failed"] as? Bool == true && d["background"] as? Bool == true && d["settled"] as? Bool == true)
    let q = try #require((d["questions"] as? [[String: Any]])?.first), o = try #require(q["options"] as? [[String: String]])
    #expect(q["text"] as? String == "Delete it?" && q["header"] as? String == "Old screen" && q["answer"] as? String == "No" && o == [["label": "Yes", "why": "nothing uses it"], ["label": "No", "why": ""]])
    let f = try #require((d["files"] as? [[String: Any]])?.first)
    #expect(f["path"] as? String == "/a/b.swift" && f["added"] as? Int == 3 && f["removed"] as? Int == 1 && f["created"] as? Bool == true && f["lines"] as? [UInt64] == [77])
}

@Test func aStoppedSessionIsHandedOver() {
    var e = MessageRow(item: ChatItem(id: "e", at: now, kind: .error, text: "x"), session: "s", shelf: .new); let plain = messageJSON(e, session: "Site", state: MessageState(firstOpened: now))["stopped"]
    e.isStopped = true; #expect(plain == nil && messageJSON(e, session: "Site", state: MessageState(firstOpened: now))["stopped"] as? Bool == true)
}

/// Only a plan that can be decided here has a mark: a subagent's can't, nor one whose file isn't there.
@Test func aPlanToDecideHasAMark() {
    var i = ChatItem(id: "p", at: now, kind: .plan, text: "x"); let st = MessageState(firstOpened: now)
    func mark(_ agent: String? = nil) -> String? { var r = MessageRow(item: i, session: "s", shelf: .waiting); r.agent = agent; return messageJSON(r, session: "Site", state: st)["mark"] as? String }
    #expect(mark() == nil); i.planMark = "m1"; #expect(mark() == "m1" && mark("a1") == nil)
    #expect(replyQuotes([["words": "x", "plan": true]]).first?.plan == true && replyQuotes([["words": "x"]]).first?.plan == false)
}

@Test func aCommandComesWithItsStartAndTheRestWhenOpened() {
    var i = ChatItem(id: "r", at: now, kind: .ran, text: "Test"); i.code = String(repeating: "x", count: 400); i.output = "one\n  Two FAILED\nthree"
    let r = MessageRow(item: i, session: "s", shelf: .way), st = MessageState(firstOpened: now)
    let d = messageJSON(r, session: "Site", state: st, found: searchExcerpt(r, "failed"))
    #expect((d["code"] as? String)?.count == 301 && d["output"] == nil && d["found"] as? String == "Two FAILED")
    #expect(searchExcerpt(r, "nothing") == nil && searchExcerpt(r, "xxx") == String(repeating: "x", count: 300) && searchExcerpt(row("a", .way, 1), "hi") == nil)
    let call: [String: Any] = ["message": ["content": [["type": "text", "text": "Ok"], ["type": "tool_use", "id": "1", "input": ["command": "npm test"]], ["type": "tool_use", "id": "2", "input": ["command": "ls"]]]]]
    #expect(runJSON(call: call, use: "2", result: ["toolUseResult": ["stdout": "a", "stderr": "b"]]) as? [String: String] == ["code": "ls", "output": "a\nb"])
    #expect(runJSON(call: call, use: nil, result: nil) as? [String: String] == ["code": "npm test"])
    #expect(runJSON(call: nil, use: nil, result: ["message": ["content": [["type": "tool_result", "content": "denied"]]]]) as? [String: String] == ["output": "denied"])
    #expect(runJSON(call: nil, use: nil, result: ["toolUseResult": "Error: no"]) as? [String: String] == ["output": "Error: no"])
    #expect(runJSON(call: nil, use: nil, result: ["toolUseResult": String(repeating: "y", count: 2_000_001)])["cut"] as? Bool == true)
}

@Test func aSessionSaysWhatItsOn() throws {
    var s = ChatSession(id: "s1", name: "Site", folder: "site"); s.path = "/a b/site"; s.working = true
    var ran = ChatItem(id: "r", at: now, kind: .ran, text: "Run the tests"); ran.code = "npm test"
    s.items = [ChatItem(id: "n", at: now.addingTimeInterval(-9), kind: .note, text: "x"), ran]
    var a = ChatAgent(id: "a1", name: "tests"); a.working = true; a.items = [ran]
    var b = ChatAgent(id: "a2", name: "docs"); b.items = [ChatItem(id: "rep", at: now, kind: .report, text: "Done")]
    var w = ChatAgent(id: "a3", name: "flow"); w.workflow = true
    s.agents = [a, b, w]; s.unreadable = 2
    let d = sessionJSON(s, rows: [row("a", .waiting, 1, new: true), row("b", .new, 1, new: true), row("c", .new, 1), row("d", .way, 1)], canGo: true)
    #expect(d["state"] as? String == "working" && d["doing"] as? String == "Run the tests" && d["new"] as? Int == 2 && d["waiting"] as? Int == 1 && d["unreadable"] as? Int == 2 && d["canGo"] as? Bool == true)
    #expect(d["resume"] as? String == "cd '/a b/site' && claude --resume s1" && d["workflowAgents"] as? Int == 1)
    let l = try #require(d["agents"] as? [[String: Any]])
    #expect(l.map { $0["name"] as? String } == ["docs", "tests"] && l[0]["report"] as? String == "rep" && l[0]["doing"] == nil && l[1]["doing"] as? String == "Run the tests")
    s.needsYou = true; #expect(sessionJSON(s, rows: [], canGo: false)["state"] as? String == "needs")
    s.needsYou = false; s.working = false
    let idle = sessionJSON(s, rows: [], canGo: false)
    #expect(idle["state"] as? String == "idle" && idle["doing"] == nil)
    s.items.append(ChatItem(id: "e", at: now, kind: .edited, text: "")); s.items.append(ChatItem(id: "z", at: now, kind: .recap, text: "r"))
    #expect(doingNow(s.items, working: true) == "Editing files" && doingNow([s.items[0]], working: true) == nil)
}

@Test func theMenuCountsWhatWaitsAndWhatsNew() {
    #expect(messagesSummary(waiting: 0, new: 0) == nil && messagesSummary(waiting: 1, new: 0) == "1 waits for you" && messagesSummary(waiting: 2, new: 3) == "2 wait for you, 3 new")
}

@Test func aFilesChangesAreFound() {
    let edit: [String: Any] = ["toolUseResult": ["filePath": "/a", "structuredPatch": [["oldStart": 4, "newStart": 5, "lines": [" x", "-y", "+z"]]]]]
    let h = fileHunks(edit, path: "/a")
    #expect(h.count == 1 && h[0]["old"] as? Int == 4 && h[0]["new"] as? Int == 5 && h[0]["lines"] as? [String] == [" x", "-y", "+z"] && fileHunks(edit, path: "/b").isEmpty)
    let made: [String: Any] = ["toolUseResult": ["filePath": "/n", "type": "create", "content": "a\nb", "structuredPatch": [[String: Any]]()]]
    #expect(fileHunks(made, path: "/n").first?["lines"] as? [String] == ["+a", "+b"])
    // The last line break doesn't start another line, and what's left out is said.
    func new(_ t: String) -> [String: Any]? { fileHunks(["toolUseResult": ["filePath": "/n", "type": "create", "content": t] as [String: Any]], path: "/n").first }
    #expect(new("a\nb\n")?["lines"] as? [String] == ["+a", "+b"] && new("a\n\n")?["lines"] as? [String] == ["+a", "+"] && new("a\r\nb\r\n")?["lines"] as? [String] == ["+a\r", "+b\r"] && new("a\n")?["more"] == nil)
    let long = new(String(repeating: "x\n", count: 2003)); #expect((long?["lines"] as? [String])?.count == 2000 && long?["more"] as? Int == 3)
    let bash: [String: Any] = ["toolUseResult": ["stdout": "", "bashEditDiff": ["files": [["filePath": "/c", "hunks": [["oldStart": 1, "newStart": 1, "lines": ["+k"]]]], ["filePath": "/d", "hunks": [["lines": ["+no"]]]]]]]]
    #expect(fileHunks(bash, path: "/c").first?["lines"] as? [String] == ["+k"] && fileHunks(bash, path: "/c").count == 1)
}

@Test func onlyThePagesOwnFilesAreServed() {
    #expect(messagesPageFile("/")?.name == "index.html" && messagesPageFile("/page.js")?.type == "text/javascript; charset=utf-8" && messagesPageFile("/style.css")?.name == "style.css")
    for bad in ["/../Info.plist", "/LICENSES.txt/..", "/page.js/", "//page.js", "/.page.js", "/messages.json"] { #expect(messagesPageFile(bad) == nil, "\(bad)") }
    let csp = messagesPageHeaders["Content-Security-Policy"] ?? ""
    #expect(csp.hasPrefix("default-src 'none'") && !csp.contains("unsafe") && !csp.contains("http") && csp.contains("frame-ancestors 'none'"))
}

@Test func aMoveCanBeTakenBack() {
    var st = MessageState(firstOpened: now); st.move(["a"], .later, until: now.addingTimeInterval(99.5), now: now); st.move(["b"], .back, now: now)
    let before = st, was = st.places(["a", "b", "c", "a"])
    st.move(["a", "b", "c"], .done, now: now)
    #expect(st != before)
    st.restore(was)
    #expect(st == before)
}

@Test func searchTextIsTheSameByHand() {
    for s in ["", " ", "A  b\r\nC\tD ", "\n\nx\u{0B}y\u{0C}z\n", "It's [OK] ~ ZaZ@", "a\u{1F}b"] { #expect(plainText(s) == foldedText(s), "\(s.debugDescription)") }
    #expect(plainText("Café  “É”\n’s") == "cafe “e” 's")
}
