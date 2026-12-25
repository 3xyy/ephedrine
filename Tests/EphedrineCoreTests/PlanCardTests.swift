import Foundation
import Testing
@testable import EphedrineCore

private let file = "/Users/me/.claude/plans/quiet-fog.md", home = "/Users/me"
/// As Claude Code 2.1.358 draws it.
private func screen(field: String = "3. Tell Claude what to change", cursor: Int = 1, foot: String = "ctrl+g to edit in Vim · ~/.claude/plans/quiet-fog.md · esc to cancel") -> String {
    func l(_ n: Int, _ t: String) -> String { "   \(cursor == n ? "❯" : " ") " + t }
    return """
       Ready to code?
       Here is Claude's plan:

      ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
       Add a line

       1. Append one line
       2. Would you like to proceed?
      ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

      ────────────────────────────────────
       Would you like to proceed?

    \(l(1, "1. Yes, and use auto mode"))
    \(l(2, "2. Yes, manually approve edits"))
    \(l(3, field))
            shift+tab to approve with this feedback

       \(foot)
    """
}
private func step(_ s: String, _ a: PlanAnswer, _ f: String = file) -> PlanStep { planStep(s, file: f, home: home, a) }
private func stopped(_ s: PlanStep, _ words: String) -> Bool { if case .stop(let why) = s { return why.contains(words) }; return false }

@Test func aPlansDialogIsRead() {
    let p = PlanScreen(screen())
    #expect(p?.options == ["Yes, and use auto mode", "Yes, manually approve edits"] && p?.field == "" && p?.onField == false)
    #expect(PlanScreen(screen(field: "3. Say it\n             second line\n             4. and a list", cursor: 3)).map { [$0.field, "\($0.onField)", "\($0.options.count)"] } == ["Say it second line 4. and a list", "true", "2"])
    // The plan's own words, another question, or a prompt aren't it.
    #expect(PlanScreen("\(String(repeating: "─", count: 40))\n Do you want to make this edit?\n ❯ 1. Yes\n   2. No\n shift+tab to approve with this feedback\n esc to cancel") == nil && PlanScreen("❯ \n") == nil)
    #expect(PlanScreen(screen() + "\n" + String(repeating: "─", count: 40) + "\n❯ \n" + String(repeating: "─", count: 40)) == nil)
    // With the first option out of sight, the second one would get its number.
    #expect(PlanScreen(screen().replacingOccurrences(of: "   ❯ 1. Yes, and use auto mode\n", with: "")) == nil)
    #expect(PlanScreen(screen(foot: "")) == nil && PlanScreen(screen().replacingOccurrences(of: "shift+tab to approve with this feedback", with: "")) == nil)
}

@Test func onlyThisPlanIsDecided() {
    #expect(step(screen(), .yes("Yes, and use auto mode")) == .press("1") && step(screen(), .yes("Yes, manually approve edits")) == .press("2") && step(screen(), .back) == .escape)
    #expect(stopped(step(screen(), .yes("Yes, and delete everything")), "something else") && stopped(step("❯ ", .back), "any more"))
    #expect(stopped(step(screen(), .yes("Yes, and use auto mode"), "/Users/me/.claude/plans/fog.md"), "another plan") && stopped(step(screen(), .back, "/Users/me/.claude/plans/quiet-fog.md.md"), "another plan"))
    // A narrow pane wraps the last line, one outside of the home folder is there in full.
    #expect(step(screen(foot: "ctrl+g to edit in Vim · ~/.claude/plans/quiet-\n   fog.md · esc to cancel"), .back) == .escape && step(screen(foot: "ctrl+g to edit in Vim · /w/plans/a.md · esc to cancel"), .back, "/w/plans/a.md") == .escape)
    // What's typed there would go along with a yes. On the empty field a number would be typed.
    #expect(stopped(step(screen(field: "3. but not today"), .yes("Yes, and use auto mode")), "typed there") && stopped(step(screen(field: "3. but not today"), .back), "typed there"))
    #expect(step(screen(cursor: 3), .yes("Yes, and use auto mode")) == .up && step(screen(cursor: 3), .back) == .escape)
}
