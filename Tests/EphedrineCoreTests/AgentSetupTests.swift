import Testing
import Foundation
@testable import EphedrineCore

// Runs scripts/ephedrine and scripts/opencode-plugin.js the way a user's setup
// would, with HOME pointed at a scratch folder.

private let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func scratch(_ name: String) -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)").path
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}

@discardableResult
private func run(_ exe: String, _ args: [String], home: String, path: String = "/usr/bin:/bin",
                 env: [String: String] = [:]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    // No Homebrew in PATH for the setup script: whether codex or opencode is
    // installed on this Mac mustn't change what the tests see.
    p.environment = ["HOME": home, "PATH": path].merging(env) { a, _ in a }
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// A stand-in for the Codex CLI: `features list` says hooks are on (or, with
/// `hooks: false`, says what a Codex from before hooks says: nothing about them).
private func fakeCodex(_ home: String, hooks: Bool = true) -> String {
    let path = home + "/fake-codex"
    let line = hooks ? "hooks                                    stable             true" : "unified_exec  stable  true"
    // Like the real one: the line comes early in a long list (0.179 prints
    // ~170 lines), so a reader that stops at the match breaks codex's pipe.
    let script = """
    #!/bin/sh
    [ "$1 $2" = "features list" ] || exit 0
    echo 'agent_message_board  under development  false'
    echo '\(line)'
    i=0; while [ $i -lt 20000 ]; do echo "feature_$i                    experimental       false"; i=$((i+1)); done
    """
    try? script.write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o755)
    return path
}

/// A stand-in for `opencode --version`.
private func fakeOpenCode(_ home: String, version: String) -> String {
    let path = home + "/fake-opencode"
    try? "#!/bin/sh\necho '\(version)'\n".write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o755)
    return path
}

private func fakeClaude(_ home: String, version: String) -> String {
    let path = home + "/fake-claude"
    try? "#!/bin/sh\necho '\(version)'\n".write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o755)
    return path
}

private func ephedrine(_ args: [String], home: String, codexHooks: Bool = true, codexThere: Bool = true,
                       opencode: String? = "opencode v2.6.5", claude: String? = "2.1.354 (Claude Code)") -> String {
    var env: [String: String] = [:]
    if let v = claude { env["EPHEDRINE_CLAUDE"] = fakeClaude(home, version: v) }
    if codexThere { env["EPHEDRINE_CODEX"] = fakeCodex(home, hooks: codexHooks) }
    if let v = opencode { env["EPHEDRINE_OPENCODE"] = fakeOpenCode(home, version: v) }
    return run("/bin/bash", [repo.appendingPathComponent("scripts/ephedrine").path] + args, home: home, env: env)
}

// The hash Codex wants for trusting a hook. Checked against one cmux wrote and
// Codex 0.179 accepted on the owner's Mac (~/.codex/config.toml, 2026-12-21).
@Test func codexTrustHashMatchesWhatCodexAccepts() {
    let cmd = "/Users/uv/.cmux/hooks/cmux-codex-hook-ee71de233f3dccca-persistent-feed-PreToolUse.sh"
    let out = ephedrine(["codex-hook-hash", "pre_tool_use", cmd, "5"], home: scratch("hash"))
    #expect(out.trimmingCharacters(in: .whitespacesAndNewlines)
            == "sha256:43f71d061032603a0b9d8336f9c3645d488bb459836b25cab0b88b7fb83f3174")
}

private let cmuxStyleConfig = """
[features]
hooks = true

[[hooks.PreToolUse]]
[[hooks.PreToolUse.hooks]]
type = "command"
command = "/somewhere/else.sh"

[hooks.state."/x/.codex/hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:abc"

[tui]
screen_reader_detection_done = true

"""

@Test func agentsSetupAddsCodexHooksWithTrust() throws {
    let home = scratch("agents")
    try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
    try cmuxStyleConfig.write(toFile: home + "/.codex/config.toml", atomically: true, encoding: .utf8)
    ephedrine(["agents"], home: home)
    let toml = try String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8)
    #expect(toml.hasPrefix(cmuxStyleConfig.trimmingCharacters(in: .newlines)))   // what was there stays first, untouched
    #expect(codexHooksInstalled(configTOML: toml, configPath: home + "/.codex/config.toml"))
    #expect(!codexHooksInstalled(configTOML: toml, configPath: "/elsewhere/config.toml"))
    let hook = home + "/.claude/ephedrine/hook.sh"
    // The file already has one PreToolUse group, so ours is group 1; the others are group 0.
    #expect(toml.contains("[hooks.state.\"\(home)/.codex/config.toml:pre_tool_use:1:0\"]"))
    #expect(toml.contains("[hooks.state.\"\(home)/.codex/config.toml:interrupt:0:0\"]"))
    #expect(toml.contains("command = \"\(hook) idle codex\""))
    // Codex caps Interrupt's timeout at 3 s and hashes the capped value.
    #expect(toml.contains("timeout = 3"))
    let want = ephedrine(["codex-hook-hash", "interrupt", "\(hook) idle codex", "3"], home: home)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(toml.contains("trusted_hash = \"\(want)\""))
    // Running it again gives the same file, not a second block.
    ephedrine(["agents"], home: home)
    #expect(try String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8) == toml)
    // Claude Code's hooks went in as before.
    let settings = try String(contentsOfFile: home + "/.claude/settings.json", encoding: .utf8)
    #expect(claudeHooksInstalled(settingsJSON: settings))
}

@Test func agentsSetupSkipsAgentsThatArentThere() {
    let home = scratch("none")
    let out = ephedrine(["agents"], home: home, codexThere: false, opencode: nil)
    #expect(!FileManager.default.fileExists(atPath: home + "/.codex/config.toml"))
    #expect(!FileManager.default.fileExists(atPath: home + "/.config/opencode/plugins/ephedrine.js"))
    #expect(out.contains("Claude Code hooks added"))
}

@Test func agentsSetupInstallsTheOpenCodePlugin() throws {
    let home = scratch("oc")
    try FileManager.default.createDirectory(atPath: home + "/.config/opencode", withIntermediateDirectories: true)
    ephedrine(["agents"], home: home)
    let plugin = try String(contentsOfFile: home + "/.config/opencode/plugins/ephedrine.js", encoding: .utf8)
    #expect(opencodePluginInstalled(pluginJS: plugin))
    #expect(!opencodePluginInstalled(pluginJS: "// cmux-opencode-session-plugin-marker v1"))
    #expect(!opencodePluginInstalled(pluginJS: nil))
}

@Test func uninstallTakesTheCodexBlockOut() throws {
    let home = scratch("rm")
    try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
    try cmuxStyleConfig.write(toFile: home + "/.codex/config.toml", atomically: true, encoding: .utf8)
    ephedrine(["agents"], home: home)
    for d in ["sessions", "places"] {   // the places name folders, so they go too
        try FileManager.default.createDirectory(atPath: home + "/.claude/ephedrine/" + d, withIntermediateDirectories: true)
        try "x".write(toFile: home + "/.claude/ephedrine/\(d)/s1", atomically: true, encoding: .utf8)
    }
    ephedrine(["uninstall"], home: home)
    #expect(!FileManager.default.fileExists(atPath: home + "/.claude/ephedrine/sessions"))
    #expect(!FileManager.default.fileExists(atPath: home + "/.claude/ephedrine/places"))
    let toml = try String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8)
    #expect(toml == cmuxStyleConfig.trimmingCharacters(in: .newlines) + "\n")
    #expect(!codexHooksInstalled(configTOML: toml, configPath: home + "/.codex/config.toml"))
}

// cmux keeps its Codex hooks in hooks.json; with both files holding hooks
// Codex warns on every start, so ours join them there (trust stays in config.toml).
private let cmuxHooksJSON = """
{"hooks": {"PreToolUse": [{"hooks": [{"command": "/u/.cmux/hooks/pre.sh", "timeout": 5, "type": "command"}]}],
           "Stop": [{"hooks": [{"command": "/u/.cmux/hooks/stop.sh", "timeout": 5, "type": "command"}]}]}}
"""

@Test func codexHooksJoinAnExistingHooksJSON() throws {
    let home = scratch("hj")
    let codex = home + "/.codex"
    try FileManager.default.createDirectory(atPath: codex, withIntermediateDirectories: true)
    try "[features]\nhooks = true\n".write(toFile: codex + "/config.toml", atomically: true, encoding: .utf8)
    try cmuxHooksJSON.write(toFile: codex + "/hooks.json", atomically: true, encoding: .utf8)
    ephedrine(["agents"], home: home)
    let toml = try String(contentsOfFile: codex + "/config.toml", encoding: .utf8)
    let json = try String(contentsOfFile: codex + "/hooks.json", encoding: .utf8)
    #expect(!toml.contains("[[hooks."))                                   // no hooks in config.toml this time
    #expect(toml.contains("[hooks.state.\"\(codex)/hooks.json:pre_tool_use:1:0\"]"))   // after cmux's
    #expect(toml.contains("[hooks.state.\"\(codex)/hooks.json:interrupt:0:0\"]"))
    #expect(json.contains("/u/.cmux/hooks/pre.sh") && json.contains("idle codex"))
    let check = { (t: String, j: String) in
        codexHooksInstalled(configTOML: t, hooksJSON: j, configPath: codex + "/config.toml", hooksPath: codex + "/hooks.json") }
    #expect(check(toml, json))
    // cmux's PreToolUse goes away: ours is group 0 now and isn't trusted there.
    let shifted = json.replacingOccurrences(of: "/u/.cmux/hooks/pre.sh", with: "PLACEHOLDER")
    let data = try JSONSerialization.jsonObject(with: Data(shifted.utf8)) as! [String: Any]
    var hooks = data["hooks"] as! [String: Any]
    hooks["PreToolUse"] = (hooks["PreToolUse"] as! [[String: Any]]).filter { !"\($0)".contains("PLACEHOLDER") }
    let moved = String(decoding: try JSONSerialization.data(withJSONObject: ["hooks": hooks]), as: UTF8.self)
    #expect(!check(toml, moved))
    // Running it again: same files.
    ephedrine(["agents"], home: home)
    #expect(try String(contentsOfFile: codex + "/config.toml", encoding: .utf8) == toml)
    #expect(try String(contentsOfFile: codex + "/hooks.json", encoding: .utf8) == json)
    // Uninstall takes ours out of both and leaves cmux's.
    ephedrine(["uninstall"], home: home)
    let after = try String(contentsOfFile: codex + "/hooks.json", encoding: .utf8)
    #expect(after.contains("/u/.cmux/hooks/pre.sh") && !after.contains("ephedrine"))
    #expect(!(try String(contentsOfFile: codex + "/config.toml", encoding: .utf8)).contains("ephedrine"))
}

@Test func codexHooksInstalledNeedsEveryEvent() {
    let block = codexHookEvents.map { "[[hooks.\($0)]]\n[[hooks.\($0).hooks]]\ncommand = \"/u/.claude/ephedrine/hook.sh x codex\"" }
        .joined(separator: "\n")
    let state = codexHookEvents.map { e -> String in
        let key = e.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression).lowercased()
        return "[hooks.state.\"/c.toml:\(key):0:0\"]\ntrusted_hash = \"x\""
    }.joined(separator: "\n")
    let full = "# ephedrine-codex-hooks\n" + block + "\n" + state + "\n"
    #expect(codexHooksInstalled(configTOML: full, configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: full.replacingOccurrences(of: "[[hooks.Interrupt]]", with: ""), configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: full.replacingOccurrences(of: ":interrupt:0:0", with: ":interrupt:1:0"), configPath: "/c.toml"))
    // Someone else's PreToolUse group above our block moves ours to group 1.
    #expect(!codexHooksInstalled(configTOML: "[[hooks.PreToolUse]]\n" + full, configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: block, configPath: "/c.toml"))   // no trust for them
    // Someone else's group running another script isn't ours.
    #expect(!codexHooksInstalled(configTOML: full.replacingOccurrences(of: "/u/.claude/ephedrine/hook.sh", with: "/x.sh"),
                                 configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: nil))
}

// ── The OpenCode plugin, driven by node with OpenCode's events ──

private let nodePath = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }

private let driver = """
import * as fs from "node:fs";
const [plugin, stepsFile, how] = process.argv.slice(2);
const [mode, look] = how.split(":");   // "v2:places" looks at the places, not the markers
const mod = await import(plugin);
const steps = JSON.parse(fs.readFileSync(stepsFile, "utf8"));
const dir = process.env.HOME + "/.claude/ephedrine/sessions";
const places = process.env.HOME + "/.claude/ephedrine/places/";
const facts = (n) => { const t = fs.readFileSync(places + n, "utf8"); return `${n} ${/^cwd=(.*)$/m.exec(t)[1]}${t.includes(`pid=${process.pid}\\n`) ? "" : " wrong pid"}`; };
const snap = () => { if (look) { try { return fs.readdirSync(places).sort().map(facts).join(","); } catch (_) { return ""; } } let n = []; try { n = fs.readdirSync(dir).sort(); } catch (_) {} return n.join(","); };
const out = [];
if (mode === "v2") {
  // OpenCode 2.x: default export's setup(api), events from api.event.subscribe().
  let done; const finished = new Promise((r) => (done = r));
  const api = { event: { subscribe: async function* () { for (const s of steps) { yield s.event ?? s; out.push(snap()); } done(); } } };
  const dispose = mod.default.setup(api);
  await finished; await dispose();
} else {
  // OpenCode 1.19 calls default.server(input); older ones every export, the named one too.
  const h = mode === "server" ? await mod.default.server({ directory: "/x/One" }) : await mod.Ephedrine({});
  if (mode === "server") await mod.default.server({ directory: "/x/Two" });   // a second project, same process
  for (const s of steps) { if (s.hook) await h[s.hook](s.input); else await h.event({ event: s.event }); out.push(snap()); }
}
console.log(out.join("\\n"));
"""

private func drivePlugin(_ steps: String, mode: String, home: String = scratch("ocplug")) throws -> [String] {
    try driver.write(toFile: home + "/drive.mjs", atomically: true, encoding: .utf8)
    try steps.write(toFile: home + "/steps.json", atomically: true, encoding: .utf8)
    let out = run(nodePath!, [home + "/drive.mjs", repo.appendingPathComponent("scripts/opencode-plugin.js").path,
                              home + "/steps.json", mode], home: home)
    return out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

// OpenCode 2.6.5's events as they came on 2026-12-21 (opencode run, a bash
// call of `sleep 6`), plus a subagent and an Esc.
@Test(.enabled(if: nodePath != nil, "needs node")) func openCodePluginFollowsOpenCode2() throws {
    let steps = """
    [{"type": "session.created", "data": {"sessionID": "ses_main", "projectID": "p"}},
     {"type": "session.execution.started", "data": {"sessionID": "ses_main"}},
     {"type": "session.tool.called", "data": {"sessionID": "ses_main", "id": "call-1", "input": {"command": "sleep 6"}}},
     {"type": "session.created", "data": {"sessionID": "ses_kid", "parentID": "ses_main"}},
     {"type": "session.execution.started", "data": {"sessionID": "ses_kid"}},
     {"type": "session.execution.succeeded", "data": {"sessionID": "ses_kid"}},
     {"type": "session.tool.success", "data": {"sessionID": "ses_main", "id": "call-1", "metadata": {"status": "completed"}}},
     {"type": "session.execution.succeeded", "data": {"sessionID": "ses_main"}},
     {"type": "session.execution.started", "data": {"sessionID": "ses_main"}},
     {"type": "session.execution.interrupted", "data": {"sessionID": "ses_main", "reason": "user"}}]
    """
    #expect(try drivePlugin(steps.replacingOccurrences(of: "\n", with: ""), mode: "v2") == [
        "",
        "opencode-ses_main",
        "opencode-ses_main,opencode-ses_main~tool-call-1",
        "opencode-ses_main,opencode-ses_main~tool-call-1",
        "opencode-ses_main,opencode-ses_main~agent-ses_kid,opencode-ses_main~tool-call-1",   // a subagent, under its parent
        "opencode-ses_main,opencode-ses_main~tool-call-1",
        "opencode-ses_main",
        "",
        "opencode-ses_main",
        "opencode-ses_main~stopped",          // Esc
        ""])
}

// OpenCode 1.x: `properties` payloads, the tool.execute hooks, session.status.
@Test(.enabled(if: nodePath != nil, "needs node")) func openCodePluginMarksSessions() throws {
    let steps = """
    [{"event": {"type": "session.created", "properties": {"info": {"id": "ses_main"}}}},
     {"event": {"type": "session.status", "properties": {"sessionID": "ses_main", "status": {"type": "busy"}}}},
     {"hook": "tool.execute.before", "input": {"tool": "bash", "sessionID": "ses_main", "callID": "call_1"}},
     {"event": {"type": "session.created", "properties": {"info": {"id": "ses_kid", "parentID": "ses_main"}}}},
     {"event": {"type": "session.status", "properties": {"sessionID": "ses_kid", "status": {"type": "busy"}}}},
     {"hook": "tool.execute.before", "input": {"tool": "read", "sessionID": "ses_kid", "callID": "call_k"}},
     {"event": {"type": "session.status", "properties": {"sessionID": "ses_kid", "status": {"type": "idle"}}}},
     {"hook": "tool.execute.after", "input": {"tool": "bash", "sessionID": "ses_main", "callID": "call_1"}},
     {"event": {"type": "session.error", "properties": {"sessionID": "ses_main", "error": {"name": "MessageAbortedError"}}}},
     {"event": {"type": "session.execution.started", "data": {"sessionID": "ses_v2"}}},
     {"event": {"type": "session.status", "properties": {"sessionID": "ses_main", "status": {"type": "idle"}}}},
     {"event": {"type": "session.execution.succeeded", "data": {"sessionID": "ses_v2"}}}]
    """
    let expected = [
        "",
        "opencode-ses_main",
        "opencode-ses_main,opencode-ses_main~tool-call_1",
        "opencode-ses_main,opencode-ses_main~tool-call_1",
        "opencode-ses_main,opencode-ses_main~agent-ses_kid,opencode-ses_main~tool-call_1",   // a subagent, under its parent
        "opencode-ses_main,opencode-ses_main~agent-ses_kid,opencode-ses_main~agent-ses_kid~tool-call_k,opencode-ses_main~tool-call_1",
        "opencode-ses_main,opencode-ses_main~tool-call_1",   // the subagent's end takes its tool call along
        "opencode-ses_main",
        "opencode-ses_main,opencode-ses_main~stopped",   // Esc: the idle that follows ends the turn
        "opencode-ses_main,opencode-ses_main~stopped,opencode-ses_v2",
        "opencode-ses_main~stopped,opencode-ses_v2",
        "opencode-ses_main~stopped",
        ""]
    for mode in ["v1", "server"] { #expect(try drivePlugin(steps, mode: mode) == expected, "\(mode)") }
    #expect(agentForSession("opencode-ses_main") == .opencode)
}

// Where each session runs, for the menu's Sessions: from its first turn until
// it's deleted or OpenCode quits, never a subagent's.
@Test(.enabled(if: nodePath != nil, "needs node")) func openCodePluginNotesWhereSessionsRun() throws {
    let v2 = """
    [{"type": "session.created", "data": {"sessionID": "ses_main"}, "location": {"directory": "/w/Coffee"}},
     {"type": "session.execution.started", "data": {"sessionID": "ses_main"}},
     {"type": "session.created", "data": {"sessionID": "ses_kid", "parentID": "ses_main"}, "location": {"directory": "/w/Coffee"}},
     {"type": "session.execution.started", "data": {"sessionID": "ses_kid"}},
     {"type": "session.execution.succeeded", "data": {"sessionID": "ses_main"}},
     {"type": "session.deleted", "data": {"sessionID": "ses_main"}}]
    """
    let there = "opencode-ses_main /w/Coffee"
    #expect(try drivePlugin(v2, mode: "v2:places") == ["", there, there, there, there, "", ""])
    let v1 = """
    [{"event": {"type": "session.status", "properties": {"sessionID": "ses_main", "status": {"type": "busy"}}}},
     {"event": {"type": "session.status", "properties": {"sessionID": "ses_main", "status": {"type": "idle"}}}}]
    """
    let home = scratch("ocplaces")
    #expect(try drivePlugin(v1, mode: "server:places", home: home) == ["opencode-ses_main /x/One", "opencode-ses_main /x/One", ""])
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: home + "/.claude/ephedrine/places")) ?? ["?"]).isEmpty)   // it quit
}

// Review 2026-12-21: Codex writes a new table (an MCP server, a folder's trust)
// after the last one, which was our "end" comment's table, so a re-run of
// setup deleted it. Ours are now found by content; what Codex adds stays.
@Test func codexTablesAddedAfterOursSurviveASetupRerun() throws {
    let home = scratch("keep")
    let codex = home + "/.codex"
    try FileManager.default.createDirectory(atPath: codex, withIntermediateDirectories: true)
    try "[features]\nhooks = true\n".write(toFile: codex + "/config.toml", atomically: true, encoding: .utf8)
    ephedrine(["agents"], home: home)
    let ours = try String(contentsOfFile: codex + "/config.toml", encoding: .utf8)
    try (ours + "\n[mcp_servers.foo]\ncommand = \"/bin/echo\"\n").write(toFile: codex + "/config.toml", atomically: true, encoding: .utf8)
    ephedrine(["agents"], home: home)
    let again = try String(contentsOfFile: codex + "/config.toml", encoding: .utf8)
    #expect(again.contains("[mcp_servers.foo]\ncommand = \"/bin/echo\""))
    #expect(again.components(separatedBy: "[[hooks.Stop]]").count == 2)   // ours once
    #expect(codexHooksInstalled(configTOML: again, configPath: codex + "/config.toml"))
    ephedrine(["uninstall"], home: home)
    let gone = try String(contentsOfFile: codex + "/config.toml", encoding: .utf8)
    #expect(gone == "[features]\nhooks = true\n\n[mcp_servers.foo]\ncommand = \"/bin/echo\"\n")
}

// What 1.3.5's first builds wrote: a begin/end block, with a table Codex put
// inside it. Ours go (any timeout we used), Codex's stays.
@Test func oldBeginEndBlockIsReplacedButWhatCodexPutInsideStays() throws {
    let home = scratch("old")
    let codex = home + "/.codex"
    try FileManager.default.createDirectory(atPath: codex, withIntermediateDirectories: true)
    let hook = home + "/.claude/ephedrine/hook.sh"
    let oldHash = ephedrine(["codex-hook-hash", "interrupt", "\(hook) idle codex", "10"], home: home)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let old = """
    [tui]
    x = 1

    # ephedrine-codex-hooks begin (written by `ephedrine setup`, which rewrites it)

    [[hooks.Interrupt]]
    [[hooks.Interrupt.hooks]]
    type = "command"
    command = "\(hook) idle codex"
    timeout = 10

    [hooks.state."\(codex)/config.toml:interrupt:0:0"]
    trusted_hash = "\(oldHash)"

    [projects."/Users/x/app"]
    trust_level = "trusted"
    # ephedrine-codex-hooks end

    """
    try old.write(toFile: codex + "/config.toml", atomically: true, encoding: .utf8)
    ephedrine(["agents"], home: home)
    let now = try String(contentsOfFile: codex + "/config.toml", encoding: .utf8)
    #expect(now.contains("[projects.\"/Users/x/app\"]\ntrust_level = \"trusted\""))
    #expect(!now.contains(oldHash) && !now.contains("ephedrine-codex-hooks end"))
    #expect(now.components(separatedBy: "[[hooks.Interrupt]]").count == 2)
    #expect(codexHooksInstalled(configTOML: now, configPath: codex + "/config.toml"))
}

// Review 2026-12-21: an odd hooks.json made the whole setup stop before the
// app was installed. Now Codex is skipped with a note, and the rest goes on.
@Test func anOddHooksJSONSkipsCodexButNotTheRest() throws {
    for odd in ["", "// a comment\n{}", "{\"hooks\": []}", "[]"] {
        let home = scratch("odd")
        let codex = home + "/.codex"
        try FileManager.default.createDirectory(atPath: codex, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: home + "/.config/opencode", withIntermediateDirectories: true)
        try odd.write(toFile: codex + "/hooks.json", atomically: true, encoding: .utf8)
        let out = ephedrine(["agents"], home: home)
        #expect(out.contains("Codex: hooks not added"), "\(odd)")
        #expect(try String(contentsOfFile: codex + "/hooks.json", encoding: .utf8) == odd)
        #expect(!FileManager.default.fileExists(atPath: codex + "/config.toml"))
        #expect(FileManager.default.fileExists(atPath: home + "/.config/opencode/plugins/ephedrine.js"))   // went on
    }
    // A handler with no command is fine: it just isn't ours.
    let home = scratch("nullcmd")
    try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
    try "{\"hooks\": {\"Stop\": [{\"hooks\": [{\"type\": \"command\", \"command\": null}]}]}}"
        .write(toFile: home + "/.codex/hooks.json", atomically: true, encoding: .utf8)
    #expect(ephedrine(["agents"], home: home).contains("✓ Codex hooks added"))
}

@Test func aCodexWithoutHooksIsLeftAlone() throws {
    let home = scratch("oldcodex")
    try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
    try "[tui]\nx = 1\n".write(toFile: home + "/.codex/config.toml", atomically: true, encoding: .utf8)
    let out = ephedrine(["agents"], home: home, codexHooks: false)
    #expect(out.contains("this Codex has no hooks"))
    #expect(try String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8) == "[tui]\nx = 1\n")
}

// Review 2026-12-21: OpenCode 1.0 to 1.3 call every export as a function and
// throw on the plugin's object (1.0-1.2 then break their own hooks), while 2.x
// refuses a function: only 1.4 and later get the plugin.
@Test func theOpenCodePluginNeedsOpenCode14() throws {
    for (version, wanted) in [("1.3.0", false), ("opencode v1.4.0", true), ("2.6.5", true), ("10.0.1", true), ("0.15.2", false)] {
        let home = scratch("ocv")
        try FileManager.default.createDirectory(atPath: home + "/.config/opencode", withIntermediateDirectories: true)
        let out = ephedrine(["agents"], home: home, opencode: version)
        #expect(FileManager.default.fileExists(atPath: home + "/.config/opencode/plugins/ephedrine.js") == wanted, "\(version)")
        if !wanted { #expect(out.contains("is older than 1.4"), "\(version)") }
    }
    let home = scratch("ocnone")   // its folder, but no OpenCode to ask
    try FileManager.default.createDirectory(atPath: home + "/.config/opencode", withIntermediateDirectories: true)
    #expect(ephedrine(["agents"], home: home, opencode: nil).contains("couldn't run it"))
    #expect(!FileManager.default.fileExists(atPath: home + "/.config/opencode/plugins/ephedrine.js"))
}

// Claude Code opens every session with a warning about a hook event it doesn't
// know, so Interrupt (2.1.335) and PostToolUseFailure go in by version.
@Test func newerClaudeEventsGoInOnlyWhereTheyreKnown() throws {
    func events(_ version: String?, _ home: String) throws -> [String: [[String: Any]]] {
        ephedrine(["agents"], home: home, claude: version)
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: home + "/.claude/settings.json"))) as? [String: Any]
        return try #require(root?["hooks"] as? [String: [[String: Any]]])
    }
    let base = Set(claudeHookEvents)
    let new = scratch("cc-new")
    let hooks = try events("2.1.354 (Claude Code)", new)
    #expect(Set(hooks.keys) == base.union(["Interrupt", "PostToolUseFailure"]))
    #expect(hooks["Notification"]?.first?["matcher"] as? String
            == "permission_prompt|elicitation_dialog|elicitation_url_dialog|quota_auto_resume_stale")
    #expect("\(hooks["Notification"] ?? [])".contains("hook.sh wait") && "\(hooks["Interrupt"] ?? [])".contains("hook.sh idle"))
    #expect(Set(try events("2.1.334 (Claude Code)", scratch("cc-mid")).keys) == base.union(["PostToolUseFailure"]))
    #expect(Set(try events("2.1.100 (Claude Code)", scratch("cc-old")).keys) == base)
    #expect(Set(try events(nil, scratch("cc-none")).keys) == base)              // can't tell: play it safe
    #expect(Set(try events(nil, new).keys) == base.union(["Interrupt", "PostToolUseFailure"]))   // but keep what's in
    #expect(Set(try events("2.1.300 (Claude Code)", new).keys) == base.union(["PostToolUseFailure"]))   // went back a version
}

/// Runs events through the plugin and gives back each step's markers.
@Test(.enabled(if: nodePath != nil, "needs node")) func openCodePluginSaysWhenItWaits() throws {
    // OpenCode 2.6.5's schema: permission.asked {id, sessionID}, permission.replied
    // {sessionID, requestID}, form.created {form}, form.replied {id, sessionID}.
    let steps = """
    [{"type": "session.execution.started", "data": {"sessionID": "m"}},
     {"type": "session.tool.called", "data": {"sessionID": "m", "id": "c1"}},
     {"type": "permission.asked", "location": {"directory": "/Users/x/Coffee"}, "data": {"id": "per_1", "sessionID": "m"}},
     {"type": "session.tool.input.started", "data": {"sessionID": "m", "id": "c1"}},
     {"type": "permission.replied", "data": {"sessionID": "m", "requestID": "per_1", "reply": "once"}},
     {"type": "session.tool.success", "data": {"sessionID": "m", "id": "c1"}},
     {"type": "form.created", "data": {"form": {"id": "f1", "sessionID": "m"}}},
     {"type": "form.replied", "data": {"id": "f1", "sessionID": "m"}},
     {"type": "permission.asked", "data": {"id": "per_2", "sessionID": "m"}},
     {"type": "session.execution.interrupted", "data": {"sessionID": "m", "reason": "user"}},
     {"type": "session.execution.started", "data": {"sessionID": "m"}},
     {"type": "session.execution.interrupted", "data": {"sessionID": "m", "reason": "shutdown"}}]
    """
    #expect(try drivePlugin(steps, mode: "v2") == [
        "opencode-m",
        "opencode-m,opencode-m~tool-c1",
        "opencode-m,opencode-m~wait",                 // the call that asks stands still
        "opencode-m,opencode-m~wait",                 // and isn't put back by its own events
        "opencode-m,opencode-m~tool-c1",              // allowed: it runs, for as long as it takes
        "opencode-m",
        "opencode-m,opencode-m~wait",
        "opencode-m",
        "opencode-m,opencode-m~wait",
        "opencode-m~stopped",                         // Esc: over, not finished
        "opencode-m",
        "",
        ""])
}

// scripts/install_hooks.py has its own tests, for every config a review broke
// an earlier version with. CI's macOS and the Command Line Tools have Python 3.9.
@Test func theHookInstallersOwnTestsPass() {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = [repo.appendingPathComponent("Tests/install_hooks_test.py").path]
    p.environment = ["PATH": "/usr/bin:/bin", "HOME": scratch("py"), "PYTHONDONTWRITEBYTECODE": "1"]
    p.standardOutput = out; p.standardError = out
    #expect((try? p.run()) != nil)
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    #expect(p.terminationStatus == 0, "\(text)")
    #expect(text.contains("Ran 20 tests"))
}

// Review 2026-12-21: an odd settings.json stopped setup before the app was
// installed, and uninstall half-way, after the script Claude Code still ran was gone.
@Test func aSettingsFileThatCantBeEditedStopsNothingElse() throws {
    let home = scratch("sett")
    for d in ["/.claude", "/.config/opencode", "/.codex"] {
        try FileManager.default.createDirectory(atPath: home + d, withIntermediateDirectories: true)
    }
    let mine = "{\n  // mine\n  \"model\": \"opus\"\n}\n"
    try mine.write(toFile: home + "/.claude/settings.json", atomically: true, encoding: .utf8)
    let out = ephedrine(["agents"], home: home)
    #expect(out.contains("✗ Claude Code: hooks not added") && out.contains("✓ Codex hooks added") && out.contains("✓ OpenCode plugin added"))
    #expect(try String(contentsOfFile: home + "/.claude/settings.json", encoding: .utf8) == mine)
    let gone = ephedrine(["uninstall"], home: home)
    #expect(gone.contains("✗ Couldn't take the hooks out") && gone.contains("✓ Removed the Codex hooks") && gone.contains("Kept the log"))
    #expect(FileManager.default.fileExists(atPath: home + "/.claude/ephedrine/hook.sh"))   // still called: it must be there
}

@Test func codexHooksInstalledFindsOursBesideAnother() {
    var hooks: [String: Any] = [:]
    var state = ""
    for e in codexHookEvents {
        let key = e.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression).lowercased()
        hooks[e] = [["hooks": [["command": "bell.sh"], ["command": "/u/.claude/ephedrine/hook.sh x codex"]]]]
        state += "[hooks.state.\"/h.json:\(key):0:1\"]\ntrusted_hash = \"x\"\n"
    }
    let json = String(decoding: try! JSONSerialization.data(withJSONObject: ["hooks": hooks]), as: UTF8.self)
    #expect(codexHooksInstalled(configTOML: state, hooksJSON: json, hooksPath: "/h.json"))
    #expect(!codexHooksInstalled(configTOML: state.replacingOccurrences(of: ":0:1", with: ":0:0"), hooksJSON: json, hooksPath: "/h.json"))
}

@Test(.enabled(if: nodePath != nil, "needs node")) func openCodesBackgroundAgentsGoOnAfterTheParent() throws {
    let start = """
    {"type": "session.created", "data": {"sessionID": "k", "parentID": "m"}},
     {"type": "session.execution.started", "data": {"sessionID": "m"}},
     {"type": "session.execution.started", "data": {"sessionID": "k"}},
     {"type": "session.tool.called", "data": {"sessionID": "k", "id": "b1"}},
    """
    let kid = "opencode-m~agent-k,opencode-m~agent-k~tool-b1"
    // The parent finishing leaves a subagent it started in the background at work.
    #expect(try drivePlugin("[" + start + #"{"type": "session.execution.succeeded", "data": {"sessionID": "m"}},"#
        + #"{"type": "session.execution.succeeded", "data": {"sessionID": "k"}}]"#, mode: "v2").suffix(3) == [kid, "", ""])
    // Esc, or the session going, ends them too.
    #expect(try drivePlugin("[" + start + #"{"type": "session.execution.interrupted", "data": {"sessionID": "m", "reason": "user"}}]"#,
                            mode: "v2").suffix(2) == ["opencode-m~stopped", ""])
    #expect(try drivePlugin("[" + start + #"{"type": "session.deleted", "data": {"sessionID": "m"}}]"#, mode: "v2").suffix(2) == ["", ""])
    // 2.x says which call asks: with two open, that one stands still.
    let two = #"[{"type": "session.execution.started", "data": {"sessionID": "m"}},"#
        + #"{"type": "session.tool.called", "data": {"sessionID": "m", "id": "a"}}, {"type": "session.tool.called", "data": {"sessionID": "m", "id": "b"}},"#
        + #"{"type": "permission.asked", "data": {"id": "p", "sessionID": "m", "source": {"type": "tool", "id": "b"}}}]"#
    #expect(try drivePlugin(two, mode: "v2").suffix(2) == ["opencode-m,opencode-m~tool-a,opencode-m~wait", ""])
}

// OpenCode 1.x loads the file once for every project it serves, and can be
// quit in the middle of a build, which left the two-hour marker behind.
@Test(.enabled(if: nodePath != nil, "needs node")) func openCodeOneKeepsProjectsApartAndCleansUpWhenItQuits() throws {
    let home = scratch("ocquit"), dir = home + "/.claude/ephedrine/sessions"
    let ask = #"{"event": {"type": "permission.asked", "properties": {"id": "p", "sessionID": "m"}}}"#
    let build = #"{"hook": "tool.execute.before", "input": {"tool": "bash", "sessionID": "m", "callID": "c"}}"#
    #expect(try drivePlugin("[" + build + "]", mode: "server", home: home).first == "opencode-m,opencode-m~tool-c")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir) == [])
    _ = try drivePlugin("[" + ask + "]", mode: "server", home: home)
    #expect(try String(contentsOfFile: dir + "/opencode-m~wait", encoding: .utf8).hasSuffix(" question One\n"))
}
