import Foundation
import Testing
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_798_020_000)
private func item(_ id: String, _ kind: ChatKind, _ minutesAgo: Double, _ text: String = "x", ran: String? = nil) -> ChatItem {
    var i = ChatItem(id: id, at: now.addingTimeInterval(-minutesAgo * 60), kind: kind, text: text); i.code = ran; return i
}
private func shelves(_ items: [ChatItem], _ st: MessageState = MessageState(firstOpened: now)) -> [String: String] {
    var s = ChatSession(id: "s", name: "", folder: ""); s.items = items; s.working = true
    return Dictionary(uniqueKeysWithValues: messageRows(s, state: st, now: now).map { ($0.item.id, $0.shelf.rawValue + ($0.isNew ? "!" : "")) })
}

@Test func commandsAreFoundTheWayTheyreWritten() {
    func run(_ t: String) -> [String] { handedCommands(t).map(\.run) }
    #expect(run("## Next\n1. `! zsh /a/b.sh` (about a minute)\n2. `! codex login`, then say \"go\"") == ["zsh /a/b.sh", "codex login"])
    #expect(run("Run:\n```\n! cd /a && ./b.sh\n```") == ["cd /a && ./b.sh"] && run("```\n! a\n\n  ! b\n```") == ["a\n\nb"] && run("```bash\n! npm i\n```") == ["npm i"])
    #expect(run("```bash\n\ncd ~/a &&\n  make\n\n```") == ["cd ~/a &&\n  make"] && run("``! echo `date` ``") == ["echo `date`"])
    // Not commands for the chat: without "!", with nothing after it, other languages, still being written.
    #expect(run("Run `npm test` in your own terminal, `!important`, `!`, `! `, a ! b").isEmpty && run("```\nplain\n```\n```swift\n! x\n```\n```bash\n! rm").isEmpty)
    #expect(run("`! ls` and again `! ls`") == ["ls"] && run("```\n`! ls`\n```").isEmpty && run(#"\`! ls` x `"#).isEmpty)
    #expect(handedCommands("`! ls`")[0].shown == "! ls" && handedCommands("```sh\n! ls\n```")[0].shown == "! ls")
}

@Test func aCommandStaysUntilItsRunOrSaidAgain() {
    let a = item("a", .note, 30, "`! one` and `! two`")
    #expect(shelves([a]) == ["a": "waiting!"])
    #expect(shelves([a, item("r", .you, 20, ran: "one")])["a"] == "waiting!" && shelves([a, item("r", .you, 20, ran: "one"), item("s", .you, 10, ran: "two")])["a"] == "done")
    #expect(shelves([item("r", .you, 40, ran: "one"), item("s", .you, 35, ran: "two"), a])["a"] == "waiting!")   // run before it was asked for
    let again = shelves([a, item("r", .you, 20, ran: "one"), item("b", .note, 10, "Still open: `! two`")])
    #expect(again["a"] == "done" && again["b"] == "waiting!")
    // One message of yours may have been written without seeing it.
    #expect(shelves([a, item("y", .you, 20)])["a"] == "waiting!" && shelves([a, item("y", .you, 20), item("z", .you, 10)])["a"] == "done")
    #expect(shelves([a, item("y", .you, 29.9), item("z", .you, 10)])["a"] == "waiting!")
    // Put back by hand it stays, unless it was run. Put off and run: done.
    var st = MessageState(firstOpened: now); st.move(["a"], .back, now: now)
    #expect(shelves([a, item("y", .you, 20), item("z", .you, 10)], st)["a"] == "waiting!")
    st.move(["a"], .later, until: now.addingTimeInterval(60), now: now)
    #expect(shelves([a], st)["a"] == "later" && shelves([a, item("r", .you, 20, ran: "one"), item("s", .you, 10, ran: "two")], st)["a"] == "done")
}

@Test func aCommandYouRanAnswersNothingElse() {
    let r = shelves([item("n", .answer, 30), item("r", .you, 20, ran: "ls")])
    #expect(r["n"] == "new!" && r["r"] == "way" && shelves([item("n", .answer, 30), item("y", .you, 20)])["n"] == "done")
}

@Test func whatComesBackIsNewAndAtTheEnd() {
    var st = MessageState(firstOpened: now); st.look(["a"], now: now.addingTimeInterval(-600)); st.move(["a"], .later, until: now.addingTimeInterval(-60), now: now.addingTimeInterval(-500))
    var s = ChatSession(id: "s", name: "", folder: ""); s.items = [item("a", .answer, 30), item("b", .answer, 5)]; s.working = true
    let rows = messageRows(s, state: st, now: now)
    #expect(rows.map(\.item.id) == ["b", "a"] && rows[1].isNew && rows[1].place == now.addingTimeInterval(-60))
    st.look(["a"], now: now); #expect(!messageRows(s, state: st, now: now)[1].isNew)
    // Unread by hand: new until it's looked at again.
    st = MessageState(firstOpened: now); st.look(["b"], now: now.addingTimeInterval(-60)); st.move(["b"], .back, now: now)
    #expect(messageRows(s, state: st, now: now).last?.isNew == true); st.look(["b"], now: now.addingTimeInterval(1)); #expect(messageRows(s, state: st, now: now).last?.isNew == false)
}

@Test func someCommandsNeedATerminalOfTheirOwn() {
    for c in ["sudo rm x", "cd /a && sudo ls", "(sudo ls)", "a\nsudo b", "a\tb", String(repeating: "x", count: 1001), Array(repeating: "x", count: 11).joined(separator: "\n")] { #expect(whyNotRun(c) != nil, "\(c.prefix(20))") }
    for c in ["ls", "echo sudo", "cat visudo x", String(repeating: "x", count: 1000), Array(repeating: "x", count: 10).joined(separator: "\n")] { #expect(whyNotRun(c) == nil, "\(c.prefix(20))") }
    for c in ["rm a\u{202E}b", "ls\u{200B}", "a\u{2028}b", "x\u{2066}y"] { #expect(whyNotRun(c)?.contains("hidden") == true) }
    for c in ["login --token <your-token>", "export KEY=YOUR_KEY", "cat …"] { #expect(whyNotRun(c)?.contains("fill in") == true, "\(c)") }
    for c in ["sort <in >out", "echo \"<b>x</b>\"", "diff <(ls a) <(ls b)", "cat <<EOF\nx\nEOF", "echo é 日本 👍🏽"] { #expect(whyNotRun(c) == nil, "\(c)") }
    #expect(runSteps("a\n\n  printf 'x\\ny'") == [.text("a"), .newline, .newline, .text("  printf 'x\\"), .text("ny'")])
}

// The screens are Claude Code 2.1.358's, as seen live.
private let rule = String(repeating: "─", count: 60)
private func prompt(_ box: String, upper: String? = nil) -> String { "⏺ Done.\n! echo old\n  ⎿  old\n\(upper ?? rule)\n\(box)\n\(rule)\n  Haiku | ~/a | 7%\n  ! for shell mode\n\n\n" }

@Test func onlyTheWholeCommandGetsAnEnter() {
    #expect(promptShows("echo one\necho two", prompt("!\u{A0}echo one\n  echo two")) && promptShows("echo hello", prompt("! echo hello; pwd")))   // the rest is a suggestion
    #expect(promptShows("cat <<'E'\n\n  x\nE", prompt("! cat <<'E'\n\n    x\n  E")) && promptShows("zsh /a/very/long/path.sh", prompt("! zsh /a/very/lo\n  ng/path.sh")))
    #expect(!promptShows("echo one\necho two", prompt("! echo one")) && !promptShows("echo one", prompt("! echo ne")) && !promptShows("echo one", prompt("❯ echo one")) && !promptShows("echo one", prompt("!")))
    #expect(!promptShows("echo x", prompt("! echo x", upper: "─── ↑ 23 more " + rule)) && !promptShows("echo old", "! echo old\n  ⎿  old"))
    #expect(shellPrompt(prompt("❯")) == nil && shellPrompt(prompt("!"))?.text == "" && shellPrompt("") == nil)
}

@Test func aCommandHasRunOnceItsInTheTranscript() {
    func data(_ l: String...) -> Data { Data(l.joined(separator: "\n").utf8) }
    let ran = #"{"type":"user","message":{"role":"user","content":"<bash-input>echo a\necho b</bash-input>"}}"#, queued = #"{"type":"queue-operation","operation":"enqueue","content":"echo a\necho b"}"#
    #expect(commandSeen(in: data(ran), "echo a\necho b") == .taken && commandSeen(in: data(queued), "echo a\necho b") == .queued && commandSeen(in: data(queued, ran), "echo a\necho b") == .taken)
    #expect(commandSeen(in: data(ran, queued), "echo a") == nil && commandSeen(in: data(#"{"type":"user","message":{"content":"echo a"}}"#, #"{"type":"queue-operation","operation":"dequeue","content":"echo a"}"#), "echo a") == nil)
}

@Test func whatACommandPrintedIsKept() throws {
    var t = TranscriptParser()
    func line(_ s: String, _ id: String) -> Data { try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": id, "timestamp": "2026-12-24T09:00:0\(id).000Z", "message": ["role": "user", "content": s]]) + Data("\n".utf8) }
    t.feed(line("<bash-input>ls</bash-input>", "1")); #expect(t.items.last?.code == "ls" && t.items.last?.settled == false && t.items.last?.text == "! ls")
    let before = t.revision
    t.feed(line("<bash-stdout>a</bash-stdout> b &lt;b&gt; &amp;lt; &amp;</bash-stdout><bash-stderr>oh</bash-stderr>", "2"))
    #expect(t.revision > before && t.items.count == 1 && t.items[0].settled && t.items[0].output == "a</bash-stdout> b <b> &lt; &\noh")
    t.feed(line("<bash-stdout>late</bash-stdout>", "3")); #expect(t.items.count == 1 && t.items[0].output == "a</bash-stdout> b <b> &lt; &\noh")
    // On the card, and on your own line.
    var s = ChatSession(id: "s", name: "", folder: ""); s.items = [item("a", .note, 9_999_999, "`! ls` `! sudo ls` `! rm a\u{202E}b`"), t.items[0]]
    let d = messageRows(s, state: MessageState(firstOpened: now), now: now).map { messageJSON($0, session: "", state: MessageState(firstOpened: now)) }
    let c = try #require(d[0]["commands"] as? [[String: Any]])
    #expect(c[0]["run"] as? String == "ls" && c[0]["finished"] as? Bool == true && c[0]["output"] as? String == "a</bash-stdout> b <b> &lt; &\noh" && c[0]["why"] == nil && c[1]["ran"] == nil && c[1]["why"] != nil && c[1]["hidden"] == nil && c[2]["hidden"] as? Bool == true)
    var long = t.items[0]; long.code = String(repeating: "x", count: 900)
    #expect((messageJSON(MessageRow(item: long, session: "s", shelf: .way), session: "", state: MessageState(firstOpened: now))["code"] as? String)?.count == 900)
    #expect(d[1]["output"] as? String == "a</bash-stdout> b <b> &lt; &\noh" && d[1]["code"] as? String == "ls")
}

/// Where Claude can't go on comes first, then commands, the one that waits longest on top. At the end what you put off, by when it's back.
@Test func whatStopsClaudeIsPinnedFirst() {
    var st = MessageState(firstOpened: now); st.move(["l1"], .later, until: now.addingTimeInterval(900), now: now); st.move(["l2"], .later, until: now.addingTimeInterval(60), now: now)
    var s = ChatSession(id: "s", name: "", folder: ""); s.items = [item("c1", .note, 50, "`! a`"), item("l1", .answer, 45), item("l2", .answer, 44), item("c2", .note, 40, "`! b`"), item("n", .answer, 35), item("q", .question, 5)]; s.working = true
    var o = ChatSession(id: "o", name: "", folder: ""); o.items = [item("p", .plan, 2), item("q0", .question, 9)]; o.working = true
    #expect(pinnedMessages([s, o].map { messageRows($0, state: st, now: now) }, state: st).map(\.item.id) == ["q0", "q", "p", "c1", "c2", "l2", "l1"])
}

/// One click to answer is offered only on the last thing said by a session that has stopped.
@Test func theLastWordIsMarked() {
    func last(_ items: [ChatItem], working: Bool) -> [String] { var s = ChatSession(id: "s", name: "", folder: ""); s.items = items; s.working = working; return messageRows(s, state: MessageState(firstOpened: now), now: now).filter(\.isLast).map(\.item.id) }
    let a = item("a", .answer, 9), b = item("b", .note, 5)
    #expect(last([a, b, item("r", .ran, 3)], working: false) == ["b"] && last([a, b], working: true).isEmpty && last([a, item("y", .you, 5)], working: false).isEmpty)
}
