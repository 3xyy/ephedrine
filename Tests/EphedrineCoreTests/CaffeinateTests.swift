import Foundation
import Testing
@testable import EphedrineCore

@Test func onlyAnOpenEndedCaffeinateRunsForever() {
    for a in ["caffeinate", "caffeinate -i", "/usr/bin/caffeinate -dimsu", "caffeinate -d -s", "caffeinate -i --"] {
        #expect(caffeinateRunsForever(a.components(separatedBy: " ")), "\(a)")
    }
    for a in ["caffeinate -i -t 300", "caffeinate -it300", "caffeinate -t 300", "caffeinate -w 123", "caffeinate -diw 123",
              "caffeinate make all", "caffeinate -i make -j8", "caffeinate -- make", "caffeinate -m"] {
        #expect(!caffeinateRunsForever(a.components(separatedBy: " ")), "\(a)")
    }
}

private let now = Date(timeIntervalSince1970: 100_000)
private func proc(_ pid: Int32, _ ppid: Int32, _ name: String, age: TimeInterval) -> ProcEntry {
    ProcEntry(pid: pid, ppid: ppid, start: Int64((100_000 - age) * 1_000_000), name: name)
}

@Test func aForgottenCaffeinateIsFoundButNeverAnAgentsOwn() {
    let all = [proc(10, 1, "zsh", age: 9000), proc(11, 10, "caffeinate", age: 7200),        // typed by hand
               proc(20, 1, "claude", age: 9000), proc(21, 20, "zsh", age: 9000), proc(22, 21, "caffeinate", age: 8000),   // an agent's
               proc(30, 1, "caffeinate", age: 60),                                          // just started
               proc(31, 1, "caffeinate", age: 8500),                                        // its terminal is gone
               proc(32, 1, "caffeinate", age: 8600),                                        // another user's
               proc(33, 1, "caffeinate", age: 8700), proc(40, 1, "make", age: 8800)]
    let argv: [Int32: [String]] = [10: ["-zsh"], 11: ["caffeinate", "-d"], 20: ["claude"], 21: ["zsh"], 22: ["caffeinate"], 30: ["caffeinate"],
                                   31: ["caffeinate", "-i"], 33: ["caffeinate", "-t", "90000"], 40: ["make"]]
    #expect(forgottenCaffeinates(all, now: now) { argv[$0] }.map(\.pid) == [31, 11])
}

// ── usage in the menu bar ──

private func limit(_ key: String, _ pct: Double, resets: TimeInterval? = 3600, window: TimeInterval? = nil, severity: String? = nil) -> UsageLimit {
    UsageLimit(key: key, label: key, percent: pct, resetsAt: resets.map { now.addingTimeInterval($0) }, severity: severity, window: window)
}

@Test func theMenuBarShowsTheLimitsYouPicked() {
    let claude = [limit("session", 38.4), limit("weekly_scoped:Fable", 90), limit("weekly_all", 71)]
    func text(_ m: MenuBarUsage) -> String? { menuBarUsage(m, claude: claude, codex: [], now: now)?.text }
    #expect(text(.off) == nil); #expect(text(.session) == "38%"); #expect(text(.week) == "71%"); #expect(text(.both) == "38% · 71%")
    let both = menuBarUsage(.both, claude: claude, codex: [limit("codex:x:primary", 1, window: 18000)], now: now)
    #expect(both?.spoken == "Claude: session 38%, week 71%")
    #expect(both?.level == .warning)          // from the 71%, not the Fable limit that isn't shown
    #expect(menuBarUsage(.session, claude: claude, codex: [], now: now)?.level == .normal)
}

@Test func theMenuBarShowsCodexWithoutClaude() {
    let codex = [limit("codex:codex:primary", 96, window: 18000), limit("codex:codex:secondary", 65, window: 604800)]
    let t = menuBarUsage(.both, claude: [], codex: codex, now: now)
    #expect(t?.text == "96% · 65%"); #expect(t?.spoken == "Codex: session 96%, week 65%"); #expect(t?.level == .critical)
    #expect(menuBarUsage(.both, claude: [], codex: [], now: now) == nil)
}

@Test func aNumberFromBeforeTheResetIsNotShown() {
    let claude = [limit("session", 99, resets: -10), limit("weekly_all", 12)]
    #expect(menuBarUsage(.both, claude: claude, codex: [], now: now)?.text == "12%")
    #expect(menuBarUsage(.session, claude: claude, codex: [], now: now) == nil)
    #expect(menuBarUsage(.session, claude: [limit("five_hour", 5, resets: nil)], codex: [], now: now)?.text == "5%")
}

@Test func theMenuBarNumbersStartOff() {
    let name = "mbu-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    let s = AppSettings(defaults: d)
    #expect(s.menuBarUsage == .off)
    s.menuBarUsage = .both
    #expect(AppSettings(defaults: d).menuBarUsage == .both)
}
