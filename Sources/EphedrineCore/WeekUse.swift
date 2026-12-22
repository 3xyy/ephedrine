import Foundation

// "This week by session": which sessions used how much of the week. Read from
// the transcripts Claude Code and Codex keep on this Mac, so it's this Mac's
// use, shared out between its sessions. Neither says how a plan's limit weighs
// tokens, so Claude's are weighed by their API price, which is the best guess
// there is, and Codex's counted as Codex itself does (input that wasn't cached,
// plus output).

/// A model's price for fresh input, in dollars per million tokens, and what a
/// cache read costs of that. Output is 5 times the input for every model, a
/// cache write 1.25 (5 minutes) or 2 times (an hour).
/// platform.claude.com/docs/en/about-claude/pricing, 2026-12-21.
func claudePrice(_ model: String, prompt: Double) -> (input: Double, read: Double) {
    let parts = model.lowercased().split(whereSeparator: { "-[@:".contains($0) }).map(String.init)
    let families = ["fable", "mythos", "opus", "sonnet", "haiku"]
    guard let at = parts.firstIndex(where: families.contains) else { return (4, 0.05) }
    let v = parts[(at + 1)...].prefix(2).compactMap { Int($0) }.filter { $0 < 100 }   // not a date
    let version = Double(v.first ?? 99) + Double(v.count > 1 ? v[1] : 0) / 10         // a name without one: the newest
    switch parts[at] {
    case "fable", "mythos": return version >= 5.2 ? (8, 0.025) : version >= 5.1 ? (10, 0.025) : (10, 0.1)
    case "opus":   return version >= 5.5 ? (4, 0.05) : version >= 4.5 ? (5, 0.1) : (15, 0.1)
    case "sonnet": return version >= 5.5 ? (2, 0.05) : version >= 5 ? (2, 0.1) : (3, 0.1)
    default:       return version >= 5.5 ? (prompt > 100_000 ? 0.5 : 0.1, 0.1) : (1, 0.1)
    }
}

/// What one answer weighs, from its `usage`.
func claudeWeight(_ usage: [String: Any], model: String) -> Double {
    func n(_ d: [String: Any]?, _ k: String) -> Double { (d?[k] as? NSNumber)?.doubleValue ?? 0 }
    let fresh = n(usage, "input_tokens"), read = n(usage, "cache_read_input_tokens"), written = n(usage, "cache_creation_input_tokens")
    let kinds = usage["cache_creation"] as? [String: Any]
    let hour = min(written, n(kinds, "ephemeral_1h_input_tokens"))
    let p = claudePrice(model, prompt: fresh + read + written)
    return p.input * (fresh + read * p.read + (written - hour) * 1.25 + hour * 2 + n(usage, "output_tokens") * 5)
}

/// One session's part of the week.
public struct SessionUse: Equatable, Sendable {
    public let session: String, agent: CodingAgent
    public let title: String?, cwd: String?
    public let last: Date
    public let share: Double      // 0...1 of what that agent used on this Mac since the week began

    public var folder: String? { cwd.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty || $0 == "/" ? nil : $0 } }
    public var name: String { title ?? folder ?? "A session" }
    /// "38%", "under 1%"
    public var percent: String { share < 0.01 ? "under 1%" : "\(Int((share * 100).rounded()))%" }

    /// What reopens it. Claude Code only finds a session from the folder it was in.
    public var resumeCommand: String {
        let id = session.hasPrefix(agent.markerPrefix) ? String(session.dropFirst(agent.markerPrefix.count)) : session
        // A folder's name is pasted into a terminal, so nothing a terminal would act on.
        // No backslash either: fish reads one inside single quotes, other shells don't.
        let plain = cwd.flatMap { c in c.hasPrefix("/") && !c.unicodeScalars.contains { breaksLine($0) || $0 == "\\" } ? c : nil }
        let go = plain.map { "cd " + shellQuoted($0) + " && " } ?? ""
        return go + (agent == .codex ? "codex resume " : "claude --resume ") + id
    }
}

/// Adds up transcript lines as they're read. Lines may come again (a file read
/// from the start once more, a resumed session that copies the old one's
/// lines): each answer counts once, for the session it was first seen in.
public struct UseTally: Sendable {
    private struct Entry: Sendable { let session: String; let at: Date; var weight: Double }
    private struct About: Sendable { var own: String?; var given: String?; var cwd: String?; var last = Date.distantPast }
    private var answers: [String: Entry] = [:]        // Claude: by message id
    private var steps: [String: Entry] = [:]          // Codex: by session and running total
    private var totals: [String: Double] = [:]
    private var about: [String: About] = [:]
    public init() {}

    /// Whether a line is worth parsing: most are tool output, and long.
    /// A gigabyte of them can go by, so as few searches as will do: a title's line is short.
    public static func wanted(_ line: Data, _ agent: CodingAgent) -> Bool {
        line.withUnsafeBytes { l in
            func has(_ m: [UInt8]) -> Bool { memmem(l.baseAddress, l.count, m, m.count) != nil }
            if agent == .codex { return has(tokenMark) || has(metaMark) }
            return has(answerMark) || (l.count < 4096 && has(titleMark))
        }
    }
    private static let answerMark = Array(#""type":"assistant""#.utf8), titleMark = Array(#"-title""#.utf8)
    private static let tokenMark = Array(#""token_count""#.utf8), metaMark = Array(#""session_meta""#.utf8)

    public mutating func take(_ line: Data, session: String) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = d["type"] as? String else { return }
        switch type {
        case "assistant":
            guard let m = d["message"] as? [String: Any], let id = m["id"] as? String, let usage = m["usage"] as? [String: Any],
                  let at = (d["timestamp"] as? String).flatMap(parseISO) else { return }
            let w = claudeWeight(usage, model: m["model"] as? String ?? "")
            guard w > 0 else { return }
            if let known = answers[id] {   // one line per block of an answer: the last has it all
                answers[id]!.weight = max(known.weight, w)
            } else { answers[id] = Entry(session: session, at: at, weight: w) }
            seen(session, at, cwd: d["cwd"] as? String)
        case "ai-title": about[session, default: About()].given = d["aiTitle"] as? String
        case "custom-title": about[session, default: About()].own = d["customTitle"] as? String
        case "session_meta":
            if let p = d["payload"] as? [String: Any], let cwd = p["cwd"] as? String { about[session, default: About()].cwd = cwd }
        case "event_msg":
            guard let p = d["payload"] as? [String: Any], p["type"] as? String == "token_count",
                  let t = (p["info"] as? [String: Any])?["total_token_usage"] as? [String: Any],
                  let at = (d["timestamp"] as? String).flatMap(parseISO) else { return }
            func n(_ k: String) -> Double { (t[k] as? NSNumber)?.doubleValue ?? 0 }
            let total = max(0, n("input_tokens") - n("cached_input_tokens")) + n("output_tokens")
            let before = totals[session] ?? 0
            totals[session] = total
            let step = total >= before ? total - before : total   // it started counting again
            if step > 0 { steps["\(session) \(at.timeIntervalSince1970) \(total)"] = Entry(session: session, at: at, weight: step) }
            seen(session, at, cwd: nil)
        default: break
        }
    }

    private mutating func seen(_ session: String, _ at: Date, cwd: String?) {
        var a = about[session] ?? About()
        a.last = max(a.last, at)
        if a.cwd == nil { a.cwd = cwd }   // the first: later ones follow a `cd`
        about[session] = a
    }

    /// Drops what's from before the week, so a long run doesn't grow for ever.
    public mutating func forget(before: Date) {
        answers = answers.filter { $0.value.at >= before }
        steps = steps.filter { $0.value.at >= before }
    }

    /// Each session's part since `since`, the biggest first.
    public func shares(_ agent: CodingAgent, since: Date) -> [SessionUse] {
        var sums: [String: Double] = [:]
        for e in (agent == .codex ? steps : answers).values where e.at >= since { sums[e.session, default: 0] += e.weight }
        let all = sums.values.reduce(0, +)
        guard all > 0 else { return [] }
        return sums.map { sid, w in
            let a = about[sid] ?? About()
            let t = (a.own ?? a.given)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SessionUse(session: sid, agent: agent, title: t.flatMap { $0.isEmpty ? nil : String($0.prefix(60)) }, cwd: a.cwd,
                              last: a.last, share: w / all)
        }.sorted { $0.share != $1.share ? $0.share > $1.share : $0.session < $1.session }
    }
}

/// The session a transcript belongs to: its file's name, or for a subagent's
/// the folder it's in. `path` is relative to ~/.claude/projects.
public func transcriptSession(_ path: String) -> String? {
    let p = path.split(separator: "/").map(String.init)
    guard p.count >= 2, p.last!.hasSuffix(".jsonl") else { return nil }
    let sid = p.count == 2 ? String(p[1].dropLast(6)) : p[1]
    // It ends up in a command: nothing that reads as an option. \z because $ can match before a last line break.
    return sid.range(of: "\\A[A-Za-z0-9][A-Za-z0-9-]*\\z", options: .regularExpression) == nil ? nil : sid
}

/// "rollout-2026-12-21T09-34-14-01a297f3-9999-70e1-b209-bfe8df7060ac.jsonl" -> "codex-01a297f3-…"
public func codexRolloutSession(_ file: String) -> String? {
    guard file.hasPrefix("rollout-"), file.hasSuffix(".jsonl") else { return nil }
    let id = String(file.dropLast(6).suffix(36))
    return UUID(uuidString: id) == nil ? nil : CodingAgent.codex.markerPrefix + id
}

/// When the week the limit counts began: seven days before it resets, or seven
/// days ago when that isn't known.
public func weekBegan(_ limits: [UsageLimit], now: Date) -> Date {
    let week = limits.first { $0.key == "weekly_all" || $0.key == "seven_day" } ?? limits.first { ($0.window ?? 0) >= 6 * 86400 }
    guard let r = week?.resetsAt, r > now else { return now.addingTimeInterval(-7 * 86400) }
    return r.addingTimeInterval(-7 * 86400)
}

/// Reads a growing file's new whole lines, from where it left off. Answers
/// where to go on; a line still being written waits for the next time. A file
/// that got shorter is read from its start.
public func readNewLines(_ path: String, from: UInt64, _ each: (Data) -> Void) -> UInt64 {
    guard let f = FileHandle(forReadingAtPath: path) else { return from }
    defer { try? f.close() }
    let size = (try? f.seekToEnd()) ?? 0
    var at = size < from ? 0 : from
    guard size > at, (try? f.seek(toOffset: at)) != nil else { return at }
    var rest = Data()
    while true {
        let more = autoreleasepool { (try? f.read(upToCount: 1 << 20)) ?? Data() }
        if more.isEmpty { return at }
        rest.append(more)
        var start = 0   // `rest` is always a fresh Data, so it counts from 0
        rest.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            guard let base = b.baseAddress else { return }
            while let nl = memchr(base + start, 10, b.count - start) {
                let end = UnsafeRawPointer(nl) - base
                autoreleasepool { each(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + start), count: end - start, deallocator: .none)) }
                start = end + 1
            }
        }
        at += UInt64(start)
        rest = Data(rest.dropFirst(start))
    }
}
