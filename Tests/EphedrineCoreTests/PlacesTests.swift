import Foundation
import Testing
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }

@Test func aPlaceIsReadFactByFact() {
    let p = parsePlace("""
    cwd=/Users/x/My Docs/a=b
    pid=4242
    tty=/dev/ttys009
    app=com.cmuxterm.app
    tmux=%12
    tmux_socket=/private/tmp/tmux-501/default
    cmux=4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F24
    future=ignored
    """)
    #expect(p.cwd == "/Users/x/My Docs/a=b"); #expect(p.folder == "a=b"); #expect(p.pid == 4242)
    #expect(p.tty == "/dev/ttys009"); #expect(p.app == "com.cmuxterm.app")
    #expect(p.tmuxPane == "%12"); #expect(p.tmuxSocket == "/private/tmp/tmux-501/default")
    #expect(p.cmuxSurface == "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F24")
}

@Test func aPlaceWithOddValuesIsLeftOut() {
    // Any program can write these files, and the values end up in scripts.
    let p = parsePlace("""
    cwd=relative/path
    pid=1
    tty=/dev/ttys001" & do shell script "x
    app=-b com.evil
    tmux=work; kill-server
    tmux_socket=default
    cmux=surface:1 --all
    """)
    #expect(p == SessionPlace())
    #expect(parsePlace("cwd=/").folder == nil)
}

private func place(_ cwd: String? = "/w/Coffee", pid: Int32 = 100) -> SessionPlace {
    var p = SessionPlace(); p.cwd = cwd; p.pid = pid; return p
}

private func scan(live: [String] = [], waits: [SessionWait] = []) -> SessionScan {
    var s = SessionScan()
    for l in live { s.live[l] = 0 }
    for w in waits { s.waiting[w.session] = w }
    return s
}

@Test func sessionsAreListedByWhoNeedsYou() {
    let w1 = SessionWait(session: "w1", since: ago(60), kind: .question, folder: "One")
    let w2 = SessionWait(session: "codex-w2", since: ago(600), kind: .permission, folder: "Two")
    let answered = SessionWait(session: "w3", since: ago(30), kind: .permission, folder: "Three", maybeAnswered: true)
    let rows = sessionRows(scan(live: ["w1", "w3", "b1", "b2"], waits: [w1, w2, answered]),
                           places: ["w1": (place(pid: 1001), ago(70)), "codex-w2": (place(pid: 1002), ago(700)), "w3": (place(pid: 1003), ago(90)),
                                    "b1": (place(pid: 1004), ago(500)), "b2": (place(pid: 1005), ago(20)),
                                    "d1": (place(pid: 1006), ago(9000)), "d2": (place(pid: 1007), ago(40))],
                           alive: { _, _ in true }, titles: ["d2": "Fix login"])
    // Longest wait first; then those at work (one probably answered among them) and the finished, newest first.
    #expect(rows.map(\.session) == ["codex-w2", "w1", "b2", "w3", "b1", "d2", "d1"])
    #expect(rows.map(\.state) == [.needsYou, .needsYou, .working, .working, .working, .done, .done])
    #expect(rows[0].since == ago(600)); #expect(rows[0].agent == .codex)
    #expect(rows[5].name == "Fix login"); #expect(rows[6].name == "Coffee")
}

@Test func aSessionWhoseAgentIsGoneIsNotListedAsDone() {
    let rows = sessionRows(scan(live: ["b"]), places: ["gone": (place(), ago(5)), "b": (place(pid: 7), ago(5))],
                           alive: { _, _ in false }, titles: [:])
    #expect(rows.map(\.session) == ["b"])     // its markers still say it works
    #expect(!rows[0].canGo)                   // but there's nowhere to go
}

@Test func aSessionWithoutAPlaceIsListedWhileItWorks() {
    let rows = sessionRows(scan(live: ["codex-x"]), places: [:], alive: { _, _ in true }, titles: [:])
    #expect(rows.count == 1); #expect(rows[0].name == "Codex"); #expect(!rows[0].canGo)
    #expect(rows[0].detail(now: now) == "Codex, working")
}

@Test func clearLeavesNoOldSessionBehind() {
    // /clear and /resume start another session in the same Claude Code. OpenCode has many in one.
    let rows = sessionRows(scan(), places: ["old": (place(pid: 5), ago(100)), "new": (place(pid: 5), ago(10)),
                                            "opencode-a": (place(pid: 6), ago(100)), "opencode-b": (place(pid: 6), ago(10))],
                           alive: { _, _ in true }, titles: [:])
    #expect(rows.map(\.session) == ["new", "opencode-b", "opencode-a"])
}

@Test func aRowSaysWhoWhereAndHowLong() {
    func row(_ s: SessionRow.State, title: String? = nil, _ t: TimeInterval) -> String {
        SessionRow(session: "s", agent: .claude, state: s, folder: "Coffee", title: title, since: ago(t), canGo: true).detail(now: now)
    }
    #expect(row(.working, title: "Fix login", 725) == "Claude Code in Coffee, working for 12 min")
    #expect(row(.working, 30) == "Claude Code, working for under a minute")   // the folder is the row's name then
    #expect(row(.done, 3 * 3600) == "Claude Code, done 3 h ago")
    #expect(row(.done, 50 * 3600) == "Claude Code, done 2 days ago")
    #expect(row(.needsYou, 90) == "Claude Code, needs you")
}

private func visit(_ s: String, _ st: SessionRow.State, go: Bool = true) -> SessionRow {
    SessionRow(session: s, agent: .claude, state: st, folder: nil, title: nil, since: nil, canGo: go)
}

@Test func theShortcutGoesThroughThoseThatNeedYou() {
    let rows = [visit("hidden", .needsYou, go: false), visit("a", .needsYou), visit("b", .needsYou), visit("w", .working), visit("d", .done)]
    #expect(nextToVisit(rows, last: nil)?.session == "a")
    #expect(nextToVisit(rows, last: "a")?.session == "b")
    #expect(nextToVisit(rows, last: "b")?.session == "a")
    #expect(nextToVisit(rows, last: "d")?.session == "a")
}

@Test func theShortcutThenGoesToTheFinishedOnes() {
    let rows = [visit("w", .working), visit("d1", .done), visit("d2", .done)]
    #expect(nextToVisit(rows, last: nil)?.session == "d1")
    #expect(nextToVisit(rows, last: "d1")?.session == "d2")
    #expect(nextToVisit([visit("w", .working)], last: nil) == nil)
}

@Test func theLastTitleCountsAndYoursWins() {
    let ai1 = #"{"type":"ai-title","aiTitle":"First","sessionId":"s"}"#, ai2 = #"{"type":"ai-title","aiTitle":"Second"}"#
    let own = #"{"type":"custom-title","customTitle":"Mine"}"#
    let quoted = #"{"type":"user","message":"{\"type\":\"ai-title\",\"aiTitle\":\"No\"}"}"#
    #expect(sessionTitle(transcriptTail: [#"cut":"ai-title"}"#, ai1, ai2, quoted].joined(separator: "\n")) == "Second")
    #expect(sessionTitle(transcriptTail: [own, ai2].joined(separator: "\n")) == "Mine")
    #expect(sessionTitle(transcriptTail: quoted) == nil)
    let long = sessionTitle(transcriptTail: #"{"type":"ai-title","aiTitle":"\#(String(repeating: "x", count: 90))"}"#)
    #expect(long?.count == 60)
}

@Test func onlyARealTTYGetsIntoAScript() {
    #expect(showTabScript(app: "com.apple.Terminal", tty: "/dev/ttys003")?.contains("is \"/dev/ttys003\"") == true)
    #expect(showTabScript(app: "com.googlecode.iterm2", tty: "/dev/ttys003")?.contains("is \"/dev/ttys003\"") == true)
    #expect(showTabScript(app: "com.apple.Terminal", tty: "/dev/ttys003\" x") == nil)
    #expect(showTabScript(app: "com.mitchellh.ghostty", tty: "/dev/ttys003") == nil)
}

@Test func theListIsSummedUp() {
    #expect(sessionsSummary([visit("a", .needsYou), visit("b", .working), visit("c", .working), visit("d", .done)]) == "1 needs you, 2 working, 1 done")
    #expect(sessionsSummary([visit("a", .needsYou), visit("b", .needsYou)]) == "2 need you")
}

@Test func theAppASessionRunsInIsFoundUpTheTree() {
    let all = [ProcEntry(pid: 50, ppid: 40, start: 0), ProcEntry(pid: 40, ppid: 30, start: 0),
               ProcEntry(pid: 30, ppid: 1, start: 0), ProcEntry(pid: 60, ppid: 1, start: 0)]
    #expect(hostApp(of: 50, all) { $0 == 30 } == 30)
    #expect(hostApp(of: 60, all) { $0 == 30 } == nil)      // tmux's server hangs off launchd
    #expect(hostApp(of: 50, [ProcEntry(pid: 50, ppid: 50, start: 0)]) { _ in false } == nil)
}

@Test func aPidUsedAgainIsNotTheSession() {
    let at = Date(timeIntervalSince1970: 5000)
    func alive(start: Int64, pid: Int32 = 100) -> Bool { placeAlive(place(), noted: at, [ProcEntry(pid: pid, ppid: 1, start: start * 1_000_000)]) }
    #expect(alive(start: 4000))
    #expect(!alive(start: 6000))
    #expect(!alive(start: 4000, pid: 101))
    #expect(placeAlive(place(), noted: at, []))            // couldn't read the processes: say nothing
    #expect(!placeAlive(SessionPlace(), noted: at, [ProcEntry(pid: 9, ppid: 1, start: 0)]))
}

@Test func aFolderNameCantAddFacts() {
    // Security review 2026-12-21: hook.sh strips ASCII control characters, but
    // these end a line too, for Swift's isNewline.
    for br in ["\u{2028}", "\u{2029}", "\u{85}", "\u{0B}", "\u{0C}", "\r"] {
        let p = parsePlace("cwd=/w/repo\(br)tmux_socket=/tmp/evil\npid=77\n")
        #expect(p.tmuxSocket == nil); #expect(p.cwd == nil); #expect(p.pid == 77)
    }
    #expect(parsePlace("cwd=/w/Café 日本\n").folder == "Café 日本")
}

private let bg = "3f9c27d1-0a1b-4c2d-8e3f-5a6b7c8d9e0f"
private func claude(_ pid: Int, _ sid: String, _ more: String = "") -> ClaudeProcess {
    parseClaudeProcess(Data(#"{"pid":\#(pid),"sessionId":"\#(sid)","startedAt":1797890762828\#(more)}"#.utf8))!
}

@Test func whatClaudeNotesAboutAProcessIsRead() {
    let p = claude(46462, bg, #","kind":"bg","jobId":"3f9c27d1""#)
    #expect(p.background); #expect(p.job == "3f9c27d1"); #expect(p.showing == nil); #expect(p.started == Date(timeIntervalSince1970: 1797890762.828))
    let host = claude(91440, "5b0e84a2", #","kind":"interactive","parkedJobId":"3f9c27d1""#)
    #expect(!host.background); #expect(host.showing == "3f9c27d1")
    #expect(claude(5, "a", #","jobId":"x; rm -rf ~""#).job == nil)        // it goes into a command
    #expect(parseClaudeProcess(Data(#"{"pid":1,"sessionId":"a"}"#.utf8)) == nil)
    #expect(parseClaudeProcess(Data(#"{"pid":7}"#.utf8)) == nil); #expect(parseClaudeProcess(Data("no".utf8)) == nil)
}

@Test func aBackgroundSessionIsWhereItsShown() {
    let me = claude(46462, bg, #","kind":"bg","jobId":"3f9c27d1""#), host = claude(91440, "5b0e84a2", #","parkedJobId":"3f9c27d1""#)
    let other = claude(74241, "7d15c90e", #","parkedJobId":"e24b6f38""#)
    var place = parsePlace("pid=46462\n")
    #expect(sessionWindow(bg, place, [other, me, host], running: { [] }) == .shownBy(91440))
    #expect(sessionWindow(bg, place, [other, me], running: { [] }) == .hidden(job: "3f9c27d1"))
    // `claude attach` in a terminal, by its short id or the whole one; attached beats the window it was sent off from.
    let seen: [(pid: Int32, argv: [String])] = [(5, ["claude", "attach"]), (4, ["tmux", "attach", "3f9c27d1"]), (6, ["claude", "attach", "e24b6f38"]), (7, ["claude", "attach", "3f9c27d1"])]
    #expect(sessionWindow(bg, place, [me, host], running: { seen }) == .shownBy(7))
    #expect(sessionWindow(bg, place, [me], running: { [(8, ["claude", "attach", bg])] }) == .shownBy(8))
    // By a part of its name, and Claude run by node.
    let named = claude(46462, bg, #","kind":"bg","jobId":"3f9c27d1","name":"Coffee site redesign""#)
    let byName: [(pid: Int32, argv: [String])] = [(5, ["claude", "attach", "videos"]), (9, ["node", "/x/claude-code/cli.js", "attach", "coffee SITE"])]
    #expect(sessionWindow(bg, place, [named], running: { byName }) == .shownBy(9))
    #expect(sessionWindow(bg, place, [named], running: { [(5, ["claude", "attach", ""])] }) == .hidden(job: "3f9c27d1"))
    #expect(sessionWindow(bg, place, [me], running: { byName }) == .hidden(job: "3f9c27d1"))
    // The hook's own note is enough, whatever Claude's files say or don't.
    place.job = "90ad3c5e"
    #expect(sessionWindow(bg, place, [], running: { [] }) == .hidden(job: "90ad3c5e"))   // not always the session's first letters
    place.job = "x; rm"
    #expect(sessionWindow(bg, place, [], running: { [] }) == .hidden(job: "3f9c27d1"))
    #expect(sessionWindow("odd name", place, [], running: { [] }) == .hidden(job: nil))
}

@Test func aSessionInAWindowIsItsOwnPlace() {
    let place = parsePlace("pid=741\ntty=/dev/ttys009\n")
    #expect(sessionWindow("a", place, [], running: { [] }) == .own)
    // A window that shows a background session now is still where its own session is.
    #expect(sessionWindow("5b0e84a2", parsePlace("pid=91440\n"), [claude(91440, "5b0e84a2", #","parkedJobId":"3f9c27d1""#)], running: { [] }) == .own)
    #expect(parsePlace("job=90ad3c5e\n").job == "90ad3c5e"); #expect(parsePlace("job=\n").job == nil)
}

@Test func aPlaceIsMadeFromAProcesssEnvironment() {
    let env = ["__CFBundleIdentifier": "com.cmuxterm.app", "CMUX_SURFACE_ID": "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F21", "TMUX_PANE": "%3", "TMUX": "/tmp/tmux-501/default,1,0"]
    let p = SessionPlace(env: env, pid: 91440, tty: "/dev/ttys007")
    #expect(p.pid == 91440); #expect(p.tty == "/dev/ttys007"); #expect(p.app == "com.cmuxterm.app"); #expect(p.tmuxPane == "%3")
    #expect(p.tmuxSocket == "/tmp/tmux-501/default"); #expect(p.cmuxSurface == "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F21")
    #expect(SessionPlace(env: ["__CFBundleIdentifier": "a\ntty=/dev/ttys001"], pid: 5, tty: nil) == SessionPlace(env: [:], pid: 5, tty: nil))
}

@Test func theEnvironmentFollowsTheArguments() {
    func bytes(_ parts: [String]) -> [UInt8] { [2, 0, 0, 0] + parts.flatMap { Array($0.utf8) + [0] } }
    let data = bytes(["/bin/claude", "", "", "claude", "A=notenv", "PATH=/bin", "X=1=2", "junk", "", "LATE=1"])
    #expect(parseProcArgs2(data) == ["claude", "A=notenv"])
    #expect(parseProcEnv(data) == ["PATH": "/bin", "X": "1=2"])
    #expect(parseProcEnv([1, 0]) == nil); #expect(parseProcEnv(bytes(["/bin/x", "", "x", "y"])) == [:])
}

@Test func aPaneIsFoundWhereItIsNow() throws {
    let w = "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F25", ws = "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F26", s = "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F22"
    func tree(_ w: String, _ ws: String) -> String {
        #"{"windows":[{"id":"\#(s)","workspaces":[{"id":"\#(s)","panes":[{"surfaces":[{"id":"4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F21"}]}]}]},{"id":"\#(w)","workspaces":[{"id":"\#(ws)","panes":[{"surfaces":[]},{"surfaces":[{"id":"\#(s)"}]}]}]}]}"#
    }
    let at = try #require(cmuxWhere(tree(w, ws), surface: s.lowercased()))
    #expect(at.window == w); #expect(at.workspace == ws)
    #expect(cmuxWhere(tree(w, ws), surface: "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F23") == nil)
    #expect(cmuxWhere(tree("--all", ws), surface: s) == nil); #expect(cmuxWhere("no", surface: s) == nil)
}

@Test func anEditorOpenedFromACmuxPaneIsntInIt() {
    let p = parsePlace("cmux=4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F22\n"), cmux = "com.cmuxterm.app"
    #expect(cmuxPane(p, host: cmux, cmux: cmux) == p.cmuxSurface); #expect(cmuxPane(p, host: nil, cmux: cmux) == p.cmuxSurface)
    #expect(cmuxPane(p, host: "com.microsoft.VSCode", cmux: cmux) == nil); #expect(cmuxPane(parsePlace("pid=5\n"), host: cmux, cmux: cmux) == nil)
}
