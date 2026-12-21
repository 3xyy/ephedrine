import Foundation
import EphedrineCore

// Codex and OpenCode report through hooks `ephedrine agents` installs; other
// coding agents are judged by how busy they keep the processor (the "agents"
// detector).


private func onPath(_ name: String) -> Bool {
    ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.opencode/bin", "\(home)/.bun/bin",
     "\(home)/.npm-global/bin"].contains { fm.isExecutableFile(atPath: "\($0)/\(name)") }
}

/// Codex's and OpenCode's hooks: there at all, and whether ours are in. Reads
/// a few small files; fine on any thread.
func agentHookStates() -> [(agent: CodingAgent, state: AgentHookState)] {
    let codex = "\(home)/.codex"
    let codexHooked = codexHooksInstalled(
        configTOML: try? String(contentsOfFile: codex + "/config.toml", encoding: .utf8),
        hooksJSON: try? String(contentsOfFile: codex + "/hooks.json", encoding: .utf8),
        configPath: codex + "/config.toml", hooksPath: codex + "/hooks.json")
    let opencode = "\(home)/.config/opencode"
    let opencodeHooked = opencodePluginInstalled(
        pluginJS: try? String(contentsOfFile: opencode + "/plugins/ephedrine.js", encoding: .utf8))
    return [(.codex, AgentHookState(present: fm.fileExists(atPath: codex) || onPath("codex"), hooked: codexHooked)),
            (.opencode, AgentHookState(present: fm.fileExists(atPath: opencode) || onPath("opencode"), hooked: opencodeHooked))]
}

/// Agents whose sessions show up as markers: Claude Code always (its hooks,
/// and its screen), Codex and OpenCode once set up.
func hookedAgents() -> Set<CodingAgent> {
    Set([.claude] + agentHookStates().filter { $0.state == .ready }.map(\.agent))
}

/// The "agents" detector: an agent without hooks counts while its process
/// tree keeps at least AgentActivity.busyShare of a core busy. With no
/// recent sample to compare with, it takes one, waits 3 s and takes another
/// (detectors run off the main thread, one scan at a time).
final class AgentProbe {
    private var activity = AgentActivity()
    private let lock = NSLock()
    private(set) var lastBusy: [CodingAgent] = []

    func busy(_ ps: PSCache) -> Bool {
        let skip = hookedAgents()
        let format = "pid=,ppid=,time=,args="
        var procs = parseProcCPU(psLines: ps.lines(format))
        // Nothing to measure: no agent here that lacks hooks.
        guard procs.contains(where: { p in codingAgent(args: p.args).map { !skip.contains($0) } ?? false }) else {
            lock.lock(); lastBusy = []; lock.unlock()
            return false
        }
        lock.lock()
        let up = ProcessInfo.processInfo.systemUptime
        if activity.needsBaseline(uptime: up) {
            _ = activity.busy(procs, uptime: up, skip: skip)
            lock.unlock()
            Thread.sleep(forTimeInterval: 3)
            procs = parseProcCPU(psLines: runTool("/bin/ps", ["-axo", format]).split(separator: "\n").map(String.init))
            lock.lock()
        }
        let found = activity.busy(procs, uptime: ProcessInfo.processInfo.systemUptime, skip: skip) ?? []
        lastBusy = found
        lock.unlock()
        return !found.isEmpty
    }
}

let agentProbe = AgentProbe()
