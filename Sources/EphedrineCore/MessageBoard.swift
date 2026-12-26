import Foundation

// The Messages window: which list a message is in, and what the page is given.
// The app reads the files (MessagesFeed.swift); everything decided is decided here.

/// What you did with messages. Saved as JSON; the messages themselves never are.
public struct MessageState: Codable, Equatable, Sendable {
    public var since: Date                    // what's older than this when the window is first opened counts as done
    public var done: [String: Date] = [:]
    public var later: [String: Date] = [:]    // when it comes back
    public var back: [String: Date] = [:]     // put back by hand
    public var seen: [String: Date] = [:]
    public var drafts: [String: String] = [:]
    public var opened: [String: Date]?        // files you looked at. Optional: a state saved before this existed must still be read
    public var looked: [String: LookedAt]?    // changes you ticked off (SessionShelf.swift), optional for the same reason
    public var continued: [Date]?            // when Ephedrine typed "continue" by itself, optional for the same reason
    public init(firstOpened now: Date) { since = now.addingTimeInterval(-86400) }

    public mutating func typedContinue(_ at: Date) { continued = (continued ?? []).suffix(499) + [at] }
    /// Whether Ephedrine typed it, not you. It's noted once it's sent, which takes a few seconds; the chat has its own time.
    func isOwnContinue(_ i: ChatItem) -> Bool {
        guard i.kind == .you, let continued, i.text.trimmingCharacters(in: .whitespacesAndNewlines) == "continue" else { return false }
        return continued.contains { (at: Date) -> Bool in (-20...30).contains(i.at.timeIntervalSince(at)) }
    }

    public enum Move: String, Sendable { case done, later, back }

    public mutating func move(_ ids: [String], _ to: Move, until: Date? = nil, now: Date) {
        for id in ids {
            done[id] = nil; later[id] = nil; back[id] = nil
            switch to {
            case .done: done[id] = now
            case .later: later[id] = until ?? nextMorning(now)
            case .back: back[id] = now
            }
        }
    }

    /// Where some messages are now, to undo a move.
    public func places(_ ids: [String]) -> [String: [String: Double]] {
        Dictionary(uniqueKeysWithValues: Set(ids).map { id in
            (id, ["done": done[id], "later": later[id], "back": back[id]].compactMapValues { $0?.timeIntervalSince1970 })
        })
    }

    public mutating func restore(_ places: [String: [String: Double]]) {
        for (id, p) in places {
            done[id] = p["done"].map(Date.init(timeIntervalSince1970:)); later[id] = p["later"].map(Date.init(timeIntervalSince1970:)); back[id] = p["back"].map(Date.init(timeIntervalSince1970:))
        }
    }

    /// Seen counts from the first time, or from when it came back.
    public mutating func look(_ ids: [String], now: Date) { for id in ids where seen[id].map({ $0 < max(later[id] ?? $0, back[id] ?? $0) }) ?? true { seen[id] = now } }

    /// Forgets what was noted over 60 days ago. Drafts stay.
    public mutating func tidy(now: Date) {
        let old = now.addingTimeInterval(-60 * 86400)
        done = done.filter { $1 > old }; back = back.filter { $1 > old }; seen = seen.filter { $1 > old }; later = later.filter { $1 > old }
        drafts = drafts.filter { !$1.isEmpty }; opened = opened?.filter { $1 > old }; looked = looked?.filter { $1.at > old }
        continued = continued?.filter { $0 > old }
    }
}

/// 8:00 the next morning; before 5:00 that's still today's.
public func nextMorning(_ now: Date, calendar: Calendar = .current) -> Date {
    calendar.nextDate(after: calendar.component(.hour, from: now) < 5 ? now : calendar.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now,
                      matching: DateComponents(hour: 8, minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(43200)
}

public enum MessageShelf: String, Sendable, CaseIterable { case waiting, new, way, later, done }

/// The shell commands a message hands you: its ```bash, ```sh, ```zsh and ```shell blocks, exactly as written.
/// By code point, not by Character: "\r\n" is one Character, and the page's script (markdown.js) has to
/// see the same command.
public func shellBlocks(_ text: String) -> [String] {
    messageParts(text).compactMap { if case .block(let l, let body, closed: true) = $0, shellNames.contains(l), !blankText(body) { return body }; return nil }
}
let shellNames: Set = ["bash", "sh", "zsh", "shell"]
func blankText(_ s: String) -> Bool { s.unicodeScalars.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\n" } }

enum MessagePart: Equatable { case line(String), block(String, String, closed: Bool) }

/// A message as its lines and its code blocks (language, what's in it).
func messageParts(_ text: String) -> [MessagePart] {
    typealias Line = ArraySlice<Unicode.Scalar>
    func string(_ l: Line) -> String { var s = String.UnicodeScalarView(); s.append(contentsOf: l); return String(s) }
    func space(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" }
    func blank(_ l: Line) -> Bool { l.allSatisfy(space) }
    var out: [MessagePart] = [], fence: (mark: Unicode.Scalar, count: Int, indent: Int, language: String)?, body: [Line] = []
    for raw in Array(text.unicodeScalars).split(separator: "\n", omittingEmptySubsequences: false) {
        let line = raw.last == "\r" ? raw.dropLast() : raw
        let trimmed = line.drop { $0 == " " }, indent = line.count - trimmed.count
        let mark = trimmed.first ?? " ", run = trimmed.prefix { $0 == mark }.count
        if let f = fence {
            if mark == f.mark, run >= f.count, blank(trimmed.dropFirst(run)), indent < f.indent + 4 {
                out.append(.block(f.language, body.map(string).joined(separator: "\n"), closed: true))
                fence = nil
            } else { body.append(line.dropFirst(min(indent, f.indent))) }
        } else if mark == "`" || mark == "~", run >= 3 {
            let info = trimmed.dropFirst(run).drop(while: space)
            if mark == "`", info.contains("`") { out.append(.line(string(line))); continue }
            let language = string(info.prefix { !space($0) && $0 != "{" }).lowercased()
            fence = (mark, run, indent, language); body = []
        } else { out.append(.line(string(line))) }
    }
    if let f = fence { out.append(.block(f.language, body.map(string).joined(separator: "\n"), closed: false)) }   // still being written
    return out
}

/// A subagent's transcript.
public struct ChatAgent: Equatable, Sendable {
    public var id: String, name: String
    public var workflow = false     // one of many a workflow started: its report is for the workflow
    public var working = false
    public var items: [ChatItem] = []
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct ChatSession: Equatable, Sendable {
    public var id: String, name: String, folder: String
    public var path = ""            // the folder it runs in
    public var working = false, needsYou = false
    public var items: [ChatItem] = []
    public var agents: [ChatAgent] = []
    public var unreadable = 0
    public init(id: String, name: String, folder: String) { self.id = id; self.name = name; self.folder = folder }

    public var lastAt: Date { max(items.last?.at ?? .distantPast, agents.compactMap { $0.items.last?.at }.max() ?? .distantPast) }
}

public struct MessageRow: Equatable, Sendable {
    public var item: ChatItem
    public var session: String
    public var agent: String?       // its id
    public var who = ""             // the subagent's name
    public var shelf: MessageShelf
    public var isNew = false        // counts in the number on the session
    public var isSeen = false       // you had it in front of you, since it last came back
    public var isCommand: Bool { !commands.isEmpty }
    public var commands: [RowCommand] = []
    public var isLast = false       // the last thing a session said that isn't working any more
    public var isStopped = false    // an error, and nothing has gone on since. Not the usage limit: that has its own ways to go on
    public var place: Date          // where it stands: when it was said, or when it came back

    public init(item: ChatItem, session: String, agent: String? = nil, who: String = "", shelf: MessageShelf, isNew: Bool = false, commands: [RowCommand] = [], place: Date? = nil) {
        self.item = item; self.session = session; self.agent = agent; self.who = who; self.shelf = shelf; self.isNew = isNew; self.commands = commands; self.place = place ?? item.at
    }
}

/// A command a message hands you, and what became of it.
public struct RowCommand: Equatable, Sendable {
    public var command: HandedCommand
    public var ran: ChatItem?       // your "!" with it, and what it printed
}

/// A message you sent less than this after one of Claude's may have been typed before you saw it.
let replyGrace: TimeInterval = 10

/// `handled`: its commands were run, or a later message hands them to you again. `stale`: you've written twice since.
func messageShelf(_ i: ChatItem, isCommand: Bool, handled: Bool = false, stale: Bool = false, workflow: Bool = false, lastYou: Date?, state: MessageState, now: Date) -> (shelf: MessageShelf, isNew: Bool) {
    switch i.kind {
    case .you, .ran, .recap, .stopped: return (.way, false)
    case .note where !isCommand: return (.way, false)
    case .report where workflow: return (.way, false)
    default: break
    }
    if state.done[i.id] != nil { return (.done, false) }
    let waits = i.kind == .question || i.kind == .plan || isCommand
    let home: MessageShelf = waits ? .waiting : .new, unseen = state.seen[i.id] == nil && i.kind != .edited
    if i.settled || handled { return (.done, false) }
    if let until = state.later[i.id] { return until > now ? (.later, false) : (home, waits || (state.seen[i.id] ?? .distantPast) < until) }
    if let back = state.back[i.id] { return (home, waits || (state.seen[i.id] ?? .distantPast) < back) }
    if i.at < state.since || stale { return (.done, false) }
    // What you wrote next answers it, except a command: that has to be run.
    if !isCommand, let you = lastYou, you > i.at.addingTimeInterval(replyGrace) { return (.done, false) }
    if waits { return (.waiting, true) }
    if let seen = state.seen[i.id], now.timeIntervalSince(seen) > 12 * 3600 { return (.done, false) }
    return (.new, unseen)
}

/// Every message of a session with its list, oldest first. `hidden`: ids shown in a newer session
/// (a resumed session's file starts with a copy of the old one).
public func messageRows(_ s: ChatSession, state: MessageState, hidden: Set<String> = [], now: Date) -> [MessageRow] {
    // A command you ran is no answer to anything else, and Ephedrine's own "continue" only to the error it was typed for.
    let yours = s.items.filter { $0.kind == .you }, words = yours.filter { $0.code == nil }, runs = yours.filter { $0.code != nil }
    let typed = words.filter { !state.isOwnContinue($0) }.map(\.at)
    var handed: [String: [HandedCommand]] = [:], newest: [String: Date] = [:]
    for i in s.items where i.kind == .answer || i.kind == .note {
        let c = handedCommands(i.text)
        if !c.isEmpty { handed[i.id] = c; for x in c { newest[x.run] = i.at } }
    }
    func rows(_ items: [ChatItem], _ agent: ChatAgent?) -> [MessageRow] {
        items.compactMap { i in
            guard !hidden.contains(i.id) else { return nil }
            let commands = agent == nil ? (handed[i.id] ?? []).map { c in RowCommand(command: c, ran: runs.last { $0.code == c.run && $0.at > i.at }) } : []
            // A subagent's own steps and what it was told belong to the subagent; its report is yours.
            if agent != nil, i.kind != .report { return nil }
            var item = i
            // The last thing said by a session that isn't working any more is what it left you with.
            if agent == nil, !s.working, i.kind == .note, i.id == s.items.last(where: { $0.kind != .ran && $0.kind != .edited && $0.kind != .recap })?.id { item.kind = .answer }
            let (shelf, new) = messageShelf(item, isCommand: !commands.isEmpty,
                                            handled: !commands.isEmpty && commands.allSatisfy { $0.ran != nil || newest[$0.command.run]! > i.at },
                                            stale: !commands.isEmpty && typed.filter { $0 > i.at.addingTimeInterval(replyGrace) }.count > 1,
                                            workflow: agent?.workflow ?? false, lastYou: item.kind == .error ? words.last?.at : typed.last, state: state, now: now)
            var row = MessageRow(item: item, session: s.id, agent: agent?.id, who: agent?.name ?? "", shelf: shelf, isNew: new, commands: commands, place: state.later[i.id].map { $0 <= now ? max($0, i.at) : i.at } ?? i.at)
            row.isSeen = state.seen[i.id].map { $0 >= max(state.later[i.id] ?? $0, state.back[i.id] ?? $0) } ?? false
            return row
        }
    }
    var all = rows(s.items, nil) + s.agents.flatMap { rows($0.items, $0) }
    if let last = s.items.last(where: { $0.kind != .ran && $0.kind != .edited && $0.kind != .recap })?.id, let n = all.firstIndex(where: { $0.item.id == last && $0.agent == nil }) {
        all[n].isLast = !s.working && all[n].item.kind == .answer
        all[n].isStopped = all[n].item.kind == .error && !all[n].item.limit   // Claude Code says nothing when a turn ends like this, so the session still counts as working
    }
    return inTime(all)
}

func inTime(_ rows: [MessageRow]) -> [MessageRow] { rows.enumerated().sorted { ($0.element.place, $0.offset) < ($1.element.place, $1.offset) }.map(\.element) }

/// Ids that also are in a newer session. `sessions`: newest first.
public func repeatedMessages(_ sessions: [ChatSession]) -> [String: Set<String>] {
    var seen: Set<String> = [], out: [String: Set<String>] = [:]
    for s in sessions {
        let ids = Set(s.items.map(\.id)), twice = ids.intersection(seen)
        if !twice.isEmpty { out[s.id] = twice }
        seen.formUnion(ids)
    }
    return out
}

/// Whether a message is in "For you": not read yet and nothing done about it. Questions and plans are pinned, whole; of a
/// message with a command only the command is, so that one is here until it's read. A session that stopped with an error stays: it goes on only if you do something.
/// `keep`: what you've read since you came to this view. It mustn't go away under your eyes.
func isForYou(_ r: MessageRow, keep: Set<String>) -> Bool {
    switch r.shelf {
    case .new: return r.isNew || r.isStopped || keep.contains(r.item.id)
    case .waiting: return r.isCommand && (!r.isSeen || keep.contains(r.item.id))
    case .way, .done, .later: return false
    }
}

/// What one look at the window gets: the oldest first, as in the chat itself, and from the first new one on.
/// Everything (`all`): also what's read, done or put off, and what was said and run on the way.
public func messagesPage(_ rows: [[MessageRow]], all: Bool, keep: Set<String> = [], limit: Int) -> (rows: [MessageRow], more: Bool) {
    let one = inTime(rows.flatMap { $0 }).filter { all || isForYou($0, keep: keep) }, first = one.firstIndex { $0.isNew && $0.shelf == .new }
    let from = max(0, min(one.count - limit, max((first ?? one.count + 3) - 3, one.count - 2000)))
    return (Array(one[from...]), from > 0)
}

/// What stays at the top: questions and plans, where Claude can't go on, then commands; the one that waits longest first.
/// Then what you put off, by when it comes back.
public func pinnedMessages(_ rows: [[MessageRow]], state: MessageState) -> [MessageRow] {
    let all = inTime(rows.flatMap { $0 }), waiting = all.filter { $0.shelf == .waiting }
    func back(_ r: MessageRow) -> Date { state.later[r.item.id] ?? .distantFuture }
    let later: [MessageRow] = all.filter { $0.shelf == .later }.sorted { back($0) < back($1) }
    let asked: [MessageRow] = waiting.filter { !$0.isCommand }, commands: [MessageRow] = waiting.filter { $0.isCommand }
    return asked + commands + later
}

// ── Search ──

/// The line of a command or its output where a search found something, for a row that's folded.
public func searchExcerpt(_ r: MessageRow, _ q: String) -> String? {
    let terms = searchTerms(q)
    guard !terms.isEmpty else { return nil }
    for text in [r.item.output, r.item.code] {
        for l in (text ?? "").split(whereSeparator: \.isNewline) where terms.contains(where: { plainText(String(l)).contains($0) }) { return String(l.trimmingCharacters(in: .whitespaces).prefix(300)) }
    }
    return nil
}

/// Words, and "quoted phrases" as one. At most 8.
func searchTerms(_ q: String) -> [String] {
    var out: [String] = []
    for (n, part) in q.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"").components(separatedBy: "\"").enumerated() {
        if n % 2 == 1 { let p = plainText(part).trimmingCharacters(in: .whitespaces); if !p.isEmpty { out.append(p) } } else { out += plainText(part).split(whereSeparator: \.isWhitespace).map(String.init) }
    }
    return Array(out.prefix(8))
}

/// Without case, accents and curly quotes, spaces in a row as one.
public func plainText(_ s: String) -> String {
    // Most of it is ASCII, where that's 20 times faster by hand.
    var out: [UInt8] = [], gap = false
    out.reserveCapacity(s.utf8.count)
    for c in s.utf8 {
        guard c < 0x80 else { return foldedText(s) }
        if c == 0x20 || (0x09...0x0D).contains(c) { gap = true; continue }
        if gap, !out.isEmpty { out.append(0x20) }
        gap = false
        out.append((0x41...0x5A).contains(c) ? c + 32 : c)
    }
    return String(decoding: out, as: UTF8.self)
}
func foldedText(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// Everything of a message the search looks in.
public func searchable(_ r: MessageRow, session: String) -> [UInt8] {
    let i = r.item
    // One by one: as a single expression it takes an older compiler too long.
    var parts: [String] = [i.text, i.code ?? "", i.output ?? "", r.who, session]
    for f in i.files { parts.append(f.path) }
    for q in i.questions {
        parts.append(q.text); parts.append(q.answer ?? "")
        for o in q.options { parts.append(o.label + " " + o.why) }
    }
    return Array(plainText(parts.joined(separator: "\n")).utf8)
}

/// Every term has to be somewhere in it.
public func messageMatches(_ q: String) -> (([UInt8]) -> Bool)? {
    let terms = searchTerms(q).map { Array($0.utf8) }
    guard !terms.isEmpty else { return nil }
    return { hay in terms.allSatisfy { t in hay.withUnsafeBytes { h in t.withUnsafeBytes { n in h.count >= n.count && memmem(h.baseAddress!, h.count, n.baseAddress!, n.count) != nil } } } }
}
