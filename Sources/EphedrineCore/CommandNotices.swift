import Foundation

// When a message hands you a command, you're told: it waits for nobody but you,
// and in a long answer it's easily missed. The same when a session stopped with
// an error: it stands still until you write there.

public struct CommandNotice: Equatable, Sendable {
    public var session: String, message: String, title: String, body: String

    /// The commands as they are, or none of them: what can't be shown rightly is looked at in Messages.
    static func body(_ commands: [String]) -> String {
        guard !commands.contains(where: hiddenCharacters) else { return "It has characters you can't see. Look at it in Messages." }
        let all = commands.joined(separator: "\n")
        return all.count > 180 ? all.prefix(180) + "…" : all
    }
}

public struct CommandNotices: Sendable {
    public typealias Handed = (row: MessageRow, name: String)
    /// You may be reading it in the chat right now.
    static let settle: TimeInterval = 30
    /// An error: long enough for the scan to find what Ephedrine answers itself. It only starts a minute after a wake,
    /// which is when "went to sleep mid-response" comes.
    static let settleStopped: TimeInterval = 90
    /// Older than this when it's first found: it waited before Ephedrine was started, so it's no news.
    static let stale: TimeInterval = 600
    private var known: Set<String> = [], told: Set<String> = [], shown: [String: String] = [:]   // shown: session → message
    public init() {}

    private static func waits(_ r: MessageRow) -> Bool { r.shelf == .waiting && r.isCommand || r.isStopped && r.isNew }
    /// One put off counts anew when it comes back.
    private static func key(_ r: MessageRow) -> String { "\(r.item.id)@\(r.place.timeIntervalSince1970)" }

    /// Those to tell about now, at most one for a session, with its newest.
    /// `seen`: when you were last at the Messages page. What was there by then, you've seen.
    /// `retrying`: the sessions Ephedrine itself will still type "continue" in after an error.
    /// `gaveUp`: when Ephedrine said it's done trying there. That was the news of the errors up to then.
    /// `isOpen`: asked only about a session that stopped with an error. Who has closed it has seen that.
    public mutating func due(_ handed: [Handed], working: Set<String>, retrying: Set<String> = [], gaveUp: [String: Date] = [:], seen: Date?, fullyAwake: Bool, now: Date, isOpen: (String) -> Bool = { _ in true }) -> [CommandNotice] {
        let waiting = handed.filter { Self.waits($0.row) }
        for h in waiting where known.insert(Self.key(h.row)).inserted && now.timeIntervalSince(h.row.place) >= Self.stale { told.insert(Self.key(h.row)) }
        if let seen { for h in waiting where h.row.place <= seen { told.insert(Self.key(h.row)) } }
        for h in waiting where h.row.isStopped && h.row.place <= gaveUp[h.row.session] ?? .distantPast { told.insert(Self.key(h.row)) }
        guard fullyAwake else { return [] }   // a notification would pull a nap into a full wake
        var out: [CommandNotice] = []
        let open = waiting.filter { !told.contains(Self.key($0.row)) && !($0.row.isStopped ? retrying : working).contains($0.row.session) }
        for (session, all) in Dictionary(grouping: open, by: \.row.session).sorted(by: { $0.key < $1.key }) {
            guard let last = all.max(by: { $0.row.place < $1.row.place }), now.timeIntervalSince(last.row.place) >= (last.row.isStopped ? Self.settleStopped : Self.settle) else { continue }
            told.formUnion(all.map { Self.key($0.row) })
            if last.row.isStopped, !isOpen(session) { continue }
            shown[session] = last.row.item.id
            guard !last.row.isStopped else {
                out.append(CommandNotice(session: session, message: last.row.item.id, title: "\(last.name) stopped with an error", body: CommandNotice.body([last.row.item.text])))
                continue
            }
            let runs = last.row.commands.filter { $0.ran == nil }.map(\.command.run)
            out.append(CommandNotice(session: session, message: last.row.item.id,
                                     title: "\(runs.count == 1 ? "A command" : "\(runs.count) commands") for you in \(last.name)", body: CommandNotice.body(runs)))
        }
        return out
    }

    /// The sessions whose notice can go: run, answered, read or put off.
    public mutating func over(_ handed: [Handed]) -> [String] {
        let waiting = Set(handed.filter { Self.waits($0.row) }.map(\.row.item.id))
        let gone = shown.filter { !waiting.contains($0.value) }.map(\.key).sorted()
        for s in gone { shown[s] = nil }
        return gone
    }
}
