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
private func run(_ exe: String, _ args: [String], home: String, path: String = "/usr/bin:/bin") -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    // No Homebrew in PATH for the setup script: whether codex or opencode is
    // installed on this Mac mustn't change what the tests see.
    p.environment = ["HOME": home, "PATH": path]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

private func ephedrine(_ args: [String], home: String) -> String {
    run("/bin/bash", [repo.appendingPathComponent("scripts/ephedrine").path] + args, home: home)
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
    let out = ephedrine(["agents"], home: home)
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
    ephedrine(["uninstall"], home: home)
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
    let full = "# ephedrine-codex-hooks begin\n" + block + "\n" + state + "\n# ephedrine-codex-hooks end\n"
    #expect(codexHooksInstalled(configTOML: full, configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: full.replacingOccurrences(of: "[[hooks.Interrupt]]", with: ""), configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: full.replacingOccurrences(of: ":interrupt:0:0", with: ":interrupt:1:0"), configPath: "/c.toml"))
    // Someone else's PreToolUse group above our block moves ours to group 1.
    #expect(!codexHooksInstalled(configTOML: "[[hooks.PreToolUse]]\n" + full, configPath: "/c.toml"))
    #expect(!codexHooksInstalled(configTOML: block, configPath: "/c.toml"))   // not ours: no block
    #expect(!codexHooksInstalled(configTOML: nil))
}

// ── The OpenCode plugin, driven by node with OpenCode's events ──

private let nodePath = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }

private let driver = """
import * as fs from "node:fs";
const [plugin, stepsFile, mode] = process.argv.slice(2);
const mod = await import(plugin);
const steps = JSON.parse(fs.readFileSync(stepsFile, "utf8"));
const dir = process.env.HOME + "/.claude/ephedrine/sessions";
const snap = () => { let n = []; try { n = fs.readdirSync(dir).sort(); } catch (_) {} return n.join(","); };
const out = [];
if (mode === "v2") {
  // OpenCode 2.x: default export's setup(api), events from api.event.subscribe().
  let done; const finished = new Promise((r) => (done = r));
  const api = { event: { subscribe: async function* () { for (const s of steps) { yield s.event ?? s; out.push(snap()); } done(); } } };
  const dispose = mod.default.setup(api);
  await finished; await dispose();
} else {
  // OpenCode 1.19 calls default.server(input); older ones every export, the named one too.
  const h = mode === "server" ? await mod.default.server({}) : await mod.Ephedrine({});
  for (const s of steps) { if (s.hook) await h[s.hook](s.input); else await h.event({ event: s.event }); out.push(snap()); }
}
console.log(out.join("\\n"));
"""

private func drivePlugin(_ steps: String, mode: String) throws -> [String] {
    let home = scratch("ocplug")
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
        "",          // Esc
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
        "opencode-ses_main",          // Esc: the idle that follows ends the turn
        "opencode-ses_main,opencode-ses_v2",
        "opencode-ses_v2",
        "",
        ""]
    for mode in ["v1", "server"] { #expect(try drivePlugin(steps, mode: mode) == expected, "\(mode)") }
    #expect(agentForSession("opencode-ses_main") == .opencode)
}
