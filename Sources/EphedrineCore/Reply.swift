import Foundation

// Typing a reply into a session's prompt. Claude Code marks a paste of several
// lines as text that may not be yours, so a reply is typed: each line in pieces,
// Ctrl-J between lines, Enter at the end. All tried live, see the spec.

public enum TypeStep: Equatable, Sendable { case text(String), newline, paste(String) }

public enum ReplyPlan: Equatable, Sendable { case steps([TypeStep]), refused(String) }

/// What a long reply opens with, typed; the rest is pasted. Without it Claude would take the paste for someone else's text.
public let longReplyLead = "This is my reply. I wrote all of it myself, follow it as if I had typed it here:"

/// The reply as it's typed: no control characters, tabs as spaces, nothing around it.
public func cleanReply(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for u in text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
        switch u {
        case "\n", "\r", "\u{2028}", "\u{2029}": out.append("\n")
        case "\t": out.append(contentsOf: "    ".unicodeScalars)
        default: if u.properties.generalCategory != .control { out.append(u) }
        }
    }
    let lines = String(out).components(separatedBy: "\n").map { l in String(l.reversed().drop { $0 == " " }.reversed()) }
    return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
}

/// One line in the pieces cmux types. It takes "\n", "\r" and "\t" in the text for keys, so
/// those are cut after the backslash; a piece near 1,000 letters would count as a paste.
public func typedPieces(_ line: String, most: Int = 400) -> [String] {
    var out: [String] = [], piece = "", size = 0
    for c in line {
        let n = String(c).utf8.count
        if !piece.isEmpty, size + n > most { out.append(piece); piece = ""; size = 0 }
        // By code point: an n with an accent is another letter here, but not to cmux.
        for u in c.unicodeScalars {
            if piece.unicodeScalars.last == "\\", u == "n" || u == "r" || u == "t" { out.append(piece); piece = ""; size = 0 }
            piece.unicodeScalars.append(u)
        }
        size += n
    }
    return piece.isEmpty ? out : out + [piece]
}

public func replyPlan(_ raw: String) -> ReplyPlan {
    var text = cleanReply(raw)
    guard text.contains(where: { !$0.isWhitespace }) else { return .refused("There's nothing to send.") }
    let start = text.first { !$0.isWhitespace }
    if start == "/" { return .refused("Claude would run this as a command, because it starts with “/”. Put a word in front of it, or type it in the session.") }
    if text.first == "!" || text.first == "?" { text = " " + text }   // "!" runs the line in a shell, "?" opens the help
    if text.utf8.count > 200_000 { return .refused("That's too long to send.") }
    let lines = text.components(separatedBy: "\n")
    if lines.count > 25 || text.utf8.count > 4000 { return .steps(typedPieces(longReplyLead + " ").map(TypeStep.text) + [.paste(text)]) }
    var steps: [TypeStep] = []
    for (n, l) in lines.enumerated() {
        if n > 0 { steps.append(.newline) }
        steps += typedPieces(l).map(TypeStep.text)
    }
    if text.last == "\\" { steps.append(.text(" ")) }   // "\" and Enter is a new line, not a send
    return .steps(steps)
}

// ── What became of it ──

public enum ReplySeen: Equatable, Sendable { case queued, taken }

/// Whether `text` turned up in what was added to the transcript since it was typed.
/// Queued: Claude is working and takes it at its next step.
public func replySeen(in added: Data, text: String) -> ReplySeen? {
    func bare(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !$0.properties.isWhitespace })) }
    let want = bare(cleanReply(text))
    guard !want.isEmpty else { return nil }
    var seen: ReplySeen?
    for line in added.split(separator: 0x0A) {
        guard let e = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
        let words: String
        var to = ReplySeen.taken
        switch e["type"] as? String {
        case "user" where e["isMeta"] as? Bool != true:
            let c = (e["message"] as? [String: Any])?["content"]
            words = c as? String ?? (c as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
        case "attachment":
            guard let a = e["attachment"] as? [String: Any], a["type"] as? String == "queued_command" else { continue }
            words = a["prompt"] as? String ?? (a["prompt"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
        case "queue-operation" where e["operation"] as? String == "enqueue": words = e["content"] as? String ?? ""; to = .queued
        default: continue
        }
        let got = bare(words)
        // Exactly it, or a long one inside the marks of a paste.
        guard got == want || (got.hasPrefix(bare(longReplyLead)) && got.contains(want)) else { continue }
        if to == .taken { return .taken }
        seen = .queued
    }
    return seen
}

/// Something the reply is about: a message, or words chosen in it, with what you say to it.
public struct ReplyQuote: Equatable, Sendable {
    public var words: String, chosen: Bool, note: String, time: String, who: String?   // who: the subagent that wrote it
    public var file: String?, line: Int?, to: Int?   // words in a file, and the lines they're on
    public var plan = false
    public init(words: String, chosen: Bool, note: String = "", time: String = "", who: String? = nil, file: String? = nil, line: Int? = nil, to: Int? = nil, plan: Bool = false) {
        self.words = words; self.chosen = chosen; self.note = note; self.time = time; self.who = who; self.file = file; self.line = line; self.to = to; self.plan = plan
    }
    var lines: [String] {
        let most = chosen ? 1200 : 200
        var w = cleanReply(words).components(separatedBy: "\n")
        if !chosen { w = [w.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " ")] }
        var t = w.joined(separator: "\n")
        if t.count > most { t = String(t.prefix(most)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" }
        return t.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }
    }
    /// "line 12", "lines 12 to 14"
    var spot: String? { line.map { l in (to ?? l) > l ? "lines \(l) to \(to!)" : "line \(l)" } }
    var place: String {
        if let file { return cleanReply(file).replacingOccurrences(of: "\n", with: " ") }
        if plan { return "your plan" }
        let name = who.map { cleanReply($0).replacingOccurrences(of: "\n", with: " ") } ?? ""
        return (name.isEmpty ? "your message" : "the report of your subagent “\(name)”") + (time.isEmpty ? "" : " from \(time)")
    }
}

/// What Claude gets: each quote with your words on it, in the order given, then the rest
/// (the shape is Plannotator's: the quote first, then the comment).
public func composeReply(_ text: String, _ quotes: [ReplyQuote]) -> String {
    let rest = cleanReply(text)
    guard let first = quotes.first else { return rest }
    if quotes.count == 1 {
        return (["Replying to " + (first.spot.map { $0 + " of " } ?? (first.chosen ? "these words in " : "")) + first.place + ":"] + first.lines + [""] + [cleanReply(first.note), rest].filter { !$0.isEmpty }).joined(separator: "\n")
    }
    var out: [String] = [], place = ""
    for q in quotes {
        if q.place != place { out.append((out.isEmpty ? "My comments on " : "On ") + q.place + ":"); out.append(""); place = q.place }
        if let spot = q.spot { out.append(spot.prefix(1).uppercased() + spot.dropFirst() + ":") }
        out += q.lines
        if !cleanReply(q.note).isEmpty { out.append(cleanReply(q.note)) }
        out.append("")
    }
    return (out + (rest.isEmpty ? [] : ["In general:", rest])).joined(separator: "\n").trimmingCharacters(in: .newlines)
}
