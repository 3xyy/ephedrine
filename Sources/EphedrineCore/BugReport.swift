import Foundation

// "Copy details for a bug report": what's needed to look into a problem, and
// nothing that says who you are or what you work on. No names (hotspot, apps,
// folders, tmux panes), no log lines; those are counted or left out.

public struct BugReportFacts {
    public var version: String, build: String
    public var macOS: String, model: String
    public var pluggedIn: Bool, batteryPercent: Int?     // nil: no battery, or it can't be read
    public var lidClosed: Bool, externalDisplay: Bool, lidSetup: Bool
    public var sleepDisabled: Bool, sleepDisabledByUs: Bool
    public var holdingMac: Bool, holdingScreen: Bool
    public var stopped: String?                          // "battery limit", "heat"
    public var thermal: String
    public var working: [String: Int]                    // agent -> sessions
    public var waiting: Int
    public var hooks: [(name: String, state: String)]
    public var notifications: String
    public var terminalTabs: Int
    public init(version: String, build: String, macOS: String, model: String, pluggedIn: Bool, batteryPercent: Int?,
                lidClosed: Bool, externalDisplay: Bool, lidSetup: Bool, sleepDisabled: Bool, sleepDisabledByUs: Bool,
                holdingMac: Bool, holdingScreen: Bool, stopped: String?, thermal: String, working: [String: Int],
                waiting: Int, hooks: [(name: String, state: String)], notifications: String, terminalTabs: Int) {
        self.version = version; self.build = build; self.macOS = macOS; self.model = model
        self.pluggedIn = pluggedIn; self.batteryPercent = batteryPercent
        self.lidClosed = lidClosed; self.externalDisplay = externalDisplay; self.lidSetup = lidSetup
        self.sleepDisabled = sleepDisabled; self.sleepDisabledByUs = sleepDisabledByUs
        self.holdingMac = holdingMac; self.holdingScreen = holdingScreen; self.stopped = stopped
        self.thermal = thermal; self.working = working; self.waiting = waiting; self.hooks = hooks
        self.notifications = notifications; self.terminalTabs = terminalTabs
    }
}

public func bugReport(_ f: BugReportFacts, settings: AppSettings) -> String {
    func yes(_ b: Bool) -> String { b ? "yes" : "no" }
    let power = (f.pluggedIn ? "plugged in" : "on battery") + (f.batteryPercent.map { ", \($0)%" } ?? "")
    let lid = [f.lidClosed ? "shut" : "open", f.externalDisplay ? "external display" : nil,
               f.lidSetup ? "set up" : "not set up"].compactMap { $0 }.joined(separator: ", ")
    let held = !f.holdingMac ? "nothing" : f.holdingScreen ? "Mac and screen" : "Mac"
    let work = f.working.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    // Said apart from the list: as one expression it takes an older compiler too long.
    let off: String = !f.sleepDisabled ? "no" : f.sleepDisabledByUs ? "yes, by Ephedrine" : "yes, not by Ephedrine"
    let stopped: String = f.stopped.map { " (stopped: \($0))" } ?? "", waiting: String = f.waiting > 0 ? ", waiting \(f.waiting)" : ""
    let hooks: String = f.hooks.map { "\($0.name) \($0.state.lowercased())" }.joined(separator: ", ")
    let tabs: String = f.terminalTabs < 0 ? "not yet" : String(f.terminalTabs)
    var lines: [String] = [
        "Ephedrine \(f.version) (\(f.build))",
        "macOS \(f.macOS), \(f.model)",
        "Power: \(power)",
        "Heat: \(f.thermal.lowercased())",
        "Lid: \(lid)",
        "Sleep switched off: \(off)",
        "Keeping awake: \(held)\(stopped)",
        "Working: \(work.isEmpty ? "none" : work)\(waiting)",
        "Hooks: \(hooks.isEmpty ? "none" : hooks)",
        "Notifications: \(f.notifications)",
        "Terminal tabs read: \(tabs)",
        "",
        "Settings:",
    ]
    lines += settings.reportable.map { "  \($0.name): \($0.value)" }
    return lines.joined(separator: "\n") + "\n"
}

extension AppSettings {
    /// The settings a bug report lists. Lists and names only as a count or yes/no.
    var reportable: [(name: String, value: String)] {
        func on(_ b: Bool) -> String { b ? "on" : "off" }
        return [
            ("keep awake while agents work", on(enabled)),
            ("when done", finishMode.rawValue),
            ("wait before sleeping", graceUseSystem ? "same as display" : "\(Int(gracePeriod))s"),
            ("auto-sleep on", powerMode.rawValue),
            ("also awake for", detectors.isEmpty ? "nothing" : detectors.sorted().joined(separator: ", ")),
            ("busy in Terminal", on(keepAwakeClaudeWorking)),
            ("awake for background commands", ValueField.background.text(backgroundLimit)),
            ("screen may sleep for background tasks", on(allowDisplaySleep)),
            ("on the charger", "\(on(awakeOnCharger)), screen \(on(chargerScreenOn)), lid \(on(chargerLid))"),
            ("battery limit", batteryFloor >= lidOnlyPluggedIn ? "only on the charger" : "\(batteryFloor)%"),
            ("pause agents at the limit", on(batteryPauseClaude)),
            ("Low Power Mode", "below \(lowPowerFloor)%, lid shut \(on(lowPowerOnLidShut))"),
            ("lid while agents work", on(lidWhileClaude)),
            ("lid check-ins", on(lidRemoteCheckIn)),
            ("lid shut", "lock \(on(lidLockOnClose)), pause apps \(on(lidPauseApps)), mute \(on(lidMute)), dark keyboard \(on(lidKeyboardOff)), Docker \(on(lidDockerRule))"),
            ("lid limits", "\(lidHeatLimit.rawValue), \(lidClosedCap == 0 ? "no cap" : spelledTime(lidClosedCap))"),
            ("retry after errors", autoContinueMode.rawValue),
            ("continue after a usage limit", on(autoResumeLimit)),
            ("pause at a usage limit", "5-hour \(pauseAtSession == 0 ? "off" : "\(pauseAtSession)%"), weekly \(pauseAtWeek == 0 ? "off" : "\(pauseAtWeek)%")"),
            ("tell me when an agent needs me", on(notifyNeedsYou)),
            ("hotspot", hotspotSSID.isEmpty ? "none" : "set"),
            ("tmux panes", "\(tmuxTargets.count)"),
            ("own app lists", "\(awayKeepRunning.count) kept running, \(alwaysPause.count) always paused"),
        ]
    }
}
