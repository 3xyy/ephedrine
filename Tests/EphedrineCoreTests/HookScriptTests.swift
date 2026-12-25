import Testing
@testable import EphedrineCore
import Foundation

// Runs scripts/hook.sh as Claude Code would: event JSON on stdin, HOME pointed
// at a scratch folder, then looks at the session markers it leaves.

private let hookScript = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("scripts/hook.sh").path

private func scratchHome() -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hook-\(UUID().uuidString)").path
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}

private func hook(_ home: String, _ args: [String], _ json: String, plutil: String? = nil, env: [String: String] = [:]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = [hookScript] + args
    p.environment = ["HOME": home, "PATH": "/usr/bin:/bin"].merging(plutil.map { ["EPHEDRINE_PLUTIL": $0] } ?? [:]) { a, _ in a }.merging(env) { a, _ in a }
    let input = Pipe()
    p.standardInput = input
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return }
    input.fileHandleForWriting.write(Data(json.utf8))
    try? input.fileHandleForWriting.close()
    p.waitUntilExit()
}

private func markers(_ home: String) -> Set<String> {
    Set((try? FileManager.default.contentsOfDirectory(atPath: home + "/.claude/ephedrine/sessions")) ?? [])
}

@Test func theMainTurnEndingLeavesARunningBackgroundAgentMarked() {
    // 2026-10-20 13:42: the main turn's Stop cleared every marker, a background
    // agent was still generating, and Ephedrine slept the Mac with the lid shut.
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"SubagentStart","agent_id":"a1","agent_type":"general-purpose"}"#)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_use_id":"t1"}"#)
    #expect(markers(home) == ["s1~agent-a1", "s1~t1"])
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Stop"}"#)
    #expect(markers(home) == ["s1~agent-a1"])
    // The agent finishes: the session stays busy a short lease, as after a tool call.
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"SubagentStop","agent_id":"a1"}"#)
    #expect(markers(home) == ["s1"])
}

@Test func endingTheSessionClearsItsAgentsToo() {
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"SubagentStart","agent_id":"a1"}"#)
    hook(home, ["busy", "7200"], #"{"session_id":"s2","hook_event_name":"SubagentStart","agent_id":"a2"}"#)
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
    #expect(markers(home) == ["s2~agent-a2"])
}

// Codex 0.179 has the same hooks and fields; its markers carry "codex-" so
// the app can say whose session is working.
@Test func anotherAgentsMarkersCarryItsName() {
    let home = scratchHome()
    hook(home, ["busy", "300", "codex"], #"{"session_id":"019b","hook_event_name":"UserPromptSubmit","turn_id":"1"}"#)
    hook(home, ["busy", "7200", "codex"], #"{"session_id":"019b","hook_event_name":"PreToolUse","tool_use_id":"call_1"}"#)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#)
    #expect(markers(home) == ["codex-019b", "codex-019b~call_1", "s1"])
    #expect(expiry(home, "codex-019b~call_1") - Date().timeIntervalSince1970 > 7000)
    hook(home, ["idle", "codex"], #"{"session_id":"019b","hook_event_name":"Stop"}"#)
    #expect(markers(home) == ["s1"])   // Claude's session with the same name scheme is untouched
}

// Esc in Codex fires Interrupt: the turn is over, its agents with it.
@Test func codexInterruptClearsEverything() {
    let home = scratchHome()
    hook(home, ["busy", "1800", "codex"], #"{"session_id":"019b","hook_event_name":"SubagentStart","agent_id":"a1"}"#)
    hook(home, ["busy", "7200", "codex"], #"{"session_id":"019b","hook_event_name":"PreToolUse","tool_use_id":"call_1"}"#)
    #expect(markers(home) == ["codex-019b~agent-a1", "codex-019b~call_1"])
    hook(home, ["idle", "codex"], #"{"session_id":"019b","hook_event_name":"Interrupt","turn_id":"1"}"#)
    #expect(markers(home) == ["codex-019b~stopped"])   // only the note that it was stopped, not finished
}

private func expiry(_ home: String, _ marker: String) -> Double {
    let text = (try? String(contentsOfFile: home + "/.claude/ephedrine/sessions/" + marker, encoding: .utf8)) ?? ""
    return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
}

@Test func anAgentMarkerHoldsAHalfHourLeaseThatItsWorkRenews() {
    // Review 2026-10-22: Esc fires no SubagentStop, so an agent's marker must
    // run out on its own. 30 minutes, renewed by each of the agent's tool calls.
    let home = scratchHome()
    let before = Date().timeIntervalSince1970
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"SubagentStart","agent_id":"a1"}"#)
    let e = expiry(home, "s1~agent-a1")
    #expect(e >= before + 1800 - 1 && e <= before + 1800 + 5)
    try? "1".write(toFile: home + "/.claude/ephedrine/sessions/s1~agent-a1", atomically: true, encoding: .utf8)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_use_id":"t9","agent_id":"a1"}"#)
    #expect(expiry(home, "s1~agent-a1") >= before + 1800 - 1)
    #expect(markers(home).contains("s1~sub-a1.t9"))
}

@Test func aMissingFieldIsEmptyWherePlutilPrintsItsErrorOnStdout() throws {
    // CI on macOS 15, 2026-10-22: plutil printed "Could not extract value" to
    // stdout, so every event without an agent_id made a marker
    // "s1~agent-stdinCouldnotextractvalue…" that kept the session busy.
    let home = scratchHome()
    let fake = home + "/plutil"
    try "#!/bin/sh\n/usr/bin/plutil \"$@\" 2>&1\n".write(toFile: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#, plutil: fake)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_use_id":"t1"}"#, plutil: fake)
    #expect(markers(home) == ["s1", "s1~t1"])
}

private func contents(_ home: String, _ marker: String) -> String {
    ((try? String(contentsOfFile: home + "/.claude/ephedrine/sessions/" + marker, encoding: .utf8)) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

// The events below are the ones a real Claude Code 2.1.354 session fired on
// 2026-12-21 (a scripted terminal: a question, an approved command, Esc twice).
@Test func aQuestionIsMarkedAsWaitingUntilItsAnswer() {
    let home = scratchHome()
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_use_id":"t1"}"#)
    #expect(markers(home) == ["s1", "s1~ask-t1"])
    hook(home, ["wait"], #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission","cwd":"/Users/x/My Docs/Coffee"}"#)
    let words = contents(home, "s1~wait").split(separator: " ", maxSplits: 2)
    #expect(words.count == 3 && words[1] == "question" && words[2] == "Coffee")
    #expect(abs((Double(words.first ?? "0") ?? 0) - Date().timeIntervalSince1970) < 5)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"AskUserQuestion","tool_use_id":"t1"}"#)
    #expect(markers(home) == ["s1"])
}

@Test func aPermissionPromptIsMarkedAsOne() {
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1"}"#)
    hook(home, ["wait"], #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","cwd":"/"}"#)
    #expect(contents(home, "s1~wait").hasSuffix(" permission"))   // no folder to name at the root
    // A subagent at work clears a permission (it may have been its own), not the main turn's question.
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_use_id":"t2","agent_id":"a1"}"#)
    #expect(!markers(home).contains("s1~wait"))
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"ExitPlanMode","tool_use_id":"t3"}"#)
    hook(home, ["wait"], #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","cwd":"/x/app"}"#)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_use_id":"t4","agent_id":"a1"}"#)
    #expect(contents(home, "s1~wait").hasSuffix(" question app"))
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Stop"}"#)
    #expect(markers(home) == ["s1~agent-a1"])
}

@Test func onlyNoticesThatNeedAnAnswerMark() {
    let home = scratchHome()
    for type in ["idle_prompt", "auth_success", "agent_completed", "quota_auto_resume_fired", ""] {
        hook(home, ["wait"], #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"\#(type)"}"#)
        #expect(markers(home).isEmpty, "\(type)")
    }
    hook(home, ["wait"], #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"quota_auto_resume_stale","cwd":"/x/app"}"#)
    #expect(contents(home, "s1~wait").hasSuffix(" limit app"))
    // Codex asks at once; it counts as waiting six seconds later.
    hook(home, ["wait", "codex"], #"{"session_id":"019b","hook_event_name":"PermissionRequest","tool_name":"shell","cwd":"/x/app"}"#)
    #expect(expiryWord(home, "codex-019b~wait") - Date().timeIntervalSince1970 > 3)
}

private func expiryWord(_ home: String, _ marker: String) -> Double {
    Double(contents(home, marker).split(separator: " ").first ?? "") ?? 0
}

// Esc: Claude Code 2.1.335 and later say so. The main turn is over; a
// background agent may go on, so its half-hour marker stays.
@Test func escEndsTheTurnAndSaysItWasStopped() {
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1"}"#)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t2","agent_id":"a1"}"#)
    #expect(markers(home) == ["s1~t1", "s1~sub-a1.t2", "s1~agent-a1"])
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Interrupt","source":"user","reason":"stop"}"#)
    #expect(markers(home) == ["s1~stopped", "s1~agent-a1"])
    #expect(abs(expiryWord(home, "s1~stopped") - Date().timeIntervalSince1970) < 5)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#)   // the next prompt
    #expect(markers(home) == ["s1", "s1~agent-a1"])
}

@Test func aFailedToolCallLeavesNoMarker() {
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1"}"#)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_use_id":"t1"}"#)
    #expect(markers(home) == ["s1"])
}

// Review 2026-12-21: Stop took a background agent's running tool call with it,
// leaving only the agent's own half hour, so a longer silent build looked done.
@Test func aBackgroundAgentsBuildOutlivesTheMainTurn() {
    let home = scratchHome()
    hook(home, ["busy", "1800"], #"{"session_id":"s1","hook_event_name":"SubagentStart","agent_id":"a1"}"#)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1","agent_id":"a1"}"#)
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Stop"}"#)
    #expect(markers(home) == ["s1~agent-a1", "s1~sub-a1.t1"])
    #expect(expiry(home, "s1~sub-a1.t1") - Date().timeIntervalSince1970 > 7000)
    // The agent's end takes along whatever call of its never reported back.
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"SubagentStop","agent_id":"a1"}"#)
    #expect(markers(home) == ["s1"])
}

// 2026-12-21, Claude Code 2.1.354: a subagent ends with a SubagentHandback call,
// and the hooks run in this order. The last one left it "working" for 30 minutes.
@Test func anAgentThatHandedItsReportOverIsDone() {
    let home = scratchHome()
    func agent(_ lease: String, _ event: String, _ more: String = "", plutil: String? = nil) {
        hook(home, ["busy", lease], #"{"session_id":"s1","agent_id":"a1","hook_event_name":"\#(event)"\#(more)}"#, plutil: plutil)
    }
    let handback = #","tool_name":"SubagentHandback","tool_input":{"report":"ok"},"tool_use_id":"t2""#
    for plutil in [nil, "/usr/bin/false"] {   // false: a report plutil can't read
        agent("1800", "SubagentStart")
        agent("7200", "PreToolUse", handback, plutil: plutil)
        #expect(markers(home) == ["s1~agent-a1"])   // still at it until it stops
        agent("300", "SubagentStop")
        agent("300", "PostToolUse", handback, plutil: plutil)
        #expect(markers(home) == ["s1"])
        #expect(expiry(home, "s1") - Date().timeIntervalSince1970 <= 300)
        hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
    }
}

// 2026-12-24, Claude Code 2.1.358: about half a second after Stop a helper of its own ends too. It has no type
// and never started, and it made every finished chat count as working for 5 more minutes.
@Test func claudeCodesOwnHelperDoesntReviveAFinishedTurn() {
    let home = scratchHome()
    func helper() { hook(home, ["busy", "300"], #"{"session_id":"s1","agent_id":"h1","agent_type":"","hook_event_name":"SubagentStop"}"#) }
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#)
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Stop"}"#)
    helper()
    #expect(markers(home).isEmpty)
    // While a real one is still at it, and while something is asked, it changes nothing either.
    hook(home, ["busy", "1800"], #"{"session_id":"s1","hook_event_name":"SubagentStart","agent_id":"a1","agent_type":"Explore"}"#)
    hook(home, ["wait"], #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt"}"#)
    helper()
    #expect(markers(home) == ["s1~agent-a1", "s1~wait"])
    // One whose start was so long ago that its marker is gone still counts: Claude goes on with its report.
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
    hook(home, ["busy", "300"], #"{"session_id":"s1","agent_id":"a2","agent_type":"Explore","hook_event_name":"SubagentStop"}"#)
    #expect(markers(home) == ["s1"])
}

@Test func aCallReportedAfterEscDoesntReviveTheTurn() {
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1"}"#)
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Interrupt","source":"user","reason":"stop"}"#)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_use_id":"t1"}"#)
    #expect(markers(home) == ["s1~stopped"])
    // A background agent going on says nothing about the main turn.
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_use_id":"t2","agent_id":"a1"}"#)
    #expect(markers(home).contains("s1~stopped") && markers(home).contains("s1~agent-a1"))
}

// plutil refuses a whole event over one odd value; the session then went by "default".
@Test func anEventPlutilCantReadStillFindsItsSession() {
    let home = scratchHome()
    for odd in [#"\u0000"#, #"\ud83d"#, "1e999"] {
        let value = odd == "1e999" ? odd : "\"a\(odd)b\""
        hook(home, ["busy", "7200"], #"{"session_id":"s1","cwd":"/x","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"session_id":"no","command":"x"},"tool_use_id":"t1"}"#)
        #expect(markers(home) == ["s1~t1"])
        hook(home, ["busy", "300"], #"{"session_id":"s1","cwd":"/x","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"session_id":"no","tool_use_id":"no"},"tool_response":{"out":\#(value)},"tool_use_id":"t1"}"#)
        #expect(markers(home) == ["s1"], "\(odd)")
        hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
    }
}

// ── places: where a session runs, for the menu's Sessions ──

private func place(_ home: String, _ sid: String) -> SessionPlace? {
    (try? String(contentsOfFile: home + "/.claude/ephedrine/places/" + sid, encoding: .utf8)).map(parsePlace)
}

private func placeDate(_ home: String, _ sid: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: home + "/.claude/ephedrine/places/" + sid))?[.modificationDate] as? Date
}

private func age(_ home: String, _ sid: String) {
    try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)],
                                           ofItemAtPath: home + "/.claude/ephedrine/places/" + sid)
}

@Test func aBackgroundSessionNotesNoWindow() {
    let home = scratchHome()   // its environment is that of a window closed long ago
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/x/Coffee"}"#,
         env: ["CLAUDE_JOB_DIR": "/Users/x/.claude/jobs/3f9c27d1", "__CFBundleIdentifier": "com.apple.Terminal", "TMUX_PANE": "%7", "CMUX_SURFACE_ID": "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F24"])
    let p = place(home, "s1")
    #expect(p?.job == "3f9c27d1"); #expect(p?.pid == getpid()); #expect(p?.folder == "Coffee")
    #expect(p?.app == nil); #expect(p?.tmuxPane == nil); #expect(p?.cmuxSurface == nil)
}

@Test func aPromptNotesWhereTheSessionRuns() {
    let home = scratchHome()
    let env = ["__CFBundleIdentifier": "com.apple.Terminal", "TMUX_PANE": "%7", "TMUX": "/private/tmp/tmux-501/default,123,0",
               "CMUX_SURFACE_ID": "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F24"]
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/Users/x/My Docs/Coffee"}"#, env: env)
    let p = place(home, "s1")
    #expect(p?.cwd == "/Users/x/My Docs/Coffee")
    #expect(p?.pid == getpid())        // the hook's parent here: these tests
    #expect(p?.app == "com.apple.Terminal"); #expect(p?.tmuxPane == "%7")
    #expect(p?.tmuxSocket == "/private/tmp/tmux-501/default")
    #expect(p?.cmuxSurface == "4E8A1C35-2B3C-4D5E-8F6A-7B8C9D0E1F24")
    let mode = (try? FileManager.default.attributesOfItem(atPath: home + "/.claude/ephedrine/places/s1"))?[.posixPermissions] as? Int
    #expect(mode == 0o600)             // it names a folder you work in
}

@Test func aPlaceIsNotedOnceATurnAndDatedWhenItEnds() {
    let home = scratchHome()
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1","cwd":"/a/one"}"#)
    #expect(place(home, "s1")?.folder == "one")           // a session older than this hook
    age(home, "s1")
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash","tool_use_id":"t1","cwd":"/a/two"}"#)
    #expect(place(home, "s1")?.folder == "one"); #expect(placeDate(home, "s1") == Date(timeIntervalSince1970: 1000))
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Stop"}"#)
    #expect(abs(placeDate(home, "s1")?.timeIntervalSinceNow ?? 99) < 10)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/a/two"}"#)
    #expect(place(home, "s1")?.folder == "two")
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
    #expect(place(home, "s1") == nil)
}

@Test func aShellBetweenTheAgentAndItsHookIsSkipped() {
    let home = scratchHome()
    let json = home + "/event.json"
    try? #"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/a/one"}"#.write(toFile: json, atomically: true, encoding: .utf8)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", "/bin/sh -c '/bin/sh \"\(hookScript)\" busy 300 codex < \"\(json)\"; true'; true"]   // "; true" keeps each shell around
    p.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
    try? p.run(); p.waitUntilExit()
    #expect(place(home, "codex-s1")?.pid == getpid())
}

@Test func anUnnamedSessionHasNoPlace() {
    let home = scratchHome()
    hook(home, ["busy", "300"], #"{"hook_event_name":"UserPromptSubmit","cwd":"/a/one"}"#)
    hook(home, ["busy", "300", "codex"], #"{"hook_event_name":"UserPromptSubmit","cwd":"/a/one"}"#)
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: home + "/.claude/ephedrine/places")) ?? []).isEmpty)
}

// ── Stopping at a usage level (UsagePause) ──

/// The hook's answer, for the events that can have one.
private func answer(_ home: String, _ args: [String], _ json: String) -> [String: Any]? {
    let p = Process(), input = Pipe(), output = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = [hookScript] + args
    p.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
    p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    input.fileHandleForWriting.write(Data(json.utf8))
    try? input.fileHandleForWriting.close()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return out.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: out)) as? [String: Any] ?? ["broken": String(decoding: out, as: UTF8.self)]
}

private func pause(_ home: String, _ agent: String = "claude", since: Date = Date(), written: Date = Date()) {
    let dir = home + "/.claude/ephedrine/pause"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let r = UsagePauseReason(window: .session, percent: 91, resetsAt: Date() + 3600)
    try? usagePauseFile(since: since, note: usagePauseNote(r, agent: agent == "codex" ? .codex : .claude), now: written)
        .write(toFile: dir + "/" + agent, atomically: true, encoding: .utf8)
}

private func stopped(_ home: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: home + "/.claude/ephedrine/pause/stopped")) ?? []).sorted()
}

private let ran = #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_use_id":"t1","tool_name":"Bash"}"#
private func said(_ prompt: String, _ sid: String = "s1") -> String { #"{"session_id":"\#(sid)","hook_event_name":"UserPromptSubmit","prompt":"\#(prompt)"}"# }

@Test func aPauseStopsClaudeAfterTheCallThatRan() {
    let home = scratchHome()
    #expect(answer(home, ["busy", "300"], ran) == nil)   // no pause: not a word
    pause(home)
    hook(home, ["busy", "300"], said("go"))
    #expect(answer(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_use_id":"t1","tool_name":"Bash"}"#) == nil)
    #expect(stopped(home).isEmpty)
    let a = answer(home, ["busy", "300"], ran)
    #expect(a?["continue"] as? Bool == false)
    #expect((a?["stopReason"] as? String)?.hasPrefix("Paused by Ephedrine: the 5-hour limit is at 91%") == true)
    #expect(stopped(home) == ["s1"])
    #expect(markers(home) == ["s1~stopped"])   // over, and not "finished": no Stop comes after this
    #expect(answer(home, ["busy", "300"], ran.replacingOccurrences(of: "PostToolUse", with: "PostToolUseFailure"))?["continue"] as? Bool == false)
}

@Test func aPauseStopsASubagentAndThenItsParent() {
    let home = scratchHome()
    hook(home, ["busy", "1800"], #"{"session_id":"s1","hook_event_name":"SubagentStart","agent_id":"a1"}"#)
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_use_id":"parent","tool_name":"Agent"}"#)
    pause(home)
    let sub = answer(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_use_id":"t9","agent_id":"a1","tool_name":"Bash"}"#)
    #expect(sub?["continue"] as? Bool == false)
    #expect(markers(home) == ["s1", "s1~parent"])   // the subagent's are gone, its parent still works
    #expect(answer(home, ["busy", "300"], ran.replacingOccurrences(of: "t1", with: "parent"))?["continue"] as? Bool == false)
    #expect(markers(home) == ["s1~stopped"])
}

@Test func yourNextMessageGoesOnForTheRestOfThePause() {
    let home = scratchHome(), began = Date() - 60
    pause(home, since: began)
    _ = answer(home, ["busy", "300"], ran)
    for byItself in ["<task-notification>a command is done</task-notification>", "<agent-message from=\\\"a11c\\\">\\n[Subagent hand-back]</agent-message>"] {
        hook(home, ["busy", "300"], said(byItself))   // not you
        #expect(stopped(home) == ["s1"], "\(byItself)")
    }
    #expect(answer(home, ["busy", "300"], ran) != nil)
    hook(home, ["busy", "300"], said("go on"))
    #expect(stopped(home).isEmpty)
    #expect(answer(home, ["busy", "300"], ran) == nil)
    #expect(answer(home, ["busy", "300"], ran.replacingOccurrences(of: "s1", with: "s2")) != nil)   // only there
    pause(home, since: began + 30)
    #expect(answer(home, ["busy", "300"], ran) != nil)   // the next pause is another one
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
    #expect(stopped(home) == ["s2"])
}

@Test func aPauseNobodyRenewsRunsOut() {
    let home = scratchHome()
    pause(home, written: Date() - usagePauseLease - 5)
    #expect(answer(home, ["busy", "300"], ran) == nil && stopped(home).isEmpty)
    for bad in ["", "x\n1\nhi\n", "\n\n\n"] {
        try? bad.write(toFile: home + "/.claude/ephedrine/pause/claude", atomically: true, encoding: .utf8)
        #expect(answer(home, ["busy", "300"], ran) == nil, "\(bad.debugDescription)")
    }
}

@Test func codexIsRefusedItsNextCall() {
    let home = scratchHome()
    pause(home)   // Claude's limit isn't Codex's
    let call = #"{"session_id":"019b","hook_event_name":"PreToolUse","tool_use_id":"c1","tool_name":"shell"}"#
    #expect(answer(home, ["busy", "7200", "codex"], call) == nil)
    hook(home, ["idle", "codex"], #"{"session_id":"019b","hook_event_name":"Stop"}"#)
    pause(home, "codex")
    hook(home, ["busy", "300", "codex"], #"{"session_id":"019b","hook_event_name":"UserPromptSubmit"}"#)
    #expect(answer(home, ["busy", "300", "codex"], call.replacingOccurrences(of: "PreToolUse", with: "PostToolUse")) == nil)
    let out = answer(home, ["busy", "7200", "codex"], call)?["hookSpecificOutput"] as? [String: String]
    #expect(out?["hookEventName"] == "PreToolUse" && out?["permissionDecision"] == "deny")
    #expect(out?["permissionDecisionReason"]?.contains("End your turn now") == true)
    #expect(stopped(home) == ["codex-019b"])
    // The call never ran, so nothing would remove its mark; the turn goes on until Codex ends it.
    #expect(markers(home) == ["codex-019b"])
}

// 2026-12-24 06:56: a session's turn had ended with a test run still going in the
// background. It counted as finished, and Ephedrine slept the Mac on it.
private func stop(_ home: String, _ sid: String, tasks: String?, said: String = "started") {
    hook(home, ["idle"], #"{"session_id":"\#(sid)","hook_event_name":"Stop","last_assistant_message":"\#(said)""# + (tasks.map { #","background_tasks":[\#($0)],"session_crons":[]"# } ?? "") + "}")
}
private func task(_ id: String, _ type: String = "shell") -> String { #"{"id":"\#(id)","type":"\#(type)","status":"running","description":"Run the tests","command":"make test"}"# }
private func noted(_ home: String, _ marker: String) -> String? { try? String(contentsOfFile: home + "/.claude/ephedrine/sessions/" + marker, encoding: .utf8) }

@Test func aCommandStillRunningIsNotedAsTheTurnEnds() throws {
    let home = scratchHome()
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#)
    stop(home, "s1", tasks: [task("b1"), task("a1", "subagent"), task("m1", "monitor"), task("c1", "cloud session")].joined(separator: ","))
    #expect(markers(home) == ["s1~bg-b1", "s1~bg-m1"])
    let at = try #require(noted(home, "s1~bg-b1").flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) })   // the time, and nothing of the command
    #expect(abs(at - Date().timeIntervalSince1970) < 30)
}
/// Otherwise a server would get the whole limit again after every turn.
@Test func aCommandKeepsItsFirstTimeOverTheNextTurns() throws {
    let home = scratchHome()
    stop(home, "s1", tasks: task("b1"))
    try "1000\n".write(toFile: home + "/.claude/ephedrine/sessions/s1~bg-b1", atomically: true, encoding: .utf8)
    hook(home, ["busy", "300"], #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#)
    stop(home, "s1", tasks: task("b1") + "," + task("b11"))
    #expect(markers(home) == ["s1~bg-b1", "s1~bg-b11"])
    #expect(noted(home, "s1~bg-b1") == "1000\n")
}
@Test func aCommandThatEndedIsForgotten() {
    let home = scratchHome()
    stop(home, "s1", tasks: task("b1") + "," + task("b11")); stop(home, "s2", tasks: task("b1"))
    stop(home, "s1", tasks: task("b11"))
    #expect(markers(home) == ["s1~bg-b11", "s2~bg-b1"])
    stop(home, "s1", tasks: "")
    #expect(markers(home) == ["s2~bg-b1"])
    hook(home, ["idle"], #"{"session_id":"s2","hook_event_name":"SessionEnd"}"#)
    #expect(markers(home).isEmpty)
}
/// An older Claude Code says nothing about them, and Esc doesn't stop them.
@Test func withoutAListTheCommandsStayNoted() {
    let home = scratchHome()
    stop(home, "s1", tasks: task("b1"))
    stop(home, "s1", tasks: nil)
    #expect(markers(home) == ["s1~bg-b1"])
    hook(home, ["idle"], #"{"session_id":"s1","hook_event_name":"Interrupt"}"#)
    #expect(markers(home) == ["s1~bg-b1", "s1~stopped"])
}
/// plutil refuses the whole event over half an emoji in the answer.
@Test func aCommandIsNotedWherePlutilCantReadTheEvent() {
    let home = scratchHome(), odd = #"\ud83d and \"background_tasks\":[{\"id\":\"no\",\"type\":\"shell\"}]"#
    stop(home, "s1", tasks: task("b1") + "," + task("a1", "subagent"), said: odd)
    #expect(markers(home) == ["s1~bg-b1"])
    stop(home, "s1", tasks: nil, said: odd)
    #expect(markers(home) == ["s1~bg-b1"])
    stop(home, "s1", tasks: "", said: odd)
    #expect(markers(home).isEmpty)
}

/// One that looks up web pages fires neither SubagentStart nor SubagentStop (recorded 2026-12-24).
@Test func aLookupAgentIsDoneOnceItsReportIsHandedOver() {
    let home = scratchHome()
    func agent(_ action: [String], _ event: String, _ tool: String, _ id: String, _ call: String) {
        hook(home, action, #"{"session_id":"s1","agent_id":"\#(id)","agent_type":"web-fetch","hook_event_name":"\#(event)","tool_name":"\#(tool)","tool_use_id":"\#(call)"}"#)
    }
    hook(home, ["busy", "7200"], #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Agent","tool_use_id":"t1"}"#)
    for id in ["a1", "a2"] { agent(["busy", "7200"], "PreToolUse", "WebFetch", id, "w" + id); agent(["busy", "300"], "PostToolUse", "WebFetch", id, "w" + id) }
    #expect(markers(home).isSuperset(of: ["s1~t1", "s1~agent-a1", "s1~agent-a2"]))
    agent(["busy", "7200"], "PreToolUse", "SubagentHandback", "a1", "h1")
    #expect(markers(home).contains("s1~agent-a1"))   // not yet
    agent(["busy", "300"], "PostToolUse", "SubagentHandback", "a1", "h1")
    #expect(markers(home).contains("s1~t1") && !markers(home).contains("s1~agent-a1") && markers(home).contains("s1~agent-a2"))
}
