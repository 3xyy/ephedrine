import Foundation

// "Open in browser": the Messages page on 127.0.0.1. The page can move messages
// and will be able to type into sessions, so another website, another user's
// program guessing, or a page on another port must not get anywhere:
// the link holds a code that works once, for a minute; the page swaps it for a
// key it sends with every question. No cookie: those go to every port of this Mac.

public struct HTTPRequest: Equatable, Sendable {
    public var method: String, path: String, headers: [String: String], body: Data
}

public enum HTTPReading: Equatable, Sendable { case more, refused(Int), request(HTTPRequest) }

/// One request from what came in so far. Strict: whatever a browser wouldn't send is refused.
public func readHTTP(_ d: Data, maxBody: Int = 4 << 20) -> HTTPReading {
    guard let end = d.range(of: Data("\r\n\r\n".utf8)) else { return d.count > 32 << 10 ? .refused(431) : .more }
    guard end.lowerBound - d.startIndex <= 32 << 10, let head = String(data: d[..<end.lowerBound], encoding: .utf8) else { return .refused(400) }
    var lines = head.components(separatedBy: "\r\n")
    let first = lines.removeFirst().components(separatedBy: " ")
    guard first.count == 3, first[2] == "HTTP/1.1", first[1].hasPrefix("/"), !first[1].contains("\n") else { return .refused(400) }
    var headers: [String: String] = [:]
    for l in lines {
        guard let colon = l.firstIndex(of: ":"), colon > l.startIndex, !l.hasPrefix(" "), !l.hasPrefix("\t") else { return .refused(400) }
        let name = l[..<colon].lowercased()
        guard headers[name] == nil || !["host", "origin", "content-length", "x-ephedrine"].contains(name) else { return .refused(400) }   // twice: whose?
        headers[name] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    guard headers["transfer-encoding"] == nil else { return .refused(411) }
    let text = headers["content-length"] ?? "0"
    guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let length = Int(text) else { return .refused(400) }
    guard length <= maxBody else { return .refused(413) }
    let body = d[end.upperBound...]
    guard body.count >= length else { return .more }
    let path = String(first[1].prefix { $0 != "?" && $0 != "#" })
    return .request(HTTPRequest(method: first[0], path: path, headers: headers, body: Data(body.prefix(length))))
}

/// The same time for a near miss as for a far one.
func sameSecret(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    guard x.count == y.count, !x.isEmpty else { return false }
    return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
}

public struct LocalDoor: Sendable {
    public enum Answer: Equatable, Sendable { case file(String), api(String), key(String), refused(Int) }
    public let port: UInt16
    private let key: String
    private var codes: [String: Date] = [:]
    /// `key`: random, new each time the server starts.
    public init(port: UInt16, key: String) { self.port = port; self.key = key }

    /// The link for the browser. `code`: random.
    public mutating func link(code: String, now: Date) -> String {
        codes = codes.filter { $1 > now }
        codes[code] = now.addingTimeInterval(60)
        return "http://127.0.0.1:\(port)/#\(code)"
    }

    public mutating func open(_ r: HTTPRequest, now: Date) -> Answer {
        let here = "127.0.0.1:\(port)"
        guard r.headers["host"] == here else { return .refused(421) }   // a name that was made to point here
        guard r.path.hasPrefix("/api/") else { return r.method == "GET" && messagesPageFile(r.path) != nil ? .file(r.path) : .refused(r.method == "GET" ? 404 : 405) }
        guard r.method == "POST" else { return .refused(405) }
        guard r.headers["origin"] == "http://" + here, ["same-origin", nil].contains(r.headers["sec-fetch-site"]),
              r.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else { return .refused(403) }
        if r.path == "/api/enter" {
            let code = ((try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any])?["code"] as? String ?? ""
            guard let known = codes.keys.first(where: { sameSecret($0, code) }), let until = codes.removeValue(forKey: known), until > now else { return .refused(401) }
            return .key(key)
        }
        return sameSecret(r.headers["x-ephedrine"] ?? "", key) ? .api(r.path) : .refused(401)
    }
}

public func httpAnswer(_ status: Int, _ type: String, _ body: Data) -> Data {
    let words = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 411: "Length Required", 413: "Content Too Large", 421: "Misdirected Request", 431: "Request Header Fields Too Large"]
    var head = "HTTP/1.1 \(status) \(words[status] ?? "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
    for (k, v) in messagesPageHeaders.sorted(by: { $0.key < $1.key }) { head += "\(k): \(v)\r\n" }
    return Data((head + "\r\n").utf8) + body
}
