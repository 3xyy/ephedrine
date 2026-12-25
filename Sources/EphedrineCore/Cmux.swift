import Foundation

// ── cmux, the Ghostty-based terminal, as a second place Claude Code runs ──
// The app drives cmux's CLI (Ephedrine/Cmux.swift); these are the pure parts.
// Formats are cmux 0.65.2's, pinned from its CLI and socket source and from a
// live access-denied run (task 12 report).

/// One terminal surface: a tab inside a cmux pane.
public struct CmuxSurface: Equatable {
    public let id: String      // the surface's UUID, stable while it's open
    public let label: String   // "workspace › tab title", for the log
    public init(id: String, label: String) { self.id = id; self.label = label }
}

/// Every window's tree as JSON, with UUIDs. The default ids are refs like
/// "surface:3", which renumber as tabs open and close, so never type by them.
public let cmuxListArgs = ["--json", "--id-format", "uuids", "tree", "--all"]

public func cmuxReadArgs(_ id: String) -> [String] { ["read-screen", "--surface", id] }

/// Without force, cmux itself refuses to type over a half-written prompt or
/// into an open question. The text goes after "--" so it can't read as a flag.
public func cmuxSendArgs(_ id: String, _ text: String, force: Bool) -> [String] {
    ["send", "--surface", id] + (force ? ["--force"] : []) + ["--", text]
}

public func cmuxEnterArgs(_ id: String, force: Bool) -> [String] {
    ["send-key", "--surface", id] + (force ? ["--force"] : []) + ["enter"]
}

/// A new line in Claude Code's prompt. Not forced: an open question refuses it.
public func cmuxNewlineArgs(_ id: String) -> [String] { ["send-key", "--surface", id, "ctrl+j"] }
/// The text comes through stdin.
public func cmuxPasteArgs(_ id: String) -> [String] { ["paste", "--surface", id, "--force"] }
public func cmuxKeyArgs(_ id: String, _ key: String) -> [String] { ["send-key", "--surface", id, "--force", key] }

/// The bottom of a pane, whatever the owner has scrolled to: with --lines,
/// read-screen takes the last N lines of the whole buffer (scrollback plus the
/// live screen). cmux captures the whole buffer either way, so a roomy N costs
/// nothing more and leaves space for blank rows under the cursor.
public func cmuxLiveTailArgs(_ id: String) -> [String] { ["read-screen", "--surface", id, "--lines", "100"] }

/// What a surface's prompt holds on its live screen (cmux reads the bottom of
/// the terminal for this, not the part the owner may have scrolled to). nil
/// unless `id` is a UUID: without a surface, cmux answers for the focused one.
public func cmuxInputStateArgs(_ id: String) -> [String]? {
    guard UUID(uuidString: id) != nil,
          let data = try? JSONSerialization.data(withJSONObject: ["surface_id": id]),
          let params = String(data: data, encoding: .utf8) else { return nil }
    return ["rpc", "surface.input_state", params]
}

/// `cmux rpc surface.input_state`, cmux 0.65.2: `state` is "empty", "draft",
/// "dialog" (a question, permission ask or menu with its key hint) or "unknown"
/// (no agent prompt on screen); `agent` says cmux's hooks report an agent there.
public struct CmuxInputState: Equatable {
    public enum Prompt: Equatable { case empty, draft, dialog, unknown }
    public let prompt: Prompt
    public let agent: Bool
    public let terminal: Bool
    public let working: Bool
    public init(prompt: Prompt, agent: Bool, terminal: Bool, working: Bool = false) {
        self.prompt = prompt; self.agent = agent; self.terminal = terminal; self.working = working
    }
}

/// nil when the output isn't an input_state result (an error, or garbage).
public func parseCmuxInputState(_ output: String) -> CmuxInputState? {
    guard let data = output.data(using: .utf8),
          let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let state = d["state"] as? String else { return nil }
    let prompt: CmuxInputState.Prompt
    switch state {
    case "empty": prompt = .empty
    case "draft": prompt = .draft
    case "dialog": prompt = .dialog
    default: prompt = .unknown
    }
    return CmuxInputState(prompt: prompt, agent: d["agent"] as? Bool ?? false, terminal: d["terminal"] as? Bool ?? false, working: d["lifecycle"] as? String == "running")
}

public enum CmuxTypePurpose: Equatable {
    case continuePrompt    // "continue" after an API error or a usage-limit reset
    case limitMenuAnswer   // a number picking the "wait" option of Claude Code's limit menu
}

public enum CmuxTypeDecision: Equatable { case send, force, skip(String) }

/// What a send is answering, checked once more on the pane's live tail
/// (cmuxLiveTailShows) right before typing.
public enum CmuxLiveTrigger: Equatable {
    case apiError                 // "continue" for an unanswered API error
    case apiErrorAfterOurSleep    // the same, "went to sleep" included: a battery pause slept the Mac
    case limitMenu(LimitChoice)   // this "wait" option of Claude Code's usage-limit menu
    case limitReset(chatStopped: Bool)   // "continue" once a usage limit has reset; true: its transcript says it stands still
    case usagePauseOver           // "continue" where Ephedrine stopped a session at a usage level

    public var purpose: CmuxTypePurpose {
        if case .limitMenu = self { return .limitMenuAnswer }
        return .continuePrompt
    }
    /// The log's reason when the live tail doesn't show it.
    public var missing: String {
        switch self {
        case .apiError, .apiErrorAfterOurSleep: return "the live screen doesn't show an unanswered API error"
        case .limitMenu: return "menu on screen isn't the usage-limit menu"
        case .limitReset(let known): return "the live screen isn't " + (known ? "at an empty prompt" : "the usage limit at an empty prompt")
        case .usagePauseOver: return "the live screen isn't a paused session at an empty prompt"
        }
    }
}

/// A numbered option line of a select menu, box borders allowed ("│ ❯ 1. Yes │").
private func liveOption(_ raw: String) -> (cursor: Bool, number: String, label: String)? {
    let s = raw.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "│┃")))
    guard let g = regexGroups("^([❯›▸▶]?)\\s*([1-9])[.)]\\s+(\\S.*?)$", s) else { return nil }
    return (!g[1].isEmpty, g[2], g[3])
}

/// Whether the pane's live tail (the bottom of its buffer, from
/// cmuxLiveTailArgs) still shows what the scan saw. Trailing blank rows are
/// dropped first. A menu answer needs the usage-limit text, then a single
/// menu below it (one selection cursor, no repeated numbers, at most a footer
/// after it) offering the chosen option; a permission prompt or any other
/// question at the bottom fails that. "continue" needs no menu or question
/// at the bottom at all.
public func cmuxLiveTailShows(_ trigger: CmuxLiveTrigger, in tail: String) -> Bool {
    var lines = tail.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let blank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    while let last = lines.last, blank(last) { lines.removeLast() }
    lines = Array(lines.suffix(60))
    let text = lines.joined(separator: "\n")
    let menuOpen = lines.suffix(20).contains { liveOption($0)?.cursor == true }
    switch trigger {
    case .apiError, .apiErrorAfterOurSleep:
        return !menuOpen && claudeErrorStatus(text, sleepWasOurs: trigger == .apiErrorAfterOurSleep) == .unanswered
    case .limitReset(let known):
        return !menuOpen && (known || usageLimitVisible(text)) && limitPromptFree(text)
    case .usagePauseOver:
        return !menuOpen && usagePauseAtPrompt(text)
    case .limitMenu(let choice):
        let recent = Array(lines.suffix(25))
        guard let h = recent.lastIndex(where: { usageLimitVisible($0) }) else { return false }
        let after = Array(recent[(h + 1)...])
        let opts = after.indices.compactMap { i in liveOption(after[i]).map { (i, $0) } }
        guard let lastOption = opts.last?.0,
              opts.filter({ $0.1.cursor }).count == 1,
              Set(opts.map { $0.1.number }).count == opts.count,
              after[(lastOption + 1)...].filter({ !blank($0) }).count <= 3 else { return false }
        let menu = opts.map { "\($0.1.cursor ? "❯" : " ") \($0.1.number). \($0.1.label)" }.joined(separator: "\n")
        return limitMenuChoice(menu) == choice
    }
}

/// Whether a pane's live tail (cmuxLiveTailArgs) shows Claude working at its
/// bottom. Trailing blank rows (under the cursor of a screen that isn't full)
/// are dropped first, or the bottom would always look idle.
public func cmuxLiveTailWorking(_ tail: String) -> Bool {
    var lines = tail.split(separator: "\n", omittingEmptySubsequences: false)
    while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
    return claudeWorkingVisible(lines.joined(separator: "\n"))
}

/// cmux's scan reads the part of a pane the owner may have scrolled to, so
/// Claude working there could be old text. When cmux panes are the only sign
/// of Claude working, a pane counts only once a read of its live tail shows it
/// too. Each pane's answer is kept a minute, so that read happens at
/// most once a minute per pane. continueQueue only.
public struct CmuxWorkingCheck {
    public static let every: TimeInterval = 60
    private var answers: [String: (at: Date, working: Bool)] = [:]
    public init() {}

    /// Whether any of `candidates` (pane keys whose scan shows Claude working)
    /// is working at its live tail. `readTail` reads one pane's live tail and
    /// says whether it shows Claude working, nil when there's no answer. No
    /// answer counts as not working for the minute, and the panes after it
    /// wait for the next scan, so a stalled cmux can't hold up the scan.
    public mutating func anyWorking(_ candidates: [String], now: Date, readTail: (String) -> Bool?) -> Bool {
        answers = answers.filter { now.timeIntervalSince($0.value.at) < Self.every }
        if candidates.contains(where: { answers[$0]?.working == true }) { return true }
        for key in candidates where answers[key] == nil {
            let working = readTail(key)
            answers[key] = (now, working ?? false)
            if working == true { return true }
            if working == nil { break }
        }
        return false
    }

    public mutating func forget() { answers.removeAll() }
}

/// The last word before typing into a cmux pane, from its live input state
/// read right before. "continue" goes only into an empty Claude Code prompt,
/// with cmux's own draft and dialog guard still on. A menu answer is forced
/// past that guard (which sees the menu as an open question), and only while
/// a menu or question is open. Anything else, or no answer, types nothing.
public func cmuxTypeDecision(state: CmuxInputState?, purpose: CmuxTypePurpose) -> CmuxTypeDecision {
    guard let state else { return .skip("couldn't read what its live screen shows") }
    guard state.terminal else { return .skip("it isn't a terminal") }
    guard state.agent else { return .skip("cmux doesn't report Claude Code running in it") }
    switch (purpose, state.prompt) {
    case (.continuePrompt, .empty): return .send
    case (.limitMenuAnswer, .dialog): return .force
    case (_, .draft): return .skip("someone is typing in its prompt")
    case (.continuePrompt, .dialog): return .skip("a question or menu is open")
    case (.limitMenuAnswer, .empty): return .skip("no menu is open on its live screen")
    case (_, .unknown): return .skip("no Claude Code prompt on its live screen")
    }
}

/// Terminal surfaces from `cmux --json --id-format uuids tree --all`
/// (windows › workspaces › panes › surfaces). Browser and other surfaces are
/// left out, and so is anything without a UUID. Any other shape gives none.
public func parseCmuxSurfaces(_ output: String) -> [CmuxSurface] {
    guard let data = output.data(using: .utf8),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let windows = root["windows"] as? [[String: Any]] else { return [] }
    func title(_ d: [String: Any]) -> String {
        ((d["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var seen = Set<String>()
    var res: [CmuxSurface] = []
    for window in windows {
        for ws in window["workspaces"] as? [[String: Any]] ?? [] {
            for pane in ws["panes"] as? [[String: Any]] ?? [] {
                for s in pane["surfaces"] as? [[String: Any]] ?? [] {
                    guard s["type"] as? String == "terminal", let id = s["id"] as? String,
                          UUID(uuidString: id) != nil, seen.insert(id).inserted else { continue }
                    res.append(CmuxSurface(id: id, label: [title(ws), title(s)].filter { !$0.isEmpty }.joined(separator: " › ")))
                }
            }
        }
    }
    return res
}

/// Where a pane is now, from the same listing. A pane keeps its id when it's
/// moved to another workspace; the workspace in its shell's environment stays the old one.
public func cmuxWhere(_ output: String, surface: String) -> (window: String, workspace: String)? {
    guard let root = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else { return nil }
    func list(_ d: [String: Any], _ k: String) -> [[String: Any]] { d[k] as? [[String: Any]] ?? [] }
    for w in list(root, "windows") {
        for ws in list(w, "workspaces") {
            for s in list(ws, "panes").flatMap({ list($0, "surfaces") }) where (s["id"] as? String)?.uppercased() == surface.uppercased() {
                guard let window = w["id"] as? String, let workspace = ws["id"] as? String,
                      UUID(uuidString: window) != nil, UUID(uuidString: workspace) != nil else { return nil }
                return (window, workspace)
            }
        }
    }
    return nil
}

/// What cmux's socket says to Ephedrine. `failed` carries cmux's own error
/// line for anything that isn't about access (socket off, overloaded, quitting).
public enum CmuxAccess: Equatable { case notInstalled, denied, needsPassword, badPassword, failed(String), ok }

/// The exit code the app's runner reports when the CLI couldn't be started.
public let cmuxLaunchFailed: Int32 = -1

/// The socket's answer, from one CLI run's exit code and output (stderr and
/// stdout). The error text decides, not just the exit code: the access-denied
/// line has been seen with exit 0. Only the CLI's own "Error:" lines count,
/// so a tab titled "Invalid password" in a good listing changes nothing.
/// Any other failure is `failed` with cmux's first error line.
public func cmuxAccess(exitCode: Int32, output: String) -> CmuxAccess {
    if exitCode == cmuxLaunchFailed { return .notInstalled }
    let errorLines = output.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { $0.hasPrefix("Error:") || $0.hasPrefix("ERROR:") }
    let errors = errorLines.joined(separator: "\n").lowercased()
    // "only processes started inside cmux can connect": Automation is on its default
    if errors.contains("access denied") || errors.contains("unable to verify client process") { return .denied }
    if errors.contains("invalid password") || errors.contains("auth_failed") { return .badPassword }
    // no password sent, or password mode is on but none is set in cmux
    if errors.contains("authentication required") || errors.contains("auth_required")
        || errors.contains("no socket password is configured") || errors.contains("auth_unconfigured") {
        return .needsPassword
    }
    if exitCode == 0 { return .ok }
    guard var line = errorLines.first else { return .failed("exit \(exitCode)") }
    while let p = ["Error:", "ERROR:"].first(where: { line.hasPrefix($0) }) {   // "Error: ERROR: …"
        line = String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
    }
    return .failed(String(line.prefix(200)))
}

public let cmuxNotConnectedText =
    "Not connected: in cmux, open Settings › Automation, choose Password and set one, then enter it here"

/// A password is saved here, but cmux lets in only what was started inside it.
/// Seen with Password still chosen in its settings (2026-12-23), so: choose it again.
public let cmuxDeniedText = "cmux isn't letting Ephedrine in. In cmux, open Settings › Automation and choose Password again"

/// The keychain's answer about the saved cmux password.
public enum CmuxSavedPassword: Equatable { case none, saved, unreadable(Int32) }

/// The cmux line in Settings › Connections. `access` is the last check's
/// answer (nil: not checked yet), `panes` the terminal tabs it listed.
public func cmuxStatusText(installed: Bool, running: Bool, password: CmuxSavedPassword, access: CmuxAccess?, panes: Int) -> String {
    if !installed { return "Not installed" }
    switch password {
    case .none: return cmuxNotConnectedText
    case .unreadable(let status): return "Couldn't read the saved password (OSStatus \(status))"
    case .saved: break
    }
    if !running { return "Password saved. Connects when cmux is open" }
    switch access {
    case nil: return "Checking…"
    case .notInstalled: return "Not installed"
    case .denied: return cmuxDeniedText
    case .needsPassword: return cmuxNotConnectedText
    case .badPassword: return "Password not accepted"
    case .failed(let why): return "Not connected: \(why)"
    case .ok: return "Connected, \(panes) pane\(panes == 1 ? "" : "s")"
    }
}

/// Says once when a saved secret stops being readable, then not again until it
/// has been readable in between. macOS ties a keychain item to the app's
/// signature, so a rebuild or an upgrade can lock Ephedrine out of the cmux
/// password; on 2026-10-22 it went unread for 14 hours with only a log line.
public struct UnreadableNotice: Equatable {
    private var told = false
    public init() {}

    /// True when it's time to tell the owner.
    public mutating func step(unreadable: Bool) -> Bool {
        guard unreadable else { told = false; return false }
        if told { return false }
        told = true
        return true
    }
}

/// Counts cmux reads in a row that didn't fully answer. Panes not read keep
/// their state, but a cmux that keeps stalling must not hold the Mac awake for
/// a retry or a limit wait it can't serve: from the third in a row its state
/// is dropped until it fully answers again.
///
/// The read's deadlines run on the wall clock, which keeps going while the Mac
/// sleeps. A read still going when a nap ended is out of time at the next
/// wake, though cmux did nothing wrong (2026-11: 172 of 179 stalls came with
/// the Mac asleep, and three in a row dropped a night's state 3 times). So a
/// stalled read during which the Mac slept says nothing either way: `awake` is
/// the read's length by ProcessInfo.systemUptime, which stops in sleep.
public struct CmuxStalls: Equatable {
    public static let limit = 3
    /// How far the two clocks may differ over one read with no sleep in it.
    public static let sleepSlack: TimeInterval = 2

    public enum Verdict: Equatable {
        case answered
        /// The Mac slept during the read: not counted, state kept, nothing to log.
        case sleptThrough
        /// `drop`: forget cmux's state; `first`: this is the read that got it there.
        case stalled(drop: Bool, first: Bool)
    }

    private var count = 0
    public init() {}

    public mutating func step(stalled: Bool, wall: TimeInterval, awake: TimeInterval) -> Verdict {
        guard stalled else { count = 0; return .answered }
        if wall - awake > Self.sleepSlack { return .sleptThrough }
        count += 1
        return .stalled(drop: count >= Self.limit, first: count == Self.limit)
    }

    public mutating func reset() { count = 0 }
}
