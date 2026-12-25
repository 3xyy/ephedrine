import Foundation

// Files the messages name, so that a click opens them. The page never sends a path: it says which
// message and which of its files, and the app looks the path up again with these same rules.

/// A file as a message shows it, and where it is.
public struct NamedFile: Equatable, Sendable {
    public var shown: String, path: String, line: Int?
    public init(shown: String, path: String, line: Int? = nil) { self.shown = shown; self.path = path; self.line = line }
}

public enum FileSort: String, Sendable { case document, picture, code }

private let documentTypes: Set<String> = ["md", "markdown", "mdx", "txt", "rst", "html", "htm", "pdf", "csv", "tsv", "rtf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "ipynb", "log"]
private let pictureTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "svg"]
private let codeTypes: Set<String> = ["swift", "js", "mjs", "cjs", "jsx", "ts", "tsx", "vue", "svelte", "astro", "css", "scss", "py", "rb", "go", "rs", "c", "h", "m", "mm", "cc", "cpp", "hpp", "cs", "java", "kt", "kts", "scala",
                                       "php", "lua", "dart", "ex", "exs", "zig", "sh", "bash", "zsh", "fish", "sql", "graphql", "proto", "json", "jsonl", "yaml", "yml", "toml", "ini", "cfg", "conf", "xml", "plist", "gradle", "tf", "diff", "patch"]

/// What a file is by its name, or nil when it's nothing to look at.
public func fileSort(_ path: String) -> FileSort? {
    let e = (path as NSString).pathExtension.lowercased()
    return documentTypes.contains(e) ? .document : pictureTypes.contains(e) ? .picture : codeTypes.contains(e) ? .code : nil
}

/// The files `text` names, each once, in their order. `touched`: what the session wrote or changed, whole paths, the newest first.
/// Whether they exist isn't looked at: that alone can make macOS ask for a folder.
public func namedFiles(_ text: String, cwd: String, home: String, touched: [String] = []) -> [NamedFile] {
    var out: [NamedFile] = [], seen: Set<String> = [], fence: Substring?
    func take(_ shown: String, code: Bool) {
        guard !seen.contains(shown), out.count < 200, let f = namedFile(shown, code: code, cwd: cwd, home: home, touched: touched) else { return }
        seen.insert(shown); out.append(f)
    }
    for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
        let t = line.drop { $0 == " " }
        if let f = fence { if t.hasPrefix(f), t.drop(while: { $0 == f.first }).allSatisfy({ $0 == " " }) { fence = nil }; continue }
        if t.hasPrefix("```") || t.hasPrefix("~~~") { fence = t.prefix { $0 == t.first }; continue }
        // Between backticks a name can have spaces, elsewhere it ends at one.
        let parts = line.split(separator: "`", omittingEmptySubsequences: false)
        for (n, p) in parts.enumerated() {
            if n % 2 == 1, n < parts.count - 1 { take(String(p), code: true); continue }
            for w in p.split(whereSeparator: { $0.isWhitespace || "()[]<>\"“”|*,;".contains($0) }) {
                var word = w.drop { "'‘".contains($0) }
                while let l = word.last, ".:!?'’…".contains(l) { word = word.dropLast() }
                take(String(word), code: false)
            }
        }
    }
    return out
}

private func namedFile(_ shown: String, code: Bool, cwd: String, home: String, touched: [String]) -> NamedFile? {
    guard shown.count > 3, shown.count <= 1000, !hiddenCharacters(shown), !shown.contains(where: { "*?{}$\\".contains($0) }) else { return nil }
    var name = Substring(shown), line: Int?
    // page.js:120 and page.js:120:7. Anything else with a colon isn't a file, an address for one.
    if let c = name.firstIndex(of: ":") {
        let nums = name[name.index(after: c)...].split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(nums.count), nums.allSatisfy({ !$0.isEmpty && $0.count < 8 && $0.allSatisfy(\.isASCIIDigit) }), let n = Int(nums[0]), n > 0 else { return nil }
        line = n; name = name[..<c]
    }
    guard let sort = fileSort(String(name)), name.first != " ", name.last != " ", !name.hasPrefix("-") else { return nil }
    func at(_ p: String) -> NamedFile { NamedFile(shown: shown, path: plainPath(p), line: line) }
    if name.hasPrefix("/") { return at(String(name)) }
    if name.hasPrefix("~/") { return at(home + name.dropFirst(1)) }
    guard !name.contains(" ") else { return nil }   // a command, not a file
    let tail = "/" + (name.hasPrefix("./") ? name.dropFirst(2) : name)
    if let known = touched.first(where: { $0.hasSuffix(tail) }) { return at(known) }
    // A bare name can be anything (Node.js, main.swift of something else): only documents and pictures, or code between backticks with its folder.
    guard cwd.hasPrefix("/"), name.contains("/") ? code || sort != .code : sort != .code else { return nil }
    return at(cwd + "/" + name)
}

private extension Character { var isASCIIDigit: Bool { isASCII && isNumber } }

/// "a/./b/../c" as "a/c", by its words alone: no link is followed and no file looked at.
func plainPath(_ p: String) -> String {
    var out: [Substring] = []
    for part in p.split(separator: "/", omittingEmptySubsequences: true) where part != "." { if part == ".." { _ = out.popLast() } else { out.append(part) } }
    return "/" + out.joined(separator: "/")
}

/// What a session and its subagents wrote or changed, the newest first.
public func touchedFiles(_ s: ChatSession) -> [String] {
    var at: [String: Date] = [:]
    for i in s.items + s.agents.flatMap(\.items) { for f in i.files { at[f.path] = max(at[f.path] ?? .distantPast, i.at) } }
    return at.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
}
