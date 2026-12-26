import Foundation
import Testing
@testable import EphedrineCore

private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }
private func item(_ id: String, _ kind: ChatKind, _ t: Double, _ text: String = "", files: [FileChange] = []) -> ChatItem { var i = ChatItem(id: id, at: at(t), kind: kind, text: text); i.files = files; return i }
private func change(_ p: String, _ a: Int, _ r: Int = 0, new: Bool = false, gone: Bool = false, at t: Double? = nil) -> FileChange { FileChange(path: p, added: a, removed: r, created: new, deleted: gone, lines: [0], at: t.map(at)) }
private func shelf(_ s: ChatSession, hidden: Set<String> = []) -> SessionShelf { sessionShelf(s, hidden: hidden) { namedFiles($0.text, cwd: "/w", home: "/Users/me") } }

@Test func aSessionsFilesAreInOnePlace() {
    var s = ChatSession(id: "s", name: "", folder: "")
    s.items = [item("y1", .you, 1), item("e1", .edited, 2, files: [change("/w/a.md", 5, new: true), change("/w/b.swift", 3)]), item("n1", .note, 3, "Saved in `a.md`, see /tmp/shot.png and `x.swift`"),
               item("y2", .you, 10), item("e2", .edited, 12, files: [change("/w/b.swift", 1, 2)]), item("n2", .answer, 13, "Read `docs/spec.md`")]
    s.path = "/w"
    var a = ChatAgent(id: "g", name: "tests"); a.items = [item("e3", .edited, 11, files: [change("/w/c.py", 7, new: true)])]; s.agents = [a]
    let x = shelf(s)
    #expect(x.files.map(\.path) == ["/w/docs/spec.md", "/tmp/shot.png", "/w/a.md"])   // code only stands among the changes
    #expect(x.files[0].wrote == false && x.files[0].ref == FileRef(message: "n2", changed: false, n: 0) && x.files[0].said == "n2" && x.files[1].aside && !x.files[0].aside)
    // What it wrote is asked for where it was written, and "said" leads to the message about it.
    #expect(x.files[2].wrote && x.files[2].ref == FileRef(message: "e1", changed: true, n: 0) && x.files[2].said == "n1" && x.files[2].at == at(2) && x.files[2].created)
    #expect(x.changed.map(\.path) == ["/w/b.swift", "/w/c.py", "/w/a.md"] && x.changed[0].added == 4 && x.changed[0].removed == 2 && x.changed[0].ref == FileRef(message: "e2", changed: true, n: 0) && x.changed[1].who == "tests")
    #expect(x.recent.map(\.path) == ["/w/b.swift", "/w/c.py"] && x.recent[0].added == 1)
    #expect(shelf(s, hidden: ["n2", "e1"]).files.map(\.path) == ["/tmp/shot.png", "/w/a.md"] && shelf(s, hidden: ["n2", "e1"]).changed.map(\.path) == ["/w/b.swift", "/w/c.py"])
}

/// One message lists all the files of a turn: each has its own time, so ticking one off isn't undone by the next.
@Test func eachFileHasItsOwnTime() {
    var s = ChatSession(id: "s", name: "", folder: "")
    s.items = [item("y", .you, 1), item("e", .edited, 9, files: [change("/w/a.js", 1, at: 5), change("/w/b.js", 1, at: 9), change("/w/c.js", 1, at: 7)])]
    let was = shelf(s).changed
    #expect(was.map(\.path) == ["/w/b.js", "/w/c.js", "/w/a.js"] && was.map(\.at) == [at(9), at(7), at(5)])
    s.items[1].at = at(20); s.items[1].files[1] = change("/w/b.js", 2, at: 20)
    let now = shelf(s).changed
    #expect(changeMark(now[1]) == changeMark(was[1]) && changeMark(now[2]) == changeMark(was[2]) && changeMark(now[0]) != changeMark(was[0]))
}

@Test func aFileNamedFirstAndWrittenLater() {
    var s = ChatSession(id: "s", name: "", folder: "")
    s.items = [item("n1", .note, 1, "I'll write `plan.md`"), item("e1", .edited, 2, files: [change("/w/plan.md", 5, new: true)]), item("e2", .edited, 3, files: [change("/w/plan.md", 0, 5, gone: true)])]
    let f = shelf(s).files
    #expect(f.count == 1 && f[0].wrote && f[0].said == "n1" && f[0].created && f[0].deleted && f[0].ref.message == "e2" && f[0].added == 5 && f[0].removed == 5 && f[0].at == at(3))
}

@Test func linksAreFoundWithTheirWords() {
    func links(_ t: String) -> [String] { messageLinks(t).map { $0.url + ($0.title.isEmpty ? "" : " = " + $0.title) } }
    #expect(links("See [the preview](https://x.com/a_(b)) and https://y.com/a, (https://z.com/q?a=1). `http://localhost:3000`") == ["https://x.com/a_(b) = the preview", "https://y.com/a", "https://z.com/q?a=1", "http://localhost:3000"])
    #expect(links("https://y.com/a then [again](https://y.com/a)") == ["https://y.com/a = again"] && links("https://en.wikipedia.org/wiki/A_(b)") == ["https://en.wikipedia.org/wiki/A_(b)"])
    #expect(links("```\nhttps://no.com/x\n```\nhttps://yes.com/x\nhttp nothing https:// ftp://a.com/x httpbin.org/status/200 **https://bold.com/x**") == ["https://yes.com/x", "https://bold.com/x"])
    var s = ChatSession(id: "s", name: "", folder: "")
    s.items = [item("1", .answer, 1, "[Site](https://x.com/1)"), item("2", .you, 2, "https://mine.com/x"), item("3", .note, 3, "https://x.com/1 https://x.com/2")]
    #expect(shelf(s).links == [ShelfLink(url: "https://x.com/1", title: "Site", at: at(3), said: "3"), ShelfLink(url: "https://x.com/2", title: "", at: at(3), said: "3")])
}

@Test func gitsOutputIsReadByItsNumbers() {
    let d = """
    diff --git a/src/a b.js b/src/a b.js
    index 1..2 100644
    --- a/src/a b.js\t
    +++ b/src/a b.js\t
    @@ -1,3 +1,4 @@ function x() {
     one
    --- two
    +++ 2
    +diff --git a/no b/no

    @@ -20 +21 @@
    -x
    \\ No newline at end of file
    +y
    diff --git a/new.md b/new.md
    new file mode 100644
    --- /dev/null
    +++ b/new.md
    @@ -0,0 +1 @@
    +hi\r
    diff --git a/old.md b/old.md
    deleted file mode 100644
    --- a/old.md
    +++ /dev/null
    @@ -1 +0,0 @@
    -bye
    diff --git a/was.md b/is.md
    similarity index 100%
    rename from was.md
    rename to is.md
    diff --git "a/\\303\\251.png" "b/\\303\\251.png"
    Binary files "a/\\303\\251.png" and "b/\\303\\251.png" differ
    diff --git a/empty b/empty
    new file mode 100644
    """
    let f = parseGitDiff(d).files
    #expect(f.map(\.path) == ["src/a b.js", "new.md", "old.md", "is.md", "é.png", "empty"])
    #expect(f[0].hunks == [GitHunk(old: 1, new: 1, lines: [" one", "--- two", "+++ 2", "+diff --git a/no b/no", " "]), GitHunk(old: 20, new: 21, lines: ["-x", "+y"])] && f[0].added == 3 && f[0].removed == 2)
    #expect(f[1].created && f[1].hunks[0].lines == ["+hi\r"] && f[2].deleted && f[3].was == "was.md" && f[4].binary && f[5].created && f[5].hunks.isEmpty)
    #expect(unquoted("\"a\\tb\\\"\\\\\"") == "a\tb\"\\" && unquoted("plain") == "plain" && unquoted("\"\\9\"") == "\\9")
    let long = parseGitDiff("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -0,0 +1,5 @@\n+1\n+2\n+3\n+4\n+5\ndiff --git a/y b/y\n--- a/y\n+++ b/y\n@@ -1 +1 @@\n-a\n+b", most: 3)
    #expect(long.cut && long.files[0].hunks[0].lines.count == 3 && long.files[1].hunks[0].lines == ["-a", "+b"] && !parseGitDiff(d).cut)
}

@Test func gitOnlyLooks() throws {
    guard let git = gitPlaces.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
    let d = NSTemporaryDirectory() + "ephedrine-git-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: d) }
    try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    func g(_ a: String...) { let p = Process(); p.executableURL = URL(fileURLWithPath: git); p.arguments = ["-C", d, "-c", "user.name=x", "-c", "user.email=x@x", "-c", "commit.gpgsign=false"] + a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
    try Data("a\nb\n".utf8).write(to: URL(fileURLWithPath: d + "/a.txt"))
    g("init"); g("add", "."); g("commit", "-m", "x")
    try Data("a\nc\n".utf8).write(to: URL(fileURLWithPath: d + "/a.txt"))
    // The repository's own settings would run programs: they must not.
    let ran = d + "/ran"
    for (k, v) in [("diff.external", "touch \(ran)"), ("core.fsmonitor", "touch \(ran)"), ("core.pager", "touch \(ran)"), ("diff.x.textconv", "touch \(ran); cat"), ("diff.x.command", "touch \(ran)")] { g("config", k, v) }
    try Data("*.txt diff=x\n".utf8).write(to: URL(fileURLWithPath: d + "/.gitattributes"))
    let out = runGit(git, gitDiff + ["HEAD"], in: d)
    #expect(out.map { parseGitDiff(String(decoding: $0.out, as: UTF8.self)).files.map(\.path) } == ["a.txt"] && !FileManager.default.fileExists(atPath: ran))
    #expect(runGit(git, ["rev-parse", "--verify", "nope"], in: d) == nil && runGit(git, gitDiff, in: d + "/none") == nil && runGit("/none/git", [], in: d) == nil)
    #expect(runGit(git, gitDiff + ["HEAD"], in: d, limit: 10)?.cut == true)
    // One that doesn't answer is ended.
    let slow = d + "/slow", stubborn = d + "/stubborn"
    try Data("#!/bin/sh\nsleep 20\n".utf8).write(to: URL(fileURLWithPath: slow)); try Data("#!/bin/sh\ntrap '' TERM\nexec 1>&2\nsleep 20\n".utf8).write(to: URL(fileURLWithPath: stubborn))
    chmod(slow, 0o755); chmod(stubborn, 0o755)
    for p in [slow, stubborn] { let start = Date(); #expect(runGit(p, [], in: d, seconds: 0.4) == nil && Date().timeIntervalSince(start) < 6) }
}

/// `git diff` runs a clean filter on what changed. One that only the repository's own settings name could be any program.
@Test func aRepositorysOwnFilterIsntRun() throws {
    guard let git = gitPlaces.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
    let d = NSTemporaryDirectory() + "ephedrine-filter-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: d) }
    try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    func g(_ a: String...) { let p = Process(); p.executableURL = URL(fileURLWithPath: git); p.arguments = ["-C", d, "-c", "user.name=x", "-c", "user.email=x@x", "-c", "commit.gpgsign=false"] + a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
    func put(_ p: String, _ t: String) throws { try Data(t.utf8).write(to: URL(fileURLWithPath: d + "/" + p)) }
    try put("a.txt", "a\n"); try put(".gitattributes", "*.txt filter=x.y=z\n"); g("init"); g("add", "."); g("commit", "-m", "x")
    func look() -> String { switch lookAtGit(d) { case .files(_, let f, _): return f.map(\.path).joined(separator: " "); case .no(let w): return w } }
    let ran = d + "/.git/ran"
    for k in ["clean", "process"] {
        try put("a.txt", "\(k)\n"); g("config", "filter.x.y=z.\(k)", "touch '\(ran)'; cat")
        #expect(look().contains("“x.y=z”") && !FileManager.default.fileExists(atPath: ran), "\(k)")
        g("config", "--unset", "filter.x.y=z.\(k)"); #expect(look() == "a.txt")
    }
    // git-lfs put there by itself is no stranger.
    g("config", "filter.lfs.clean", "git-lfs clean -- %f"); g("config", "filter.lfs.process", "git-lfs filter-process"); #expect(look() == "a.txt")
    g("config", "filter.lfs.clean", "touch '\(ran)'"); #expect(look().contains("“lfs”"))
    // Settings too long to be read whole are no settings that were looked at.
    g("config", "--unset", "filter.lfs.clean"); g("config", "filter.lfs.process", "git-lfs filter-process"); #expect(look() == "a.txt")
    let h = try FileHandle(forWritingTo: URL(fileURLWithPath: d + "/.git/config")); h.seekToEndOfFile()
    h.write(Data(("[long]\n" + String(repeating: "\tx = " + String(repeating: "y", count: 1000) + "\n", count: 1100) + "[filter \"x.y=z\"]\n\tclean = touch '\(ran)'; cat\n").utf8)); try h.close()
    #expect(look().contains("couldn't compare") && !FileManager.default.fileExists(atPath: ran))
}

@Test func onlyFiltersOfYourOwnSettingsAreRun() {
    func own(_ l: [(String, String)]) -> String? { ownFilter(Data(l.map { $0.0 + "\0" + $0.1 + "\0" }.joined().utf8)) }
    #expect(own([]) == nil && own([("global", "filter.a.clean\nx"), ("system", "filter.b.process\ny"), ("local", "core.bare\nfalse"), ("local", "filter.a.smudge\nx")]) == nil)
    #expect(own([("local", "filter..clean\nx")]) == "" && own([("local", "filter..process\nx")]) == "" && own([("local", "filter.clean\nx"), ("local", "filter.process\nx")]) == nil)   // no name is one too
    #expect(own([("local", "filter.a.clean\nx")]) == "a" && own([("worktree", "filter.A b.process\nx")]) == "A b" && own([("unknown", "filter.a.clean\nx")]) == "a")
    // The same as in your own settings is yours, another program under that name isn't.
    #expect(own([("global", "filter.a.clean\nx"), ("local", "filter.a.clean\nx")]) == nil && own([("global", "filter.a.clean\nx"), ("local", "filter.a.clean\nz")]) == "a" && own([("global", "filter.a.clean\nx"), ("local", "filter.a.process\nx")]) == "a")
    #expect(own([("local", "filter.a.clean\n")]) == nil && own([("local", "filter.a.clean")]) == nil)   // empty: git runs nothing
    // Byte for byte, as git reads it: a mark over the dot makes it another letter only to Swift, and two spellings of é are two names.
    #expect(own([("local", "filter.\u{301}.clean\nx")]) == "\u{301}" && own([("local", "filter.a\u{301}.process\nx")]) == "a\u{301}" && own([("local", "filter.a.clean\n\u{301}x")]) == "a")
    #expect(own([("global", "filter.\u{E9}.clean\nx"), ("local", "filter.e\u{301}.clean\nx")]) != nil && own([("global", "filter.a.clean\n\u{E9}"), ("local", "filter.a.clean\ne\u{301}")]) == "a")
    // git-lfs runs programs of its own, whatever the case of their name.
    #expect(own([("local", "lfs.extension.x.clean\nx")]) == "lfs.extension" && own([("local", "lfs.Extension.x.clean\nx")]) == "lfs.extension" && own([("local", "lfs.url\nx"), ("local", "lfs.extensions\nx")]) == nil)
    #expect(own([("local", "user.name\na\nLFS.extension.x.clean=touch y")]) == "lfs.extension")   // it reads line by line
    #expect(own([("global", "lfs.extension.x.clean\nx"), ("local", "lfs.extension.x.clean\nx")]) == nil)
    // It takes a name up to the first "=", so a setting without a value can hold a program too.
    #expect(own([("local", "lfs.extension.x.clean=touch y.z")]) == "lfs.extension" && own([("local", "lfs.extension.x.clean=touch y.z\n")]) == "lfs.extension")
    #expect(own([("global", "lfs.extension.x.clean=touch y.z"), ("local", "lfs.extension.x.clean=touch y.z")]) == nil)
}

@Test func gitSaysWhatIsntCommitted() throws {
    guard let git = gitPlaces.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
    let d = NSTemporaryDirectory() + "ephedrine-look-\(UUID().uuidString)"
    defer { chmod(d + "/r/locked.txt", 0o644); try? FileManager.default.removeItem(atPath: d) }
    try FileManager.default.createDirectory(atPath: d + "/r/sub", withIntermediateDirectories: true); try FileManager.default.createDirectory(atPath: d + "/plain", withIntermediateDirectories: true)
    func put(_ p: String, _ t: Data) throws { try t.write(to: URL(fileURLWithPath: d + "/r/" + p)) }
    func g(_ a: String...) { let p = Process(); p.executableURL = URL(fileURLWithPath: git); p.arguments = ["-C", d + "/r", "-c", "user.name=x", "-c", "user.email=x@x", "-c", "commit.gpgsign=false"] + a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
    func files(_ a: GitAnswer) -> [String] { if case .files(_, let f, _) = a { return f.map(\.path) }; return ["?"] }
    g("init"); try put("a.txt", Data("a\n".utf8)); try put("b.txt", Data("b\n".utf8)); try put(".gitignore", Data("ignored\n".utf8)); try put("ignored", Data())
    g("add", "a.txt")
    #expect(files(lookAtGit(d + "/r")) == ["a.txt", ".gitignore", "b.txt"])   // before the first commit
    g("add", "."); g("commit", "-m", "x"); #expect(lookAtGit(d + "/r") == .files(root: URL(fileURLWithPath: d + "/r").resolvingSymlinksInPath().path.replacingOccurrences(of: "/var/", with: "/private/var/"), [], cut: false))
    // Staged and not staged, new ones by their content, from a folder further in too.
    try put("a.txt", Data("a\nmore\n".utf8)); g("add", "a.txt"); try put("b.txt", Data("c\n".utf8)); try put("sub/new.txt", Data("one\ntwo".utf8)); try put("pic", Data([0, 1, 2])); try put("empty", Data()); try put("big", Data(repeating: 0x61, count: 200_001))
    try put("locked.txt", Data("x".utf8)); chmod(d + "/r/locked.txt", 0); symlink("/etc/hosts", d + "/r/link")
    guard case .files(_, let all, let cut) = lookAtGit(d + "/r/sub") else { Issue.record("no files"); return }
    let by = Dictionary(uniqueKeysWithValues: all.map { ($0.path, $0) })
    #expect(all.map(\.path) == ["a.txt", "b.txt", "big", "empty", "link", "locked.txt", "pic", "sub/new.txt"] && !cut)
    #expect(by["a.txt"]?.added == 1 && by["b.txt"]?.removed == 1 && by["sub/new.txt"]?.hunks == [GitHunk(old: 0, new: 1, lines: ["+one", "+two"])] && by["sub/new.txt"]?.created == true)
    #expect(by["pic"]?.binary == true && by["empty"]?.hunks.isEmpty == true && by["empty"]?.unread == false && by["big"]?.unread == true && by["link"]?.unread == true && by["locked.txt"]?.unread == true && by["locked.txt"]?.binary == false)
    // Nothing to say, and why.
    func why(_ a: GitAnswer) -> String { if case .no(let w) = a { return w }; return "" }
    #expect(why(lookAtGit(d + "/plain")).contains("isn't in a repository") && why(lookAtGit(d + "/none")).contains("isn't there") && why(lookAtGit(d + "/r", places: ["/none"])).contains("isn't installed"))
}

@Test func whatsTickedOffCountsUntilItChanges() {
    var f = GitFile(path: "a", hunks: [GitHunk(old: 1, new: 1, lines: ["-a", "+b"])]); let was = changeMark(f)
    #expect(changeMark(f) == was); f.hunks[0].lines[1] = "+c"; #expect(changeMark(f) != was)
    f.hunks[0].lines = ["-a+b"]; #expect(changeMark(f) != was); f = GitFile(path: "a", hunks: [GitHunk(old: 1, new: 1, lines: ["-a", "+b"])]); f.deleted = true; #expect(changeMark(f) != was)
    let x = SessionShelf(changed: [ShelfFile(path: "/w/docs/a.md", at: at(5), who: "", ref: FileRef(message: "m", changed: true, n: 2), wrote: true)])
    func looked(_ d: [String: LookedAt], _ s: String = "s") -> Bool? { (shelfJSON(x, session: s, home: "/h", cwd: "/w", looked: d)["changed"] as? [[String: Any]])?.first?["looked"] as? Bool }
    let mark = [lookedKey(session: "s", "/w/docs/a.md"): LookedAt(mark: changeMark(x.changed[0]), at: at(9))]
    #expect(looked(mark) == true && looked(mark, "other") == false && looked([lookedKey(session: "s", "/w/docs/a.md"): LookedAt(mark: "4000", at: at(9))]) == false && looked([:]) == false)
    #expect(shortFolder("/w/docs/a.md", home: "/h", cwd: "/w") == "docs" && shortFolder("/w/a.md", home: "/h", cwd: "/w") == "" && shortFolder("/h/x/a.md", home: "/h", cwd: "/w") == "~/x" && shortFolder("/h2/a.md", home: "/h", cwd: "") == "/h2")
    // Noted for 60 days, and a state from before this existed is still read.
    var s = MessageState(firstOpened: at(0)); s.looked = ["old": LookedAt(mark: "1", at: at(0)), "new": LookedAt(mark: "1", at: at(61 * 86400))]; s.tidy(now: at(61 * 86400 + 5)); #expect(s.looked?.keys.sorted() == ["new"])
    var old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]; old["looked"] = nil
    #expect((try? JSONDecoder().decode(MessageState.self, from: JSONSerialization.data(withJSONObject: old)))?.looked == nil && (try? JSONDecoder().decode(MessageState.self, from: JSONSerialization.data(withJSONObject: old))) != nil)
}

@Test func filesWhereTheSessionWorksArentAside() {
    #expect(asideFile("/tmp/a.png", cwd: "/w") && asideFile("/h/.claude/projects/x/memory/a.md", cwd: "/w") && !asideFile("/private/tmp/job/docs/a.md", cwd: "/private/tmp/job") && asideFile("/private/tmp/other.md", cwd: "/private/tmp/job") && !asideFile("/w/a.md", cwd: ""))
}

/// In a partial clone git fetches what's missing as soon as it needs it. Only looking mustn't do that.
@Test func gitDoesntGoOnline() throws {
    guard let git = gitPlaces.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
    let d = NSTemporaryDirectory() + "ephedrine-partial-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: d) }
    try FileManager.default.createDirectory(atPath: d + "/up", withIntermediateDirectories: true)
    @discardableResult func g(_ dir: String, _ a: String...) -> String {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: git); p.arguments = ["-C", d + dir, "-c", "user.name=x", "-c", "user.email=x@x", "-c", "commit.gpgsign=false"] + a; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        try? p.run(); let r = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: r, as: UTF8.self)
    }
    func missing() -> Int { g("/part", "rev-list", "--objects", "--all", "--missing=print").split(separator: "\n").filter { $0.hasPrefix("?") }.count }
    g("/up", "init"); try "one\n".write(toFile: d + "/up/a.txt", atomically: true, encoding: .utf8); g("/up", "add", "."); g("/up", "commit", "-m", "x"); g("/up", "config", "uploadpack.allowFilter", "true"); g("/up", "config", "uploadpack.allowAnySHA1InWant", "true")
    g("", "clone", "--no-checkout", "--filter=blob:none", "file://" + d + "/up", "part"); g("/part", "read-tree", "HEAD"); try "two\n".write(toFile: d + "/part/a.txt", atomically: true, encoding: .utf8)
    try #require(missing() == 1)
    guard case .no(let why) = lookAtGit(d + "/part") else { Issue.record("it had something to compare with"); return }
    #expect(missing() == 1 && why.contains("isn't on this Mac"))
}
