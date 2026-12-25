import Foundation
import Testing
@testable import EphedrineCore

private func json(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) + "\n" }
private func at(_ s: Int) -> String { String(format: "2026-12-23T10:%02d:%02d.500Z", s / 60, s % 60) }
private func said(_ text: String, _ id: String, end: Bool = false, _ s: Int = 0, error: Bool = false) -> String {
    json(["type": "assistant", "uuid": id, "timestamp": at(s), "cwd": "/w/site", "isApiErrorMessage": error,
          "message": ["role": "assistant", "stop_reason": end ? "end_turn" : "tool_use", "content": [["type": "text", "text": text]]]])
}
private func used(_ name: String, _ input: [String: Any], _ use: String, _ s: Int = 0, in message: String? = nil) -> String {
    json(["type": "assistant", "uuid": "u-" + use, "timestamp": at(s), "message": (message.map { ["id": $0] } ?? [:]).merging(["stop_reason": "tool_use", "content": [["type": "tool_use", "id": use, "name": name, "input": input]]] as [String: Any]) { $1 }])
}
private func gave(_ use: String, _ r: Any, error: Bool = false, _ s: Int = 0) -> String {
    json(["type": "user", "uuid": "r-" + use, "timestamp": at(s), "toolUseResult": r, "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": use, "is_error": error, "content": "x"]]]])
}
private func typed(_ text: Any, _ id: String, _ s: Int = 0, _ more: [String: Any] = ["origin": ["kind": "human"]]) -> String {
    json(["type": "user", "uuid": id, "timestamp": at(s), "message": ["role": "user", "content": text]].merging(more) { $1 })
}
private func read(_ s: String, agent: Bool = false) -> TranscriptParser { var p = TranscriptParser(agent: agent); p.feed(Data(s.utf8)); return p }
private func kinds(_ p: TranscriptParser) -> [ChatKind] { p.items.map(\.kind) }

@Test func whatClaudeSaysIsReadInOrder() {
    let p = read(typed("Make it faster", "a") + said("Looking at it.", "b", 5) + said("Done.", "c", end: true, 9) + said("Overloaded", "d", 12, error: true))
    #expect(kinds(p) == [.you, .note, .answer, .error])
    #expect(p.items.map(\.text) == ["Make it faster", "Looking at it.", "Done.", "Overloaded"])
    #expect(p.items.map(\.id) == ["a", "b", "c", "d"] && p.items.map(\.turn) == [1, 1, 1, 1])
    #expect(p.items[1].at == Date(timeIntervalSince1970: 1_798_020_005.5) && p.cwd == "/w/site" && p.unreadable == 0)
}

/// Claude is still writing the last line: it waits for its end, whatever the portions.
@Test func aSummaryOfTheWayIsShownButNoThinking() {
    func thought(_ t: String, _ id: String, _ display: String?) -> String {
        var d: [String: Any] = ["type": "assistant", "uuid": id, "timestamp": at(0), "message": ["role": "assistant", "content": [["type": "thinking", "thinking": t, "signature": "x"]]]]
        d["thinkingDisplay"] = display
        return json(d)
    }
    let all = thought("Checking the page.\n\n", "a", "updates") + thought("", "b", "updates") + thought("Hmm, what if", "c", "full") + thought("Hmm", "d", nil)
    #expect(read(all).items.map(\.text) == ["Checking the page."] && kinds(read(all)) == [.note] && read(all, agent: true).items.isEmpty)
}

@Test func aHalfWrittenLineWaits() {
    let all = Data((said("Größe: 4 ✓", "a") + said("Second", "b", end: true)).utf8)
    for size in [1, 7, 100, all.count - 1] {
        var p = TranscriptParser(), n = 0
        while n < all.count { p.feed(all[n..<min(n + size, all.count)]); n += size; #expect(p.unreadable == 0) }
        #expect(p.items.map(\.text) == ["Größe: 4 ✓", "Second"], "\(size)")
        #expect(p.offset == UInt64(all.count))
    }
    var p = TranscriptParser(); p.feed(all.dropLast(3))
    #expect(p.items.count == 1 && p.unreadable == 0 && p.offset < UInt64(all.count))
}

@Test func aLineThatCantBeReadIsCounted() {
    let p = read(said("One", "a") + "{\"type\":\"assistant\",\"message\":{\"cont\n" + "\n" + "{\"type\":\"assistant\" oops}\n" + said("Two", "b"))
    #expect(p.unreadable == 2 && p.items.map(\.text) == ["One", "Two"])
}

@Test func onlyWhatYouTypedIsYours() {
    let no: [String: Any] = [:]
    let p = read(typed("Hi", "a") + typed("From the SDK", "b", 0, no) + typed([["type": "text", "text": "Look"], ["type": "image", "source": [:]]], "c")
        + typed("<command-name>/model</command-name>\n<command-args>opus</command-args>", "d", 0, no) + typed("<bash-input>ls -la</bash-input>", "e", 0, no)
        + typed("<pasted_content id=\"1\">log</pasted_content>", "f")
        + typed("hidden", "g", 0, ["isMeta": true]) + typed("This session is being continued", "h", 0, ["isCompactSummary": true])
        + typed("<task-notification>done", "i", 0, no) + typed("report", "j", 0, ["origin": ["kind": "peer"]]) + typed("<local-command-stdout>x", "k", 0, no)
        + typed([["type": "text", "text": "[Request interrupted by user]"]], "l", 0, no))
    #expect(p.items.map(\.id) == ["a", "b", "c", "d", "e", "f", "l"])
    #expect(p.items.map(\.text) == ["Hi", "From the SDK", "Look", "/model opus", "! ls -la", "<pasted_content id=\"1\">log</pasted_content>", ""])
    #expect(p.items[2].pictures == 1 && p.items.last?.kind == .stopped && p.items.last?.turn == 6)
}

/// Typed while Claude works, it's an attachment, and later maybe a line of its own.
@Test func whatYouTypeWhileClaudeWorksCountsOnce() {
    func queued(_ text: String, _ id: String, kind: String = "human", mode: String = "prompt") -> String {
        json(["type": "attachment", "uuid": "x" + id, "timestamp": at(1), "attachment": ["type": "queued_command", "prompt": text, "source_uuid": id, "commandMode": mode, "origin": ["kind": kind]]])
    }
    let p = read(queued("Also the footer", "q1") + typed("Also the footer", "q1") + queued("a report", "q2", kind: "peer") + queued("done", "q3", mode: "task-notification"))
    #expect(p.items.map(\.text) == ["Also the footer"] && p.items[0].turn == 1)
}

@Test func aCommandGetsWhatItPrinted() {
    let long = String(repeating: "a", count: 3000) + "MIDDLE" + String(repeating: "z", count: 3000)
    let p = read(used("Bash", ["command": "npm test", "description": "Run the tests"], "1") + used("Bash", ["command": "sleep 9"], "2") + used("Bash", ["command": "cat big"], "3")
        + gave("3", ["stdout": long, "stderr": ""]) + gave("1", ["stdout": "46 passed", "stderr": "2 failed"]) + gave("2", "Error: Exit code 1\nno", error: true) + used("Bash", ["command": "later"], "4"))
    #expect(kinds(p) == [.ran, .ran, .ran, .ran] && p.items.map(\.code) == ["npm test", "sleep 9", "cat big", "later"])
    #expect(p.items[0].text == "Run the tests" && p.items[0].output == "46 passed\n2 failed" && !p.items[0].failed && !p.items[0].outputCut)
    #expect(p.items[1].failed && p.items[1].output == "Error: Exit code 1\nno")
    #expect(p.items[2].outputCut && p.items[2].output?.contains("MIDDLE") == false && p.items[2].output?.hasSuffix("zzz") == true && p.items[2].output?.hasPrefix("aaa") == true)
    #expect(p.items[3].output == nil)
}

@Test func aQuestionIsOpenUntilItsAnswered() {
    let q: [String: Any] = ["questions": [["question": "Which one?", "header": "Pick", "multiSelect": false, "options": [["label": "A", "description": "first"], ["label": "B", "description": "second"]]]]]
    var p = read(used("AskUserQuestion", q, "1"))
    #expect(p.items.first?.kind == .question && p.items.first?.settled == false)
    #expect(p.items.first?.questions == [ChatQuestion(text: "Which one?", header: "Pick", options: [.init(label: "A", why: "first"), .init(label: "B", why: "second")])])
    let before = p.revision
    p.feed(Data(gave("1", ["questions": [], "answers": ["Which one?": "B"]]).utf8))
    #expect(p.items.first?.settled == true && p.items.first?.questions.first?.answer == "B" && p.revision > before)
    // Said no with Esc: over, without an answer.
    let no = read(used("AskUserQuestion", q, "1") + gave("1", "The user doesn't want to proceed", error: true))
    #expect(no.items.first?.settled == true && no.items.first?.questions.first?.answer == nil)
}

@Test func theUsageLimitIsTellableFromOtherErrors() {
    func limit(_ text: String, _ more: [String: Any] = [:]) -> Bool? {
        read(json(["type": "assistant", "uuid": "e", "timestamp": at(1), "isApiErrorMessage": true, "message": ["content": [["type": "text", "text": text]]]].merging(more) { $1 })).items.first.map { $0.kind == .error && $0.limit }
    }
    #expect(limit("Out of usage", ["apiError": "usage_limit_reached"]) == true && limit("You've hit your session limit · resets 3am (Europe/Berlin)") == true)
    #expect(limit("API Error: Connection lost mid-response.") == false && limit("You've hit your session limit · resets 3am", ["apiError": "server_error"]) == false)
    #expect(read(said("You've hit your session limit · resets 3am", "a")).items.first?.limit == false)
}

@Test func aPlanIsOpenUntilItsDecided() {
    let p = read(used("ExitPlanMode", ["plan": "# Widget\n1. Do it"], "1") + used("ExitPlanMode", ["plan": "again"], "2") + gave("1", "no", error: true))
    #expect(kinds(p) == [.plan, .plan] && p.items[0].text == "# Widget\n1. Do it")
    #expect(p.items[0].settled && p.items[0].failed && !p.items[1].settled)
}

/// Claude Code notes the plan as it was when the message came. If Claude changed it in that very message, the dialog shows a newer one.
@Test func aPlanIsReadAsItsAsked() {
    let f = "/Users/me/.claude/plans/a.md"
    func plan(_ use: String, _ text: String, _ m: String) -> String { used("ExitPlanMode", ["plan": text, "planFilePath": f], use, in: m) }
    func write(_ use: String, _ path: String, _ text: String, _ m: String) -> String { used("Write", ["file_path": path, "content": text], use, in: m) }
    func edit(_ use: String, _ old: String, _ new: String, _ m: String, all: Bool = false) -> String { used("Edit", ["file_path": f, "old_string": old, "new_string": new, "replace_all": all], use, in: m) }
    func text(_ s: String) -> String? { read(s).items.last?.text }
    #expect(text(write("1", f, "new", "m1") + plan("2", "old", "m1")) == "new" && text(write("1", f, "old", "m1") + plan("2", "yours", "m2")) == "yours" && text(write("1", "/w/b.md", "other", "m1") + plan("2", "old", "m1")) == "old")
    #expect(text(edit("1", "a", "b", "m1") + plan("2", "a a", "m1")) == "b a" && text(edit("1", "a", "b", "m1", all: true) + plan("2", "a a", "m1")) == "b b" && text(edit("1", "z", "b", "m1") + plan("2", "a a", "m1")) == "a a")
    // While it waits, the file has the last word; after a yes, the transcript has what was agreed to.
    var p = read(plan("1", "old", "m1")); let before = p.revision
    #expect(p.openPlan?.planFile == f && p.openPlan?.planMark == nil)
    p.replan(p.items[0].id, "now"); #expect(p.items[0].text == "now" && p.items[0].planMark == planMark("now") && p.revision > before)
    let same = p.revision; p.replan(p.items[0].id, "now"); #expect(p.revision == same)
    p.feed(Data(gave("1", ["plan": "agreed", "filePath": f]).utf8)); #expect(p.openPlan == nil && p.items[0].text == "agreed" && p.items[0].planMark == nil && p.items[0].settled)
    p.replan(p.items[0].id, "later"); #expect(p.items[0].text == "agreed" && planMark("a") != planMark("b"))
    var no = read(plan("1", "old", "m1")); no.replan(no.items[0].id, "now"); no.feed(Data(gave("1", "Error: no", error: true).utf8)); #expect(no.items[0].text == "now" && no.items[0].failed)
}

/// Claude Code's own file for a plan isn't something the session changed.
@Test func aPlansFileIsNoChange() {
    func made(_ f: String, _ n: String) -> String { used("Write", ["file_path": f], n) + gave(n, ["type": "create", "filePath": f, "content": "x", "structuredPatch": []]) }
    #expect(read(made("/Users/me/.claude/plans/a.md", "1")).items.isEmpty)
    #expect(read(made("/Users/me/.claude/plans/a.md", "1") + made("/Users/me/w/.claude/plans/b.md", "2") + made("/Users/me/.claude/skills/c.md", "3")).items.map { $0.files.map(\.path) } == [["/Users/me/w/.claude/plans/b.md", "/Users/me/.claude/skills/c.md"]])
}

/// One list per turn, from the edit tools and from shell commands alike.
@Test func changedFilesAreListedPerTurn() {
    func hunk(_ l: [String]) -> [[String: Any]] { [["oldStart": 1, "oldLines": 1, "newStart": 1, "newLines": 1, "lines": l]] }
    let p = read(typed("Go", "t1") + used("Write", ["file_path": "/w/a.txt"], "1") + gave("1", ["type": "create", "filePath": "/w/a.txt", "content": "x\r\ny\r\n", "structuredPatch": []], 3)
        + used("Edit", [:], "2") + gave("2", ["filePath": "/w/b.txt", "structuredPatch": hunk([" k", "-old", "+new", "+more"])], 4)
        + used("Bash", ["command": "sed"], "3") + gave("3", ["stdout": "", "bashEditDiff": ["files": [["filePath": "/w/b.txt", "hunks": hunk(["-1"])], ["filePath": "/w/c.txt", "hunks": hunk(["-1", "-2"]), "deleted": true]]]], 9)
        + used("Edit", [:], "4") + gave("4", ["filePath": "/w/never.txt", "structuredPatch": hunk(["+x"])], error: true)
        + typed("More", "t2") + used("Edit", [:], "5") + gave("5", ["filePath": "/w/b.txt", "structuredPatch": hunk(["+n"])], 20))
    let e = p.items.filter { $0.kind == .edited }
    #expect(e.map { $0.files.map { "\($0.path) +\($0.added) -\($0.removed)" } } == [["/w/a.txt +2 -0", "/w/b.txt +2 -2", "/w/c.txt +0 -2"], ["/w/b.txt +1 -0"]])
    #expect(e[0].files[0].created && !e[0].files[1].created && e[0].files[2].deleted && e[0].files[1].lines.count == 2)
    #expect(e.map(\.id) == ["files-t1", "files-t2"] && e[0].at == Date(timeIntervalSince1970: 1_798_020_009.5))
}

@Test func aSubagentsReportIsWhatItHandsBack() {
    let hand = used("SubagentHandback", ["message": "2 of 48 fail"], "1")
    #expect(read(said("Checking", "a") + hand, agent: true).items.map { "\($0.kind) \($0.text)" } == ["note Checking", "report 2 of 48 fail"])
    // Several times, each one counts; closing words that repeat it don't.
    let twice = read(hand + used("SubagentHandback", ["message": "Now all pass"], "2") + said("Now all pass", "z", end: true), agent: true)
    #expect(kinds(twice) == [.report, .report, .note])
    #expect(kinds(read(said("2 of 48 fail", "a", end: true) + hand, agent: true)) == [.note, .report])
    // No handing back: its last words are the report.
    #expect(kinds(read(said("Checking", "a") + said("All fine", "b", end: true), agent: true)) == [.note, .report])
    // In your own session that call means nothing.
    #expect(read(hand).items.isEmpty)
}

@Test func theTitleIsYourOwnOrClaudes() {
    let ai = { json(["type": "ai-title", "aiTitle": $0]) }
    #expect(read(ai("First") + ai("Better")).title == "Better")
    #expect(read(ai("First") + json(["type": "custom-title", "customTitle": "Mine"]) + ai("Later")).title == "Mine")
}

@Test func aRecapIsKept() {
    let p = read(json(["type": "system", "subtype": "away_summary", "uuid": "s", "timestamp": at(1), "content": "Built the page."]) + json(["type": "system", "subtype": "turn_duration", "uuid": "t", "content": "9 s", "by": "user"]))
    #expect(p.items.map(\.text) == ["Built the page."] && p.items[0].kind == .recap)
}

@Test func transcriptDatesAreRead() {
    #expect(transcriptDate("1970-01-02T00:00:01Z") == Date(timeIntervalSince1970: 86401))
    #expect(transcriptDate("2026-12-23T10:00:05.25Z") == Date(timeIntervalSince1970: 1_798_020_005.25))
    for bad in ["", "yesterday", "2026-12-23 10:00:05Z ", "2026-1x-23T10:00:05Z"] { #expect(transcriptDate(bad) == nil, "\(bad)") }
}

/// A line can hold a tool's result and your words: an unknown tool doesn't hide them.
@Test func wordsBesideAToolsResultAreRead() {
    let both = json(["type": "user", "uuid": "a", "timestamp": at(1), "message": ["content": [["type": "tool_result", "tool_use_id": "zz", "content": "x"], ["type": "text", "text": "Not that one"]]]])
    #expect(read(both).items.map(\.text) == ["Not that one"])
}

@Test func aLongOutputKeepsItsStartAndEnd() {
    #expect(cutOutput("ab\ncd", head: 3, tail: 3) == ("ab\ncd", false))
    #expect(cutOutput("0123456789", head: 2, tail: 3) == ("01\n…\n789", true))
    // Not through a character of several bytes, at either edge.
    #expect(cutOutput("aé" + String(repeating: "x", count: 9) + "éb", head: 2, tail: 2) == ("a\n…\néb", true))
}

/// Of a subagent's steps only what it's on is kept: they aren't shown, and were most of the memory.
@Test func aSubagentsOwnOutputIsntKept() {
    let ran = used("Bash", ["command": "npm test", "description": "Run the tests"], "1"), bare = used("Bash", ["command": "npm test"], "2")
    #expect(read(ran, agent: true).items.map { [$0.text, $0.code ?? "-"] } == [["Run the tests", "-"]])
    #expect(read(bare, agent: true).items.map(\.text) == ["npm test"])
    #expect(read(ran).items.first?.code == "npm test")
}

/// In the background only what's shown at once is kept.
@Test func withoutOutputsOnlyTheStartOfACommandIsKept() {
    let long = String(repeating: "x", count: 900)
    var p = TranscriptParser(outputs: false)
    p.feed(Data((said("Go", "a") + used("Bash", ["command": long], "1") + gave("1", ["stdout": "out", "stderr": ""])).utf8))
    let i = p.items.last
    #expect(i?.code?.count == 301 && i?.output == nil && (i?.call ?? 0) > 0 && (i?.line ?? 0) > (i?.call ?? 0))
}
