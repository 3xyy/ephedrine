import Foundation
import Testing
@testable import EphedrineCore

private func facts() -> BugReportFacts {
    BugReportFacts(version: "1.3.6", build: "15", macOS: "27.2 (26C61)", model: "Mac16,1", pluggedIn: false, batteryPercent: 63,
                   lidClosed: true, externalDisplay: true, lidSetup: true, sleepDisabled: true, sleepDisabledByUs: false,
                   holdingMac: true, holdingScreen: false, stopped: nil, thermal: "Hot", working: ["Codex": 1, "Claude Code": 2],
                   waiting: 1, hooks: [("Codex", "Needs setup")], notifications: "allowed", terminalTabs: -1)
}

private func withSettings(_ body: (AppSettings) -> Void) {
    let name = "report-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    body(AppSettings(defaults: d))
}

@Test func aBugReportHasWhatsNeeded() {
    withSettings { s in
        s.batteryFloor = 50; s.awakeOnCharger = true
        let t = bugReport(facts(), settings: s)
        for line in ["Ephedrine 1.3.6 (15)", "macOS 27.2 (26C61), Mac16,1", "Power: on battery, 63%", "Heat: hot",
                     "Lid: shut, external display, set up", "Sleep switched off: yes, not by Ephedrine", "Keeping awake: Mac",
                     "Working: Claude Code 2, Codex 1, waiting 1", "Hooks: Codex needs setup", "Terminal tabs read: not yet",
                     "  battery limit: 50%", "  on the charger: on, screen on, lid on"] {
            #expect(t.components(separatedBy: "\n").contains(line), "missing: \(line)")
        }
    }
}

@Test func aBugReportSaysWhatStoppedIt() {
    withSettings { s in
        s.batteryFloor = lidOnlyPluggedIn
        var f = facts(); f.holdingMac = false; f.stopped = "battery limit"; f.working = [:]; f.waiting = 0
        f.sleepDisabled = false; f.batteryPercent = nil; f.pluggedIn = true
        let t = bugReport(f, settings: s)
        #expect(t.contains("Keeping awake: nothing (stopped: battery limit)"))
        #expect(t.contains("Working: none\n"))
        #expect(t.contains("Sleep switched off: no\n"))
        #expect(t.contains("Power: plugged in\n"))
        #expect(t.contains("battery limit: only on the charger"))
    }
}

@Test func aBugReportNamesNothingPrivate() {
    withSettings { s in
        s.hotspotSSID = "Priya's iPhone"
        s.awayKeepRunning = ["com.secret.client"]; s.alwaysPause = ["com.other.thing"]
        s.tmuxTargets = ["acme-merger:1.0"]
        let t = bugReport(facts(), settings: s)
        for private_ in ["Priya", "com.secret", "com.other", "acme"] { #expect(!t.contains(private_)) }
        #expect(t.contains("hotspot: set"))
        #expect(t.contains("tmux panes: 1"))
        #expect(t.contains("own app lists: 1 kept running, 1 always paused"))
    }
}
