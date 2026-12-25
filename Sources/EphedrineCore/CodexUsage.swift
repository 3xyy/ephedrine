import Foundation

// Codex plan usage, asked of the Codex CLI itself: `codex app-server` answers
// account/rateLimits/read over JSON-RPC with what its own /status shows. Codex
// does the signing in, so Ephedrine never sees its token.

/// What to write to `codex app-server`, one request per line.
public let codexUsageRequest: String = [
    #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"ephedrine","version":"1"}}}"#,
    #"{"method":"initialized"}"#,
    #"{"id":2,"method":"account/rateLimits/read"}"#,
].joined(separator: "\n") + "\n"

/// The answer to request 2 from the server's output (other lines are
/// notifications), or nil: not there yet, an error (signed out), or not JSON.
public func codexRateLimits(output: String) -> [String: Any]? {
    for line in output.split(separator: "\n") {
        guard let m = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              (m["id"] as? NSNumber)?.intValue == 2 else { continue }
        return m["result"] as? [String: Any]
    }
    return nil
}

/// Whether request 2 was answered at all, an error included: then there's nothing more to wait for.
public func codexAnswered(output: String) -> Bool {
    output.split(separator: "\n").contains { line in
        guard let m = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return false }
        return (m["id"] as? NSNumber)?.intValue == 2
    }
}

/// Codex's limits as menu rows, the short window before the long one. A plan
/// can have limits beside the main one (a model with its own); those carry a name.
public func parseCodexUsage(_ result: [String: Any], now: Date) -> [UsageLimit] {
    var buckets: [(id: String, limit: [String: Any])] = []
    if let byID = result["rateLimitsByLimitId"] as? [String: Any] {
        for id in byID.keys.sorted() where id != "codex" {
            if let limit = byID[id] as? [String: Any] { buckets.append((id, limit)) }
        }
        if let main = byID["codex"] as? [String: Any] { buckets.insert(("codex", main), at: 0) }
    }
    if buckets.isEmpty, let one = result["rateLimits"] as? [String: Any] { buckets = [("codex", one)] }
    var out: [UsageLimit] = []
    for (id, limit) in buckets {
        var name = "Codex"
        if id != "codex" {
            let given = limit["limitName"] as? String ?? ""
            name += " · " + (given.isEmpty ? id : given)
        }
        for slot in ["primary", "secondary"] {
            guard let w = limit[slot] as? [String: Any],
                  let used = (w["usedPercent"] as? NSNumber)?.doubleValue else { continue }
            let window: TimeInterval? = (w["windowDurationMins"] as? NSNumber).map { $0.doubleValue * 60 }
            var reset: Date? = (w["resetsAt"] as? NSNumber).map { roundedToMinute(Date(timeIntervalSince1970: $0.doubleValue)) }
            // With nothing used the window hasn't started: Codex then says "resets a
            // full window from now", a time that moves with every question.
            if used == 0, let r = reset, let window, r.timeIntervalSince(now) > window - 300 { reset = nil }
            out.append(UsageLimit(key: "codex:\(id):\(slot)", label: "\(name) \(codexWindowName(window))",
                                  percent: used, resetsAt: reset, window: window))
        }
    }
    return out
}

/// "session (5h)" and "weekly" like Claude's, or the length of any other window.
func codexWindowName(_ window: TimeInterval?) -> String {
    guard let window, window > 0 else { return "limit" }
    if window == 7 * 86400 { return "weekly" }
    if window < 3600 { return "(\(max(1, Int(window / 60)))m)" }
    let hours = Int((window / 3600).rounded())
    if hours == 5 { return "session (5h)" }
    return hours >= 48 && hours % 24 == 0 ? "(\(hours / 24)d)" : "(\(hours)h)"
}

/// Whether to ask Codex again. It starts a process each time (about half a
/// second), so: when the menu opens after a minute, and otherwise every ten
/// minutes, but only while Codex has worked since the last answer or a limit
/// has reset since (`resets`: the times it gave), so an old 90% doesn't stay.
/// `every` is shorter while a level of its limits pauses it (UsagePause).
public func codexUsageDue(lastAsked: Date?, menuOpening: Bool, codexWorkedSince: Bool, resets: [Date] = [],
                          every: TimeInterval = 600, now: Date) -> Bool {
    guard let last = lastAsked else { return true }
    let age = now.timeIntervalSince(last)
    if menuOpening { return age > 60 }
    return age > every && (codexWorkedSince || resets.contains { $0 > last && $0 <= now })
}
