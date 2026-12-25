import Foundation

/// Every setting: which page it's on, what it says, and the words that find it.
/// The Settings window draws its pages and its search results from this, so a
/// setting can't be on a page and missing from the search.
public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case now, keepAwake, sleep, battery, lid, leaving, agents, messages, limits, connections, sounds, menu, general
    public var id: String { rawValue }

    /// The heading over the page in the sidebar; "" for the first one.
    public var group: String {
        switch self {
        case .now: return ""
        case .keepAwake, .sleep, .battery, .lid, .leaving: return "Awake"
        case .agents, .messages, .limits, .connections: return "Agents"
        case .sounds, .menu, .general: return "App"
        }
    }

    public var title: String {
        switch self {
        case .now: return "Now"
        case .keepAwake: return "Keep awake"
        case .sleep: return "Sleep"
        case .battery: return "Battery"
        case .lid: return "Lid closed"
        case .leaving: return "I'm leaving"
        case .agents: return "Agents"
        case .messages: return "Messages"
        case .limits: return "Usage limits"
        case .connections: return "Connections"
        case .sounds: return "Sounds"
        case .menu: return "Menu and shortcuts"
        case .general: return "General"
        }
    }

    /// The line under the page's title. Sleep, Lid closed and General say what's
    /// set right now instead (core SettingsBanners).
    public var intro: String {
        switch self {
        case .now: return "What Ephedrine is doing, and the things you do by hand."
        case .keepAwake: return "What keeps the Mac from sleeping."
        case .sleep: return "What happens once your agents are done."
        case .battery: return "How far Ephedrine may use the battery."
        case .lid: return "Shut the lid and your agents keep going."
        case .leaving: return "Which apps stop when you leave, and which go on."
        case .agents: return "What Ephedrine does for a session that's stuck."
        case .messages: return "Everything Claude said to you, in one window."
        case .limits: return "Save some of your limit for yourself."
        case .connections: return "Only if you use these."
        case .sounds: return "Hear it without watching the screen."
        case .menu, .general: return ""
        }
    }

    public var symbol: String {
        switch self {
        case .now: return "bolt.circle"
        case .keepAwake: return "cup.and.saucer"
        case .sleep: return "moon.zzz"
        case .battery: return "battery.50"
        case .lid: return "laptopcomputer"
        case .leaving: return "figure.walk"
        case .agents: return "terminal"
        case .messages: return "text.bubble"
        case .limits: return "gauge.with.dots.needle.50percent"
        case .connections: return "point.3.connected.trianglepath.dotted"
        case .sounds: return "speaker.wave.2"
        case .menu: return "menubar.rectangle"
        case .general: return "gearshape"
        }
    }

    public var sections: [SettingsSection] {
        switch self {
        case .now: return [.init("", [.stayAwake, .leavingNow, .stopWaiting])]
        case .keepAwake: return [
            .init("", [.agentsWork, .background, .terminalScreen]),
            .init("Also while…", [.detectTerminal, .detectMonitor, .detectSSH, .detectTransfer, .detectAgents],
                  note: "On battery these keep the Mac awake for an hour at most, so a server left running can't hold it all night."),
            .init("Screen", [.displaySleep])]
        case .sleep: return [.init("", [.whenFinished, .waitBeforeSleep, .sleepOnPower])]
        case .battery: return [
            .init("On battery", [.batteryFloor, .batteryPause, .lowPowerBelow]),
            .init("On the charger", [.chargerAwake, .chargerScreen, .chargerLid])]
        case .lid: return [
            .init("", [.lidWork, .lidSetup]),
            .init("While it's shut", [.lidLock, .lidMute, .lidKeyboard, .lidLowPower, .lidPauseApps, .lidDocker, .lidRemote, .lidBrowser]),
            .init("Sleep anyway, even mid-task", [.lidHeat, .lidCap])]
        case .leaving: return [
            .init("", [.leavingRunning]),
            .init("Your own lists", [.leavingKeep, .leavingPause])]
        case .agents: return [
            .init("", [.retry, .needsYou]),
            .init("Your agents", [.agentCodex, .agentOpenCode],
                  note: "Claude Code reports by itself. “ephedrine setup” (or just “ephedrine agents”) adds hooks to Codex, which covers the Codex CLI, the Codex app and T3 Code, and a plugin to OpenCode. Sessions already open need a restart.")]
        case .messages: return [
            .init("", [.messagesOpen, .messagesBrowser, .messagesCount, .messagesDays],
                  note: "Ephedrine reads what Claude Code saves of your chats on this Mac. It sends none of it anywhere. It saves only which messages are read or put off, and replies you haven't sent yet. Codex and OpenCode aren't in there yet.")]
        case .limits: return [
            .init("Pause agents", [.pauseSession, .pauseWeek]),
            .init("Otherwise", [.resumeAfterLimit, .usageAlert, .usageInMenuBar, .codexUsage])]
        case .connections: return [
            .init("", [.cmux, .hotspot, .tmux, .tmuxOutage, .tmuxEnter]),
            .init("Passwords", [.keepPasswords])]
        case .sounds: return [
            .init("", [.soundsOn, .quietHours]),
            .init("Which sound", SettingID.allCases.filter { $0.soundEvent != nil },
                  note: "These are the sounds that come with macOS. A sound you add to the Sounds folder in your Library shows up here too.")]
        case .menu: return [
            .init("Icon", [.iconColors]),
            .init("Shortcuts, from any app", SettingID.allCases.filter { $0.shortcutAction != nil } + [.shortcutReset],
                  note: "Click a shortcut and press the new keys: Esc cancels, Delete clears it. It needs two of ⌃ ⌥ ⌘ (or an F key on its own), so it never takes a key other apps use.")]
        case .general: return [
            .init("", [.openAtLogin, .updates, .appNap]),
            .init("Permissions", [.permNotifications, .permTerminal, .setupWindow]),
            .init("Help", [.log, .report, .version])]
        }
    }
}

public struct SettingsSection: Equatable, Sendable {
    public let title: String, ids: [SettingID], note: String?
    public init(_ title: String, _ ids: [SettingID], note: String? = nil) { self.title = title; self.ids = ids; self.note = note }
}

public struct SettingInfo: Equatable, Sendable {
    public let title: String, short: String   // one line
    public let more: String                   // behind "More"
    public let words: String                  // only for the search
    public init(_ title: String, _ short: String = "", more: String = "", words: String = "") {
        self.title = title; self.short = short; self.more = more; self.words = words
    }
}

public enum SettingID: String, CaseIterable, Identifiable, Sendable {
    case stayAwake, leavingNow, stopWaiting
    case agentsWork, background, terminalScreen, detectTerminal, detectMonitor, detectSSH, detectTransfer, detectAgents, displaySleep
    case whenFinished, waitBeforeSleep, sleepOnPower
    case batteryFloor, batteryPause, lowPowerBelow, chargerAwake, chargerScreen, chargerLid
    case lidWork, lidSetup, lidLock, lidMute, lidKeyboard, lidLowPower, lidPauseApps, lidDocker, lidRemote, lidBrowser, lidHeat, lidCap
    case leavingRunning, leavingKeep, leavingPause
    case retry, needsYou, agentCodex, agentOpenCode
    case messagesOpen, messagesBrowser, messagesCount, messagesDays
    case pauseSession, pauseWeek, resumeAfterLimit, usageAlert, usageInMenuBar, codexUsage
    case cmux, hotspot, tmux, tmuxOutage, tmuxEnter, keepPasswords
    case soundsOn, quietHours, soundNeedsYou, soundSessionDone, soundAllDone, soundSleepSoon, soundBattery, soundUsage, soundAttention
    case iconColors, keyOpenMenu, keyNeedsYou, keyMessages, keyLeaving, keyStayAwake, keyKeepAwake, keySettings, shortcutReset
    case openAtLogin, updates, appNap, permNotifications, permTerminal, setupWindow, log, report, version
    public var id: String { rawValue }

    /// The sound this row picks.
    public var soundEvent: SoundEvent? {
        switch self {
        case .soundNeedsYou: return .needsYou
        case .soundSessionDone: return .sessionDone
        case .soundAllDone: return .allDone
        case .soundSleepSoon: return .sleepSoon
        case .soundBattery: return .battery
        case .soundUsage: return .usage
        case .soundAttention: return .attention
        default: return nil
        }
    }

    /// The shortcut this row records.
    public var shortcutAction: ShortcutAction? {
        switch self {
        case .keyOpenMenu: return .openMenu
        case .keyNeedsYou: return .needsYou
        case .keyMessages: return .messages
        case .keyLeaving: return .leaving
        case .keyStayAwake: return .stayAwake
        case .keyKeepAwake: return .keepAwake
        case .keySettings: return .settings
        default: return nil
        }
    }

    /// The key of the detector this row switches (AppController.detectors, AppSettings.detectors).
    public var detectorKey: String? {
        switch self {
        case .detectTerminal: return "terminal"
        case .detectMonitor: return "monitor"
        case .detectSSH: return "ssh"
        case .detectTransfer: return "transfer"
        case .detectAgents: return "agents"
        default: return nil
        }
    }

    private func sound(_ short: String) -> SettingInfo {
        .init(soundEvent?.label ?? rawValue, short, more: soundEvent?.detail ?? "", words: "sound play notification")
    }

    public var info: SettingInfo {
        switch self {
        // Now
        case .stayAwake: return .init("Stay awake", "Whatever else is going on. The screen stays on too.",
            more: "For a long chat in the browser or the Claude app, say. Type any time, like 3h 20m. With lid-closed mode set up, the lid can be shut too.",
            words: "caffeine caffeinate timer keep on hours minutes")
        case .leavingNow: return .init("I'm leaving", "Pauses your other apps and turns the screen off while agents work.",
            more: "The agents keep working, then the Mac sleeps a minute after they're done. Move the mouse, type or open the lid to come back.",
            words: "away back pause apps")
        case .stopWaiting: return .init("An agent looks stuck", "Stop waiting for it, for example after Ctrl-C.",
            more: "Cancelling an agent with Ctrl-C sends no signal, so the Mac would stay awake waiting for it. This clears every session; one still working counts again at its next step.",
            words: "reset idle clear done cancel hang")

        // Keep awake
        case .agentsWork: return .init("While agents work", "Claude Code, Codex, OpenCode and whatever is on below.",
            more: "Once they're done, the Mac sleeps the way you set under Sleep. Off means normal macOS sleep. Stay awake, I'm leaving and lid sessions work either way.",
            words: "keep awake master switch main disable")
        case .background: return .init("Wait for background commands", "A build or test still running after the answer, for this long at most.",
            more: "The time counts from when the command was first seen, so a server that never ends can't hold the Mac awake for good. Only for Claude Code, which says what it still runs. The battery and heat limits still count.",
            words: "shell server build test run in background limit hours")
        case .terminalScreen: return .init("Also read Terminal's screen", "Notices Claude Code working when its hooks say nothing.",
            more: "Reads Terminal.app's tabs, so it also catches background workflows the hooks can't see.", words: "busy detect")
        case .detectTerminal: return .init("A Terminal command runs", "Builds, scripts, servers. An idle prompt doesn't count.", words: "shell foreground")
        case .detectMonitor: return .init("A monitor is open", "top, htop, btop, tail -f, watch or log stream.")
        case .detectSSH: return .init("You're connected over SSH", "Or mosh.", words: "remote server")
        case .detectTransfer: return .init("Something downloads", "curl, wget, rsync, scp, sftp or aria2c.", words: "file transfer upload")
        case .detectAgents: return .init("Another coding agent is busy", "Aider, Gemini CLI, Amp, Cursor Agent, Goose and others.",
            more: "Agents without Ephedrine's hooks count while they keep the processor busy. Claude Code, Codex and OpenCode report through their hooks instead.")
        case .displaySleep: return .init("Let the screen sleep in background work", "The Mac itself stays awake.",
            more: "When only a background task or a usage-limit wait is keeping the Mac awake, the display may still turn off. The screen stays on while an agent is working or while you've chosen to stay awake.",
            words: "display turn off monitor")

        // Sleep
        case .whenFinished: return .init("When agents finish", "What the Mac does then.", words: "auto sleep then done")
        case .waitBeforeSleep: return .init("Wait before sleeping", "How long you must be away from the keyboard and mouse.",
            more: "Type any time from 15 seconds to 12 hours. “Same as the display” follows “Turn display off” in System Settings.",
            words: "idle grace timeout delay minutes")
        case .sleepOnPower: return .init("Sleep by itself on", "Battery, charger or both.", words: "auto-sleep power adapter plugged in")

        // Battery
        case .batteryFloor: return .init("Keep awake down to", "Below this the Mac may sleep, whatever is running.",
            more: "Covers everything Ephedrine keeps awake for: agents, “I'm leaving”, Stay awake and the lid. At the limit it lets the Mac sleep until you plug it in, so the battery never runs flat (10% is the lowest). Above it, “Also while…” gets an hour at most on battery, and so does a usage-limit wait while the lid is open. Close the lid while you're at the Mac and the wait is held until the reset.",
            words: "battery limit floor percent stop minimum charger only")
        case .batteryPause: return .init("Pause agents there when you're away", "They go on when you plug in or come back.",
            more: "Claude Code keeps the Mac awake by itself, so at the limit Ephedrine pauses it and any other agent once you're away (the lid shut, “I'm leaving”, or the screen gone to sleep by itself while they work, after a 10-second heads-up; a video or a call keeps the screen on, so they never count) and puts the Mac to sleep. While you're at the Mac you get a notification instead.",
            words: "battery limit")
        case .lowPowerBelow: return .init("Low Power Mode below", "Goes off again once you plug in.",
            more: "While Ephedrine keeps the Mac awake on battery, it turns Low Power Mode on below this level or when the Mac runs hot, and off again once that's over. Under this level it stays on until you plug in, even after Ephedrine stops keeping the Mac awake. If you turned it on yourself, it stays on. Needs lid-closed setup.",
            words: "battery saver percent")
        case .chargerAwake: return .init("Stay awake while plugged in", "Even when nothing is working.",
            more: "Unplug it and it sleeps as usual, right away if the lid is shut. “I'm leaving” still lets it sleep once the agents are done, and so does a Mac that gets too hot.",
            words: "charger power adapter always")
        case .chargerScreen: return .init("Keep the screen on", "So the Mac doesn't lock by itself either.",
            more: "Off, the screen turns off as set in System Settings and only the Mac stays awake.", words: "charger plugged in display")
        case .chargerLid: return .init("With the lid shut too", "What else happens then is under Lid closed.", words: "charger plugged in clamshell")

        // Lid closed
        case .lidWork: return .init("Keep working with the lid shut", "The Mac sleeps a minute after the last agent is done.",
            more: "Error retries and usage-limit waits included. Only while “While agents work” is on under Keep awake.", words: "close clamshell bag")
        case .lidSetup: return .init("Setup", "Lets Ephedrine switch sleep off. Asks for your password once.",
            more: "A MacBook sleeps the moment its lid closes, even while an agent is working. Setup installs a one-line rule (/etc/sudoers.d/ephedrine) that lets Ephedrine switch macOS's “disable sleep” setting and Low Power Mode on and off without a password. Nothing else gets admin rights. Removing it deletes that file.",
            words: "lid-closed mode install remove sudo admin permission")
        case .lidLock: return .init("Lock the screen", "The agents keep working behind it.",
            more: "The Mac stays awake with the lid shut, so macOS doesn't lock it by itself. Opening the lid shows the lock screen.", words: "password security")
        case .lidMute: return .init("Mute the sound", "It comes back when you open the lid.",
            more: "If you unmute it yourself before then, it stays the way you set it. With the lid shut the built-in mic is cut off, so calls need AirPods or an external mic.",
            words: "volume audio music silent")
        case .lidKeyboard: return .init("Turn the keyboard light off", "It comes back at the same level when you open the lid.", words: "backlight")
        case .lidLowPower: return .init("Low Power Mode", "On battery, until you open the lid.",
            more: "If you turned it on yourself, it stays on.", words: "battery saver")
        case .lidPauseApps: return .init("Pause other apps", "Like “I'm leaving”, until you open the lid.",
            more: "They also resume once the Mac is no longer kept awake. Not with an external display attached.")
        case .lidDocker: return .init("Pause Docker", "Only when no container is running.",
            more: "Docker is asked twice, and if it doesn't answer it keeps running. It resumes when you open the lid. A docker command an agent starts after the lid shuts waits until you open it.",
            words: "containers")
        case .lidRemote: return .init("Check for messages from your phone", "Wakes for 2 minutes at a time, on the charger only.",
            more: "For Claude's Remote Control. With the lid shut, macOS wakes the Mac for a few seconds every 10 to 20 minutes. Ephedrine turns those into a full wake for 2 minutes, so `claude remote-control` can pick up what you sent. If Claude starts working, the Mac stays awake until it's done, then sleeps again. On battery, macOS doesn't let these short wakes become full ones.",
            words: "remote control asleep")
        case .lidBrowser: return .init("Warn about slow browsers", "Chrome and others slow down hidden windows.",
            more: "That stalls an agent working in Chrome, Edge, Brave, Arc, Comet or Chromium. The menu then offers to relaunch the browser with two flags that stop it. It asks before quitting anything.",
            words: "throttle")
        case .lidHeat: return .init("When it gets", "macOS gives apps a heat level, not degrees.",
            more: "It's the level macOS slows the Mac down at. Warm can come from a long build; Hot usually means it's shut in a bag.",
            words: "too hot heat temperature thermal warm")
        case .lidCap: return .init("When shut longer than", "In case an agent looks busy for ages.",
            more: "Type any time from 5 minutes to 7 days. Stay awake runs as you chose it. The battery limit is under Battery and covers the lid too.",
            words: "lid cap maximum hours limit stuck")

        // I'm leaving
        case .leavingRunning: return .init("Always goes on", "Terminals, editors, browsers and call apps.", words: "keep running")
        case .leavingKeep: return .init("Also keep these running", "", words: "away apps list exception add")
        case .leavingPause: return .init("Always pause these", "Even if they'd normally go on. Also when the lid shuts.", words: "away apps list add")

        // Agents
        case .retry: return .init("After an API error", "Types “continue” for you.",
            more: "Only when Claude Code's own screen is showing, so a plain shell is never typed into. In Terminal.app, and in cmux once connected.",
            words: "retry auto-continue overloaded outage error again")
        case .needsYou: return .init("Tell me when an agent needs me", "After 6 seconds without an answer.",
            more: "A notification when Claude Code, Codex or OpenCode asks you something or wants permission, and when a message gives you a command to run (a click opens it in Messages). The sound is under Sounds. After 5 minutes (30 for a permission) the Mac may sleep as if it were done.",
            words: "notification question permission alert command run")
        case .agentCodex: return .init("Codex", words: "openai hooks t3 code")
        case .agentOpenCode: return .init("OpenCode", words: "plugin hooks")

        // Messages
        case .messagesOpen: return .init("Messages window", "Questions, commands and answers from every session.",
            more: "What waits for you comes first and stays there until you answer it, put it off or mark it done. It's in the menu too, and can have a shortcut (Menu and shortcuts).",
            words: "chat inbox output read answer")
        case .messagesBrowser: return .init("In your browser", "The same page, on this Mac only.",
            more: "Ephedrine serves it at 127.0.0.1, which no other device can reach, from when you open it until you close it here or quit Ephedrine. The link works once, so nobody else can use it.",
            words: "localhost web page chrome safari server port")
        case .messagesCount: return .init("Count in the menu", "How many wait for you, and how many are new.",
            more: "Ephedrine then looks at your chats every 20 seconds, also while the window is closed. Off, it only reads them while the window is open.",
            words: "badge number unread")
        case .messagesDays: return .init("Read back", "Chats used in this time are in the window.",
            more: "Type any number of days up to 365. The window can also show older ones.", words: "days weeks history old")

        // Usage limits
        case .pauseSession: return .init("At this much of the 5-hour limit", "They go on by themselves after the reset.",
            more: "Claude Code's sessions stop after the step they're on. Once the limit has reset, Ephedrine types “continue” in Terminal and cmux; elsewhere you get a notification. Codex pauses at its own limit and waits for you. Usage is checked every 3 minutes, so it can go a little past this. To go on sooner, send a message in a session, or use the menu for all of them.",
            words: "pause stop percent session usage")
        case .pauseWeek: return .init("At this much of the weekly limit", "They wait for you after the reset.",
            more: "The same for the week's limit for all models. After a weekly reset nothing goes on by itself: you get a notification, and the menu can continue them.",
            words: "pause stop percent week usage")
        case .resumeAfterLimit: return .init("Go on after a limit resets", "When Claude Code hits one that resets within 6 hours.",
            more: "Right after the reset it types “continue” in every chat that stopped there, checks that each one went on, and tries again if not. If that doesn't work you get a notification. The menu shows how many chats wait and until when. It never chooses upgrades or paid credits. On battery it only stays awake for the last hour before the reset. Weekly limits are left alone.",
            words: "continue resume wait usage")
        case .usageAlert: return .init("Tell me at", "Any limit: session, weekly or one model's.", words: "usage alert notification percent warning")
        case .usageInMenuBar: return .init("Show usage in the menu bar", "Next to the icon. Orange from 70%, red from 90%.",
            more: "Claude's, or Codex's if you only use that.", words: "percent session week numbers")
        case .codexUsage: return .init("Show Codex's limits too", "In the menu, with the same alert.",
            more: "Ephedrine asks the Codex CLI, which signs in by itself.", words: "openai usage")

        // Connections
        case .cmux: return .init("cmux", "So Ephedrine can read its panes and type “continue” there.",
            more: "With the same rules as in Terminal: only into an empty Claude Code prompt or its limit menu. Use the password you set in cmux. It's kept in your keychain. Saving an empty field removes it.",
            words: "socket password automation terminal")
        case .hotspot: return .init("iPhone hotspot", "Joined when Wi-Fi is gone for 5 seconds.",
            more: "While Ephedrine is keeping the Mac awake: the first try after 5 seconds, then after 10, 20 and 30 seconds, then every 30 seconds. Not while Wi-Fi is switched off or another connection, such as Ethernet, is working. The password is kept in your keychain. Leave it empty to keep the saved one.",
            words: "wifi wi fi network internet location tether password")
        case .tmux: return .init("tmux", "Types “continue” after the network was gone.",
            more: "Only in a pane you mark by running the command shown there in tmux. Dead panes, copy mode and panes with input off are skipped.",
            words: "pane outage terminal")
        case .tmuxOutage: return .init("After an outage of at least", "A shorter gap types nothing.", words: "tmux network seconds")
        case .tmuxEnter: return .init("Press Enter after typing", "Also sends anything already typed in that pane.", words: "tmux return")
        case .keepPasswords: return .init("Keep saved passwords across updates", "Otherwise you type them again each time.",
            more: "After every update macOS stops Ephedrine reading the passwords it saved, and nothing in cmux is watched until you type them again. On, a second copy is kept that macOS's own security tool can read. Any app running as you could read that copy the same way, without asking. Covers the cmux and the hotspot password. If Ephedrine can't read one right now, save it once more after turning this on.",
            words: "keychain upgrade")

        // Sounds
        case .soundsOn: return .init("Play sounds", "Notifications show either way.",
            more: "They play at your Mac's volume, and don't follow Focus or Do Not Disturb.",
            words: "mute audio volume")
        case .quietHours: return .init("Quiet hours", "For the hours you're asleep.",
            more: "Sounds are also quiet whenever “I'm leaving” is on or the lid is shut. The play buttons below always work.", words: "night do not disturb from until")
        case .soundNeedsYou: return sound("After 6 seconds without an answer.")
        case .soundSessionDone: return sound("Its turn is over. Short turns stay quiet.")
        case .soundAllDone: return sound("The last one still working is done.")
        case .soundSleepSoon: return sound("With the notice that the Mac sleeps in a few seconds.")
        case .soundBattery: return sound("Reached, or the agents are about to be paused.")
        case .soundUsage: return sound("Past the level you set, or a session hit its limit.")
        case .soundAttention: return sound("It gave up retrying, got too hot, or needs a password again.")

        // Menu and shortcuts
        case .iconColors: return .init("Colors", "Match the menu bar, an orange spark, or a color by state.",
            more: "Color by state: orange while it keeps the Mac awake, blue during a lid session you started, purple while you're away. Idle stays plain.",
            words: "menu bar icon color colour spark style")
        case .keyOpenMenu, .keyNeedsYou, .keyMessages, .keyLeaving, .keyStayAwake, .keyKeepAwake, .keySettings:
            guard let a = shortcutAction else { return .init(rawValue) }
            return .init(a.label, words: "shortcut hotkey keyboard key")
        case .shortcutReset: return .init("All shortcuts", "Back to how they came.", words: "reset default hotkey keyboard")

        // General
        case .openAtLogin: return .init("Open at login", words: "start startup launch boot")
        case .updates: return .init("Check for new versions", "Every 6 hours.",
            more: "Asks GitHub. A newer version shows at the top of the menu.", words: "update upgrade")
        case .appNap: return .init("No App Nap for terminals, editors and agents", "Stops macOS slowing them down in the background.",
            more: "Writes NSAppSleepDisabled into those apps' settings and puts the old value back when you turn this off. Each app picks it up the next time it opens.",
            words: "slow throttle")
        case .permNotifications: return .init("Notifications", words: "permission allow")
        case .permTerminal: return .init("Terminal control", words: "permission automation allow")
        case .setupWindow: return .init("Setup", "The screen from the first start.", words: "permissions welcome onboarding")
        case .log: return .init("Log", "What Ephedrine did, and when.", words: "debug history")
        case .report: return .init("Report a problem", "Copy the details, then paste them into a new issue.",
            more: "Versions, power, lid and which settings are on. No names of apps, folders or networks.", words: "bug help issue github support")
        case .version: return .init("Version", words: "about update what's new")
        }
    }
}

/// Lowercase words without accents, apostrophes and hyphens: "Wi-Fi" is "wifi", "I'm" is "im".
func searchWords(_ s: String) -> [String] {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        .filter { !"'’‘-‑".contains($0) }
        .split { !$0.isLetter && !$0.isNumber && $0 != "%" }.map(String.init)
}

/// What the search shows, by page, the best page first: a setting called just
/// that, then the page called that, then titles, then everything else. Every
/// typed word must start a word of the setting (or, when nothing does, be
/// somewhere in it). `hidden`: settings that aren't on this Mac.
public func searchSettings(_ query: String, hidden: Set<SettingID> = []) -> [(page: SettingsPage, ids: [SettingID])] {
    let typed = searchWords(query)
    guard !typed.isEmpty else { return [] }
    let ranks = 0...4
    func rank(_ id: SettingID, _ page: SettingsPage, _ section: String, _ hit: (String, String) -> Bool) -> Int? {
        func all(_ have: [String]) -> Bool { typed.allSatisfy { t in have.contains { hit($0, t) } } }
        let i = id.info, title = searchWords(i.title), of = searchWords(page.title), words = searchWords(i.words + " " + section)
        if title == typed { return 0 }
        if all(of) { return 1 }
        if all(title) { return 2 }
        if all(title + of + words) { return 3 }
        return all(title + of + words + searchWords(i.short + " " + i.more)) ? 4 : nil
    }
    func find(_ hit: (String, String) -> Bool) -> [(page: SettingsPage, ids: [SettingID])] {
        var pages: [(page: SettingsPage, best: Int, ids: [SettingID])] = []
        for p in SettingsPage.allCases {
            let found = p.sections.flatMap { s in s.ids.filter { !hidden.contains($0) }.compactMap { id in rank(id, p, s.title, hit).map { (id, $0) } } }
            guard let best = found.map(\.1).min() else { continue }
            pages.append((p, best, ranks.flatMap { r in found.filter { $0.1 == r }.map(\.0) }))
        }
        return ranks.flatMap { r in pages.filter { $0.best == r }.map { ($0.page, $0.ids) } }
    }
    let starts = find { $0.hasPrefix($1) }
    return starts.isEmpty ? find { $0.contains($1) } : starts
}
