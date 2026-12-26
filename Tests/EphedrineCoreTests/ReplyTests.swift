import Foundation
import Testing
@testable import EphedrineCore

private func steps(_ s: String) -> [TypeStep]? { if case .steps(let x) = replyPlan(s) { return x }; return nil }
private func why(_ s: String) -> String? { if case .refused(let x) = replyPlan(s) { return x }; return nil }
private func typed(_ s: [TypeStep]) -> String { s.map { switch $0 { case .text(let t), .paste(let t): return t; case .newline: return "\n" } }.joined() }

@Test func aReplyIsTypedLineByLine() {
    #expect(steps("yes") == [.text("yes")])
    #expect(steps("\n one\t2 \r\n\r\n> three\u{7}\n\n") == [.text(" one    2"), .newline, .newline, .text("> three")])
    #expect(steps("héé 🙂 👩‍👧") == [.text("héé 🙂 👩‍👧")])
    let long = String(repeating: "wörd ", count: 150) + "end"
    let s = steps(long)!
    #expect(s.count > 1 && typed(s) == long && s.allSatisfy { if case .text(let t) = $0 { return t.utf8.count <= 400 }; return false })
}

@Test func aBackslashIsNotAKey() {
    #expect(steps("a\\nb \\t c\\\\r \\x") == [.text("a\\"), .text("nb \\"), .text("t c\\\\"), .text("r \\x")])
    #expect(steps("ends in \\") == [.text("ends in \\"), .text(" ")])
    #expect(steps("one\\\ntwo") == [.text("one\\"), .newline, .text("two")])
}

@Test func aReplyIsNeverACommand() {
    #expect(why("/clear")?.contains("starts with “/”") == true && why("  /compact now") != nil && why("\n/x") != nil)
    #expect(steps("!rm x") == [.text(" !rm x")] && steps("?") == [.text(" ?")] && steps("a\n!b\n/c") == [.text("a"), .newline, .text("!b"), .newline, .text("/c")])
    #expect(why(" \n\t ") != nil && why("") != nil && why(String(repeating: "x", count: 200_001)) != nil)
}

@Test func aLongReplyIsPastedAfterATypedLine() {
    let text = (1...26).map { "line \($0)" }.joined(separator: "\n")
    #expect(steps(text) == [.text(longReplyLead + " "), .paste(text)])
    #expect(steps((1...25).map { "line \($0)" }.joined(separator: "\n"))?.contains(.newline) == true)
    #expect(steps(String(repeating: "x", count: 4001))?.last == .paste(String(repeating: "x", count: 4001)) && steps(String(repeating: "x", count: 4000))?.count == 10)
}

@Test func aReplyIsSentOnceItsInTheTranscript() {
    func line(_ d: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: d), as: UTF8.self) + "\n" }
    func seen(_ l: String..., text: String = "Also this:\n- say \"BLUE\"") -> ReplySeen? { replySeen(in: Data(l.joined().utf8), text: text) }
    let t = "Also this:\n- say \"BLUE\""
    let user = line(["type": "user", "message": ["content": t]]), parts = line(["type": "user", "message": ["content": [["type": "text", "text": t]]]])
    let queued = line(["type": "queue-operation", "operation": "enqueue", "content": t]), taken = line(["type": "attachment", "attachment": ["type": "queued_command", "prompt": t]])
    #expect(seen(user) == .taken && seen(parts) == .taken && seen(queued) == .queued && seen(queued, taken) == .taken && seen(taken) == .taken)
    #expect(seen() == nil && seen("{\"type\":\"user\",\"mess") == nil && seen(line(["type": "user", "message": ["content": t + " more"]])) == nil && seen(line(["type": "assistant", "message": ["content": t]])) == nil)
    #expect(seen(line(["type": "user", "isMeta": true, "message": ["content": t]])) == nil && seen(line(["type": "queue-operation", "operation": "remove", "content": t])) == nil)
    let long = longReplyLead + " \n\n<pasted_content id=\"1\">\n" + t + "\n</pasted_content id=\"1\">"
    #expect(seen(line(["type": "user", "message": ["content": long]])) == .taken && seen(line(["type": "user", "message": ["content": "Look: " + t]])) == nil)
    #expect(seen(line(["type": "user", "message": ["content": " "]]), text: " ") == nil)
}

@Test func aReplyCanQuoteWhatItAnswers() {
    #expect(composeReply(" yes\n", []) == " yes")
    #expect(composeReply("Ship it\n", [.init(words: "Done.\n\nTests pass, all of them.", chosen: false, time: "10:04 AM")]) == "Replying to your message from 10:04 AM:\n> Done. Tests pass, all of them.\n\nShip it")
    #expect(composeReply("", [.init(words: "a\n\nb", chosen: true, note: "why?")]) == "Replying to these words in your message:\n> a\n>\n> b\n\nwhy?")
    #expect(composeReply("", [.init(words: "step 2", chosen: true, note: "not yet", time: "9:00", plan: true)]) == "Replying to these words in your plan:\n> step 2\n\nnot yet")
    #expect(composeReply("x", [.init(words: "Two fail.", chosen: false, time: "9:00", who: "te\nsts")]) == "Replying to the report of your subagent “te sts” from 9:00:\n> Two fail.\n\nx")
    #expect(composeReply("x", [.init(words: String(repeating: "word ", count: 100), chosen: false)]).components(separatedBy: "\n")[1].count == 202)
}

@Test func commentsGoTogetherInOrder() {
    let a = ReplyQuote(words: "one", chosen: true, note: "Verify this", time: "9:00"), b = ReplyQuote(words: "two", chosen: true, note: "no\nreally", time: "9:00"), c = ReplyQuote(words: "three", chosen: true, time: "9:05")
    #expect(composeReply("Thanks", [a, b, c]) == "My comments on your message from 9:00:\n\n> one\nVerify this\n\n> two\nno\nreally\n\nOn your message from 9:05:\n\n> three\n\nIn general:\nThanks")
    #expect(composeReply(" ", [a, b]).hasSuffix("> two\nno\nreally"))
}

/// cmux reads bytes: "\\n" is Enter to it, also when the n carries an accent and so is another letter to Swift.
@Test func noPieceHasAKeyInIt() {
    for t in ["a\\nb", "a\\n\u{301}b", "\\r\u{308}", "x\\\\t\u{20DD}", "\\\u{301}n", String(repeating: "é", count: 199) + "\\n\u{301}"] {
        let p = typedPieces(t)
        #expect(p.joined().utf8.elementsEqual(t.utf8), "\(t.debugDescription)")
        for x in p { let b = Array(x.utf8); #expect(!zip(b, b.dropFirst()).contains { $0 == 0x5C && [0x6E, 0x72, 0x74].contains($1) }, "\(x.debugDescription)") }
    }
    #expect(typedPieces("C:\\Users") == ["C:\\Users"])
}
