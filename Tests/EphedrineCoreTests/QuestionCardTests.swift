import Foundation
import Testing
@testable import EphedrineCore

// The screens are Claude Code 2.1.358's, as seen live.
private let rule = String(repeating: "─", count: 60)
private func screen(_ body: String) -> String { "❯ Use the tool\n⏺ Answered:\n  1. Red\n\(rule)\n" + body }
private let color = ChatQuestion(text: "Which color?", header: "Color", options: [.init(label: "Red", why: "Warm"), .init(label: "Blue", why: "Cold")])
private let sizes = ChatQuestion(text: "Which sizes?", header: "Sizes", many: true, options: ["Small", "Medium", "Large"].map { .init(label: $0, why: "x") })
private let size = ChatQuestion(text: "Which size?", header: "Size", options: [.init(label: "Small", why: ""), .init(label: "Large", why: "")])

private func one(cursor: Int = 1, own: String = "Type something else") -> String {
    let m = { (n: Int) in n == cursor ? "❯" : " " }
    return screen("  Ask · Color\n  Which color?\n  \(m(1)) 1. Red\n       Warm\n  \(m(2)) 2. Blue\n       Cold\n  \(m(3)) 3. \(own)\n  ↑/↓ to navigate · enter to select · esc to cancel")
}
private func many(_ on: Set<Int>, cursor: Int = 1, button: String = "Submit") -> String {
    let m = { (n: Int) in n == cursor ? "❯" : " " }, t = { (n: Int) in on.contains(n) ? "✔" : " " }
    return screen("  Ask · Sizes\n  Which sizes?\n  \(m(1)) 1. [\(t(1))] Small\n           Compact\n  \(m(2)) 2. [\(t(2))] Medium\n           Middle\n  \(m(3)) 3. [\(t(3))] Large\n           Full\n  \(m(4)) 4. [ ] Type something else\n  \(m(5))    \(button)\n  ↑/↓ to navigate · space to toggle · esc to cancel")
}

@Test func oneChoiceIsItsNumber() {
    #expect(cardStep(one(), [color], [.init(chosen: [1])]) == .press("2") && cardStep(one(cursor: 2), [color], [.init(chosen: [0])]) == .press("1"))
    #expect(cardStep(one(), [color], [.init(chosen: [])]) != .press("1") && cardStep(one(), [color], [.init(chosen: [0, 1])]) == .stop("One answer is needed."))
    #expect(cardStep("❯ Try something\n\(rule)\n  Haiku", [color], [.init(chosen: [1])]) == .gone && cardStep("", [color], [.init(chosen: [1])]) == .gone)
}

@Test func onlyTheSameQuestionIsAnswered() {
    func stopped(_ s: String, _ q: [ChatQuestion] = [color], _ a: [CardAnswer] = [.init(chosen: [1])]) -> Bool { if case .stop = cardStep(s, q, a) { return true }; return false }
    #expect(stopped(one().replacingOccurrences(of: "Which color?", with: "Which colour is it?")))
    #expect(stopped(one().replacingOccurrences(of: "2. Blue", with: "2. Green")) && stopped(one().replacingOccurrences(of: "1. Red", with: "1. Rose")))
    #expect(stopped(one().replacingOccurrences(of: "  3. Type something else\n", with: "")) && stopped(one(), [size], [.init(chosen: [0])]))
    #expect(stopped(one(), [color], [.init(chosen: [2])]) && stopped(one(), [color], []) && stopped(one(), [], []) && stopped(one(own: "half a sent"), [color], [.init(chosen: [0])]))
    // A permission question has numbers too, and is no card.
    let permission = screen("  Bash command\n  rm -rf build\n  Do you want to proceed?\n  ❯ 1. Yes\n    2. No\n  esc to cancel")
    #expect(cardStep(permission, [color], [.init(chosen: [0])]) == .gone)
    // An old card further up, with the prompt back below it.
    #expect(cardStep(one() + "\n⏺ Blue\n\(rule)\n❯\n\(rule)\n  Haiku", [color], [.init(chosen: [0])]) == .gone)
}

@Test func aNarrowScreenWrapsAndCuts() {
    let q = ChatQuestion(text: "Which of these two colors should the big button have?", options: [.init(label: "The red one from the old page", why: ""), .init(label: "Blue", why: "")])
    let s = screen("  Ask · Color\n  Which of these two colors\n  should the big button have?\n  ❯ 1. The red one from the\n       old page\n    2. Blue\n    3. Type something else\n  esc to cancel")
    #expect(cardStep(s, [q], [.init(chosen: [0])]) == .press("1"))
    #expect(cardStep(s.replacingOccurrences(of: "from the\n", with: "fro…\n"), [q], [.init(chosen: [0])]) == .press("1"))
}

@Test func ownWordsAreTypedIntoTheLastLine() {
    let a = [CardAnswer(own: "Green, \"really\" 1 2")]
    #expect(cardStep(one(), [color], a) == .press("3") && cardStep(one(cursor: 3), [color], a) == .type("Green, \"really\" 1 2"))
    #expect(cardStep(one(cursor: 3, own: "Green, \"really\" 1 2"), [color], a) == .enter && cardStep(one(cursor: 3, own: "Green, \"rea…"), [color], a) == .enter)
    #expect(cardStep(one(cursor: 3, own: "13"), [color], a) == .stop("Something else is typed there already.") && cardStep(one(cursor: 1, own: "Green, \"really\" 1 2"), [color], a) != .enter)
    #expect(cardStep(many([]), [sizes], a) == .stop("Own words can't be sent where several can be chosen."))
    #expect(cleanAnswer(" two\n\n lines\there ") == "two lines    here")
}

@Test func severalAreTickedThenSubmitted() {
    let a = [CardAnswer(chosen: [0, 2])]
    #expect(cardStep(many([]), [sizes], a) == .press("1") && cardStep(many([1]), [sizes], a) == .press("3") && cardStep(many([1, 2, 3]), [sizes], a) == .press("2"))
    #expect(cardStep(many([1, 3]), [sizes], a) == .down && cardStep(many([1, 3], cursor: 4), [sizes], a) == .down && cardStep(many([1, 3], cursor: 5), [sizes], a) == .enter)
    #expect(cardStep(many([1, 3], cursor: 5, button: "Next"), [sizes], a) == .enter && cardStep(many([1], cursor: 5), [sizes], a) == .press("3"))
    #expect(cardStep(many([]), [sizes], [.init()]) != .down && cardStep(many([], cursor: 5), [sizes], [.init()]) != .enter)
}

@Test func severalQuestionsGoOneAfterTheOther() {
    let q = [color, size], a = [CardAnswer(chosen: [1]), CardAnswer(own: "Tiny")]
    let second = screen("  Ask  Color ✔   Size   Submit\n  Which size?\n  ❯ 1. Small\n       Compact\n    2. Large\n    3. Type something else\n  esc to cancel")
    #expect(cardStep(second, q, a) == .press("3") && cardStep(second, q, [a[0], .init(chosen: [1])]) == .press("2"))
    func last(_ c: String, _ s: String) -> String { screen("  Ask  Color ✔   Size ✔   Submit\n  Color:  \(c)\n  Size:   \(s)\n  ❯ 1. Submit answers\n    2. Cancel\n  esc to cancel") }
    #expect(cardStep(last("Blue", "Tiny"), q, a) == .press("1"))
    #expect(cardStep(last("Red", "Tiny"), q, a) == .stop("The session shows other answers.") && cardStep(last("Blue", ""), q, a) == .stop("The session shows other answers."))
    #expect(cardStep(last("Blue", "Tiny"), [color], [a[0]]) != .press("1"))
}

@Test func onlyWholeAnswersAreTaken() {
    #expect(cardAnswers([["chosen": [1]], ["own": " Tiny\n one "]], [color, size]) == [.init(chosen: [1]), .init(own: "Tiny one")] && cardAnswers([["chosen": [2, 0, 2]]], [sizes]) == [.init(chosen: [0, 2])])
    for bad in [[["chosen": [1]]], [["chosen": [1]], ["own": " "]], [["chosen": [0, 1]], ["chosen": [0]]], [["chosen": [2]], ["chosen": [0]]], [["chosen": [0], "own": "x"], ["chosen": [0]]]] as [[[String: Any]]] { #expect(cardAnswers(bad, [color, size]) == nil, "\(bad)") }
    #expect(cardAnswers([["own": "x"]], [sizes]) == nil && cardAnswers([["chosen": [Int]()]], [sizes]) == nil && cardAnswers(nil, [color]) == nil && cardAnswers([[String: Any]](), []) == nil)
}
