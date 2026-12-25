import Foundation
import JavaScriptCore
import Testing
@testable import EphedrineCore

/// The page's own scripts, run without a page.
private func page() throws -> JSContext {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    // MESSAGES_PAGE: another copy of the scripts, to see the tests fail on a broken one.
    let dir = ProcessInfo.processInfo.environment["MESSAGES_PAGE"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("Resources/Messages")
    let c = try #require(JSContext())
    for f in ["markdown.js", "model.js"] { c.evaluateScript(try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)) }
    #expect(c.exception == nil, "\(c.exception?.toString() ?? "")")
    return c
}
private func call(_ c: JSContext, _ f: String, _ args: Any...) -> Any? {
    let p = f.split(separator: ".").map(String.init), o = c.evaluateScript(p[0])!
    let r = o.invokeMethod(p[1], withArguments: args)
    #expect(c.exception == nil, "\(f): \(c.exception?.toString() ?? "")"); c.exception = nil
    return r?.toObject()
}
private func html(_ c: JSContext, _ md: String) -> String {
    let h = (call(c, "Markdown.parse", md) as? [String: Any])?["html"] as? String ?? "?"
    return h.replacingOccurrences(of: #" data-b="\d+""#, with: "", options: .regularExpression)
}

@Test func markdownBecomesWhatItMeans() throws {
    let c = try page()
    for (md, want) in [
        ("Hi **bold** and *thin*, `a < b`", "<p>Hi <strong>bold</strong> and <em>thin</em>, <code>a &lt; b</code></p>"),
        ("one\ntwo\n\nthree", "<p>one<br>two</p><p>three</p>"),
        ("## Head `x`", "<h2>Head <code>x</code></h2>"),
        ("- a\n- b\n  - c\n\n1. x\n2. y", "<ul><li><p>a</p></li><li><p>b</p><ul><li><p>c</p></li></ul></li></ul><ol><li><p>x</p></li><li><p>y</p></li></ol>"),
        ("3. x\n\n4. y", "<ol start=\"3\"><li><p>x</p></li><li><p>y</p></li></ol>"),
        ("- [ ] todo\n- [x] did", "<ul><li class=\"task\"><span class=\"box\" role=\"img\" aria-label=\"Not done\"></span><p>todo</p></li><li class=\"task\"><span class=\"box on\" role=\"img\" aria-label=\"Done\"></span><p>did</p></li></ul>"),
        ("> quoted\n> more", "<blockquote><p>quoted<br>more</p></blockquote>"),
        ("> [!WARNING]\n> Hot", "<div class=\"callout warning\"><b>Warning</b><p>Hot</p></div>"),
        ("a\n\n---\n\nb", "<p>a</p><hr><p>b</p>"),
        ("snake_case_name and 2 * 3 * 4", "<p>snake_case_name and 2 * 3 * 4</p>"),
        ("snake_case_ too", "<p>snake_case_ too</p>"),
        ("~~old~~ \\*not\\*", "<p><s>old</s> *not*</p>"),
        ("Note[^1]\n\n[^1]: small", "<p>Note<sup>1</sup></p><p class=\"foot\"><sup>1</sup> small</p>"),
        ("| A | B |\n|---|--:|\n| 1 | `x\\|y` |", "<div class=\"table\"><button type=\"button\" data-act=\"copytable\">Copy</button><table><thead><tr><th>A</th><th class=\"right\">B</th></tr></thead><tbody><tr><td>1</td><td class=\"right\"><code>x|y</code></td></tr></tbody></table></div>"),
        ("```swift\nlet a = \"<b>\"\n```", "<div class=\"code\"><div class=\"lang\">swift<button type=\"button\" data-act=\"copycode\">Copy</button></div><pre>let a = &quot;&lt;b&gt;&quot;</pre></div>")
    ] { #expect(html(c, md) == want, "\(md)") }
}

@Test func linksOpenOnlyWhatsSafe() throws {
    let c = try page()
    func a(_ u: String, _ t: String) -> String { "<a href=\"\(u)\" target=\"_blank\" rel=\"noopener noreferrer\">\(t)</a>" }
    #expect(html(c, "[site](https://a.example/x_(y)) end") == "<p>\(a("https://a.example/x_(y)", "site")) end</p>")
    #expect(html(c, "See https://a.example/p?q=1&r=2.") == "<p>See \(a("https://a.example/p?q=1&amp;r=2", "https://a.example/p?q=1&amp;r=2")).</p>")
    #expect(html(c, "(<https://a.example>)") == "<p>(\(a("https://a.example", "https://a.example")))</p>")
    #expect(html(c, "[main.swift](Sources/main.swift:12)") == "<p><span class=\"path\" title=\"Sources/main.swift:12\">main.swift</span></p>")
    // A picture on the web would tell its server that you're reading.
    #expect(!html(c, "![x](https://a.example/t.png)").contains("<img"))
    for bad in ["[x](javascript:alert(1))", "[x](JaVaScRiPt:alert(1))", "[x](data:text/html,hi)", "[x](file:///etc/passwd)", "[x](ephedrine://settings)", "<javascript:alert(1)>", "[x]( javascript:alert(1))", "[x](<java\tscript:alert(1)>)"] {
        #expect(!html(c, bad).contains("href"), "\(bad)")
    }
}

/// Whatever a message holds, only our own tags come out.
@Test func nothingInAMessageBecomesHTML() throws {
    let c = try page()
    let ours = try Regex(#"</?(p|h[1-6]|ul|ol|li|strong|em|s|code|pre|a|span|div|b|br|hr|sup|blockquote|table|thead|tbody|tr|th|td|button)((?: (?:class|title|href|target|rel|start|role|aria-label|type|data-act|data-b|data-run)="[^"<>]*")*)>"#)
    let evil = ["<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "\"><svg onload=alert(1)>", "' onmouseover='alert(1)", "`<b>`", "</pre><script>", "javascript:alert(1)", "x\"onclick=\"alert(1)", "&lt;script&gt;", "\u{0}<iframe>"]
    for e in evil {
        for md in [e, "**\(e)**", "# \(e)", "- \(e)\n  - \(e)", "> \(e)", "[\(e)](https://a.example/\(e))", "[a](https://a.example \"\(e)\")", "![\(e)](\(e))", "[^\(e)]", "```\(e)\n\(e)\n```", "| \(e) | b |\n|---|---|\n| \(e) | \(e) |", "[\(e)](\(e))", "https://a.example/\(e)", "- [x] \(e)"] {
            let left = html(c, md).replacing(ours, with: "")
            #expect(!left.contains("<") && !left.contains(">"), "\(md) -> \(left)")
        }
    }
}

/// The page shows Run on a block and the app runs one: both have to mean the same text.
@Test func thePageAndTheAppSeeTheSameCommands() throws {
    let c = try page()
    for md in ["```bash\na\n```", "```bash\na", "````md\n```bash\nrm x\n```\n````", "````bash\ncat a\n```\ncat b\n````", "1. Run\n   ```sh\n   cd a &&\n     make\n   ```", "~~~ZSH title=x\n  echo `hi`\n~~~",
               "```sh\n \n```", "```Shell{1}\r\nls\r\n```\r\n", "> ```bash\n> x\n> ```", "```bash `x`\ny\n```", "- a\n\n  ```bash\n  one\n  ```\n- b\n  ```zsh\n two\n  ```", "```bash\na\n        ```\nb\n```", "\t```bash\nx\n```", "```console\n$ x\n```\n```bash\ny\n```", "```bash\n\n\na\n\n```", "```  bash\nq\n```",
               "```bash\r\na\r\n\r\nb\r\n```", "```bash\na\r\r\n```", "```\u{301}bash\nx\n```", "```bash\ne\u{301}cho\n```\u{301}\n```", "```bash\nx\n```\u{85}\n```", "```bash\u{A0}x\ny\n```", "```bash\n\u{A0}\n```", "```bash\n\u{FEFF}\n```"] {
        let app = shellBlocks(md)
        #expect(call(c, "Markdown.shell", md) as? [String] == app, "\(md)")
        let p = call(c, "Markdown.parse", md) as? [String: Any]
        #expect(p?["commands"] as? [String] == app, "\(md)")
    }
}

/// What a comment is on, by its number on the page.
@Test func everyPartHasItsPlainText() throws {
    let c = try page()
    let p = call(c, "Markdown.parse", "# A **b**\n\nSee [this](https://a.example) `x`\n\n- one\n- two\n\n| H | I |\n|--|--|\n| 1 | *2* |\n\n```\ncode\n```") as? [String: Any]
    #expect(p?["parts"] as? [String] == ["A b", "See this x", "one", "two", "H | I", "1 | 2", "code"])
    let h = p?["html"] as? String ?? ""
    for n in 0...6 { #expect(h.contains("data-b=\"\(n)\""), "\(n)") }
    #expect(call(c, "Markdown.snippet", "# Done\n\nAll **48** tests pass, and the page is quicker.", 20) as? String == "Done All 48 tests…")
}

/// Long or odd texts don't hold the page up.
@Test func strangeTextsStayQuick() throws {
    let c = try page(), t = Date()
    for s in [String(repeating: "*a ", count: 20_000), String(repeating: "**a", count: 20_000), String(repeating: "[", count: 20_000), String(repeating: "`a``", count: 15_000), String(repeating: "![", count: 20_000),
              String(repeating: "> ", count: 5_000) + "x", String(repeating: "_a_b", count: 20_000), String(repeating: "- a\n", count: 5_000), String(repeating: "[a](", count: 10_000), String(repeating: "~~~", count: 9_001)] { _ = html(c, s) }
    #expect(Date().timeIntervalSince(t) < 20)
}

@Test func timesReadLikeAPersonSaysThem() throws {
    let c = try page()
    func p(_ d: Int, _ h: Int, _ mi: Int, wd: Int, mo: Int = 11, y: Int = 2026) -> [String: Int] { ["y": y, "mo": mo, "d": d, "h": h, "mi": mi, "wd": wd] }
    let now = p(23, 23, 5, wd: 3)
    func when(_ x: [String: Int], _ ampm: Bool = true) -> String? { call(c, "Model.when", x, now, ampm) as? String }
    #expect(when(p(23, 0, 4, wd: 3)) == "12:04 AM" && when(p(23, 14, 30, wd: 3), false) == "14:30" && when(p(22, 12, 0, wd: 2)) == "Yesterday 12:00 PM")
    // By the date, not by 24 hours.
    #expect(call(c, "Model.when", p(22, 23, 0, wd: 2), p(23, 1, 0, wd: 3), true) as? String == "Yesterday 11:00 PM")
    #expect(when(p(24, 8, 0, wd: 4)) == "Tomorrow 8:00 AM" && when(p(19, 9, 0, wd: 6)) == "Sat 9:00 AM" && when(p(16, 9, 0, wd: 3)) == "Dec 16 9:00 AM" && when(p(2, 9, 0, wd: 5, mo: 0, y: 2025)) == "Jan 2, 2025 9:00 AM")
}

@Test func laterTakesAnyTime() throws {
    let c = try page()
    let cal = Calendar.current, now = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14, minute: 30)))   // a Wednesday
    func at(_ s: String) -> String? {
        guard let t = call(c, "Model.laterTime", s, now.timeIntervalSince1970) as? Double else { return nil }
        let x = cal.dateComponents([.day, .hour, .minute], from: Date(timeIntervalSince1970: t)); return "\(x.day!) \(x.hour!):\(x.minute!)"
    }
    for (s, want) in [("45m", "23 15:15"), ("2 hours", "23 16:30"), ("1.5h", "23 16:0"), ("3 days", "26 14:30"), ("16:05", "23 16:5"), ("8am", "24 8:0"), ("8 pm", "23 20:0"), ("tomorrow", "24 8:0"), ("tomorrow at 9:15", "24 9:15"),
                      ("fri", "25 8:0"), ("Monday 10:00", "28 10:0"), ("wednesday 9:00", "30 9:0"), ("wed 18:00", "23 18:0"), ("in 2h", "23 16:30")] { #expect(at(s) == want, "\(s)") }
    for bad in ["", "soon", "0m", "25:00", "13pm", "12", "9:75", "-2h", "today 9:00", "400 days", "2h ago"] { #expect(at(bad) == nil, "\(bad)") }
    let choices = (call(c, "Model.laterChoices", now.timeIntervalSince1970) as? [[Any]])?.map { "\($0[0])" }
    #expect(choices == ["In 3 hours", "Tomorrow morning", "In 3 days", "Monday"])
}

@Test func commandsInARowFoldIntoOneLine() throws {
    let c = try page()
    let rows = [("a", "note"), ("r1", "ran"), ("r2", "ran"), ("r3", "ran"), ("b", "answer"), ("r4", "ran")].map { ["id": $0.0, "kind": $0.1] }
    let groups = call(c, "Model.fold", rows) as? [[String: Any]]
    #expect(groups?.map { "\($0["key"]!)" + (($0["steps"] as? [Any]).map { " x\($0.count)" } ?? "") } == ["a", "steps-r1 x3", "b", "steps-r4 x1"])
    // Of one session only.
    let two: [[String: Any]] = [["id": "a", "kind": "ran", "session": "1"], ["id": "b", "kind": "ran", "session": "1"], ["id": "c", "kind": "ran", "session": "2"]]
    #expect((call(c, "Model.fold", two) as? [[String: Any]])?.map { $0["key"] as? String } == ["steps-a", "steps-c"])
}

@Test func agoAndNamesOfSteps() throws {
    let c = try page()
    #expect([5, 60, 3599, 3600, 86399, 86400, 260000].map { call(c, "Model.ago", $0) as? String } == ["Just now", "1 min ago", "59 min ago", "1 hour ago", "23 hours ago", "1 day ago", "3 days ago"])
    #expect(call(c, "Model.stepName", ["text": "Test", "code": "npm test"]) as? String == "Test" && call(c, "Model.stepName", ["text": "", "code": "\n  \nls -l\ncd"]) as? String == "ls -l" && call(c, "Model.stepName", [String: String]()) as? String == "A command")
    #expect(call(c, "Model.terms", "Fix “Two Words” now") as? [String] == ["fix", "two words", "now"] && call(c, "Model.terms", "  ") as? [String] == [])
}

@Test func theNumbersAreInWords() throws {
    let c = try page()
    #expect(call(c, "Model.filesLine", [["added": 3, "removed": 1], ["added": 1, "removed": 0]]) as? String == "2 files changed, 4 lines added and 1 removed.")
    #expect(call(c, "Model.filesLine", [["added": 1, "removed": 0]]) as? String == "1 file changed, 1 line added and 0 removed.")
    #expect(call(c, "Model.undoWords", 1, "done") as? String == "Message marked as read" && call(c, "Model.undoWords", 3, "later") as? String == "3 messages put off")
}

/// One click for what you're asked to answer with. Anything else would put words in your mouth.
@Test func oneClickSaysOnlyWhatWasAskedFor() throws {
    let c = try page()
    func of(_ t: String) -> [String] { call(c, "Model.expected", t) as? [String] ?? ["?"] }
    #expect(of("Run it, then say \"go on\".") == ["go on"] && of("Reply **“yes, do it”** or “later”") == ["yes, do it"] && of("Tell me \"a\" or say \"b\", or answer with \"a\"") == ["a", "b"])
    #expect(of("All done.\n\nWant me to commit it?") == ["Yes"] && of("Should I go on?") == ["Yes"] && of("Do you want me to push?") == ["Yes"])
    #expect(of("Reply \"push\" when ready.\n\nShall I do the rest?") == ["Yes", "push"])
    // Two ways to answer, an open question, a question further up, an order, quotes and code.
    for t in ["Want me to push or wait?", "Which one do you want?", "Want me to go on?\n\nIt's done.", "Want me to know?\nNo.", "He said it's \"done\".", "Say \"/clear\"", "Reply \"! rm x\"", "> say \"no\"", "```\nsay \"no\"\n```", "", "Say \"\(String(repeating: "x", count: 41))\""] { #expect(of(t) == [], "\(t)") }
    #expect(of((1...6).map { "say \"\($0)\"" }.joined(separator: ". ")).count == 4)
}

@Test func aChangeIsRowsWithNumbers() throws {
    let c = try page()
    func rows(_ old: Int, _ new: Int, _ lines: [String], side: Bool = false) -> String {
        c.evaluateScript("""
        (function (k, side) {
          const one = (r) => r ? r.t + (r.o || '') + '/' + (r.n || '') + ' ' + (r.mark ? r.text.slice(0, r.mark[0]) + '[' + r.text.slice(...r.mark) + ']' + r.text.slice(r.mark[1]) : r.text) : '-';
          const all = Model.diffRows(k); return side ? Model.sideRows(all).map((p) => p.map(one).join(' | ')).join('\\n') : all.map(one).join('\\n');
        })
        """)!.call(withArguments: [["old": old, "new": new, "lines": lines], side])!.toString()
    }
    #expect(rows(3, 4, [" a", "-let x = 1", "+let x = 2", "\\ No newline at end of file", "", "+b\r"]) == "3/4 a\nm4/ let x = [1]\np/5 let x = [2]\n5/6 \np/7 b")
    // Whole words, and nothing when hardly anything is the same or not as many lines came as went.
    #expect(rows(1, 1, ["-find(words)", "+find(words, 5)"]) == "m1/ find(words[])\np/1 find(words[, 5])" && rows(1, 1, ["-name = colour;", "+name = color;"]) == "m1/ name = [colour];\np/1 name = [color];")
    #expect(rows(1, 1, ["-abc def", "+xyz qqq"]) == "m1/ abc def\np/1 xyz qqq" && rows(1, 1, ["-let a", "+let b", "+let c"]) == "m1/ let a\np/1 let b\np/2 let c")
    #expect(rows(1, 1, ["-say 👍🏻 now", "+say 👍🏽 now"]).contains("[👍🏻]") && rows(0, 0, ["+a"]) == "p/1 a")
    #expect(rows(1, 1, [" a", "-b", "-c", "+d", " e", "+f"], side: true) == "1/1 a | 1/1 a\nm2/ b | p/2 d\nm3/ c | -\n4/3 e | 4/3 e\n- | p/4 f")
    #expect(rows(1, 1, ["+a", "-b"], side: true) == "- | p/1 a\nm1/ b | -")
}
