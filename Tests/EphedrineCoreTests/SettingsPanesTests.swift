import Testing
import Foundation
@testable import EphedrineCore

private func attention(lidSetupOK: Bool = true, lowPowerSetupNeeded: Bool = false, cmux: CmuxRowState = .connected(1),
                       updateAvailable: Bool = false) -> SettingsAttention {
    SettingsAttention.evaluate(lidSetupOK: lidSetupOK, lowPowerSetupNeeded: lowPowerSetupNeeded, cmux: cmux, updateAvailable: updateAvailable)
}

@Test func attentionNoneWhenAllIsWell() {
    #expect(attention() == SettingsAttention(lid: false, claude: false, about: false))
}

@Test func attentionLid() {
    #expect(attention(lowPowerSetupNeeded: true) == SettingsAttention(lid: true))
}

@Test func attentionLidNotWithoutSetup() {
    // Setup is optional: never having done it gets no dot, since declining it couldn't clear one.
    #expect(attention(lidSetupOK: false) == SettingsAttention())
    #expect(attention(lidSetupOK: false, lowPowerSetupNeeded: true) == SettingsAttention())
}

@Test func attentionClaude() {
    #expect(attention(cmux: .unreadablePassword) == SettingsAttention(claude: true))
    #expect(attention(cmux: .badPassword) == SettingsAttention(claude: true))
    for quiet: CmuxRowState in [.notInstalled, .notRunning, .noPassword, .checking, .noPasswordInCmux, .notWatched,
                                .failed, .connected(0), .connected(3)] {
        #expect(attention(cmux: quiet) == SettingsAttention(), "\(quiet)")
    }
}

@Test func attentionAbout() {
    #expect(attention(updateAvailable: true) == SettingsAttention(about: true))
    #expect(attention(lowPowerSetupNeeded: true, cmux: .badPassword, updateAvailable: true)
            == SettingsAttention(lid: true, claude: true, about: true))
}

@Test func generalBanner() {
    let on = SettingsBanners.general(enabled: true)
    #expect(on.headline == "Keeping the Mac awake while agents work")
    #expect(on.sentence == "Once they're done it sleeps the way you set under Sleep. Stay awake, I'm leaving and lid sessions work either way.")
    let off = SettingsBanners.general(enabled: false)
    #expect(off.headline == "Off, macOS sleeps as usual")
    #expect(off.sentence == "Ephedrine won't keep the Mac awake for agents. Stay awake, I'm leaving and lid sessions still work.")
}

@Test func sleepBannerModes() {
    let idle = SettingsBanners.sleep(enabled: true, finishMode: .sleepIfIdle, waitSeconds: 300, powerMode: .always)
    #expect(idle.headline == "After the agents finish, the Mac sleeps once you're away")
    #expect(idle.sentence == "It waits until the keyboard and mouse have been idle for 5 minutes.")
    let always = SettingsBanners.sleep(enabled: true, finishMode: .alwaysSleep, waitSeconds: 300, powerMode: .always)
    #expect(always.headline == "After the agents finish, the Mac sleeps even if you're using it")
    #expect(always.sentence == "It sleeps 5 minutes after they're done, even while you're typing.")
    let normal = SettingsBanners.sleep(enabled: true, finishMode: .stayNormal, waitSeconds: 300, powerMode: .always)
    #expect(normal.headline == "After the agents finish, macOS handles sleep")
    #expect(normal.sentence == "Ephedrine only keeps the Mac awake while agents work.")
}

@Test func sleepBannerMasterOff() {
    // Keep-awake off: nothing sleeps the Mac after Claude, whatever the mode.
    for mode in FinishMode.allCases {
        let off = SettingsBanners.sleep(enabled: false, finishMode: mode, waitSeconds: 300, powerMode: .batteryOnly)
        #expect(off.headline == "Off, macOS sleeps as usual", "\(mode)")
        #expect(off.sentence == "“Keep awake while agents work” is off under General, so Ephedrine doesn't sleep the Mac after they finish.", "\(mode)")
    }
}

@Test func sleepBannerWait() {
    func wait(_ s: Int) -> String { SettingsBanners.sleep(enabled: true, finishMode: .alwaysSleep, waitSeconds: s, powerMode: .always).sentence }
    #expect(wait(15) == "It sleeps 15 seconds after they're done, even while you're typing.")
    #expect(wait(1) == "It sleeps 1 second after they're done, even while you're typing.")
    #expect(wait(60) == "It sleeps 1 minute after they're done, even while you're typing.")
    #expect(wait(120) == "It sleeps 2 minutes after they're done, even while you're typing.")
    #expect(wait(600) == "It sleeps 10 minutes after they're done, even while you're typing.")
}

@Test func sleepBannerPowerSource() {
    let battery = SettingsBanners.sleep(enabled: true, finishMode: .sleepIfIdle, waitSeconds: 30, powerMode: .batteryOnly)
    #expect(battery.sentence == "It waits until the keyboard and mouse have been idle for 30 seconds. Plugged in, your normal macOS settings apply.")
    let ac = SettingsBanners.sleep(enabled: true, finishMode: .alwaysSleep, waitSeconds: 30, powerMode: .acOnly)
    #expect(ac.sentence == "It sleeps 30 seconds after they're done, even while you're typing. On battery, your normal macOS settings apply.")
    // Nothing auto-sleeps, so the power source doesn't matter.
    let normal = SettingsBanners.sleep(enabled: true, finishMode: .stayNormal, waitSeconds: 30, powerMode: .batteryOnly)
    #expect(normal.sentence == "Ephedrine only keeps the Mac awake while agents work.")
}

@Test func lidBanner() {
    let notSetUp = SettingsBanners.lid(setupOK: false, lowPowerSetupNeeded: false, whileClaude: true, keepAwakeOn: true, claudeCanHoldLid: true)
    #expect(notSetUp.headline == "Lid-closed mode isn't set up")
    #expect(notSetUp.action == .setUp)
    // The stamp rule only counts once setup is installed.
    #expect(SettingsBanners.lid(setupOK: false, lowPowerSetupNeeded: true, whileClaude: true, keepAwakeOn: true, claudeCanHoldLid: true).action == .setUp)

    let ready = SettingsBanners.lid(setupOK: true, lowPowerSetupNeeded: false, whileClaude: true, keepAwakeOn: true, claudeCanHoldLid: true)
    #expect(ready.headline == "Lid-closed mode is ready")
    #expect(ready.action == nil)
    #expect(ready.sentence.contains("keep going"))
    #expect(!ready.sentence.contains("Low Power"))

    let step = SettingsBanners.lid(setupOK: true, lowPowerSetupNeeded: true, whileClaude: true, keepAwakeOn: true, claudeCanHoldLid: true)
    #expect(step.headline == "Lid-closed mode needs one more step")
    #expect(step.action == .rerunSetup)
    #expect(step.sentence.contains("Low Power Mode needs the setup re-run"))

    let off = SettingsBanners.lid(setupOK: true, lowPowerSetupNeeded: false, whileClaude: false, keepAwakeOn: true, claudeCanHoldLid: false)
    #expect(off.sentence.contains("“While agents work” is off"))
    #expect(!off.sentence.contains("keeps going"))
}

@Test func lidBannerWhenClaudeCantHoldTheLid() {
    func sentence(whileClaude: Bool = true, keepAwakeOn: Bool = true, can: Bool) -> String {
        SettingsBanners.lid(setupOK: true, lowPowerSetupNeeded: false, whileClaude: whileClaude,
                            keepAwakeOn: keepAwakeOn, claudeCanHoldLid: can).sentence
    }
    #expect(sentence(can: true) == "Close the lid while agents work and they keep going, then the Mac sleeps a minute after they finish.")
    // Keep-awake off (the master switch wins even if claudeCanHoldLid came in true).
    for can in [false, true] {
        #expect(sentence(keepAwakeOn: false, can: can)
                == "Lid sessions you start work. “Keep awake while agents work” is off under General, so closing the lid mid-task lets the Mac sleep.")
    }
    // "While agents work" off.
    #expect(sentence(whileClaude: false, can: false)
            == "Lid sessions you start work. “While agents work” is off, so closing the lid mid-task lets the Mac sleep.")
    // A battery or heat stop, with both switches on.
    #expect(sentence(can: false) == "The battery or heat limit applies right now, so closing the lid mid-task lets the Mac sleep.")
    // The re-run step keeps the reason.
    let step = SettingsBanners.lid(setupOK: true, lowPowerSetupNeeded: true, whileClaude: true, keepAwakeOn: false, claudeCanHoldLid: false)
    #expect(step.action == .rerunSetup)
    #expect(step.sentence.hasPrefix("Lid sessions you start work. “Keep awake while agents work” is off"))
    #expect(!step.sentence.contains("keeps going"))
}

@Test func claudeBanner() {
    let off = SettingsBanners.claude(autoContinue: .off, autoResumeLimit: false, cmux: .notInstalled)
    #expect(off.headline == "Not retrying API errors")
    #expect(off.sentence == "Doesn't continue after a usage limit.")

    let terminal = SettingsBanners.claude(autoContinue: .fast, autoResumeLimit: true, cmux: .noPassword)
    #expect(terminal.headline == "Retrying API errors in Terminal")
    #expect(terminal.sentence.contains("every 15s, 5 tries"))
    #expect(terminal.sentence.contains("Waits out usage limits"))
    #expect(terminal.sentence.contains("no socket password"))

    #expect(SettingsBanners.claude(autoContinue: .backoff, autoResumeLimit: true, cmux: .connected(2)).headline
            == "Retrying API errors in Terminal and cmux")
    #expect(SettingsBanners.claude(autoContinue: .backoff, autoResumeLimit: true, cmux: .connected(2)).sentence
            .hasSuffix("cmux is connected, 2 panes."))
    #expect(SettingsBanners.claude(autoContinue: .backoff, autoResumeLimit: true, cmux: .connected(1)).sentence
            .hasSuffix("cmux is connected, 1 pane."))
    #expect(SettingsBanners.claude(autoContinue: .persistent, autoResumeLimit: true, cmux: .unreadablePassword).sentence
            .contains("can't read the saved cmux password"))
    #expect(SettingsBanners.claude(autoContinue: .persistent, autoResumeLimit: true, cmux: .badPassword).sentence
            .contains("turned the saved password down"))
    #expect(SettingsBanners.claude(autoContinue: .persistent, autoResumeLimit: true, cmux: .noPasswordInCmux).sentence
            .hasSuffix("cmux has no socket password set in its Automation settings."))
    // cmux off or checking adds nothing and doesn't claim cmux.
    for quiet: CmuxRowState in [.notInstalled, .notRunning, .checking, .notWatched, .failed] {
        let b = SettingsBanners.claude(autoContinue: .fast, autoResumeLimit: true, cmux: quiet)
        #expect(b.headline == "Retrying API errors in Terminal", "\(quiet)")
        #expect(!b.sentence.contains("cmux"), "\(quiet)")
    }
}

@Test func awayBanner() {
    let here = SettingsBanners.away(isAway: false)
    let gone = SettingsBanners.away(isAway: true)
    #expect(here.headline == "I'm leaving pauses your apps and turns the screen off")
    #expect(gone.headline == here.headline)
    #expect(gone.sentence.hasPrefix("You're away now. The agents keep working, then"))
    #expect(here.sentence.hasPrefix("Other apps get paused, so the agents have the Mac to themselves. They keep working, then"))
    #expect(here.sentence.hasSuffix("open the lid to come back."))
}

@Test func aboutBanner() {
    let ok = SettingsBanners.about(version: "1.4.0", latest: nil, checksForUpdates: true)
    #expect(ok.headline == "Ephedrine 1.4.0")
    #expect(ok.sentence.contains("up to date"))
    let off = SettingsBanners.about(version: "1.4.0", latest: nil, checksForUpdates: false)
    #expect(off.sentence.contains("Update checks are off"))
    let newer = SettingsBanners.about(version: "1.4.0", latest: "1.5.0", checksForUpdates: false)
    #expect(newer.headline == "Ephedrine 1.4.0, 1.5.0 is out")
    #expect(newer.sentence.contains("brew upgrade 3xyy/tap/ephedrine"))
}

@Test func hotspotBadge() {
    #expect(SettingsBanners.hotspotBadge(name: "", saved: .found) == ("Not set up", .dim))
    #expect(SettingsBanners.hotspotBadge(name: "Pixel", saved: .found) == ("Ready", .ok))
    #expect(SettingsBanners.hotspotBadge(name: "Pixel", saved: .missing) == ("Needs password", .warn))
    #expect(SettingsBanners.hotspotBadge(name: "Pixel", saved: .unreadable) == ("Needs password", .warn))
}

@Test func cmuxBadge() {
    #expect(SettingsBanners.cmuxBadge(.connected(3)) == ("Connected", .ok))
    #expect(SettingsBanners.cmuxBadge(.checking) == ("Checking", .dim))
    #expect(SettingsBanners.cmuxBadge(.notInstalled) == ("Not installed", .dim))
    #expect(SettingsBanners.cmuxBadge(.notRunning) == ("Not running", .dim))
    #expect(SettingsBanners.cmuxBadge(.noPassword) == ("No password", .dim))
    #expect(SettingsBanners.cmuxBadge(.unreadablePassword) == ("Needs password", .warn))
    #expect(SettingsBanners.cmuxBadge(.badPassword) == ("Wrong password", .warn))
    #expect(SettingsBanners.cmuxBadge(.failed) == ("Can't connect", .warn))
    #expect(SettingsBanners.cmuxBadge(.noPasswordInCmux) == ("No password in cmux", .dim))
    #expect(SettingsBanners.cmuxBadge(.notWatched) == ("Not watched", .dim))
}

/// What covers every agent says so. Claude is named only for what's Claude's own.
@Test func sharedFeaturesArentCalledClaudes() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let files = try #require(FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } + [root.appendingPathComponent("README.md")]
    #expect(files.count > 20)
    let old = ["while Claude works", "while Claude is working", "While Claude is working", "Claude finishes", "Claude is done", "Claude's done",
               "Claude keeps going", "Settings → Claude Code", "Settings › Claude Code", "Settings, Claude Code"]
    for f in files {
        for (n, line) in try String(contentsOf: f, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated()
        where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            let text = line.components(separatedBy: " // ")[0]
            for o in old { #expect(!text.contains(o), "\(f.lastPathComponent):\(n + 1) says “\(o)”") }
        }
    }
}
