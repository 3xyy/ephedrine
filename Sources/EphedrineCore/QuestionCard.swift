import Foundation

// Answering one of Claude's question cards from outside. The card can change or
// close while keys are on their way, and the next thing on the screen may be a
// permission question. So: look at the screen, press one key, look again, and
// only while it shows the very question that was answered here.

public struct CardAnswer: Equatable, Sendable {
    public var chosen: [Int], own: String?   // options from 0, or your own words
    public init(chosen: [Int] = [], own: String? = nil) { self.chosen = chosen; self.own = own }
}

public enum CardStep: Equatable, Sendable {
    case press(String)      // a number
    case type(String)       // your own words
    case down, enter
    case gone               // no card is open
    case stop(String)
}

public struct CardScreen: Equatable, Sendable {
    public struct Line: Equatable, Sendable { public let number: Int, label: String, cursor: Bool, ticked: Bool? }
    public let question: String, lines: [Line]
    public let onButton: Bool          // the cursor is on "Submit" or "Next"
    public let hasButton: Bool

    /// nil when the bottom of the screen isn't a question card of Claude's.
    public init?(_ screen: String) {
        let all = screen.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "│┃"))) }.filter { !$0.isEmpty }
        guard let rule = all.lastIndex(where: { $0.count >= 20 && $0.allSatisfy { $0 == "─" } }), rule + 2 < all.count,
              all[all.count - 1].contains("esc to cancel") || all.dropFirst(rule).contains(where: { $0.contains("esc to cancel") }),
              all[rule + 1] == "Ask" || all[rule + 1].hasPrefix("Ask ") else { return nil }
        var q: [String] = [], l: [Line] = [], button = false, on = false
        for raw in all[(rule + 2)...] {
            if raw.contains("esc to cancel") { break }
            let cursor = raw.hasPrefix("❯"), s = cursor ? String(raw.dropFirst()).trimmingCharacters(in: .whitespaces) : raw
            if let g = regexGroups("^([1-9])\\.\\s+(?:\\[(.)\\]\\s*)?(.*)$", s), Int(g[1]) == l.count + 1 {
                l.append(Line(number: l.count + 1, label: g[3], cursor: cursor, ticked: g[2].isEmpty ? nil : g[2] != " "))
            } else if !l.isEmpty, s == "Submit" || s == "Next" { button = true; if cursor { on = true } } else if l.isEmpty { q.append(s) }
        }
        guard !l.isEmpty else { return nil }
        question = q.joined(separator: " "); lines = l; hasButton = button; onButton = on
    }
}

private func bare(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !$0.properties.isWhitespace })) }
/// The screen wraps and cuts: what it shows of `full` is its beginning.
private func shows(_ shown: String, _ full: String) -> Bool {
    let a = bare(shown.hasSuffix("…") ? String(shown.dropLast()) : shown), b = bare(full)
    return !a.isEmpty && b.hasPrefix(a)
}
private let ownWords = "Type something else"

/// The next key for the card on `screen`. `nil` answers aren't possible: every question has one.
public func cardStep(_ screen: String, _ questions: [ChatQuestion], _ answers: [CardAnswer]) -> CardStep {
    guard questions.count == answers.count, !questions.isEmpty else { return .stop("Not every question has an answer.") }
    guard let card = CardScreen(screen) else { return .gone }
    let other = "The session shows something else now."
    // The last page of a card with several questions: what was answered, and "Submit answers".
    if questions.count > 1, card.lines.count == 2, card.lines[0].label == "Submit answers", card.lines[1].label == "Cancel" {
        for (q, a) in zip(questions, answers) {
            guard let said = a.own ?? a.chosen.first.map({ q.options[$0].label }), bare(card.question).contains(bare(String(said.prefix(20)))) else { return .stop("The session shows other answers.") }
        }
        return .press("1")
    }
    guard let i = questions.firstIndex(where: { shows(card.question, $0.text) }) else { return .stop(other) }
    let q = questions[i], a = answers[i]
    // Every option where it was here, then "Type something else".
    guard card.lines.count == q.options.count + 1, zip(card.lines, q.options).allSatisfy({ shows($0.label, $1.label) }), a.chosen.allSatisfy(q.options.indices.contains) else { return .stop(other) }
    let last = card.lines[q.options.count]
    if let own = a.own {
        guard !q.many, a.chosen.isEmpty else { return .stop("Own words can't be sent where several can be chosen.") }
        if last.label == ownWords { return last.cursor ? .type(own) : .press(String(last.number)) }
        return last.cursor && shows(last.label, own) ? .enter : .stop("Something else is typed there already.")
    }
    guard last.label == ownWords else { return .stop("Something is typed there already.") }
    if !q.many { return a.chosen.count == 1 ? .press(String(a.chosen[0] + 1)) : .stop("One answer is needed.") }
    guard !a.chosen.isEmpty, card.hasButton, card.lines.allSatisfy({ $0.ticked != nil }) else { return .stop(other) }
    if let n = q.options.indices.first(where: { card.lines[$0].ticked != a.chosen.contains($0) }) { return .press(String(n + 1)) }
    return card.onButton ? .enter : .down
}

/// Your own words on one line, as the card takes them.
public func cleanAnswer(_ s: String) -> String { cleanReply(s).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ") }
