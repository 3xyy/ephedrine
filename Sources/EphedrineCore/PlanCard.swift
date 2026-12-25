import Foundation

// Deciding on one of Claude's plans from outside, the same way as with a question
// (QuestionCard.swift): look at the screen, press one key, look at the chat.
// What can be chosen differs with the version and the mode, so the page offers the
// dialog's own words, and they're only pressed while the dialog still shows them
// for the very plan that was read here.

public struct PlanScreen: Equatable, Sendable {
    public let options: [String]     // the ways to say yes
    public let field: String         // what's typed as an answer already
    public let onField: Bool         // the cursor is there: a number would be typed, not chosen
    let foot: String

    /// nil when the bottom of the screen isn't Claude Code's question about a plan.
    public init?(_ screen: String) {
        let edge = CharacterSet(charactersIn: "│┃"), all = screen.components(separatedBy: "\n").map { $0.trimmingCharacters(in: edge) }
        func plain(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        guard let rule = all.lastIndex(where: { let s = plain($0); return s.count >= 20 && s.allSatisfy { $0 == "─" } }) else { return nil }
        let rest = all[(rule + 1)...].filter { !plain($0).isEmpty }
        guard let first = rest.first, plain(first) == "Would you like to proceed?" else { return nil }
        var found: [String] = [], cursor: Int?, column: Int?, end = false, foot = ""
        for raw in rest.dropFirst() {
            let s = plain(raw)
            if end { foot += s; continue }
            if s.hasPrefix("shift+tab to approve") { end = true; continue }
            let on = s.hasPrefix("❯"), t = on ? plain(String(s.dropFirst())) : s
            // Typed lines can start with a number too, but they stand further in.
            let at = raw.count - raw.drop(while: { $0 == " " || $0 == "❯" }).count
            if let g = regexGroups("^([1-9])\\.\\s+(.*)$", t), Int(g[1]) == found.count + 1, column == nil || column == at {
                column = at; found.append(g[2]); if on { cursor = found.count }
            } else if !found.isEmpty { found[found.count - 1] += " " + t }
        }
        guard found.count > 1, foot.contains("esc to cancel") else { return nil }
        let own = found.removeLast()
        options = found; field = own == "Tell Claude what to change" ? "" : own; onField = cursor == found.count + 1; self.foot = foot
    }

    /// The last line names the plan's file, and so does the transcript.
    public func isAbout(_ file: String, home: String) -> Bool {
        func bare(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        let short = file.hasPrefix(home + "/") ? "~" + file.dropFirst(home.count) : file
        return file.hasSuffix(".md") && bare(foot).contains("·" + bare(short) + "·")
    }
}

public enum PlanAnswer: Equatable, Sendable { case yes(String), back }   // one of the options, or: not like this
public enum PlanStep: Equatable, Sendable { case press(String), up, escape, stop(String) }

public func planStep(_ screen: String, file: String, home: String, _ a: PlanAnswer) -> PlanStep {
    guard let p = PlanScreen(screen) else { return .stop("That plan isn't on the session's screen any more.") }
    guard p.isAbout(file, home: home) else { return .stop("The session shows another plan now.") }
    // Claude Code sends what's typed there along, with a yes too.
    guard p.field.isEmpty else { return .stop("Something is typed there already. Decide in the session.") }
    guard case .yes(let label) = a else { return .escape }
    guard let n = p.options.firstIndex(of: label) else { return .stop("The session offers something else now. Look at it there.") }
    return p.onField ? .up : .press(String(n + 1))
}

/// How the plan read here is known again: Claude, or you in your editor, may have changed it since.
public func planMark(_ text: String) -> String {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for b in text.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
    return String(h, radix: 36)
}
