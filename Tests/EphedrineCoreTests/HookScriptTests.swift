import Testing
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

private func hook(_ home: String, _ args: [String], _ json: String, plutil: String? = nil) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = [hookScript] + args
    p.environment = ["HOME": home, "PATH": "/usr/bin:/bin"].merging(plutil.map { ["EPHEDRINE_PLUTIL": $0] } ?? [:]) { a, _ in a }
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
    #expect(markers(home).isEmpty)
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
    #expect(markers(home).contains("s1~t9"))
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
