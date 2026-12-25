import Foundation

// Going on after a usage limit. What stopped a chat, and whether anyone has
// gone on in it since, is read from its transcript: Claude Code notes the exact
// reset there and marks its own "continue". The screen alone wasn't enough: on
// 2026-12-10 and 11 the notice had scrolled away, the wait was forgotten
// without a word, and a chat stood still until its owner came back.

/// The newest usage limit in a chat's transcript.
public struct LimitStop: Equatable, Sendable {
    public enum Over: String, Sendable {
        case you = "you went on there"
        case claude = "Claude Code continued by itself"
        case running = "it's working again"
        case turnedOff = "you turned off continuing in Claude Code"
    }
    public var at: Date          // the newest line about it
    public var reset: Date?      // nil: not said. distantFuture: a date further off
    public var over: Over?       // nil: it still stands still
    public init(at: Date, reset: Date? = nil) { self.at = at; self.reset = reset }
}

private let limitWords = ["\"wrap_up\"", "\"usage_limit_reached\"", "Usage limit reached", "hit your", "reached your"].map { Array($0.utf8) }

/// An error in a transcript that says the usage limit is reached.
func isLimitError(_ e: [String: Any], _ text: String) -> Bool { e["apiError"] as? String == "usage_limit_reached" || (e["apiError"] == nil && usageLimitVisible(text)) }

/// Follows a transcript for its newest limit. Fed the end of the file first, then only what's added.
public struct LimitReader: Sendable {
    /// nil: no limit in what was read.
    public private(set) var stop: LimitStop?
    private var prompted = false   // something started a new turn after the stop
    private var carry = Data()     // a line still being written
    private let timeZone: TimeZone
    public init(timeZone: TimeZone = .current) { self.timeZone = timeZone }

    public mutating func feed(_ d: Data) {
        let all = carry + d
        guard let end = all.lastIndex(of: 0x0A) else { carry = all; return }
        carry = Data(all[(end + 1)...])
        for l in all[..<end].split(separator: 0x0A) { line(l) }
    }

    private static func has(_ l: Data, _ words: [[UInt8]]) -> Bool {
        l.withUnsafeBytes { hay in words.contains { w in w.withUnsafeBytes { hay.count >= $0.count && memmem(hay.baseAddress!, hay.count, $0.baseAddress!, $0.count) != nil } } }
    }
    private static let requests = Array("{\"type\":\"api-request".utf8)   // Claude Code's raw requests: up to megabytes, with every earlier message in them

    private func reset(_ text: String, _ at: Date) -> Date? {
        if let r = parseResetTime(text, now: at, timeZone: timeZone) { return r }
        let low = text.lowercased()
        return low.contains("resets ") || low.contains("automatically at") ? .distantFuture : nil
    }
    private mutating func stopped(_ at: Date, _ r: Date?) {
        let known = stop?.over == nil ? stop?.reset : nil
        stop = LimitStop(at: at, reset: r ?? known); prompted = false
    }
    private mutating func wentOn(_ o: LimitStop.Over) { if stop?.over == nil { stop?.over = o } }

    private mutating func line(_ raw: Data) {
        guard !raw.starts(with: Self.requests) else { return }
        // Unless a chat stands still, only a new limit matters.
        if stop == nil || stop?.over != nil, !Self.has(raw, limitWords) { return }
        guard let e = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any], e["isSidechain"] as? Bool != true,
              let type = e["type"] as? String, let at = (e["timestamp"] as? String).flatMap(transcriptDate) else { return }
        let content = (e["message"] as? [String: Any])?["content"]
        let blocks = content as? [[String: Any]] ?? []
        let text = content as? String ?? blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        switch type {
        case "assistant" where e["isApiErrorMessage"] as? Bool == true:
            guard isLimitError(e, text) else { return }
            let info = (e["apiErrorParams"] as? [String: Any])?["rate_limit_info"] as? [String: Any]
            stopped(at, (info?["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? reset(text, at))
        case "assistant":
            // Before the reset it's what was left of the limit, or the stopped turn's last words.
            if prompted, let r = stop?.reset, at >= r { wentOn(.running) }
        case "system":
            guard let note = e["content"] as? String else { return }
            if note.hasPrefix("Usage limit reached") { stopped(at, reset(note, at)) }
            else if note.hasPrefix("Automatic continue was turned off") { wentOn(.turnedOff) }
        case "attachment":
            let a = e["attachment"] as? [String: Any]
            if a?["type"] as? String == "queued_command", (a?["origin"] as? [String: Any])?["kind"] as? String == "human" { wentOn(.you) }
        case "user":
            if e["usageLimitNote"] as? String == "wrap_up" { stopped(at, nil); return }
            if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return }
            prompted = true
            switch (e["origin"] as? [String: Any])?["kind"] as? String {
            case "human": wentOn(.you)
            case "auto-continuation": wentOn(.claude)
            case nil where e["isMeta"] as? Bool != true && !text.hasPrefix("<"): wentOn(.you)
            default: break   // a background agent, another chat, a command's output
            }
        default: break
        }
    }
}

/// One transcript on disk: its end once, then what's added. Read again when it was replaced by a shorter one.
public struct LimitFollower {
    public let path: String
    private let first: UInt64
    private(set) var size: UInt64 = 0   // read up to here
    private var reader: LimitReader?
    public init(path: String, first: UInt64 = 8 << 20) { self.path = path; self.first = first }

    /// Its newest limit. `known` false: the file can't be read.
    public mutating func look() -> (known: Bool, stop: LimitStop?) {
        guard let f = FileHandle(forReadingAtPath: path) else { return (false, nil) }
        defer { try? f.close() }
        let end = (try? f.seekToEnd()) ?? 0
        if reader == nil || end < size { reader = LimitReader(); size = end > first ? end - first : 0 }
        if end > size, (try? f.seek(toOffset: size)) != nil {
            autoreleasepool { if let d = try? f.read(upToCount: Int(end - size)) { reader?.feed(d); size += UInt64(d.count) } }
        }
        return (true, reader?.stop)
    }
}

/// Typed this long after the reset. The owner's own "continue" 32 s after one was taken (2026-12-24).
public let limitResetSettle: TimeInterval = 25
/// Claude Code's own "continue" comes in this part after a reset (76, 81 and 88 s seen): not at the same time as ours.
private let claudesMoment: Range<TimeInterval> = 55..<120
private let limitTries = 3

/// What's known of a waiting chat right now.
public struct LimitLook {
    public var now: Date
    public var chatKnown: Bool         // its transcript was found
    public var stop: LimitStop?
    public var screenRead: Bool, noticeShowing: Bool
    public var claudeHoldsPrompt: Bool // claudeHoldsPrompt(_:)
    public var atPrompt: Bool
    public var stuck: Bool             // typing changed nothing there before
    public var fullyAwake: Bool, wokenForIt: Bool
    public init(now: Date, chatKnown: Bool, stop: LimitStop?, screenRead: Bool, noticeShowing: Bool, claudeHoldsPrompt: Bool, atPrompt: Bool,
                stuck: Bool, fullyAwake: Bool, wokenForIt: Bool) {
        self.now = now; self.chatKnown = chatKnown; self.stop = stop; self.screenRead = screenRead; self.noticeShowing = noticeShowing
        self.claudeHoldsPrompt = claudeHoldsPrompt; self.atPrompt = atPrompt; self.stuck = stuck; self.fullyAwake = fullyAwake; self.wokenForIt = wokenForIt
    }
}

public enum LimitStep: Equatable, Sendable {
    case wait
    case type
    case missed            // the reset passed while the Mac slept, and the owner woke it: type nothing
    case over(String)      // nothing left to do, and why
    case giveUp(String)    // it still stands still, and why nothing could be typed
}

/// One chat waiting for a reset.
public struct LimitWait: Equatable, Sendable {
    public private(set) var reset: Date
    public private(set) var tries = 0
    public private(set) var lastTry: Date?
    public private(set) var why: String?     // what was in the way last time
    public init(reset: Date) { self.reset = reset }
    public var due: Date { reset + limitResetSettle }

    public mutating func typed(at: Date) { tries += 1; lastTry = at; why = nil }
    public mutating func notTyped(_ reason: String) { why = reason }

    /// Every way out has a reason, for the log.
    public mutating func step(_ l: LimitLook) -> LimitStep {
        if let s = l.stop {
            if let o = s.over {
                guard let lastTry else { return .over(o.rawValue) }
                return l.now.timeIntervalSince(lastTry) > 120 ? .over("it went on") : .wait   // it may run into the limit again
            }
            if let r = s.reset, r > reset + 60 {
                guard r.timeIntervalSince(s.at) <= limitWaitCap else { return .over("it now waits for a limit that resets later than Ephedrine waits for") }
                self = LimitWait(reset: r)
            }
        } else if l.chatKnown, lastTry != nil {
            return .over("it went on")   // so much since that the limit is out of the part that's read
        } else if l.screenRead, !l.noticeShowing, lastTry == nil {
            return .over(l.chatKnown ? "its transcript shows no limit any more" : "the notice is gone from the screen")
        }
        guard l.fullyAwake, l.now >= due else { return .wait }
        // Hours on, the owner is back and may be doing something else there.
        if l.now.timeIntervalSince(due) > limitWaitGrace, !l.wokenForIt {
            if let why { return .giveUp(why) }
            return tries > 0 ? .giveUp("the limit was still on") : .missed
        }
        if l.stuck { return .giveUp("typing there changed nothing") }
        if let lastTry, l.now.timeIntervalSince(lastTry) < 60 { return .wait }
        if tries >= limitTries { return .giveUp("the limit was still on after \(tries) tries") }
        let since = l.now.timeIntervalSince(reset)
        if claudesMoment.contains(since) || (l.claudeHoldsPrompt && since < 150) { return .wait }
        guard l.screenRead else { why = "its screen couldn't be read"; return .wait }
        guard l.atPrompt else { why = "it isn't at an empty prompt"; return .wait }
        return .type
    }
}

/// A wait for a chat that stands still, nil when there's nothing to wait for.
/// `fallback`: when the 5-hour limit resets by the usage numbers, for a stop that doesn't say.
public func limitWaitFrom(_ s: LimitStop, fallback: Date?, now: Date) -> LimitWait? {
    guard s.over == nil, let reset = s.reset ?? fallback.flatMap({ $0.timeIntervalSince(s.at) <= 5 * 3600 ? $0 : nil }),
          reset.timeIntervalSince(s.at) <= limitWaitCap else { return nil }
    let w = LimitWait(reset: reset)
    return now < w.due + limitWaitGrace ? w : nil
}

/// Claude Code's prompt is there, empty, with no turn running and no menu open.
/// Background agents and tasks don't count as a turn: a message can be sent beside them.
public func limitPromptFree(_ text: String) -> Bool {
    claudeUIVisible(text) && !menuVisible(text) && !turnRunningVisible(text) && !draftVisible(text)
}

/// Claude Code waits in a dialog of its own ("continuing automatically at 3am · esc to cancel"), not at a
/// free prompt under "set to continue automatically".
public func claudeHoldsPrompt(_ text: String) -> Bool {
    claudeAutoResumeVisible(text) && !text.lowercased().contains("set to continue automatically")
}

/// The menu's line about the chats that wait: "2 chats go on at 12:00 AM".
public func limitWaitText(_ waits: [(reset: Date, tries: Int)], now: Date, clock: (Date) -> String) -> (title: String, detail: String)? {
    guard let first = waits.map(\.reset).min() else { return nil }
    let one = waits.count == 1, who = one ? "1 chat" : "\(waits.count) chats"
    if first <= now { return ("Continuing \(who)", "The usage limit has reset") }
    let last = waits.map(\.reset).max() ?? first
    let when = clock(first) + (last > first + 60 ? " and later" : "")
    return ("\(who) \(one ? "goes" : "go") on at \(when)", "When the usage limit resets, Ephedrine types “continue”")
}
