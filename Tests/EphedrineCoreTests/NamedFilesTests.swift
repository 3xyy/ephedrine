import Foundation
import Testing
@testable import EphedrineCore

private func named(_ t: String, touched: [String] = []) -> [String] { namedFiles(t, cwd: "/w/shop", home: "/Users/me", touched: touched).map { $0.path + ($0.line.map { ":\($0)" } ?? "") } }

@Test func filesAreFoundTheWayTheyreWritten() {
    #expect(named("It's saved at `/Users/me/Docs/not it/HANDOFF.md`.") == ["/Users/me/Docs/not it/HANDOFF.md"])
    #expect(named("See ~/notes/plan.md, (/tmp/a.png) and \"docs/spec.md\".") == ["/Users/me/notes/plan.md", "/tmp/a.png", "/w/shop/docs/spec.md"])
    #expect(named("[the plan](docs/plan.md) and README.md!") == ["/w/shop/docs/plan.md", "/w/shop/README.md"])
    #expect(named("`src/page.js:120` `src/page.js:120:7` `./a/../b.swift`") == ["/w/shop/src/page.js:120", "/w/shop/src/page.js:120", "/w/shop/b.swift"])
    // Each once, by how it's written.
    #expect(named("`docs/a.md`, docs/a.md and `docs/a.md`") == ["/w/shop/docs/a.md"])
}

@Test func onlyFilesAreFound() {
    #expect(named("Next.js/Node.js and main.swift, v1.2, e.g. and/or, 3.14, shop.com, https://x.com/a/b.md, `https://x.com/a.md`").isEmpty)
    #expect(named("`cat docs/a.md` `rm -rf x.md` `*.md` `$HOME/a.md` `docs/{a,b}.md` `--out=/tmp/a.md`").isEmpty)
    #expect(named("/Users/me/Documents, `/usr/bin/git`, `src/`, `.gitignore`, `.md`").isEmpty)
    #expect(named("```\n/tmp/a.md\n```\n~~~~\n/tmp/b.md\n```\n~~~~\n/tmp/c.md") == ["/tmp/c.md"])
    #expect(named("`/tmp/a.md:0` `/tmp/a.md:x` /tmp/a\u{202E}b.md").isEmpty)
    #expect(namedFiles("a/b.md", cwd: "", home: "/Users/me").isEmpty)
}

@Test func whatTheSessionWroteIsKnownByItsEnd() {
    let t = ["/w/shop/.claude/worktrees/x/src/page.js", "/w/shop/src/page.js", "/w/other/PLAN.md"]
    // A bare code name counts only when the session touched such a file; the newest one of that name.
    #expect(named("`page.js` and main.js and `PLAN.md`", touched: t) == [t[0], t[2]])
    #expect(named("mypage.js", touched: t).isEmpty && named("`page.js`", touched: ["/w/shop/homepage.js"] + t) == [t[0]])
    var s = ChatSession(id: "s", name: "", folder: "")
    func edit(_ p: String, _ at: Double) -> ChatItem { var i = ChatItem(id: "\(at)", at: Date(timeIntervalSince1970: at), kind: .edited, text: ""); i.files = [FileChange(path: p, added: 1, removed: 0, lines: [0])]; return i }
    s.items = [edit("/a", 1), edit("/b", 5), edit("/a", 3)]
    var a = ChatAgent(id: "x", name: "x"); a.items = [edit("/c", 2), edit("/a", 1.5)]; s.agents = [a]
    #expect(touchedFiles(s) == ["/b", "/a", "/c"])
}

private func scratch(_ body: (String) throws -> Void) throws {
    let d = NSTemporaryDirectory() + "ephedrine-files-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    defer { chmod(d + "/no.md", 0o600); try? FileManager.default.removeItem(atPath: d) }
    try body(d)
}
private func why(_ f: LookedFile) -> FileProblem? { if case .no(let p) = f.look { return p }; return nil }

@Test func aFileIsReadForWhatItIs() throws {
    try scratch { d in
        func put(_ n: String, _ b: Data) -> String { FileManager.default.createFile(atPath: "\(d)/\(n)", contents: b); return "\(d)/\(n)" }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2])
        #expect(lookAtFile(put("a.md", Data("héllo".utf8))).look == .text("héllo", cut: false))
        #expect(lookAtFile(put("bom.txt", Data([0xEF, 0xBB, 0xBF]) + Data("x".utf8))).look == .text("x", cut: false))
        // Cut through the two bytes of é: the half of it goes.
        #expect(lookAtFile(put("b.md", Data("abé".utf8)), most: 3).look == .text("ab", cut: true))
        #expect(lookAtFile(put("c.md", Data("abc".utf8)), most: 3).look == .text("abc", cut: false))
        // By what's in it, not by its name.
        #expect(lookAtFile(put("d.txt", png)).look == .picture(png, type: "image/png"))
        #expect(why(lookAtFile(put("e.png", Data([1, 0, 2])))) == .notShown && why(lookAtFile(put("f.txt", Data([0xC3, 0x28])))) == .notShown)
        #expect(why(lookAtFile(d)) == .folder && why(lookAtFile(d + "/none.md")) == .gone && why(lookAtFile(put("g.md", Data()) + "/x.md")) == .gone)
        let shut = put("no.md", Data("x".utf8)); chmod(shut, 0)
        #expect(why(lookAtFile(shut)) == .denied && why(LookedFile(look: .no(FileProblem(errno: EPERM)), size: 0, changed: nil)) == .closed)
        // A pipe nobody writes to must not hang.
        mkfifo(d + "/pipe.md", 0o600)
        #expect(why(lookAtFile(d + "/pipe.md")) == .notShown)
        #expect(["RIFFxxxxWEBP": "image/webp", "GIF89a": "image/gif", "xxxxftypheic": "image/heic", "RIFFxxxxWAVE": nil].allSatisfy { pictureType(Data($0.key.utf8)) == $0.value } && pictureType(Data([0xFF, 0xD8, 0xFF, 0])) == "image/jpeg")
    }
}

@Test func onlyDocumentsAndPicturesAreOpened() throws {
    try scratch { d in
        func put(_ n: String, _ mode: mode_t = 0o644) -> String { FileManager.default.createFile(atPath: "\(d)/\(n)", contents: Data("x".utf8)); chmod("\(d)/\(n)", mode); return "\(d)/\(n)" }
        #expect(canOpenFile(put("a.md")) && canOpenFile(put("a.html")) && canOpenFile(put("a.png")))
        #expect(!canOpenFile(put("a.sh")) && !canOpenFile(put("a.command")) && !canOpenFile(put("a.py")) && !canOpenFile(put("x.md", 0o755)) && !canOpenFile(d) && !canOpenFile(d + "/none.md"))
        // A harmless name that leads to a script.
        try FileManager.default.createSymbolicLink(atPath: d + "/link.md", withDestinationPath: d + "/a.sh")
        try FileManager.default.createDirectory(atPath: d + "/folder.md", withIntermediateDirectories: true)
        mkfifo(d + "/pipe.md", 0o600)
        #expect(!canOpenFile(d + "/link.md") && !canOpenFile(d + "/folder.md") && !canOpenFile(d + "/pipe.md"))
    }
}

@Test func aFilesPastComesFromTheTranscript() {
    let p = "/w/shop/docs/a.md"
    func line(_ sec: Double, _ r: [String: Any]) -> (at: Date, line: [String: Any]) { (Date(timeIntervalSince1970: sec), ["toolUseResult": r]) }
    let wrote = line(10, ["type": "create", "filePath": p, "content": "one\ntwo", "structuredPatch": [Any]()])
    let edit = line(20, ["filePath": p, "structuredPatch": [["oldStart": 2, "newStart": 2, "lines": ["-two", "+2"]]]])
    let other = line(30, ["type": "create", "filePath": "/else.md", "content": "no"])
    func json(_ l: FileLook, before: Double? = nil, _ h: [(at: Date, line: [String: Any])]? = nil) -> [String: Any] {
        fileJSON(p, line: 3, LookedFile(look: l, size: 7, changed: nil), home: "/w", cwd: "/w/shop", canOpen: true, before: before.map { Date(timeIntervalSince1970: $0) }, history: h ?? [wrote, edit, other])
    }
    let gone = json(.no(.gone)), old = gone["wrote"] as? [String: Any]
    #expect(old?["text"] as? String == "one\ntwo" && old?["at"] as? Double == 10 && (old?["later"] as? [[String: Any]])?.map { $0["at"] as? Double } == [20])
    #expect((gone["why"] as? String)?.contains("isn't there") == true && gone["folder"] as? String == "~/shop/docs" && gone["name"] as? String == "a.md" && gone["from"] as? String == "docs/a.md" && gone["line"] as? Int == 3)
    #expect(json(.no(.closed))["wrote"] != nil && json(.no(.gone), [edit])["wrote"] == nil && json(.no(.notShown))["wrote"] == nil)
    // Only what came after you looked.
    #expect((json(.text("x", cut: false), before: 15)["since"] as? [[String: Any]])?.count == 1 && json(.text("x", cut: false), before: 25)["since"] == nil && json(.text("x", cut: false))["since"] == nil)
    #expect(json(.picture(Data([1]), type: "image/png"))["picture"] as? String == "AQ==" && json(.text("x", cut: true))["cut"] as? Bool == true)
    #expect(fileJSON("/etc/a.md", line: nil, LookedFile(look: .text("", cut: false), size: 0, changed: nil), home: "/Users/me", cwd: "/w", canOpen: false, before: nil, history: [])["from"] as? String == "/etc/a.md")
}

/// A state saved by an older Ephedrine must not count as unreadable: it holds what you've read.
@Test func aStateFromBeforeFilesIsStillRead() throws {
    let old = #"{"since":0,"done":{"a":1},"later":{},"back":{},"seen":{},"drafts":{"s":"hi"}}"#
    var s = try JSONDecoder().decode(MessageState.self, from: Data(old.utf8))
    #expect(s.done.count == 1 && s.drafts == ["s": "hi"] && s.opened == nil)
    let now = Date(timeIntervalSince1970: 1_798_020_000)
    s.opened = ["/a": now, "/b": now.addingTimeInterval(-61 * 86400)]; s.tidy(now: now)
    let again = try JSONDecoder().decode(MessageState.self, from: JSONEncoder().encode(s))
    #expect(s.opened == ["/a": now] && again == s)
}

@Test func aCommentSaysTheFileAndTheLines() {
    func q(_ line: Int?, _ to: Int? = nil, _ note: String = "why?", file: String = "docs/a.md") -> ReplyQuote { ReplyQuote(words: "two", chosen: true, note: note, time: "9:00", file: file, line: line, to: to) }
    #expect(composeReply("", [q(nil)]) == "Replying to these words in docs/a.md:\n> two\n\nwhy?")
    #expect(composeReply("", [q(12)]) == "Replying to line 12 of docs/a.md:\n> two\n\nwhy?")
    #expect(composeReply("", [q(12, 14), q(20, 20, "and this"), q(nil, file: "b.md")]) == "My comments on docs/a.md:\n\nLines 12 to 14:\n> two\nwhy?\n\nLine 20:\n> two\nand this\n\nOn b.md:\n\n> two\nwhy?")
    let read = replyQuotes([["words": "x", "chosen": true, "file": "a.md", "line": 3, "to": 5]])
    #expect(read == [ReplyQuote(words: "x", chosen: true, file: "a.md", line: 3, to: 5)])
}
