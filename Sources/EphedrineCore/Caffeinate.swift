import Foundation

// A `caffeinate` somebody started by hand and forgot keeps the Mac awake long
// after Ephedrine would have let it sleep. Only those with nothing to end them
// count: not one with a timer, one that waits for a command or a process, nor
// one a coding agent runs for itself (Claude Code does, while it works).

/// Whether this command line keeps the Mac awake until someone stops it.
/// `caffeinate [-dimsu] [-t seconds] [-w pid] [command …]`
public func caffeinateRunsForever(_ argv: [String]) -> Bool {
    var kinds = Set<Character>(), i = 1
    while i < argv.count {
        let a = argv[i]
        if a == "--" { i += 1; break }
        guard a.hasPrefix("-"), a.count > 1 else { break }
        for c in a.dropFirst() {
            if c == "t" || c == "w" { return false }
            kinds.insert(c)
        }
        i += 1
    }
    if i < argv.count { return false }                              // it runs a command, and ends with it
    return kinds.isEmpty || !kinds.isDisjoint(with: ["d", "i", "s"])   // -m only holds the disk
}

/// The forgotten ones, longest running first. `argv`: a process's command
/// line, nil when it can't be read (another user's), which counts as not ours to judge.
public func forgottenCaffeinates(_ all: [ProcEntry], now: Date, after: TimeInterval = 600,
                                 argv: (Int32) -> [String]?) -> [ProcEntry] {
    let byPid = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    func agentAbove(_ p: ProcEntry) -> Bool {
        var at = p.ppid
        for _ in 0..<32 {
            guard at > 1, let e = byPid[at] else { return false }
            if let v = argv(at), codingAgent(ProcText(comm: v.first ?? "", args: v.joined(separator: " "))) != nil { return true }
            if e.ppid == at { return false }
            at = e.ppid
        }
        return false
    }
    return all.filter { p in
        p.name == "caffeinate" && now.timeIntervalSince1970 - Double(p.start) / 1_000_000 >= after
            && argv(p.pid).map(caffeinateRunsForever) ?? false && !agentAbove(p)
    }.sorted { $0.start < $1.start }
}
