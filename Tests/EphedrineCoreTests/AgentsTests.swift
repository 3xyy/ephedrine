import Testing
@testable import EphedrineCore

// Command lines below are real ones from the owner's Mac (2026-12-21), or the
// way each agent's installer starts it.

@Test func recognizesCodingAgentsByCommandLine() {
    #expect(codingAgent(args: "/Users/uv/.local/bin/claude --session-id be589dbd-c498 --settings x.json") == .claude)
    #expect(codingAgent(args: "claude bg-pty-host --bg-pty-host /tmp/cc-daemon-501/x.sock 200 50") == .claude)
    #expect(codingAgent(args: "/Users/uv/.codex/packages/app-server-daemon/releases/0.179.0-aarch64-apple-darwin/bin/codex app-server --listen unix://") == .codex)
    #expect(codingAgent(args: "node /opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js") == .codex)
    #expect(codingAgent(args: "/Users/uv/.opencode/bin/opencode serve --service") == .opencode)
    #expect(codingAgent(args: "opencode") == .opencode)
    #expect(codingAgent(args: "node /opt/homebrew/bin/gemini -p hi") == .gemini)
    #expect(codingAgent(args: "/opt/homebrew/opt/python@3.12/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python /Users/x/.local/bin/aider --model sonnet") == .aider)
    #expect(codingAgent(args: "python3 -m aider") == .aider)
    #expect(codingAgent(args: "node /usr/local/lib/node_modules/@sourcegraph/amp/dist/main.js") == .amp)
    #expect(codingAgent(args: "/Users/x/.local/bin/cursor-agent --resume") == .cursor)
    #expect(codingAgent(ProcText(comm: "/Applications/T3 Code.app/Contents/Resources/bin/codex", args: "/Applications/T3 Code.app/Contents/Resources/bin/codex app-server")) == .codex)
}

// Review 2026-12-21: other tools with an agent's name, and desktop apps.
@Test func toolsThatShareAnAgentsNameAreNotAgents() {
    #expect(codingAgent(args: "/usr/local/bin/copilot svc deploy --name api") == nil)          // AWS Copilot
    #expect(codingAgent(args: "node /opt/homebrew/bin/copilot") == .copilot)                    // GitHub Copilot CLI
    #expect(codingAgent(args: "/opt/homebrew/bin/copilot --resume") == .copilot)                // Homebrew's is native
    #expect(codingAgent(args: "copilot") == .copilot)
    #expect(codingAgent(args: "node /opt/homebrew/lib/node_modules/@github/copilot/index.js") == .copilot)
    #expect(codingAgent(args: "/opt/homebrew/bin/goose postgres user=x up") == nil)            // the migration tool
    #expect(codingAgent(args: "/opt/homebrew/bin/goose up") == nil)
    #expect(codingAgent(args: "/opt/homebrew/bin/goose session") == .goose)
    #expect(codingAgent(args: "goose --debug session") == .goose && codingAgent(args: "goose acp") == .goose)
    #expect(codingAgent(args: "goose -dir db/run postgres user=x up") == nil && codingAgent(args: "goose -v") == nil)
    #expect(codingAgent(args: "goose create session sql") == nil)   // a migration called "session"
    #expect(codingAgent(args: "goose") == .goose)
    #expect(codingAgent(ProcText(comm: "/Applications/Codex.app/Contents/MacOS/Codex",
                                 args: "/Applications/Codex.app/Contents/MacOS/Codex")) == nil)
    #expect(codingAgent(ProcText(comm: "/Applications/Codex.app/Contents/Frameworks/Codex Helper (Renderer).app/Contents/MacOS/Codex Helper (Renderer)",
                                 args: "/Applications/Codex.app/Contents/Frameworks/Codex Helper (Renderer).app/Contents/MacOS/Codex Helper (Renderer) --type=renderer")) == nil)
    #expect(codingAgent(ProcText(comm: "/Applications/Codex.app/Contents/Resources/codex",
                                 args: "/Applications/Codex.app/Contents/Resources/codex app-server")) == .codex)
    #expect(codingAgent(args: "/Applications/Qwen.app/Contents/MacOS/Qwen") == nil)
    #expect(codingAgent(args: "/Applications/Goose.app/Contents/MacOS/goose") == nil)            // an app named like the CLI
    #expect(codingAgent(args: "/Applications/X.app/Contents/Frameworks/Helpers/codex --type=gpu") == nil)
    #expect(codingAgent(args: "/usr/local/bin/Codex") == nil)   // names are exact
}

@Test func helpersAndLookalikesAreNotAgents() {
    #expect(codingAgent(args: "/Users/uv/.local/bin/claude --chrome-native-host") == nil)
    #expect(codingAgent(args: "/Applications/cmux.app/Contents/Resources/bin/cmux hooks claude inbox-wait") == nil)
    #expect(codingAgent(args: "/Users/uv/.cache/opencode/bin/opencode-pty/0.6.1-b1d093db7b4673a3/opencode-pty daemon") == nil)
    #expect(codingAgent(args: "vim notes-about-codex.md") == nil)
    #expect(codingAgent(args: "deno run --allow-net server.ts") == nil)
    #expect(codingAgent(args: "node server.js") == nil)
    #expect(codingAgent(args: "/Applications/Claude.app/Contents/MacOS/Claude") == nil)   // the desktop app itself
}

// The owner's OpenCode TUI sat on ttys000 for days and counted as "a Terminal
// command is running" (held the Mac an hour at a time on battery in Dec 2026).
@Test func terminalDetectorLeavesAgentTerminalsAlone() {
    #expect(!interactiveShellRunningCommand(psLines: ["ttys000 59773 59773 opencode"]))
    #expect(!interactiveShellRunningCommand(psLines: ["ttys004 100 100 node /opt/homebrew/bin/gemini",
                                                      "ttys004 100 100 npm test"]))   // a tool the agent runs
    #expect(interactiveShellRunningCommand(psLines: ["ttys001 200 200 npm run build"]))
    #expect(interactiveShellRunningCommand(psLines: ["ttys000 59773 59773 opencode", "ttys001 200 200 make"]))
}

@Test func appsHostingAnyAgentAreKeptRunning() {
    let pids = claudePids(psLines: ["  52877 /opt/homebrew/bin/codex app-server", "  900 /usr/bin/vim x",
                                    "  901 /Users/uv/.local/bin/claude"])
    #expect(pids == [52877, 901])
}

@Test func batteryPauseStopsEveryAgent() {
    let procs = [ProcEntry(pid: 10, ppid: 1, start: 1), ProcEntry(pid: 11, ppid: 10, start: 1),
                 ProcEntry(pid: 12, ppid: 11, start: 1), ProcEntry(pid: 13, ppid: 12, start: 1),
                 ProcEntry(pid: 20, ppid: 1, start: 1)]
    let info: [Int32: ProcText] = [
        10: ProcText(comm: "/Applications/cmux.app/Contents/MacOS/cmux", args: "cmux"),
        11: ProcText(comm: "-zsh", args: "-zsh"),
        12: ProcText(comm: "/opt/homebrew/bin/codex", args: "codex"),
        13: ProcText(comm: "/bin/bash", args: "bash -c npm test"),
        20: ProcText(comm: "/usr/bin/vim", args: "vim")]
    let plan = claudePausePlan(procs: procs, info: info, selfPID: 999).map(\.pid)
    #expect(plan == [12, 13, 11])   // the agent and what it runs, then its shell (stopped first, resumed last)
}

@Test func sessionMarkersNameTheirAgent() {
    #expect(agentForSession("2c7e51b8-1d2e-4f3a-9b4c-6d7e8f9a0b1c") == .claude)
    #expect(agentForSession("codex-019b2c1e-aaaa") == .codex)
    #expect(agentForSession("opencode-ses_abc") == .opencode)
    #expect(workingStatus(sessions: ["a"]) == "Awake, Claude is working")
    #expect(workingStatus(sessions: ["a", "b"]) == "Awake, Claude is working (2 sessions)")
    #expect(workingStatus(sessions: ["codex-1"]) == "Awake, Codex is working")
    #expect(workingStatus(sessions: ["a", "codex-1", "opencode-2"]) == "Awake, Claude Code, Codex and OpenCode are working (3 sessions)")
    #expect(workingStatus(sessions: []) == "")
}

@Test func psCPUTimeFormats() {
    #expect(parseCPUTime("0:01.23") == 1.23)
    #expect(parseCPUTime("12:03.45") == 723.45)
    #expect(parseCPUTime("1:02:03.45") == 3723.45)
    #expect(parseCPUTime("2-01:02:03.45") == 2 * 86400 + 3723.45)
    #expect(parseCPUTime("x") == nil)
    #expect(parseCPUTime("12") == nil)
    #expect(parseProcCPU(psLines: ["  59773 25718   2:10.50 opencode", "bad line"])
            == [ProcCPU(pid: 59773, ppid: 25718, cpu: 130.5, args: "opencode")])
}

@Test func agentBusyByProcessorUse() {
    var a = AgentActivity()
    func aider(_ cpu: Double, child: Double? = nil) -> [ProcCPU] {
        var l = [ProcCPU(pid: 1, ppid: 0, cpu: 5000, args: "launchd"),
                 ProcCPU(pid: 50, ppid: 1, cpu: cpu, args: "python3 /Users/x/.local/bin/aider")]
        if let c = child { l.append(ProcCPU(pid: 51, ppid: 50, cpu: c, args: "pytest")) }
        return l
    }
    #expect(a.needsBaseline(uptime: 100))
    #expect(a.busy(aider(10), uptime: 100, skip: []) == nil)        // nothing to compare with yet
    #expect(!a.needsBaseline(uptime: 130))
    #expect(a.busy(aider(10.6), uptime: 130, skip: []) == [])       // 2% of a core: idle
    #expect(a.busy(aider(10.6, child: 2), uptime: 160, skip: []) == [.aider])   // a tool it started: its tree
    #expect(a.busy(aider(12.6, child: 2), uptime: 190, skip: [.aider]) == [])   // reports through hooks instead
    #expect(a.busy(aider(20), uptime: 190 + AgentActivity.maxGap + 1, skip: []) == nil)   // too long ago (or a sleep)
}

@Test func agentTreeIsMeasuredAsOne() {
    // A node wrapper and the native binary it starts are one Codex: 1 s each in
    // 30 s is 6.7% together, below 5% apart.
    var a = AgentActivity()
    func codex(_ c: Double) -> [ProcCPU] {
        [ProcCPU(pid: 90, ppid: 1, cpu: c, args: "codex"),   // native, lower pid than its parent
         ProcCPU(pid: 300, ppid: 1, cpu: c, args: "node /opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js")]
            .map { $0.pid == 90 ? ProcCPU(pid: 90, ppid: 300, cpu: $0.cpu, args: $0.args) : $0 }
    }
    _ = a.busy(codex(0), uptime: 0, skip: [])
    #expect(a.busy(codex(1), uptime: 30, skip: []) == [.codex])
}

@Test func theLogNamesASessionByItsOwnId() {
    #expect(shortSessionID("0a1b2c3d-1111-4222-8333-444455556666") == "0a1b2c3d")
    #expect(shortSessionID("codex-0e1f2a3b-1111-4222-8333-444455556666") == "0e1f2a3b")
    #expect(shortSessionID("opencode-ses_0a0b0c0dffeeZZ") == "ses_0a0b0c0d")
}
