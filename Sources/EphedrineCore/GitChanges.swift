import Foundation

// What isn't committed in a session's folder, read from git.

public struct GitFile: Equatable, Sendable {
    public var path: String                    // from the repository's folder on
    public var created = false, deleted = false, binary = false, was: String?
    public var unread = false                  // new, and too big, too many or no plain file: only its name
    public var hunks: [GitHunk] = []
    public var added: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("+") }.count } }
    public var removed: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("-") }.count } }
}
public struct GitHunk: Equatable, Sendable { public var old: Int, new: Int, lines: [String] }

/// Only looks, and never holds up an agent's git: no lock, no hooks, no diff or pager programs a repository's settings name.
/// (A clean filter of your own settings still runs, git-lfs for one: without it every such file would look changed. See `ownFilter`.)
public let gitLook = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.quotePath=false", "-c", "core.hooksPath=/dev/null", "-c", "color.ui=false"]
public let gitDiff = ["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--find-renames", "--ignore-submodules=all", "--src-prefix=a/", "--dst-prefix=b/", "-U3"]

/// git itself, not Apple's stand-in in /usr/bin: that one offers to install the developer tools.
public let gitPlaces = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]

/// Reads `git diff`. `most`: lines per file, the rest is left out and said so by the caller (`cut`).
public func parseGitDiff(_ text: String, most: Int = 4000) -> (files: [GitFile], cut: Bool) {
    var files: [GitFile] = [], cut = false, left = (old: 0, new: 0), count = 0
    // By code point: "\r\n" is one Character, and a line that ends so must stay one line.
    for raw in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
        let l = String(raw)
        if left.old > 0 || left.new > 0 {
            // Inside a hunk its numbers say how many lines follow, whatever they look like.
            switch l.unicodeScalars.first {
            case "+": left.new -= 1
            case "-": left.old -= 1
            case "\\": continue
            default: left.old -= 1; left.new -= 1
            }
            count += 1
            if count > most { cut = true; continue }
            files[files.count - 1].hunks[files[files.count - 1].hunks.count - 1].lines.append(l.isEmpty ? " " : l)
            continue
        }
        if l.hasPrefix("diff --git ") { files.append(GitFile(path: gitName(l))); count = 0; continue }
        guard !files.isEmpty else { continue }
        let n = files.count - 1
        if l.hasPrefix("@@ "), let h = hunkHead(l) { files[n].hunks.append(GitHunk(old: h.old, new: h.new, lines: [])); left = (h.olds, h.news) }
        else if l.hasPrefix("new file mode") { files[n].created = true }
        else if l.hasPrefix("deleted file mode") { files[n].deleted = true }
        else if l.hasPrefix("rename from ") { files[n].was = unquoted(String(l.dropFirst(12))) }
        else if l.hasPrefix("rename to ") { files[n].path = unquoted(String(l.dropFirst(10))) }
        else if l.hasPrefix("+++ "), !l.hasPrefix("+++ /dev/null") { files[n].path = side(l) }
        else if l.hasPrefix("--- "), !l.hasPrefix("--- /dev/null") { files[n].path = side(l) }
        else if l.hasPrefix("Binary files ") || l.hasPrefix("GIT binary patch") { files[n].binary = true }
    }
    return (files, cut)
}

/// "+++ b/a name.txt\t": git puts a tab after a name with spaces.
private func side(_ l: String) -> String {
    var t = String(l.dropFirst(4))
    if t.hasSuffix("\t") { t.removeLast() }
    t = unquoted(t)
    return t.hasPrefix("a/") || t.hasPrefix("b/") ? String(t.dropFirst(2)) : t
}
/// "diff --git a/x b/x", for files without a hunk: both halves are the same but for the letter.
private func gitName(_ l: String) -> String {
    let t = String(l.dropFirst(11))
    if t.hasPrefix("\""), let mid = t.range(of: "\" \"b/") { return unquoted("\"" + t[mid.upperBound...]) }
    let half = (t.count - 1) / 2, second = String(t.suffix(half))
    return second.hasPrefix("b/") ? String(second.dropFirst(2)) : second
}
/// A name git had to quote: "a\tb", "\303\251".
func unquoted(_ s: String) -> String {
    guard s.count > 1, s.hasPrefix("\""), s.hasSuffix("\"") else { return s }
    var out: [UInt8] = [], u = Array(s.utf8.dropFirst().dropLast())[...]
    let plain: [UInt8: UInt8] = [0x6E: 0x0A, 0x74: 0x09, 0x72: 0x0D, 0x22: 0x22, 0x5C: 0x5C, 0x61: 7, 0x62: 8, 0x66: 12, 0x76: 11]
    while let c = u.popFirst() {
        guard c == 0x5C, let e = u.first else { out.append(c); continue }
        if let p = plain[e] { out.append(p); u.removeFirst(); continue }
        let o = u.prefix(3)
        guard o.count == 3, o.allSatisfy({ (0x30...0x37).contains($0) }) else { out.append(c); continue }
        out.append(UInt8(truncatingIfNeeded: o.reduce(0) { $0 * 8 + Int($1 - 0x30) })); u = u.dropFirst(3)
    }
    return String(decoding: out, as: UTF8.self)
}
/// "@@ -12,3 +14 @@ func x()"
private func hunkHead(_ l: String) -> (old: Int, olds: Int, new: Int, news: Int)? {
    let p = l.split(separator: " ", maxSplits: 4)
    guard p.count >= 3, p[1].hasPrefix("-"), p[2].hasPrefix("+") else { return nil }
    func pair(_ s: Substring) -> (Int, Int)? {
        let n = s.dropFirst().split(separator: ",")
        guard let a = n.first.flatMap({ Int($0) }) else { return nil }
        return (a, n.count > 1 ? Int(n[1]) ?? 1 : 1)
    }
    guard let a = pair(p[1]), let b = pair(p[2]) else { return nil }
    return (a.0, a.1, b.0, b.1)
}

/// Runs git in a folder. nil: it didn't answer in time, or said no. `limit`: bytes, the rest is left.
public func runGit(_ git: String, _ args: [String], in folder: String, limit: Int = 8 << 20, seconds: Double = 10) -> (out: Data, cut: Bool)? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: git); p.arguments = gitLook + args; p.currentDirectoryURL = URL(fileURLWithPath: folder)
    // Nothing from the outside changes what git does, it never asks for a password, and what a partial clone lacks
    // isn't fetched (older ones know only the second setting for that; the repository says which program would fetch it).
    p.environment = ["HOME": NSHomeDirectory(), "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "none", "GIT_PAGER": "cat", "LC_ALL": "en_US.UTF-8"]
    p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    // By the clock, not until the pipe ends: something git started could hold it open for good.
    let end = Date().addingTimeInterval(seconds), fd = pipe.fileHandleForReading.fileDescriptor
    var d = Data(), cut = false, over = false, part = [UInt8](repeating: 0, count: 1 << 16)
    while !cut, !over {
        var q = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ms = Int32(max(0, end.timeIntervalSinceNow * 1000)), r = poll(&q, 1, ms)
        if r < 0, errno == EINTR { continue }
        guard r > 0 else { break }
        let n = read(fd, &part, part.count)
        if n > 0 { d.append(contentsOf: part[..<n]); cut = d.count > limit } else { over = true }
    }
    // One that has closed its output isn't always done: it gets the rest of the time, no more.
    while over, p.isRunning, Date() < end { usleep(5_000) }
    if p.isRunning { over = false; p.terminate(); usleep(50_000); if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    p.waitUntilExit()
    guard cut || over && p.terminationReason == .exit && p.terminationStatus == 0 else { return nil }
    return (d, cut)
}

/// A filter only the repository's own settings name: `git diff` would run its program. One that's the same in your settings
/// isn't meant, nor git-lfs. That one runs programs too, its extensions, and reads its settings line by line, so a value with
/// a line break can hold one: any word of them in the repository's settings is enough. `list`: `git config -z --show-scope --list`,
/// "scope\0name\nvalue\0" each. Compared byte by byte, as git does: to Swift some names are the same, or don't begin with
/// "filter.", that to git do.
func ownFilter(_ list: Data) -> String? {
    typealias Bytes = [UInt8]
    func named(_ key: Bytes, _ last: String) -> Bytes? {
        let a = Bytes("filter.".utf8), z = Bytes(last.utf8)
        guard key.count >= a.count + z.count, key.starts(with: a), key.suffix(z.count).elementsEqual(z) else { return nil }
        return Bytes(key[a.count..<(key.count - z.count)])
    }
    let ext = Data("lfs.extension.".utf8), trusted: Set<Bytes> = [Bytes("system".utf8), Bytes("global".utf8), Bytes("command".utf8)]
    var yours: [Bytes: Bytes] = [Bytes("filter.lfs.clean".utf8): Bytes("git-lfs clean -- %f".utf8), Bytes("filter.lfs.process".utf8): Bytes("git-lfs filter-process".utf8)]
    var found: [(key: Bytes, value: Bytes, name: Bytes)] = []
    let p: [Bytes] = list.split(separator: 0, omittingEmptySubsequences: false).map { Bytes($0) }
    for n in stride(from: 0, to: p.count - 1, by: 2) {
        let all = p[n + 1], end = all.firstIndex(of: 0x0A) ?? all.count
        let key = Bytes(all[..<end]), value = Bytes(all[min(end + 1, all.count)...])
        let small = Data(all.map { (0x41...0x5A).contains($0) ? $0 + 32 : $0 })
        let filter: Bytes? = named(key, ".clean") ?? named(key, ".process"), lfs: Bool = small.range(of: ext) != nil
        guard filter != nil || lfs else { continue }
        // git runs nothing for an empty value. git-lfs takes the name up to the first "=", so there a name alone can be enough.
        if trusted.contains(p[n]) { yours[key] = value } else if lfs || !value.isEmpty { found.append((key, value, filter ?? Bytes("lfs.extension".utf8))) }
    }
    for f in found where yours[f.key] != f.value { return String(decoding: f.name, as: UTF8.self) }
    return nil
}

public enum GitAnswer: Equatable, Sendable { case files(root: String, [GitFile], cut: Bool), no(String) }

/// Everything in the repository around `folder` that isn't committed: staged, not staged, and new files git doesn't know yet.
public func lookAtGit(_ folder: String, places: [String] = gitPlaces) -> GitAnswer {
    let fd = open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else {
        switch errno {
        case EPERM: return .no("macOS doesn't let Ephedrine into this folder. You can allow it in System Settings → Privacy & Security → Files and Folders.")
        case EACCES: return .no("You aren't allowed to read this session's folder.")
        default: return .no("This session's folder isn't there any more.")
        }
    }
    close(fd)
    guard let git = places.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return .no("Git isn't installed on this Mac.") }
    func ask(_ a: [String], in f: String) -> String? { runGit(git, a, in: f, limit: 1 << 20).map { String(decoding: $0.out, as: UTF8.self) } }
    guard let root = ask(["rev-parse", "--show-toplevel"], in: folder)?.trimmingCharacters(in: .newlines), root.hasPrefix("/") else {
        return .no("There's nothing to compare with: git says this session's folder isn't in a repository, or it didn't answer in time.")
    }
    let slow = "Git couldn't compare the files: it took too long, or part of the repository isn't on this Mac."
    guard let settings = runGit(git, ["config", "-z", "--show-scope", "--list"], in: root, limit: 1 << 20), !settings.cut else { return .no(slow) }
    if let f = ownFilter(settings.out) { return .no("Ephedrine doesn't compare here: this repository's own settings would have git run a program on its files (the filter “\(f.prefix(40))”).") }
    // Before the first commit everything is new.
    guard let base = ask(["rev-parse", "--verify", "--quiet", "HEAD"], in: root) ?? ask(["hash-object", "-t", "tree", "/dev/null"], in: root),
          let d = runGit(git, gitDiff + [base.trimmingCharacters(in: .newlines), "--"], in: root) else { return .no(slow) }
    var (files, cut) = parseGitDiff(String(decoding: d.out, as: UTF8.self))
    let new = (runGit(git, ["ls-files", "--others", "--exclude-standard", "-z"], in: root, limit: 1 << 20)?.out ?? Data()).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    for (n, p) in new.prefix(300).enumerated() {
        var f = GitFile(path: p, created: true), st = stat()
        // Not through a link, and of many or big ones only the names.
        if n < 60, lstat(root + "/" + p, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= 200_000 {
            switch lookAtFile(root + "/" + p).look {
            case .text(let t, _):
                var l = fileLines(t)
                if l.count > 4000 { l = Array(l.prefix(4000)); cut = true }
                if !l.isEmpty { f.hunks = [GitHunk(old: 0, new: 1, lines: l.map { "+" + $0 })] }
            case .picture, .no(.notShown): f.binary = true
            default: f.unread = true
            }
        } else { f.unread = true }
        files.append(f)
    }
    return .files(root: root, files, cut: cut || d.cut || new.count > 300)
}
