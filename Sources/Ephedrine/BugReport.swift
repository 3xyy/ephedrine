import Cocoa
import EphedrineCore
import UserNotifications

// Settings › General › "Copy details": see BugReport.swift in EphedrineCore for
// what goes in it and what never does.

let issuesURL = "https://github.com/3xyy/ephedrine/issues/new"

private func sysctlString(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "unknown" }
    return String(cString: buf)
}

extension AppController {
    /// Puts the details on the clipboard; `done` runs once they're there.
    func copyBugReport(done: @escaping () -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let notifications = s.authorizationStatus == .authorized ? "allowed" : s.authorizationStatus == .notDetermined ? "not asked yet" : "off"
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(self.bugReportText(notifications: notifications), forType: .string)
                logLine("copied the details for a bug report")
                done()
            }
        }
    }

    func bugReportText(notifications: String) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let sessions = readSessions()
        var working: [String: Int] = [:]
        for s in sessions.working { working[agentForSession(s).displayName, default: 0] += 1 }
        let marker = fm.fileExists(atPath: lidMarkerPath)
        return bugReport(BugReportFacts(
            version: appVersion, build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?",
            macOS: "\(os.majorVersion).\(os.minorVersion)\(os.patchVersion > 0 ? ".\(os.patchVersion)" : "") (\(sysctlString("kern.osversion")))",
            model: sysctlString("hw.model"), pluggedIn: onACPower(), batteryPercent: batteryPercent(),
            lidClosed: lidClosedNow(), externalDisplay: externalDisplayActive(), lidSetup: lidSetupOK,
            sleepDisabled: sleepIsDisabled(), sleepDisabledByUs: marker,
            holdingMac: awake.systemOn, holdingScreen: awake.displayOn,
            stopped: heatStop.stopped ? "heat" : batteryStop.stopped ? "battery limit" : nil,
            thermal: thermalStateText(), working: working, waiting: sessions.openWaits.count,
            hooks: agentHookStates().map { s in
                (s.agent.displayName, s.state == .ready ? "ready" : s.state == .needsSetup ? "needs setup" : "not installed")
            },
            notifications: notifications, terminalTabs: terminalTabsSeen), settings: settings)
    }

    @objc func reportProblem() {
        if let url = URL(string: issuesURL) { NSWorkspace.shared.open(url) }
    }
}
