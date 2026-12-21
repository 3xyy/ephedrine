import Foundation

// Pure pieces of the first-run setup screen.

/// What macOS says about controlling another app (Automation), from
/// AEDeterminePermissionToAutomateTarget's result.
public enum AutomationPermission: Equatable {
    case granted, denied, notAsked, appNotRunning, unknown
}

public func automationPermission(_ status: Int32) -> AutomationPermission {
    switch status {
    case 0:     return .granted
    case -1743: return .denied          // errAEEventNotPermitted
    case -1744: return .notAsked        // errAEEventWouldRequireUserConsent
    case -600:  return .appNotRunning   // procNotFound
    default:    return .unknown
    }
}

/// The Claude Code events `ephedrine setup` hooks (scripts/ephedrine, edit_hooks).
/// PostToolUseFailure and Interrupt go in too where Claude Code is new enough.
public let claudeHookEvents = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
                               "SubagentStart", "SubagentStop", "Notification"]

/// Whether ~/.claude/settings.json runs our hook script on every event in
/// claudeHookEvents. A setup from before 1.3.5 has no Notification hook (1.2.2:
/// no subagent events), so it counts as missing and the setup screen offers the command again.
public func claudeHooksInstalled(settingsJSON: String?) -> Bool {
    guard let data = settingsJSON?.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let hooks = root["hooks"] as? [String: Any] else { return false }
    return claudeHookEvents.allSatisfy { event in
        (hooks[event] as? [[String: Any]] ?? []).contains { group in
            (group["hooks"] as? [[String: Any]] ?? []).contains {
                ($0["command"] as? String)?.contains("/.claude/ephedrine/hook.sh") == true
            }
        }
    }
}

/// The Codex events `ephedrine agents` hooks (scripts/ephedrine, codex_hooks):
/// Claude Code's set plus Interrupt, which Codex fires on Esc.
public let codexHookEvents = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "SessionEnd", "Interrupt",
                              "SubagentStart", "SubagentStop"]

/// Codex's own key for each hook event (hook_event_key_label in codex-rs).
private let codexEventKeys = ["UserPromptSubmit": "user_prompt_submit", "PreToolUse": "pre_tool_use",
                              "PostToolUse": "post_tool_use", "PermissionRequest": "permission_request", "Stop": "stop", "SessionEnd": "session_end",
                              "Interrupt": "interrupt", "SubagentStart": "subagent_start", "SubagentStop": "subagent_stop"]

/// Whether Codex runs our hook on every event in codexHookEvents: each one is
/// in ~/.codex/hooks.json (or, without that file, in config.toml), and
/// config.toml trusts it at the place it's at now. Codex trusts a hook by its
/// position ("<file>:<event>:<group>:0"), so if a group before ours went away,
/// ours moved up, isn't trusted any more, and never runs. Ours are found by
/// what's in them, not between markers: Codex adds its own tables after ours.
public func codexHooksInstalled(configTOML: String?, hooksJSON: String? = nil,
                                configPath: String = "", hooksPath: String = "") -> Bool {
    guard let text = configTOML else { return false }
    let ours = "/.claude/ephedrine/hook.sh"
    var jsonEvents: [String: Any] = [:]
    if let data = hooksJSON?.data(using: .utf8),
       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        jsonEvents = root["hooks"] as? [String: Any] ?? [:]
    }
    let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    let isHeader = { (l: String) in l.hasPrefix("[") }
    return codexHookEvents.allSatisfy { event in
        let key = codexEventKeys[event] ?? event
        let groups = jsonEvents[event] as? [[String: Any]] ?? []
        for (g, group) in groups.enumerated() {
            let handlers = group["hooks"] as? [[String: Any]] ?? []
            if let h = handlers.firstIndex(where: { ($0["command"] as? String)?.contains(ours) == true }) {
                return text.contains("[hooks.state.\"\(hooksPath):\(key):\(g):\(h)\"]")
            }
        }
        // In config.toml: [[hooks.Event]], then a [[hooks.Event.hooks]] running our script.
        var group = -1, handler = -1
        var inOurs = false
        for l in lines {
            if l == "[[hooks.\(event)]]" { group += 1; handler = -1; inOurs = false }
            else if l == "[[hooks.\(event).hooks]]" { handler += 1; inOurs = true }
            else if isHeader(l) { inOurs = false }
            else if inOurs, l.contains(ours) {
                return text.contains("[hooks.state.\"\(configPath):\(key):\(group):\(handler)\"]")
            }
        }
        return false
    }
}

/// Whether the OpenCode plugin file is ours (~/.config/opencode/plugins/ephedrine.js).
public func opencodePluginInstalled(pluginJS: String?) -> Bool {
    pluginJS?.hasPrefix("// ephedrine-opencode-plugin") == true
}

/// Where another agent's hooks stand: not on this Mac, there without ours, or set up.
public enum AgentHookState: Equatable, Sendable {
    case absent, needsSetup, ready
    public init(present: Bool, hooked: Bool) { self = hooked ? .ready : (present ? .needsSetup : .absent) }
    public var label: String {
        switch self {
        case .absent: return "Not on this Mac"
        case .needsSetup: return "Run “ephedrine agents” in Terminal"
        case .ready: return "Reports when it's working"
        }
    }
}
