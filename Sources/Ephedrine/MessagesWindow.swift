import Cocoa
import EphedrineCore
import WebKit

// The Messages window: the page in Resources/Messages, shown without a server.
// Its files and its questions both go through a scheme of our own, so nothing
// listens on the network. What a message holds is untrusted: the page's rules
// (messagesPageHeaders) let only its own files run, and no link moves the window.

private let pageScheme = "ephedrine-messages"

/// A file of the page, from the app.
func messagesPageData(_ name: String) -> Data? {
    guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Messages") else { return nil }
    return try? Data(contentsOf: dir.appendingPathComponent(name))
}

/// Opens a link of a message in the browser: only the web and mail.
func openMessageLink(_ url: URL) {
    guard ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
    NSWorkspace.shared.open(url)
}

final class MessagesWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKURLSchemeHandler {
    private var window: NSWindow?
    private(set) var web: WKWebView?
    private var live: Set<ObjectIdentifier> = []    // requests WebKit still waits for: answering another one throws
    private var loaded = false
    private var asked: [String: String]?            // the message to go to, once the page is there
    var isOpen: Bool { window?.isVisible ?? false }
    var isInFront: Bool { NSApp.isActive && window?.isKeyWindow == true }

    func show(_ controller: AppController, session: String? = nil, message: String? = nil) {
        if let session, let message { asked = ["session": session, "message": message] }
        MessagesAPI.shared.controller = controller
        if window == nil { make() }
        if let window { bringForward(window) }
        if let web { window?.makeFirstResponder(web); if !web.isLoading { goToAsked() } }
    }

    private func goToAsked() {
        guard let at = asked else { return }
        asked = nil
        web?.callAsyncJavaScript("messagesPage.show(session, message)", arguments: at, in: nil, in: .page) { if case .failure(let e) = $0 { logLine("messages: couldn't go to the message (\(e.localizedDescription))") } }
    }
    func webView(_ v: WKWebView, didFinish navigation: WKNavigation!) { goToAsked() }

    private func make() {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(self, forURLScheme: pageScheme)
        c.websiteDataStore = .nonPersistent()
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 1040, height: 760), configuration: c)
        v.navigationDelegate = self; v.uiDelegate = self
        v.allowsLinkPreview = false; v.allowsBackForwardNavigationGestures = false
        let w = NSWindow(contentRect: v.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Messages"
        w.contentView = v
        w.contentMinSize = NSSize(width: 560, height: 420)
        w.isReleasedWhenClosed = false
        w.delegate = self
        if !w.setFrameUsingName("Messages") { w.center() }
        w.setFrameAutosaveName("Messages")
        window = w; web = v
        load()
    }

    private func load() { loaded = false; web?.load(URLRequest(url: URL(string: "\(pageScheme)://app/")!)) }

    /// The page's memory goes with the window.
    func windowWillClose(_ n: Notification) {
        window?.saveFrame(usingName: "Messages")
        window?.setFrameAutosaveName("")
        web?.stopLoading(); web?.navigationDelegate = nil; web?.uiDelegate = nil
        window?.contentView = nil
        live = []; web = nil; window = nil
    }

    // ── What the page asks for ──

    func webView(_ v: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task as AnyObject)
        live.insert(id)
        func answer(_ status: Int, _ type: String, _ body: Data) {
            DispatchQueue.main.async { [self] in
                guard live.remove(id) != nil, let url = task.request.url,
                      let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: messagesPageHeaders.merging(["Content-Type": type]) { $1 }) else { return }
                task.didReceive(r); task.didReceive(body); task.didFinish()
            }
        }
        let path = task.request.url?.path ?? "/"
        if path.hasPrefix("/api/") {
            guard task.request.httpMethod == "POST" else { answer(405, "text/plain", Data()); return }
            MessagesAPI.shared.answer(path, body(task.request)) { answer($0, "application/json", $1) }
        } else if let f = messagesPageFile(path), let d = messagesPageData(f.name) {
            answer(200, f.type, d)
        } else {
            logLine("messages: the page's \(path.prefix(40)) is missing from the app")
            answer(404, "text/plain", Data("Not found".utf8))
        }
    }
    func webView(_ v: WKWebView, stop task: WKURLSchemeTask) { live.remove(ObjectIdentifier(task as AnyObject)) }

    private func body(_ r: URLRequest) -> Data {
        if let d = r.httpBody { return d }
        guard let s = r.httpBodyStream else { return Data() }
        s.open(); defer { s.close() }
        var d = Data(), part = [UInt8](repeating: 0, count: 1 << 16)
        while d.count < 4 << 20, case let n = s.read(&part, maxLength: part.count), n > 0 { d.append(contentsOf: part[..<n]) }
        return d
    }

    // ── Staying on the page ──

    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = a.request.url else { decisionHandler(.cancel); return }
        if !loaded, url.absoluteString == "\(pageScheme)://app/" { loaded = true; decisionHandler(.allow); return }
        decisionHandler(.cancel)
        if a.navigationType == .linkActivated { openMessageLink(url) }
    }
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if a.navigationType == .linkActivated, let url = a.request.url { openMessageLink(url) }
        return nil
    }
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) {
        logLine("messages: the page stopped, loading it again")
        live = []
        load()
    }
}
