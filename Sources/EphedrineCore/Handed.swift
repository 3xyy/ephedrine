import Foundation

// Commands a message hands you, and running one in its session through "!":
// the output lands in the chat, and Claude goes on from there.

public struct HandedCommand: Equatable, Sendable {
    public let shown: String    // as it stands in the message, so the page finds it
    public let run: String      // what runs
}

/// The commands in a message: `! …` inside a sentence, a plain block that starts with "! ", and every shell block.
/// Others inside a sentence aren't: "run this in your own terminal" is what's often said about them.
public func handedCommands(_ text: String) -> [HandedCommand] {
    // Most messages have none, and there are thousands.
    guard ["```", "~~~", "`!", "` !"].contains(where: { mark in
        var t = text
        return t.withUTF8 { h in var m = mark; return m.withUTF8 { memmem(h.baseAddress ?? UnsafePointer(bitPattern: 1)!, h.count, $0.baseAddress!, $0.count) != nil } }
    }) else { return [] }
    var out: [HandedCommand] = []
    func add(_ shown: String, _ run: String) {
        guard !blankText(run), !out.contains(where: { $0.run == run }) else { return }
        out.append(HandedCommand(shown: shown, run: run))
    }
    func afterMark(_ l: String) -> String? {
        let t = l.drop { $0 == " " }
        return t.hasPrefix("! ") ? String(t.dropFirst(2).drop { $0 == " " }) : nil
    }
    for part in messageParts(text) {
        switch part {
        case .block(let language, let body, closed: true):
            let lines = body.components(separatedBy: "\n"), marked = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.flatMap(afterMark) != nil
            guard shellNames.contains(language) || (language.isEmpty && marked) else { continue }
            add(body, (marked ? lines.map { afterMark($0) ?? $0 } : lines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines.subtracting(CharacterSet(charactersIn: "\t"))))
        case .line(let l):
            for span in codeSpans(l) { if let c = afterMark(span) { add(span, c.trimmingCharacters(in: .whitespaces)) } }
        default: break
        }
    }
    return out
}

/// What stands between backticks on one line.
func codeSpans(_ line: String) -> [String] {
    let u = Array(line.unicodeScalars)
    var out: [String] = [], i = 0
    func run(_ at: Int) -> Int { var n = at; while n < u.count, u[n] == "`" { n += 1 }; return n - at }
    while i < u.count {
        if u[i] == "\\" { i += 2; continue }
        guard u[i] == "`" else { i += 1; continue }
        let n = run(i)
        var j = i + n
        while j < u.count, !(u[j] == "`" && run(j) == n) { j += u[j] == "`" ? run(j) : 1 }
        guard j < u.count else { i += n; continue }
        var inner = u[(i + n)..<j]
        if inner.count > 2, inner.first == " ", inner.last == " ", inner.contains(where: { $0 != " " }) { inner = inner.dropFirst().dropLast() }
        var s = String.UnicodeScalarView(); s.append(contentsOf: inner); out.append(String(s))
        i = j + n
    }
    return out
}

/// Why a command can't be run through the session's prompt. nil: it can.
public func whyNotRun(_ command: String) -> String? {
    if hiddenCharacters(command) { return "It has hidden characters in it, so it may not be what it looks like. Ask for it again." }
    if command.unicodeScalars.contains(where: { $0 != "\n" && $0.properties.generalCategory == .control }) { return "It has characters in it that can't be typed there. Copy it instead." }
    // The prompt shows about 11 lines at once, and all of it has to be seen before Enter.
    if command.components(separatedBy: "\n").count > 10 || command.utf8.count > 1000 { return "It's too long to type there. Copy it instead." }
    if command.contains("…") || regexGroups("(<[A-Za-z][A-Za-z0-9 _-]*[A-Za-z0-9]>|\\bYOUR[_-][A-Z])", command) != nil { return "There's something to fill in first. Copy it instead." }
    // "!" has no terminal behind it.
    if regexGroups("(?:^|[\\n;&|(]\\s*)(sudo)\\s", command) != nil { return "It asks for your password, so it needs a terminal of its own. Copy it instead." }
    return nil
}

/// Some characters turn the text around or can't be seen, so what you read isn't what would run. Not to be copied either.
public func hiddenCharacters(_ command: String) -> Bool {
    command.unicodeScalars.contains { [.format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned].contains($0.properties.generalCategory) }
}

/// Its lines in the pieces that are typed after "!".
public func runSteps(_ command: String) -> [TypeStep] {
    command.components(separatedBy: "\n").enumerated().flatMap { n, l in (n > 0 ? [.newline] : []) + typedPieces(l).map(TypeStep.text) }
}

// ── The prompt in shell mode ──

/// What the prompt at the bottom of the screen holds after its "!". nil when it isn't in shell mode.
/// `cut`: there's more above that it doesn't show.
public func shellPrompt(_ screen: String) -> (text: String, cut: Bool)? {
    let lines = screen.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    let rules = lines.indices.filter { lines[$0].hasPrefix("──") && lines[$0].hasSuffix("──") }
    guard rules.count >= 2 else { return nil }
    let upper = rules[rules.count - 2], box = lines[(upper + 1)..<rules[rules.count - 1]]
    guard let first = box.first, first.hasPrefix("!") else { return nil }
    return (([String(first.dropFirst())] + box.dropFirst()).joined(separator: "\n"), lines[upper].contains("↑"))
}

/// Whether the prompt holds the whole command. What the history suggests stands behind it, and isn't sent.
public func promptShows(_ command: String, _ screen: String) -> Bool {
    guard let p = shellPrompt(screen), !p.cut else { return false }
    return withoutSpaces(p.text).hasPrefix(withoutSpaces(command))
}

func withoutSpaces(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !$0.properties.isWhitespace })) }

/// Whether the command turned up in what was added to the transcript. Queued: Claude is working, and it runs after that.
public func commandSeen(in added: Data, _ command: String) -> ReplySeen? {
    var seen: ReplySeen?
    let want = withoutSpaces(command)
    for line in added.split(separator: 0x0A) {
        guard let e = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
        if e["type"] as? String == "user", let c = (e["message"] as? [String: Any])?["content"] {
            let text = c as? String ?? (c as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
            if withoutSpaces(text) == "<bash-input>" + want + "</bash-input>" { return .taken }
        } else if e["type"] as? String == "queue-operation", e["operation"] as? String == "enqueue", withoutSpaces(e["content"] as? String ?? "") == want { seen = .queued }
    }
    return seen
}
