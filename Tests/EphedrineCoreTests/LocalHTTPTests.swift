import Foundation
import Testing
@testable import EphedrineCore

private let now = Date(timeIntervalSince1970: 1_798_020_000), key = String(repeating: "k", count: 64)
private func raw(_ s: String) -> Data { Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8) }
private func asks(_ path: String, _ more: [String: String] = [:], without: [String] = [], method: String = "POST", body: String = "{}") -> HTTPRequest {
    var h = ["host": "127.0.0.1:5000", "origin": "http://127.0.0.1:5000", "content-type": "application/json", "x-ephedrine": key, "sec-fetch-site": "same-origin"]
    for (k, v) in more { h[k] = v }
    for k in without { h[k] = nil }
    return HTTPRequest(method: method, path: path, headers: h, body: Data(body.utf8))
}

@Test func aRequestIsReadOnceItsWhole() {
    let whole = raw("POST /api/list?x=1 HTTP/1.1\nHost: 127.0.0.1:5000\nContent-Length: 4\nX-Ephedrine:  abc \n\n{\"a\"")
    guard case .request(let r) = readHTTP(whole) else { Issue.record("not read"); return }
    #expect(r.method == "POST" && r.path == "/api/list" && r.headers["x-ephedrine"] == "abc" && r.body == Data("{\"a\"".utf8))
    for n in [0, 5, 40, whole.count - 1] { #expect(readHTTP(whole.prefix(n)) == .more, "\(n)") }
    #expect(readHTTP(raw("GET / HTTP/1.1\nHost: x\n\n")) == .request(HTTPRequest(method: "GET", path: "/", headers: ["host": "x"], body: Data())))
}

@Test func whatABrowserWouldntSendIsRefused() {
    for (text, status) in [("GET / HTTP/1.0\n\n", 400), ("GET http://a/ HTTP/1.1\n\n", 400), ("GET  / HTTP/1.1\n\n", 400), ("GET / HTTP/1.1\nHost: a\nHost: b\n\n", 400), ("GET / HTTP/1.1\nHost: a\n b: c\n\n", 400), ("GET / HTTP/1.1\nHost\n\n", 400),
                           ("POST / HTTP/1.1\nTransfer-Encoding: chunked\n\n", 411), ("POST / HTTP/1.1\nContent-Length: +0\n\n", 400), ("POST / HTTP/1.1\nContent-Length: 9999999\n\n", 413)] {
        #expect(readHTTP(raw(text)) == .refused(status), "\(text)")
    }
    #expect(readHTTP(Data(repeating: 65, count: 40000)) == .refused(431))
}

@Test func onlyThePageItselfGetsIn() {
    var d = LocalDoor(port: 5000, key: key)
    #expect(d.open(asks("/api/list"), now: now) == .api("/api/list") && d.open(asks("/api/list", without: ["sec-fetch-site"]), now: now) == .api("/api/list"))
    #expect(d.open(asks("/api/list", ["host": "evil.example:5000"]), now: now) == .refused(421) && d.open(asks("/", ["host": "localhost:5000"], method: "GET"), now: now) == .refused(421))
    #expect(d.open(asks("/api/list", ["origin": "https://evil.example"]), now: now) == .refused(403) && d.open(asks("/api/list", ["origin": "http://127.0.0.1:3000"]), now: now) == .refused(403) && d.open(asks("/api/list", without: ["origin"]), now: now) == .refused(403))
    #expect(d.open(asks("/api/list", ["sec-fetch-site": "cross-site"]), now: now) == .refused(403) && d.open(asks("/api/list", ["content-type": "text/plain"]), now: now) == .refused(403))
    #expect(d.open(asks("/api/list", without: ["x-ephedrine"]), now: now) == .refused(401) && d.open(asks("/api/list", ["x-ephedrine": String(key.dropLast()) + "x"]), now: now) == .refused(401))
    #expect(d.open(asks("/api/list", method: "GET"), now: now) == .refused(405) && d.open(asks("/api/list", method: "OPTIONS"), now: now) == .refused(405))
    // The page's files hold nothing of yours, and there are no others.
    #expect(d.open(asks("/page.js", without: ["x-ephedrine", "origin"], method: "GET"), now: now) == .file("/page.js"))
    #expect(d.open(asks("/etc/passwd", method: "GET"), now: now) == .refused(404) && d.open(asks("/page.js"), now: now) == .refused(405))
}

@Test func theLinkWorksOnceForAMinute() {
    var d = LocalDoor(port: 5000, key: key)
    #expect(d.link(code: "c1", now: now) == "http://127.0.0.1:5000/#c1")
    #expect(d.open(asks("/api/enter", without: ["x-ephedrine"], body: "{\"code\":\"no\"}"), now: now) == .refused(401) && d.open(asks("/api/enter", body: "{}"), now: now) == .refused(401))
    #expect(d.open(asks("/api/enter", ["origin": "https://evil.example"], body: "{\"code\":\"c1\"}"), now: now) == .refused(403))
    #expect(d.open(asks("/api/enter", without: ["x-ephedrine"], body: "{\"code\":\"c1\"}"), now: now) == .key(key))
    #expect(d.open(asks("/api/enter", body: "{\"code\":\"c1\"}"), now: now) == .refused(401))
    _ = d.link(code: "c2", now: now)
    #expect(d.open(asks("/api/enter", body: "{\"code\":\"c2\"}"), now: now.addingTimeInterval(61)) == .refused(401))
}

@Test func everyAnswerCarriesThePagesRules() {
    let a = String(decoding: httpAnswer(200, "text/html", Data("hé".utf8)), as: UTF8.self)
    #expect(a.hasPrefix("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 3\r\n") && a.hasSuffix("\r\n\r\nhé") && a.contains("Content-Security-Policy: default-src 'none'") && a.contains("Cache-Control: no-store"))
    #expect(!a.lowercased().contains("access-control"))
}
