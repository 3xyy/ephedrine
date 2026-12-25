import Testing
@testable import EphedrineCore
import Foundation

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let hour: TimeInterval = 3600

private func session(_ pct: Double, resets: TimeInterval? = 2 * 3600) -> UsageLimit {
    UsageLimit(key: "session", label: "Session (5h)", percent: pct, resetsAt: resets.map { t0 + $0 })
}
private func week(_ pct: Double, resets: TimeInterval = 72 * 3600) -> UsageLimit {
    UsageLimit(key: "weekly_all", label: "Weekly · all models", percent: pct, resetsAt: t0 + resets)
}

// ── Which limit counts ──

@Test func onlyTheMainLimitsPause() {
    let fable = UsageLimit(key: "weekly_scoped:Fable", label: "Fable only", percent: 99, resetsAt: t0 + hour)
    #expect(pausingLimit(.week, in: [fable, week(10)])?.key == "weekly_all")
    #expect(pausingLimit(.week, in: [fable]) == nil)
    let opus = UsageLimit(key: "seven_day_opus", label: "Opus only", percent: 99, resetsAt: t0 + hour)
    #expect(pausingLimit(.week, in: [opus]) == nil)
    func codex(_ id: String, _ slot: String, _ window: TimeInterval) -> UsageLimit {
        UsageLimit(key: "codex:\(id):\(slot)", label: "", percent: 50, resetsAt: nil, window: window)
    }
    let all = [codex("spark", "primary", 5 * hour), codex("codex", "primary", 5 * hour), codex("codex", "secondary", 168 * hour)]
    #expect(pausingLimit(.session, in: all)?.key == "codex:codex:primary")
    #expect(pausingLimit(.week, in: all)?.key == "codex:codex:secondary")
}

// ── When it pauses and when that's over ──

@Test func itPausesAtTheLevelAndOnlyWhenOn() {
    var p = UsagePause()
    #expect(p.step([session(95), week(95)], sessionAt: 0, weekAt: 0, now: t0) == nil && !p.paused)
    #expect(p.step([session(89.9), week(10)], sessionAt: 90, weekAt: 90, now: t0) == nil && !p.paused)
    #expect(p.step([session(90), week(10)], sessionAt: 90, weekAt: 90, now: t0)
            == .paused(UsagePauseReason(window: .session, percent: 90, resetsAt: t0 + 2 * hour)))
    #expect(p.paused && p.since == t0)
    #expect(p.step([session(93), week(10)], sessionAt: 90, weekAt: 90, now: t0 + 180) == nil)   // said once
    #expect(p.main?.percent == 93 && p.since == t0)
}

@Test func theFiveHourPauseEndsSoonAfterItsReset() {
    var p = UsagePause()
    _ = p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0)
    // The number still says 91% until the next answer.
    #expect(p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0 + 2 * hour + 20) == nil && p.paused)
    let over = p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0 + 2 * hour + 30)
    guard case .lifted(let r, let byReset)? = over else { Issue.record("not lifted: \(String(describing: over))"); return }
    #expect(r.window == .session && byReset && continuesByItself(r, byReset: byReset))
    #expect(!p.paused && p.since == nil)
    #expect(p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0 + 2 * hour + 63) == nil && !p.paused)   // the old number doesn't pause again
}

@Test func theFirstAnswerOfTheNewWindowEndsItToo() {
    var p = UsagePause()
    _ = p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0)
    let e = p.step([session(0, resets: nil)], sessionAt: 90, weekAt: 0, now: t0 + 2 * hour + 5)
    #expect(e == .lifted(UsagePauseReason(window: .session, percent: 91, resetsAt: t0 + 2 * hour), byReset: true))
}

@Test func afterAWeeklyResetTheSessionsWait() {
    var p = UsagePause()
    _ = p.step([session(20), week(90)], sessionAt: 90, weekAt: 80, now: t0)
    #expect(p.main?.window == .week)
    guard case .lifted(let r, let byReset)? = p.step([], sessionAt: 90, weekAt: 80, now: t0 + 73 * hour) else { Issue.record("not lifted"); return }
    #expect(byReset && !continuesByItself(r, byReset: byReset))
    #expect(continuesByItself(r, byReset: false))   // turned off by hand: they go on
}

@Test func withBothReachedTheWeekDecides() {
    var p = UsagePause()
    _ = p.step([session(95), week(95)], sessionAt: 90, weekAt: 90, now: t0)
    #expect(p.main?.window == .week && p.reasons.count == 2)
    #expect(p.step([session(1, resets: 7 * hour), week(95)], sessionAt: 90, weekAt: 90, now: t0 + 2 * hour + 90) == nil)
    #expect(p.paused && p.reasons.map(\.window) == [.week])
}

@Test func raisingTheLevelOrTurningItOffEndsIt() {
    for (s, w) in [(95, 0), (0, 0)] {
        var p = UsagePause()
        _ = p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0)
        guard case .lifted(_, let byReset)? = p.step([session(91)], sessionAt: s, weekAt: w, now: t0 + 60) else { Issue.record("not lifted at \(s)"); continue }
        #expect(!byReset && !p.paused)
    }
}

@Test func noNewsKeepsThePauseOnlyUntilTheReset() {
    var p = UsagePause()
    _ = p.step([session(91)], sessionAt: 90, weekAt: 0, now: t0)
    #expect(p.step([], sessionAt: 90, weekAt: 0, now: t0 + hour) == nil && p.paused)
    #expect(p.step([], sessionAt: 90, weekAt: 0, now: t0 + 3 * hour) != nil && !p.paused)
    // Without a reset time there would be no end to it.
    var q = UsagePause()
    _ = q.step([session(91, resets: nil)], sessionAt: 90, weekAt: 0, now: t0)
    #expect(q.paused)
    #expect(q.step([], sessionAt: 90, weekAt: 0, now: t0 + 3) != nil && !q.paused)
}

@Test func goingOnAnywayLastsUntilTheReset() throws {
    var p = UsagePause()
    _ = p.step([session(91), week(50)], sessionAt: 90, weekAt: 90, now: t0)
    p.waive()
    #expect(!p.paused)
    #expect(p.step([session(97, resets: 2 * hour + 1), week(50)], sessionAt: 90, weekAt: 90, now: t0 + 60) == nil && !p.paused)   // the time jitters
    var kept = try JSONDecoder().decode(UsagePause.self, from: JSONEncoder().encode(p))   // a relaunch
    #expect(kept.step([session(97), week(50)], sessionAt: 90, weekAt: 90, now: t0 + 60) == nil)
    #expect(kept.step([session(97), week(90)], sessionAt: 90, weekAt: 90, now: t0 + 60) != nil)    // the other limit still pauses
    #expect(p.step([session(92, resets: 7 * hour), week(50)], sessionAt: 90, weekAt: 90, now: t0 + 6 * hour) != nil)   // the next window does too
    var q = UsagePause()
    _ = q.step([session(91)], sessionAt: 90, weekAt: 0, now: t0)
    q.waive(); q.forgetWaiver(.session)   // the level was set again
    #expect(q.step([session(91)], sessionAt: 80, weekAt: 0, now: t0 + 60) != nil)
}

// ── The file for the hook ──

@Test func thePauseFileHasThreePlainLines() {
    let text = usagePauseFile(since: t0, note: "a \"b\" \\c\nd\u{2028}é%", now: t0 + 100)
    #expect(text == "\(Int(t0.timeIntervalSince1970) + 700)\n\(Int(t0.timeIntervalSince1970))\na b cd%\n")
    #expect(usagePauseRenewDue(written: nil, now: t0))
    #expect(!usagePauseRenewDue(written: t0, now: t0 + 299) && usagePauseRenewDue(written: t0, now: t0 + 300))
    #expect(usagePauseRenewDue(written: t0 + 50, now: t0))   // the clock was set back
}

@Test func theNoteSaysWhatHappensNext() {
    let s = UsagePauseReason(window: .session, percent: 91, resetsAt: t0), w = UsagePauseReason(window: .week, percent: 80, resetsAt: t0)
    let claude = usagePauseNote(s, agent: .claude)
    #expect(claude.hasPrefix("Paused by Ephedrine: the 5-hour limit is at 91%. It goes on by itself after the reset at "))
    #expect(!usagePauseNote(w, agent: .claude).contains("by itself") && usagePauseNote(w, agent: .claude).contains("weekly limit is at 80%"))
    let codex = usagePauseNote(s, agent: .codex)
    #expect(codex.contains("End your turn now") && !codex.contains("by itself"))   // nothing types into Codex
}

@Test func codexIsAskedMoreOftenWhileALevelPausesIt() {
    #expect(!codexUsageDue(lastAsked: t0, menuOpening: false, codexWorkedSince: true, now: t0 + 200))
    #expect(codexUsageDue(lastAsked: t0, menuOpening: false, codexWorkedSince: true, every: 180, now: t0 + 200))
    #expect(!codexUsageDue(lastAsked: t0, menuOpening: false, codexWorkedSince: false, every: 180, now: t0 + 200))
}

@Test func theLevelsStartOffAndAreKept() {
    let d = scratchDefaults()
    let s = AppSettings(defaults: d)
    #expect(s.pauseAtSession == 0 && s.pauseAtWeek == 0)
    s.pauseAtSession = 90; s.pauseAtWeek = 80
    let again = AppSettings(defaults: d)
    #expect(again.pauseAtSession == 90 && again.pauseAtWeek == 80)
    #expect(again.reportable.contains { $0.name == "pause at a usage limit" && $0.value == "5-hour 90%, weekly 80%" })
}

// ── Typing "continue" where it stopped ──

/// Claude Code 2.1.358's own screen, 60 columns wide, 2026-12-23.
private let stoppedScreen = """
❯ Run the shell command echo one, then echo two in a
  separate second call, then say done.

  Ran 1 shell command

∷ PostToolUse:Bash hook stopped Claude
  Paused by Ephedrine: the 5-hour limit is at 91%. It goes
  on by itself after the reset at 3:00 AM. To go on now,
  send a message.

✻ Brewed for 2s · done 10:07 PM

────────────────────────────────────────────────────────────
❯
────────────────────────────────────────────────────────────
  Haiku 5.5 medium | ~/Documents/website | 6% | 10:07
  ⏵⏵ auto mode on (shift+tab to cycle) · ← 1 agent
"""

@Test func continueIsTypedOnlyAtAPausedEmptyPrompt() {
    #expect(usagePauseAtPrompt(stoppedScreen))
    #expect(!usagePauseAtPrompt(stoppedScreen.replacingOccurrences(of: "Paused by Ephedrine", with: "Done")))
    #expect(!usagePauseAtPrompt(stoppedScreen.replacingOccurrences(of: "❯\n", with: "❯ and then\n")))               // half a message
    #expect(!usagePauseAtPrompt(stoppedScreen.replacingOccurrences(of: "auto mode on", with: "")))          // not Claude Code any more
    #expect(!usagePauseAtPrompt(stoppedScreen.replacingOccurrences(of: "❯\n", with: "✻ Crunching… (3s)\n❯\n")))     // at work again
    #expect(!usagePauseAtPrompt(stoppedScreen.replacingOccurrences(of: "❯\n", with: "❯ 1. Yes\n  2. No\n")))
    #expect(cmuxLiveTailShows(.usagePauseOver, in: stoppedScreen + "\n\n\n"))
    #expect(!cmuxLiveTailShows(.usagePauseOver, in: "❯\n  ? for shortcuts"))
    #expect(CmuxLiveTrigger.usagePauseOver.purpose == .continuePrompt)
}

@Test func onlyACmuxPaneOrATerminalTabCanBeTypedInto() {
    func key(_ s: String) -> String? { typingKey(parsePlace(s), cmuxPrefix: "cmux:") }
    let id = "5D2F7A10-8E3B-4C6D-A1F2-3B4C5D6E7F01"
    #expect(key("tty=/dev/ttys003\napp=com.cmuxterm.app\ncmux=\(id)\n") == "cmux:" + id)
    #expect(key("tty=/dev/ttys003\napp=com.apple.Terminal\n") == "/dev/ttys003")
    #expect(key("tty=/dev/ttys003\napp=com.googlecode.iterm2\n") == nil)
    #expect(key("tty=/dev/ttys003\napp=com.apple.Terminal\ntmux=%3\n") == nil)
    #expect(key("cmux=\(id)\njob=0a1b2c3d\n") == nil)
}

/// In a tall window Claude Code keeps its prompt at the bottom and leaves the rows between empty:
/// on 2026-12-23 a 46-row cmux pane had the note on row 14 and nothing was typed.
@Test func theNoteIsFoundAboveATallWindowsEmptyRows() {
    let gap = String(repeating: "\n", count: 26)
    let tall = stoppedScreen.replacingOccurrences(of: "done 10:07 PM\n", with: "done 10:07 PM\n" + gap)
    #expect(usagePauseVisible(tall) && usagePauseAtPrompt(tall))
    // Far up among other text it's from an earlier pause.
    let old = stoppedScreen.replacingOccurrences(of: "done 10:07 PM\n", with: "done 10:07 PM\n" + String(repeating: "⏺ more\n", count: 26))
    #expect(!usagePauseVisible(old))
}
