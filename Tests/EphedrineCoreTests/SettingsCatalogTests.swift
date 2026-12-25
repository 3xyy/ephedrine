import Foundation
import Testing
@testable import EphedrineCore

private func found(_ q: String, hidden: Set<SettingID> = []) -> [SettingID] { searchSettings(q, hidden: hidden).flatMap(\.ids) }

@Test func everySettingIsOnExactlyOnePage() {
    let placed = SettingsPage.allCases.flatMap { $0.sections.flatMap(\.ids) }
    for id in SettingID.allCases { #expect(placed.filter { $0 == id }.count == 1, "\(id)") }
}

@Test func everySoundShortcutAndDetectorHasARow() {
    #expect(Set(SettingID.allCases.compactMap(\.soundEvent)) == Set(SoundEvent.allCases))
    #expect(Set(SettingID.allCases.compactMap(\.shortcutAction)) == Set(ShortcutAction.allCases))
    #expect(Set(SettingID.allCases.compactMap(\.detectorKey)) == ["terminal", "monitor", "ssh", "transfer", "agents"])
}

/// Typed in full, a title finds its setting first.
@Test func everySettingIsFoundByItsTitle() {
    for id in SettingID.allCases {
        #expect(!id.info.title.isEmpty, "\(id)")
        #expect(found(id.info.title).first?.info.title == id.info.title, "\(id)")   // "Setup" is on two pages
        #expect(found(id.info.title).contains(id), "\(id)")
    }
}

@Test func theSearchKnowsWhatPeopleType() {
    for q in ["im leaving", "I'm leaving", "I’M LEAVING"] { #expect(found(q).first == .leavingNow, "\(q)") }
    for q in ["wifi", "Wi-Fi", "wi fi"] { #expect(found(q).contains(.hotspot), "\(q)") }
    for (q, id) in [("caffeine", SettingID.stayAwake), ("mute", .lidMute), ("too hot", .lidHeat), ("clamshell", .lidWork), ("retry", .retry),
                    ("battery limit", .batteryFloor), ("pause percent", .pauseSession), ("hotkey menu", .keyOpenMenu), ("update", .updates),
                    ("quiet hours", .quietHours), ("bug", .report), ("startup", .openAtLogin), ("cmux", .cmux)] {
        #expect(found(q).contains(id), "\(q)")
    }
    #expect(found("sock").contains(.cmux))        // the start of a word is enough
    #expect(found("age").contains(.retry) && !found("age").contains(.usageAlert))   // "agents", not "usage"
    #expect(found("etwork").contains(.hotspot))   // the middle of a word only when nothing starts so
    #expect(found("sudoers") == [.lidSetup])      // only "More" says it
}

@Test func theBestMatchComesFirst() {
    // A page's name puts that page first, whole and in its own order.
    for (q, p) in [("battery", SettingsPage.battery), ("lid", .lid), ("sleep", .sleep), ("sound", .sounds), ("usage", .limits), ("agents", .agents)] {
        #expect(searchSettings(q).first?.page == p, "\(q)")
        #expect(searchSettings(q).first?.ids == p.sections.flatMap(\.ids), "\(q)")
    }
    // A setting called just that comes before the page of the same name.
    #expect(found("im leaving").first == .leavingNow && searchSettings("im leaving").contains { $0.page == .leaving })
    // Titles, then the words, then the texts.
    #expect(found("mute").prefix(2) == [.lidMute, .soundsOn])
    let reset = searchSettings("reset").map(\.page)
    #expect(reset.prefix(3) == [.limits, .now, .menu] && reset.dropFirst(3).contains(.battery))
    let low = searchSettings("low power mode")
    #expect(low.prefix(2).map(\.page) == [.lid, .battery] && low.prefix(2).map(\.ids.first) == [.lidLowPower, .lowPowerBelow])
    #expect(found("docker").first == .lidDocker)
}

@Test func anEmptyOrStrangeSearchFindsNothing() {
    for q in ["", "   ", "'", "xyzzy", "battery xyzzy"] { #expect(found(q).isEmpty, "\(q)") }
}

@Test func whatIsntOnThisMacIsntFound() {
    #expect(found("codex limits").contains(.codexUsage))
    #expect(!found("codex limits", hidden: [.codexUsage]).contains(.codexUsage))
}

/// One line per setting: the rest is behind "More".
@Test func theShortLinesAreShort() {
    for id in SettingID.allCases {
        #expect(id.info.short.count <= 72 && !id.info.short.contains("\n"), "\(id): \(id.info.short.count)")
        #expect(id.info.title.count <= 50, "\(id)")
    }
}

/// A text that sends people to a page names one that's there.
@Test func noTextNamesAPageThatsGone() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let files = try #require(FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } + [root.appendingPathComponent("README.md"), root.appendingPathComponent("scripts/ephedrine")]
    #expect(files.count > 20)
    let pages = Set(SettingsPage.allCases.map(\.title)), named = try Regex("(System |cmux |cmux, open )?Settings(?: ›| →|,) ([A-Z][A-Za-z']+(?: [a-z]+)*)")
    var seen = 0
    for f in files {
        for (n, line) in try String(contentsOf: f, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            for m in line.matches(of: named) {
                let said = String(m.output[2].substring ?? "")
                if m.output[1].substring != nil || said == "Automation" || said == "Usage" { continue }   // macOS's, cmux's and claude.ai's settings
                seen += 1
                #expect(pages.contains { said == $0 || said.hasPrefix($0 + " ") }, "\(f.lastPathComponent):\(n + 1) names “\(said)”")
            }
        }
    }
    #expect(seen > 5)
}
