import Foundation
import Combine

/// Every persisted preference. Each change is saved to UserDefaults right away
/// and reported through `onChange` with its key. Keys and defaults match the
/// pre-window app so existing preferences carry over. Main thread only.
public final class AppSettings: ObservableObject {
    private let defaults: UserDefaults
    /// Called after a setting changes, with its UserDefaults key.
    public var onChange: ((String) -> Void)?

    @Published public var enabled: Bool { didSet { save(enabled, "enabled") } }
    @Published public var finishMode: FinishMode { didSet { save(finishMode.rawValue, "finishMode") } }
    @Published public var gracePeriod: Double { didSet { save(gracePeriod, "gracePeriod") } }
    @Published public var graceUseSystem: Bool { didSet { save(graceUseSystem, "graceUseSystem") } }
    @Published public var powerMode: PowerMode { didSet { save(powerMode.rawValue, "powerMode") } }
    @Published public var detectors: Set<String> { didSet { save(detectors.sorted(), "detectors") } }
    @Published public var usageAlert: Int { didSet { save(usageAlert, "usageAlert") } }
    /// Agents stop at their next step at this % of a usage limit (UsagePause), 0 = off.
    @Published public var pauseAtSession: Int { didSet { save(pauseAtSession, "pauseAtSession") } }
    @Published public var pauseAtWeek: Int { didSet { save(pauseAtWeek, "pauseAtWeek") } }
    @Published public var allowDisplaySleep: Bool { didSet { save(allowDisplaySleep, "allowDisplaySleep") } }
    @Published public var autoContinueMode: AutoContinueMode { didSet { save(autoContinueMode.rawValue, "autoContinueMode") } }
    @Published public var autoResumeLimit: Bool { didSet { save(autoResumeLimit, "autoResumeLimit") } }
    @Published public var keepAwakeClaudeWorking: Bool { didSet { save(keepAwakeClaudeWorking, "keepAwakeClaudeWorking") } }
    /// Seconds a command an agent left running may keep the Mac awake: 0 = not at all, -1 = no limit.
    @Published public var backgroundLimit: Int { didSet { save(backgroundLimit, "backgroundLimit") } }
    @Published public var lidWhileClaude: Bool { didSet { save(lidWhileClaude, "lidWhileClaude") } }
    /// On battery, nothing is kept awake at or below this % (10, 20, 30, or
    /// lidOnlyPluggedIn = never on battery). Key kept from when only lid mode used it.
    @Published public var batteryFloor: Int { didSet { save(batteryFloor, "lidBatteryFloor") } }
    /// Stay awake whenever the Mac is on the charger (chargerHolds), with the screen on and the lid shut too.
    @Published public var awakeOnCharger: Bool { didSet { save(awakeOnCharger, "awakeOnCharger") } }
    @Published public var chargerScreenOn: Bool { didSet { save(chargerScreenOn, "chargerScreenOn") } }
    @Published public var chargerLid: Bool { didSet { save(chargerLid, "chargerLid") } }
    /// At the battery limit, pause Claude Code once the owner is away and sleep the Mac (BatteryPause).
    @Published public var batteryPauseClaude: Bool { didSet { save(batteryPauseClaude, "batteryPauseClaude") } }
    /// Global keyboard shortcuts (Settings › Menu and shortcuts), saved as JSON.
    @Published public var shortcuts: ShortcutBindings {
        didSet { if let d = try? JSONEncoder().encode(shortcuts) { save(d, "shortcuts") } }
    }
    @Published public var lidPauseApps: Bool { didSet { save(lidPauseApps, "lidPauseApps") } }
    @Published public var lidLockOnClose: Bool { didSet { save(lidLockOnClose, "lidLockOnClose") } }
    @Published public var lidHeatLimit: LidHeatLimit { didSet { save(lidHeatLimit.rawValue, "lidHeatLimit") } }
    /// Claude-driven lid mode stops once the lid's been shut this many seconds; 0 = never.
    /// (Up to 1.3.7 in whole hours, under lidClosedCapHours.)
    @Published public var lidClosedCap: Int { didSet { save(lidClosedCap, "lidClosedCap") } }
    /// Wake fully from lid-shut naps so `claude remote-control` can pick up messages (RemoteCheckIn).
    @Published public var lidRemoteCheckIn: Bool { didSet { save(lidRemoteCheckIn, "lidRemoteCheckIn") } }
    /// Switch Low Power Mode on while lid-closed mode holds the Mac awake with the lid shut.
    @Published public var lowPowerOnLidShut: Bool { didSet { save(lowPowerOnLidShut, "lowPowerOnLidShut") } }
    /// On battery, switch Low Power Mode on below this % while keeping the Mac awake; 0 = off.
    @Published public var lowPowerFloor: Int { didSet { save(lowPowerFloor, "lowPowerFloor") } }
    /// Mute the sound while the lid-shut hold lasts.
    @Published public var lidMute: Bool { didSet { save(lidMute, "lidMute") } }
    /// Turn the built-in keyboard's light off while the lid-shut hold lasts.
    @Published public var lidKeyboardOff: Bool { didSet { save(lidKeyboardOff, "lidKeyboardOff") } }
    /// Pause Docker Desktop while the lid-shut hold lasts, when no container runs.
    @Published public var lidDockerRule: Bool { didSet { save(lidDockerRule, "lidDockerRule") } }
    /// Warn in the menu when a running Chromium browser would slow down hidden windows with the lid shut.
    @Published public var browserThrottleWarning: Bool { didSet { save(browserThrottleWarning, "browserThrottleWarning") } }
    /// Write NSAppSleepDisabled into the preferences of terminals, editors, Claude and Chromium browsers; turning it off puts the old values back.
    @Published public var appNapOffForAgents: Bool { didSet { save(appNapOffForAgents, "appNapOffForAgents") } }
    /// Ask GitHub every few hours whether a newer version is out.
    @Published public var checkForUpdates: Bool { didSet { save(checkForUpdates, "checkForUpdates") } }
    /// The first-run setup screen was finished (or skipped).
    @Published public var setupDone: Bool { didSet { save(setupDone, "setupDone") } }
    @Published public var menuBarIconStyle: MenuBarIconStyle { didSet { save(menuBarIconStyle.rawValue, "menuBarIconStyle") } }
    /// Usage limits as numbers beside the menu bar icon (menuBarUsage).
    @Published public var menuBarUsage: MenuBarUsage { didSet { save(menuBarUsage.rawValue, "menuBarUsage") } }
    /// User additions to the apps "I'm leaving" never pauses (bundle ids).
    @Published public var awayKeepRunning: [String] { didSet { save(awayKeepRunning, "awayKeepRunning") } }
    /// Apps "I'm leaving" and the lid pause stop even if they're on a keep-running list (bundle ids).
    @Published public var alwaysPause: [String] { didSet { save(alwaysPause, "alwaysPause") } }
    /// tmux panes (any `-t` target) to type "continue" into after a network outage. Each pane must also carry the mark.
    @Published public var tmuxTargets: [String] { didSet { save(tmuxTargets, "tmuxTargets") } }
    /// Press Enter after typing in those panes.
    @Published public var tmuxPressEnter: Bool { didSet { save(tmuxPressEnter, "tmuxPressEnter") } }
    /// An outage at least this long (seconds) triggers the tmux nudge when the network returns.
    @Published public var outageNudgeSeconds: Double { didSet { save(outageNudgeSeconds, "outageNudgeSeconds") } }

    /// Name of the iPhone hotspot to join when Wi-Fi drops while Ephedrine holds the Mac awake; "" = none. The password lives in the keychain.
    @Published public var hotspotSSID: String { didSet { save(hotspotSSID, "hotspotSSID") } }
    /// Sound effects (Settings › Sounds): the master switch, and the sound chosen
    /// per SoundEvent where it isn't the default ("" is None).
    /// The Messages window: a count in the menu, and how many days back it reads.
    @Published public var messagesCount: Bool { didSet { save(messagesCount, "messagesCount") } }
    @Published public var messagesDays: Int { didSet { save(messagesDays, "messagesDays") } }
    @Published public var soundsOn: Bool { didSet { save(soundsOn, "soundsOn") } }
    @Published public var sounds: [String: String] { didSet { save(sounds, "sounds") } }
    /// Quiet hours for the sounds, as minutes since midnight on the local clock.
    @Published public var soundsQuietOn: Bool { didSet { save(soundsQuietOn, "soundsQuietOn") } }
    @Published public var soundsQuietFrom: Int { didSet { save(soundsQuietFrom, "soundsQuietFrom") } }
    @Published public var soundsQuietTo: Int { didSet { save(soundsQuietTo, "soundsQuietTo") } }
    /// A notification when an agent has waited for you (SessionWait); its sound is SoundEvent.needsYou.
    @Published public var notifyNeedsYou: Bool { didSet { save(notifyNeedsYou, "notifyNeedsYou") } }
    /// Codex's usage limits beside Claude's (it's asked by running `codex app-server`).
    @Published public var codexUsage: Bool { didSet { save(codexUsage, "codexUsage") } }
    /// Keep a second copy of saved passwords that survives updates (SharedSecret).
    @Published public var keepPasswordsAcrossUpdates: Bool { didSet { save(keepPasswordsAcrossUpdates, "keepPasswordsAcrossUpdates") } }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        func bool(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) as? Bool ?? d }
        enabled = bool("enabled", true)
        finishMode = defaults.string(forKey: "finishMode").flatMap(FinishMode.init(rawValue:)) ?? .sleepIfIdle
        gracePeriod = defaults.object(forKey: "gracePeriod") as? Double ?? 120
        graceUseSystem = bool("graceUseSystem", true)
        powerMode = defaults.string(forKey: "powerMode").flatMap(PowerMode.init(rawValue:)) ?? .always
        var detectorKeys = Set(defaults.stringArray(forKey: "detectors") ?? [])
        // "Another coding agent is working" (1.3.5) starts on, once, for everyone:
        // an agent without hooks would otherwise have the Mac sleep under it.
        // Turned off, it stays off.
        if !defaults.bool(forKey: "agentsDetectorAdded") {
            detectorKeys.insert("agents")
            defaults.set(true, forKey: "agentsDetectorAdded")
            defaults.set(detectorKeys.sorted(), forKey: "detectors")
        }
        detectors = detectorKeys
        usageAlert = ValueField.usageAlert.clamped(defaults.object(forKey: "usageAlert") as? Int ?? 80)
        pauseAtSession = ValueField.pauseLevel.clamped(defaults.object(forKey: "pauseAtSession") as? Int ?? 0)
        pauseAtWeek = ValueField.pauseLevel.clamped(defaults.object(forKey: "pauseAtWeek") as? Int ?? 0)
        allowDisplaySleep = bool("allowDisplaySleep", false)
        autoContinueMode = defaults.string(forKey: "autoContinueMode").flatMap(AutoContinueMode.init(rawValue:))
            ?? (bool("autoContinue", false) ? .backoff : .off)   // pre-2026 on/off setting
        autoResumeLimit = bool("autoResumeLimit", false)
        keepAwakeClaudeWorking = bool("keepAwakeClaudeWorking", false)
        backgroundLimit = ValueField.background.clamped(defaults.object(forKey: "backgroundLimit") as? Int ?? 7200)
        lidWhileClaude = bool("lidWhileClaude", true)
        let floor = defaults.object(forKey: "lidBatteryFloor") as? Int ?? 20
        batteryFloor = floor
        if floor < minBatteryFloor { defaults.set(minBatteryFloor, forKey: "lidBatteryFloor"); batteryFloor = minBatteryFloor }   // "No limit" is gone
        batteryPauseClaude = bool("batteryPauseClaude", true)
        awakeOnCharger = bool("awakeOnCharger", false)
        chargerScreenOn = bool("chargerScreenOn", true)
        chargerLid = bool("chargerLid", true)
        shortcuts = defaults.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode(ShortcutBindings.self, from: $0) }
            ?? ShortcutBindings()
        lidPauseApps = bool("lidPauseApps", true)
        lidLockOnClose = bool("lidLockOnClose", true)
        lidHeatLimit = defaults.string(forKey: "lidHeatLimit").flatMap(LidHeatLimit.init(rawValue:)) ?? .hot
        lidClosedCap = ValueField.lidCap.clamped(defaults.object(forKey: "lidClosedCap") as? Int
                                                 ?? (defaults.object(forKey: "lidClosedCapHours") as? Int ?? 0) * 3600)
        lidRemoteCheckIn = bool("lidRemoteCheckIn", false)
        lowPowerOnLidShut = bool("lowPowerOnLidShut", true)
        lowPowerFloor = ValueField.lowPowerFloor.clamped(defaults.object(forKey: "lowPowerFloor") as? Int ?? 40)
        lidMute = bool("lidMute", true)
        lidKeyboardOff = bool("lidKeyboardOff", true)
        lidDockerRule = bool("lidDockerRule", false)
        browserThrottleWarning = bool("browserThrottleWarning", true)
        appNapOffForAgents = bool("appNapOffForAgents", false)
        checkForUpdates = bool("checkForUpdates", true)
        setupDone = bool("setupDone", false)
        menuBarIconStyle = defaults.string(forKey: "menuBarIconStyle").flatMap(MenuBarIconStyle.init(rawValue:)) ?? .mono
        menuBarUsage = defaults.string(forKey: "menuBarUsage").flatMap(MenuBarUsage.init(rawValue:)) ?? .off
        // Drop duplicates (the old `defaults write … -array-add` tip could add some), keep order.
        var seen = Set<String>()
        awayKeepRunning = (defaults.stringArray(forKey: "awayKeepRunning") ?? []).filter { seen.insert($0).inserted }
        var seenPause = Set<String>()
        alwaysPause = (defaults.stringArray(forKey: "alwaysPause") ?? []).filter { seenPause.insert($0).inserted }
        var seenTmux = Set<String>()
        tmuxTargets = (defaults.stringArray(forKey: "tmuxTargets") ?? []).filter { seenTmux.insert($0).inserted }
        tmuxPressEnter = bool("tmuxPressEnter", false)
        outageNudgeSeconds = defaults.object(forKey: "outageNudgeSeconds") as? Double ?? 90
        hotspotSSID = defaults.string(forKey: "hotspotSSID") ?? ""
        messagesCount = bool("messagesCount", true)
        messagesDays = ValueField.messagesDays.clamped(defaults.object(forKey: "messagesDays") as? Int ?? 14)
        soundsOn = bool("soundsOn", true)
        sounds = defaults.dictionary(forKey: "sounds") as? [String: String] ?? [:]
        func minute(_ k: String, _ d: Int) -> Int {
            guard let m = defaults.object(forKey: k) as? Int, (0..<24 * 60).contains(m) else { return d }
            return m
        }
        soundsQuietOn = bool("soundsQuietOn", false)
        soundsQuietFrom = minute("soundsQuietFrom", 23 * 60)
        soundsQuietTo = minute("soundsQuietTo", 8 * 60)
        keepPasswordsAcrossUpdates = bool("keepPasswordsAcrossUpdates", false)
        notifyNeedsYou = bool("notifyNeedsYou", true)
        codexUsage = bool("codexUsage", true)
    }

    public func sound(for event: SoundEvent) -> String { sounds[event.rawValue] ?? event.defaultSound }

    public func setSound(_ name: String, for event: SoundEvent) { sounds[event.rawValue] = name }

    public func addKeepRunning(_ bundleID: String) {
        guard !bundleID.isEmpty, !awayKeepRunning.contains(bundleID) else { return }
        awayKeepRunning.append(bundleID)
    }

    public func addAlwaysPause(_ bundleID: String) {
        guard !bundleID.isEmpty, !alwaysPause.contains(bundleID) else { return }
        alwaysPause.append(bundleID)
    }

    public func addTmuxTarget(_ target: String) {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !tmuxTargets.contains(t) else { return }
        tmuxTargets.append(t)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?(key)
    }
}
