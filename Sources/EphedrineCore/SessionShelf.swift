import Foundation

// A session's documents, pictures and links in one place, and the files it changed.
// Everything comes from the transcripts: no file is touched for it.

/// How the page asks for a file: a message, and the number of the file among those it names or changed.
public struct FileRef: Equatable, Sendable { public var message: String, changed: Bool, n: Int }

public struct ShelfFile: Equatable, Sendable {
    public var path: String, at: Date, who: String, ref: FileRef
    public var wrote = false              // written or changed in this session, not only named
    public var said: String?              // the newest message that names it
    public var added = 0, removed = 0, created = false, deleted = false
    public var aside = false              // see asideFile
}
public struct ShelfLink: Equatable, Sendable { public var url: String, title: String, at: Date, said: String }
public struct SessionShelf: Equatable, Sendable { public var files: [ShelfFile] = [], changed: [ShelfFile] = [], recent: [ShelfFile] = [], links: [ShelfLink] = [] }

/// Notes to itself and what lies in temporary folders: not what you're looking for, most of the time. Unless the session works in there.
func asideFile(_ path: String, cwd: String) -> Bool {
    if cwd.count > 1, path.hasPrefix(cwd + "/") { return false }
    return path.contains("/.claude/") || ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"].contains(where: path.hasPrefix)
}

/// `named`: the files a message names (NamedFiles.swift). `hidden`: messages that stand in another session already. The newest first.
/// `changed`: every file it changed. `recent`: those changed since your last message.
public func sessionShelf(_ s: ChatSession, hidden: Set<String> = [], named: (ChatItem) -> [NamedFile]) -> SessionShelf {
    var files: [String: ShelfFile] = [:], recent: [String: ShelfFile] = [:], links: [String: ShelfLink] = [:]
    let lastYours = s.items.last { $0.kind == .you }?.at ?? .distantPast
    var all: [(ChatItem, String)] = s.items.map { ($0, "") }
    for a in s.agents { for i in a.items { all.append((i, a.name)) } }
    all = all.filter { !hidden.contains($0.0.id) }.sorted { $0.0.at < $1.0.at }
    func note(_ f: FileChange, _ i: ChatItem, _ who: String, _ n: Int, in d: inout [String: ShelfFile]) {
        var x = d[f.path].flatMap { $0.wrote ? $0 : nil } ?? ShelfFile(path: f.path, at: i.at, who: who, ref: FileRef(message: i.id, changed: true, n: n))
        x.said = d[f.path]?.said
        x.at = max(x.wrote ? x.at : .distantPast, f.at ?? i.at); x.who = who; x.ref = FileRef(message: i.id, changed: true, n: n); x.wrote = true
        x.added += f.added; x.removed += f.removed; x.created = x.created || f.created; x.deleted = f.deleted
        d[f.path] = x
    }
    for (i, who) in all {
        for (n, f) in i.files.enumerated() {
            note(f, i, who, n, in: &files)
            if f.at ?? i.at > lastYours { note(f, i, who, n, in: &recent) }
        }
        for (n, f) in named(i).enumerated() {
            if files[f.path] == nil { files[f.path] = ShelfFile(path: f.path, at: i.at, who: who, ref: FileRef(message: i.id, changed: false, n: n)) }
            files[f.path]!.said = i.id
            if !files[f.path]!.wrote { files[f.path]!.at = i.at; files[f.path]!.ref = FileRef(message: i.id, changed: false, n: n) }
        }
        if [.answer, .note, .report, .plan].contains(i.kind) { for l in messageLinks(i.text) { links[l.url] = ShelfLink(url: l.url, title: l.title.isEmpty ? links[l.url]?.title ?? "" : l.title, at: i.at, said: i.id) } }
    }
    func newest(_ v: some Collection<ShelfFile>) -> [ShelfFile] { v.map { var f = $0; f.aside = asideFile(f.path, cwd: s.path); return f }.sorted { ($0.at, $1.path) > ($1.at, $0.path) } }
    return SessionShelf(files: newest(files.values.filter { fileSort($0.path) == .document || fileSort($0.path) == .picture }), changed: newest(files.values.filter(\.wrote)), recent: newest(recent.values),
                        links: links.values.sorted { ($0.at, $1.url) > ($1.at, $0.url) })
}

/// The web addresses in a message, with the words they stand behind. Not those in blocks of code.
public func messageLinks(_ text: String) -> [(url: String, title: String)] {
    guard text.contains("://") else { return [] }
    var out: [(url: String, title: String)] = [], fence = false
    for line in text.components(separatedBy: "\n") {
        if line.drop(while: { $0 == " " }).hasPrefix("```") { fence.toggle(); continue }
        if fence { continue }
        var rest = Substring(line)
        while let at = rest.range(of: "http", options: .caseInsensitive) {
            let from = rest[at.lowerBound...], low = from.prefix(8).lowercased()
            guard low.hasPrefix("http://") || low == "https://" else { rest = rest[at.upperBound...]; continue }
            var url = from.prefix { !$0.isWhitespace && !"<>\"`|\\“”".contains($0) }
            let before = rest[..<at.lowerBound], inLink = before.hasSuffix("](")
            if inLink { var deep = 0; url = url.prefix { if $0 == "(" { deep += 1 } else if $0 == ")" { deep -= 1 }; return deep >= 0 } }
            else {
                while let l = url.last, ".,;:!?'’*_~)]".contains(l) {
                    if l == ")" {
                        let opened: Int = url.filter { $0 == "(" }.count, closed: Int = url.filter { $0 == ")" }.count
                        if opened >= closed { break }
                    }
                    url = url.dropLast()
                }
            }
            if url.count > 10, !hiddenCharacters(String(url)) {
                let title = inLink ? before.dropLast(2).split(separator: "[", omittingEmptySubsequences: false).last.map(String.init) ?? "" : ""
                if let n = out.firstIndex(where: { $0.url == url }) { if out[n].title.isEmpty { out[n].title = title } } else { out.append((String(url), title)) }
            }
            rest = from.dropFirst(max(url.count, 4))
        }
    }
    return out
}

// ── Looked at: how a file was when you ticked it off. It counts until the file changes again. ──

public struct LookedAt: Codable, Equatable, Sendable { public var mark: String, at: Date; public init(mark: String, at: Date) { self.mark = mark; self.at = at } }
public func changeMark(_ f: ShelfFile) -> String { String(Int64(f.at.timeIntervalSince1970 * 1000)) }
public func changeMark(_ f: GitFile) -> String {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    func add(_ s: String) { for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }; h = (h ^ 0xFF) &* 0x100_0000_01b3 }
    add("\(f.created) \(f.deleted) \(f.binary) \(f.unread) \(f.was ?? "")")
    for k in f.hunks { add("\(k.old) \(k.new)"); k.lines.forEach(add) }
    return String(h, radix: 36)
}
public func lookedKey(session: String, _ path: String) -> String { session + " " + path }
public func lookedKey(git path: String) -> String { "git " + path }

// ── For the page ──

/// "docs" inside the session's folder, "~/x" in yours, else the whole way there.
func shortFolder(_ path: String, home: String, cwd: String) -> String {
    let f = (path as NSString).deletingLastPathComponent
    if cwd.count > 1, f == cwd { return "" }
    if cwd.count > 1, f.hasPrefix(cwd + "/") { return String(f.dropFirst(cwd.count + 1)) }
    return f == home || f.hasPrefix(home + "/") ? "~" + f.dropFirst(home.count) : f
}

public func shelfJSON(_ x: SessionShelf, session: String, home: String, cwd: String, looked: [String: LookedAt]) -> [String: Any] {
    func file(_ f: ShelfFile) -> [String: Any] {
        var d: [String: Any] = ["name": (f.path as NSString).lastPathComponent, "folder": shortFolder(f.path, home: home, cwd: cwd), "path": f.path, "at": (f.at.timeIntervalSince1970 * 1000).rounded() / 1000,
                                "id": f.ref.message, "n": f.ref.n, "changed": f.ref.changed, "wrote": f.wrote, "picture": fileSort(f.path) == .picture, "aside": f.aside]
        if !f.who.isEmpty { d["who"] = f.who }
        if let s = f.said { d["said"] = s }
        if f.wrote { d["added"] = f.added; d["removed"] = f.removed; d["created"] = f.created; d["deleted"] = f.deleted; d["looked"] = looked[lookedKey(session: session, f.path)]?.mark == changeMark(f) }
        return d
    }
    return ["files": x.files.map(file), "changed": x.changed.map(file), "recent": x.recent.map(file),
            "links": x.links.map { ["url": $0.url, "title": $0.title, "at": $0.at.timeIntervalSince1970, "said": $0.said] as [String: Any] }]
}

public func gitJSON(_ a: GitAnswer, home: String, looked: [String: LookedAt]) -> [String: Any] {
    switch a {
    case .no(let why): return ["why": why]
    case .files(let root, let files, let cut):
        return ["folder": root == home || root.hasPrefix(home + "/") ? "~" + root.dropFirst(home.count) : root, "cut": cut, "files": files.enumerated().map { n, f in
            var d: [String: Any] = ["name": (f.path as NSString).lastPathComponent, "folder": (f.path as NSString).deletingLastPathComponent, "path": root + "/" + f.path, "git": n, "created": f.created, "deleted": f.deleted, "binary": f.binary, "unread": f.unread,
                                    "added": f.added, "removed": f.removed, "hunks": f.hunks.map { ["old": $0.old, "new": $0.new, "lines": $0.lines] as [String: Any] }, "looked": looked[lookedKey(git: root + "/" + f.path)]?.mark == changeMark(f)]
            if let w = f.was { d["was"] = w }
            return d
        }]
    }
}
