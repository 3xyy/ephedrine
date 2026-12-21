import Cocoa
import EphedrineCore
import UserNotifications

// ephedrine:// links from other apps (Raycast, Shortcuts, `open`), and the
// status file they can read back. Parsing and the file's shape live in
// EphedrineCore (Control.swift); this maps them onto the menu's own actions.

let statusPath = "\(home)/.claude/ephedrine/status.json"

extension AppController {
    func application(_ application: NSApplication, open urls: [URL]) {
        let from = linkSender()
        for url in urls {
            if pendingLinks != nil { pendingLinks?.append((url, from)) } else { handleControlURL(url, from: from) }
        }
        // macOS brings the app a link is for to the front. With no window to
        // show, that left the keyboard going nowhere (2026-12-21: still in
        // front seconds later), so give it back. Activation can land just
        // after this call, hence the second look.
        for delay in [0.0, 0.25] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.giveFocusBack() }
        }
    }

    /// Back to the app you were in, unless a window of ours is open (Settings, setup).
    private func giveFocusBack() {
        guard NSApp.isActive, !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        NSApp.hide(nil)                       // hands the focus to the previous app…
        NSApp.unhideWithoutActivation()       // …and leaves us ready to show a window later
    }

    /// Which app opened the link, from the Apple Event that carried it, for the log.
    private func linkSender() -> String {
        guard let pid = NSAppleEventManager.shared().currentAppleEvent?
                .attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value,
              pid > 0 else { return "unknown app" }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return "pid \(pid)" }   // `open` has exited by now
        return app.bundleIdentifier ?? app.localizedName ?? "pid \(pid)"
    }

    func handleControlURL(_ url: URL, from: String = "unknown app") {
        let shown = String(url.absoluteString.prefix(120))
        switch parseControlURL(url) {
        case .failure(let why):
            logLine("link from \(from) refused (\(why.rawValue)): \(shown)")
        case .success(let cmd):
            logLine("link from \(from): \(cmd.summary)")
            let before = settings.enabled
            run(cmd)
            if linkNeedsNotice(enabledBefore: before, enabledNow: settings.enabled, sender: from) { linkTurnedOffNotify() }
        }
    }

    private func linkTurnedOffNotify() {
        let c = UNMutableNotificationContent()
        c.title = "Keep awake was turned off by a link"
        c.body = "The Mac can now sleep while agents are working. If that wasn't you, turn it back on."
        c.categoryIdentifier = "KA_LINK_OFF"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ka_link_off", content: c, trigger: nil))
    }

    private func run(_ cmd: ControlCommand) {
        switch cmd {
        case .stayAwakeIndefinitely: stayAwakeIndefinitely()
        case .stayAwake(let m): stayAwake(minutes: m)
        case .addStayAwake(let m): addStayAwake(seconds: TimeInterval(m * 60))
        case .stayAwakeOff: stopStayAwake()
        case .away(let s):
            // On and off do nothing when already so, so a script can repeat them.
            switch s {
            case .on: if !awayMode { toggleAway() }
            case .off: if awayMode { exitAway("link") }
            case .toggle: toggleAway()
            }
        case .keepAwake(let s):
            switch s {
            case .on: settings.enabled = true
            case .off: settings.enabled = false
            case .toggle: settings.enabled.toggle()
            }
        case .openSettings: openSettings()
        }
        evaluate()
        writeStatus(force: true)
    }

    /// Writes status.json when what it says has changed (statusWriteDue):
    /// owner-only, all at once (a temp file renamed over it), so a reader
    /// never sees half of one.
    func writeStatus(force: Bool = false) {
        let sessions = readSessions()
        let live = sessions.live
        var agents: [String] = []
        for s in live.keys { let n = agentForSession(s).displayName; if !agents.contains(n) { agents.append(n) } }
        let stay: ControlStatus.StayAwake? = manualKeepAwake ? .init(until: nil, indefinite: true)
            : keepAwakeUntil.map { .init(until: $0, indefinite: false) }
        let next = ControlStatus(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                                 pid: getpid(), enabled: settings.enabled, keepingAwake: awake.systemOn,
                                 headline: statusText(), detail: nextText(), stayAwake: stay, away: awayMode,
                                 workingSessions: live.count, workingAgents: agents.sorted(),
                                 waiting: sessions.openWaits.values.sorted { $0.since < $1.since }.map(ControlStatus.Waiting.init),
                                 usage: allUsageLimits.map(ControlStatus.Usage.init), updatedAt: Date())
        guard force || statusWriteDue(last: lastStatus, lastWrite: lastStatusWrite, there: fm.fileExists(atPath: statusPath),
                                      next: next, now: Date()) else { return }
        let tmp = statusPath + ".tmp"
        guard fm.createFile(atPath: tmp, contents: next.encoded(), attributes: [.posixPermissions: 0o600]),
              rename(tmp, statusPath) == 0 else {
            try? fm.removeItem(atPath: tmp)
            return
        }
        lastStatus = next; lastStatusWrite = Date()
    }

    func removeStatus() { try? fm.removeItem(atPath: statusPath) }
}
